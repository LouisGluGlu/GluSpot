using GluSpot.Core.Net;
using GluSpot.Core.Playback;
using global::Windows.Media;
using global::Windows.Media.Core;
using global::Windows.Media.Playback;
using global::Windows.Storage.Streams;

namespace GluSpot.Windows;

/// <summary>Plays the queue through Windows' own MediaPlayer. MediaPlayer also drives the system media
/// controls (SMTC): media keys, the volume flyout's player card and the lock screen show and control
/// GluSpot without more code. Events arrive on worker threads; the UI marshals them itself.</summary>
public sealed class PlaybackService : IDisposable
{
    private readonly NeteaseApi _api;
    private readonly MediaPlayer _player = new();
    private CancellationTokenSource? _loading;

    public PlayQueue Queue { get; } = new();

    /// <summary>Raised when the song, its state or an error changes.</summary>
    public event EventHandler? StateChanged;

    public string? Error { get; private set; }
    public bool Trial { get; private set; }
    public bool IsPlaying => _player.PlaybackSession.PlaybackState == MediaPlaybackState.Playing;
    public TimeSpan Position => _player.PlaybackSession.Position;
    public TimeSpan Duration => _player.PlaybackSession.NaturalDuration;

    public PlaybackService(NeteaseApi api)
    {
        _api = api;
        _player.AudioCategory = MediaPlayerAudioCategory.Media;
        var commands = _player.CommandManager;
        commands.NextBehavior.EnablingRule = MediaCommandEnablingRule.Always;
        commands.PreviousBehavior.EnablingRule = MediaCommandEnablingRule.Always;
        commands.NextReceived += (sender, e) => { e.Handled = true; _ = NextAsync(); };
        commands.PreviousReceived += (sender, e) => { e.Handled = true; _ = PreviousAsync(); };
        _player.MediaEnded += (_, _) => _ = NextAsync();
        _player.MediaFailed += (_, e) => Report($"播放失败：{e.ErrorMessage}");
        _player.PlaybackSession.PlaybackStateChanged += (_, _) => StateChanged?.Invoke(this, EventArgs.Empty);
    }

    public Task PlayAsync(IReadOnlyList<Song> songs, int start) => LoadAsync(Queue.Play(songs, start));

    public Task NextAsync() => LoadAsync(Queue.Next());

    public Task PreviousAsync() => LoadAsync(Queue.Previous());

    public void TogglePause()
    {
        if (IsPlaying) _player.Pause();
        else if (Queue.Current is not null) _player.Play();
    }

    private async Task LoadAsync(Song? song)
    {
        _loading?.Cancel();
        var cts = _loading = new CancellationTokenSource();
        Error = null;
        StateChanged?.Invoke(this, EventArgs.Empty);
        // Skip songs the service will not play, but never more than the queue holds.
        for (var tries = Queue.Songs.Count; song is not null && tries > 0; tries--)
        {
            try
            {
                var stream = await _api.StreamAsync(song.Id, ct: cts.Token);
                if (cts.IsCancellationRequested) return;
                Trial = stream.Trial;
                _player.Source = Item(song, stream);
                _player.Play();
                StateChanged?.Invoke(this, EventArgs.Empty);
                return;
            }
            catch (OperationCanceledException) { return; }
            catch (NcmException e) when (e.Code == "not_playable")
            {
                song = Queue.RemoveCurrent();
            }
            catch (NcmException e)
            {
                Report(e.Message);
                return;
            }
        }
        Report("队列里没有可以播放的歌曲");
    }

    private static MediaPlaybackItem Item(Song song, AudioStream stream)
    {
        var item = new MediaPlaybackItem(MediaSource.CreateFromUri(stream.Url));
        var props = item.GetDisplayProperties();
        props.Type = MediaPlaybackType.Music;
        props.MusicProperties.Title = song.Title;
        props.MusicProperties.Artist = song.Artist;
        props.MusicProperties.AlbumTitle = song.Album;
        if (Uri.TryCreate(Art.Sized(song.ArtworkUrl, 300), UriKind.Absolute, out var art))
        {
            props.Thumbnail = RandomAccessStreamReference.CreateFromUri(art);
        }
        item.ApplyDisplayProperties(props);
        return item;
    }

    private void Report(string message)
    {
        Error = message;
        StateChanged?.Invoke(this, EventArgs.Empty);
    }

    public void Dispose()
    {
        _loading?.Cancel();
        _player.Dispose();
    }
}
