using GluSpot.Core.Colors;
using GluSpot.Core.Lyrics;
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
    private CancellationTokenSource? _extras;

    public PlayQueue Queue { get; } = new();

    /// <summary>Raised when the song, its state or an error changes.</summary>
    public event EventHandler? StateChanged;

    /// <summary>Raised when the current song's lyrics or cover colour arrive.</summary>
    public event EventHandler? ExtrasChanged;

    public LyricSheet Lyrics { get; private set; } = LyricSheet.Empty;
    /// <summary>The cover's album colour (颜色一, <c>Tint.Album</c>), or null before it is known.</summary>
    public Rgb? Tint { get; private set; }
    /// <summary>The cover's colours (灵动) and the 随副歌变色 plan: two colours and when the change lands.</summary>
    public IReadOnlyList<Swatch> Pool { get; private set; } = [];
    public SeaPlan Plan { get; private set; } = SeaPlan.Plain;
    public Song? Current => Queue.Current;

    public string? Error { get; private set; }
    public bool Trial { get; private set; }

    /// <summary>The quality asked of NetEase (音质); it gives what the account and the song allow.</summary>
    public string Level { get; set; } = "exhigh";

    /// <summary>The stream now loaded: its level and type for the quality badge.</summary>
    public AudioStream? Stream { get; private set; }
    public bool IsPlaying => _player.PlaybackSession.PlaybackState == MediaPlaybackState.Playing;
    public TimeSpan Position => _player.PlaybackSession.Position;
    public TimeSpan Duration => _player.PlaybackSession.NaturalDuration;

    /// <summary>The audio outputs Windows has (the device chooser, README § Audio Output Devices): id and name.</summary>
    public static async Task<IReadOnlyList<(string Id, string Name)>> OutputsAsync()
    {
        var found = await global::Windows.Devices.Enumeration.DeviceInformation.FindAllAsync(
            global::Windows.Media.Devices.MediaDevice.GetAudioRenderSelector());
        return found.Where(d => d.IsEnabled).Select(d => (d.Id, d.Name)).ToList();
    }

    /// <summary>The output in use: a device id, or empty for the system default (which follows Windows' own choice).</summary>
    public string OutputId { get; private set; } = "";

    /// <summary>Plays through <paramref name="id"/>, or the system default for empty or a device that is gone.</summary>
    public async Task SetOutputAsync(string id)
    {
        global::Windows.Devices.Enumeration.DeviceInformation? device = null;
        if (id.Length > 0)
            try { device = await global::Windows.Devices.Enumeration.DeviceInformation.CreateFromIdAsync(id); }
            catch (Exception) { device = null; }
        _player.AudioDevice = device is { IsEnabled: true } ? device : null;
        OutputId = _player.AudioDevice is null ? "" : id;
    }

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
        _player.MediaFailed += (_, e) => Report(string.IsNullOrWhiteSpace(e.ErrorMessage) ? $"播放失败（{e.Error}）" : $"播放失败：{e.ErrorMessage}");
        _player.PlaybackSession.PlaybackStateChanged += (_, _) => StateChanged?.Invoke(this, EventArgs.Empty);
    }

    public Task PlayAsync(IReadOnlyList<Song> songs, int start) => LoadAsync(Queue.Play(songs, start));

    public Task JumpAsync(int index) => LoadAsync(Queue.Jump(index));

    /// <summary>下一首播放; with nothing playing it plays at once.</summary>
    public Task PlayNextAsync(Song song)
    {
        var idle = Queue.Current is null;
        Queue.InsertNext(song);
        StateChanged?.Invoke(this, EventArgs.Empty);
        return idle ? LoadAsync(Queue.Current) : Task.CompletedTask;
    }

    public Task NextAsync() => LoadAsync(Queue.Next());

    public Task PreviousAsync() => LoadAsync(Queue.Previous());

    public void TogglePause()
    {
        if (IsPlaying) _player.Pause();
        else if (Queue.Current is not null) _player.Play();
    }

    public void Seek(TimeSpan position)
    {
        var session = _player.PlaybackSession;
        if (session.CanSeek) session.Position = position < TimeSpan.Zero ? TimeSpan.Zero : position;
    }

    public void SeekBy(TimeSpan delta) => Seek(Position + delta);

    /// <summary>Lyrics and the cover colour for <paramref name="song"/>, fetched beside the stream.</summary>
    private async Task LoadExtrasAsync(Song song)
    {
        _extras?.Cancel();
        var cts = _extras = new CancellationTokenSource();
        Lyrics = LyricSheet.Empty;
        Plan = SeaPlan.Plain;
        ExtrasChanged?.Invoke(this, EventArgs.Empty);
        var colours = CoverTint.ColoursAsync(song.ArtworkUrl, cts.Token);
        var chorus = _api.ChorusStartMsAsync(song.Id, cts.Token);
        int? changeEnd = null;
        try
        {
            var sheet = LyricSheet.Parse(await _api.LyricsAsync(song.Id, cts.Token));
            if (cts.IsCancellationRequested) return;
            Lyrics = sheet;
            ExtrasChanged?.Invoke(this, EventArgs.Empty);
            var section = SeaClimax.LyricSection(sheet.Lines.Select(l => new SeaClimax.Line(l.StartMs, l.Text)), song.DurationMs);
            changeEnd = SeaClimax.Choose(await chorus, section, song.DurationMs);
        }
        catch (NcmException) { }
        catch (OperationCanceledException) { return; }
        var (pool, album) = await colours;
        if (cts.IsCancellationRequested) return;
        Tint = album;
        Pool = pool;
        // 随副歌变色: the more vivid of the two always comes at the chorus (one of them is the 纯色 colour).
        if (pool.Count > 0 && album is { } first)
        {
            var second = SeaColors.Second(first, pool);
            Plan = SeaColors.Vivid(second) < SeaColors.Vivid(first) ? new SeaPlan(second, first, changeEnd) : new SeaPlan(first, second, changeEnd);
        }
        else
        {
            Plan = SeaPlan.Plain with { ChangeEndMs = changeEnd };
        }
        ExtrasChanged?.Invoke(this, EventArgs.Empty);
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
                // A chart's QQ / 酷狗 entry plays from its NetEase copy; with none it is skipped like an unplayable song.
                if (!GluSpot.Core.Library.Charts.IsNetease(song.Id))
                {
                    var match = await _api.MatchAsync(song, cts.Token);
                    if (cts.IsCancellationRequested) return;
                    if (match is null) throw new NcmException("not_playable", "网易云没有这首歌");
                    Queue.ReplaceCurrent(match);
                    song = match;
                }
                var stream = await _api.StreamAsync(song.Id, Level, cts.Token);
                if (cts.IsCancellationRequested) return;
                Trial = stream.Trial;
                Stream = stream;
                _ = LoadExtrasAsync(song);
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
        _extras?.Cancel();
        _player.Dispose();
    }
}
