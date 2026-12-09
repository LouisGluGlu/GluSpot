using GluSpot.Core.Colors;
using GluSpot.Core.Lyrics;
using GluSpot.Core.Library;
using GluSpot.Core.Net;
using GluSpot.Core.Playback;
using GluSpot.Windows.AirPlay;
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
    /// <summary>The playing song's lyrics are still on their way (the lyric layout shows its skeleton meanwhile).</summary>
    public bool LyricsLoading { get; private set; }
    /// <summary>The cover's album colour (颜色一, <c>Tint.Album</c>), or null before it is known.</summary>
    public Rgb? Tint { get; private set; }
    /// <summary>The cover's colours (灵动) and the 随副歌变色 plan: two colours and when the change lands.</summary>
    public IReadOnlyList<Swatch> Pool { get; private set; } = [];
    public SeaPlan Plan { get; private set; } = SeaPlan.Plain;
    public Song? Current => Following is not null ? _followSong : Queue.Current;

    public string? Error { get; private set; }
    public bool Trial { get; private set; }

    /// <summary>The quality asked of NetEase (音质); it gives what the account and the song allow.</summary>
    public string Level { get; set; } = "exhigh";

    /// <summary>QQ 音乐 with the user's account: plays what NetEase will not, when signed in.</summary>
    public QqMusic? Qq { get; set; }

    /// <summary>Bilibili, for 补全音源.</summary>
    public Bilibili? Bili { get; set; }

    /// <summary>补全音源: a matching Bilibili upload when no platform plays a song (or only a preview).</summary>
    public bool BiliFallback { get; set; }

    /// <summary>The stream now loaded: its level and type for the quality badge.</summary>
    public AudioStream? Stream { get; private set; }
    public bool IsPlaying => Following is { } f ? f.Playing : OwnPlaying;
    private bool OwnPlaying => _player.PlaybackSession.PlaybackState == MediaPlaybackState.Playing;
    /// <summary>The position heard. In 多设备合唱 the group sounds <see cref="GroupDelay"/> behind the decoder, so
    /// lyrics and the bar follow what is heard rather than what is decoded.</summary>
    public TimeSpan Position
    {
        get
        {
            if (Following is { } f) return f.Position;
            var p = _player.PlaybackSession.Position;
            if (_group is null) return p;
            p -= GroupDelay;
            return p < TimeSpan.Zero ? TimeSpan.Zero : p;
        }
    }
    public TimeSpan Duration => Following is { } f ? f.Duration : _player.PlaybackSession.NaturalDuration;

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
        _player.PlaybackSession.PlaybackStateChanged += (_, _) =>
        {
            FollowTap();
            StateChanged?.Invoke(this, EventArgs.Empty);
        };
        _drift = new Timer(_ => CheckDrift(), null, Timeout.Infinite, Timeout.Infinite);
    }

    public Task PlayAsync(IReadOnlyList<Song> songs, int start)
    {
        _roam = null;
        return LoadAsync(Queue.Play(songs, start));
    }

    private Func<CancellationToken, Task<IReadOnlyList<Song>>>? _roam;
    private bool _roamFetching;

    /// <summary>私人漫游: plays <paramref name="songs"/> and asks <paramref name="more"/> for the next batch whenever the
    /// queue is two songs from its end, so it never runs out (Player.playRoam).</summary>
    public Task PlayRoamAsync(IReadOnlyList<Song> songs, Func<CancellationToken, Task<IReadOnlyList<Song>>> more)
    {
        _roam = more;
        return LoadAsync(Queue.Play(songs, 0));
    }

    public bool Roaming => _roam is not null;

    private async Task FeedRoamAsync()
    {
        if (_roam is not { } more || _roamFetching || Queue.Index < Queue.Songs.Count - 2) return;
        _roamFetching = true;
        try
        {
            var next = await more(CancellationToken.None);
            if (_roam == more) Queue.Append(next);
        }
        catch (Exception e) when (e is NcmException or HttpRequestException or TaskCanceledException) { }
        finally { _roamFetching = false; }
    }

    public Task JumpAsync(int index) => LoadAsync(Queue.Jump(index));

    /// <summary>下一首播放; with nothing playing it plays at once.</summary>
    public Task PlayNextAsync(Song song)
    {
        var idle = Queue.Current is null;
        Queue.InsertNext(song);
        StateChanged?.Invoke(this, EventArgs.Empty);
        return idle ? LoadAsync(Queue.Current) : Task.CompletedTask;
    }

    public Task NextAsync() => Following is { } f ? f.NextAsync() : LoadAsync(Queue.Next());

    public Task PreviousAsync() => Following is { } f ? f.PreviousAsync() : LoadAsync(Queue.Previous());

    public void TogglePause()
    {
        if (Following is { } f) { _ = f.TogglePauseAsync(); return; }
        if (IsPlaying) _player.Pause();
        else if (Queue.Current is not null) _player.Play();
    }

    public void Seek(TimeSpan position)
    {
        if (Following is { } f)
        {
            _ = SeekFollowedAsync(f, position);
            return;
        }
        var session = _player.PlaybackSession;
        if (!session.CanSeek) return;
        var to = position < TimeSpan.Zero ? TimeSpan.Zero : position;
        session.Position = to;
        _tap?.Seek(to);
    }

    public void SeekBy(TimeSpan delta) => Seek(Position + delta);

    /// <summary>Lyrics and the cover colour for <paramref name="song"/>, fetched beside the stream.</summary>
    private async Task LoadExtrasAsync(Song song, bool noLyrics = false)
    {
        _extras?.Cancel();
        var cts = _extras = new CancellationTokenSource();
        Lyrics = LyricSheet.Empty;
        Plan = SeaPlan.Plain;
        var voice = noLyrics || Dj.IsVoice(song.Id);
        LyricsLoading = !voice;
        ExtrasChanged?.Invoke(this, EventArgs.Empty);
        var colours = CoverTint.ColoursAsync(song.ArtworkUrl, cts.Token);
        var chorus = voice ? Task.FromResult<int?>(null) : _api.ChorusStartMsAsync(song.Id, cts.Token);
        int? changeEnd = null;
        try
        {
            // 私人 DJ speaks without lyrics.
            if (voice) throw new NcmException("dj", "");
            var sheet = LyricSheet.Parse(await _api.LyricsAsync(song.Id, cts.Token));
            if (cts.IsCancellationRequested) return;
            Lyrics = sheet;
            LyricsLoading = false;
            ExtrasChanged?.Invoke(this, EventArgs.Empty);
            var section = SeaClimax.LyricSection(sheet.Lines.Select(l => new SeaClimax.Line(l.StartMs, l.Text)), song.DurationMs);
            changeEnd = SeaClimax.Choose(await chorus, section, song.DurationMs);
        }
        catch (OperationCanceledException) when (cts.IsCancellationRequested) { return; }
        // A refusal, no network or a timeout: no lyrics, and the skeleton must not wait for them.
        catch (Exception e) when (e is NcmException or HttpRequestException or OperationCanceledException) { }
        if (LyricsLoading)
        {
            // None to be had: the lyric layout gives way to the cover now, not once the colours are in.
            LyricsLoading = false;
            ExtrasChanged?.Invoke(this, EventArgs.Empty);
        }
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
        // Choosing something here takes over from the other player, which is paused so the two do not play at once.
        if (song is not null && Following is { } f)
        {
            _ = f.PauseAsync();
            Unfollow(false);
        }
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
                if (Dj.IsVoice(song.Id))
                {
                    // 私人 DJ: its introduction plays from the address that came with it.
                    var url = Dj.Url(song.Id) is { } u && Uri.TryCreate(u, UriKind.Absolute, out var uri) ? uri : throw new NcmException("not_playable", "这段语音已经过期");
                    var voice = new AudioStream(url, "dj", 0, "", false);
                    Trial = false;
                    Stream = voice;
                    _ = LoadExtrasAsync(song);
                    _player.Source = Item(song, voice);
                    if (_tap is { } t) _ = FeedAsync(t, voice.Url, TimeSpan.Zero, true);
                    _player.Play();
                    StateChanged?.Invoke(this, EventArgs.Empty);
                    _ = FeedRoamAsync();
                    return;
                }
                var (played, stream) = await ResolveAsync(song, Level, cts.Token);
                if (cts.IsCancellationRequested) return;
                if (played != song)
                {
                    Queue.ReplaceCurrent(played);
                    song = played;
                }
                Trial = stream.Trial;
                Stream = stream;
                _ = LoadExtrasAsync(song);
                var item = await ItemAsync(song, stream, cts.Token);
                if (cts.IsCancellationRequested) return;
                _player.Source = item;
                if (_tap is { } tap) _ = FeedAsync(tap, stream.Url, TimeSpan.Zero, true);
                _player.Play();
                StateChanged?.Invoke(this, EventArgs.Empty);
                _ = FeedRoamAsync();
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

    /// <summary>Where a song's sound comes from (Streams in LyricService.swift): its own platform, else the same song
    /// on the other one the user can play from, else (补全音源) the best-matching Bilibili upload; a preview only when
    /// nothing better is found. A chart's or import's entry from elsewhere plays as its NetEase copy where there is
    /// one, which then takes its place in the queue (lyrics come with it).</summary>
    private async Task<(Song Song, AudioStream Stream)> ResolveAsync(Song song, string level, CancellationToken ct)
    {
        AudioStream? preview = null;
        var previewSong = song;
        NcmException? refused = null;
        async Task<AudioStream?> Netease(Song s)
        {
            try { return await _api.StreamAsync(s.Id, level, ct); }
            catch (NcmException e) { refused ??= e; return null; }
        }
        async Task<AudioStream?> Qq(string id)
        {
            if (this.Qq is not { LoggedIn: true } qq) return null;
            try { return await qq.StreamAsync(id, level, ct); }
            catch (NcmException e) { refused ??= e; return null; }
        }
        async Task<AudioStream?> QqTwin(Song s)
        {
            if (this.Qq is not { LoggedIn: true } qq) return null;
            try { return await qq.TwinAsync(s, ct) is { } id ? await Qq(id) is { } q ? q with { Via = "QQ 音乐" } : null : null; }
            catch (NcmException) { return null; }
        }

        var played = song;
        if (Charts.IsNetease(song.Id))
        {
            if (await Netease(song) is { } own)
            {
                if (!own.Trial) return (song, own);
                preview = own;
            }
            if (await QqTwin(song) is { } q) return (song, q);
        }
        else
        {
            // A QQ song plays from QQ while signed in there, and only then as its NetEase copy (Streams.platform).
            if (QqIds.IsQq(song.Id) && await Qq(song.Id) is { } mine) return (song, mine);
            Song? match = null;
            try { match = await _api.MatchAsync(song, ct); }
            catch (NcmException) { }
            if (match is not null && await Netease(match) is { } n)
            {
                if (!n.Trial) return (match, n);
                preview = n;
                previewSong = match;
            }
            if (!QqIds.IsQq(song.Id) && await QqTwin(song) is { } q) return (song, q);
            if (match is not null) played = match;
        }
        ct.ThrowIfCancellationRequested();
        if (BiliFallback && Bili is { } bili && song.Title.Length > 0)
        {
            try
            {
                var a = await bili.MatchAsync(song, ct);
                var url = StreamProxy.Wrap(a.Stream.Urls.ToList(), Bilibili.StreamHeaders);
                return (played, new AudioStream(url, "bili", a.Stream.Bandwidth, a.Stream.Label, false, Bilibili.StreamHeaders, "哔哩哔哩"));
            }
            catch (NcmException) { }
        }
        if (preview is not null) return (previewSong, preview);
        // Nothing plays it: skipped as an unplayable song; a failure of another kind (the network) is said as it was.
        throw refused is { Code: not ("not_playable" or "qq") } && !refused.Code.StartsWith("qq", StringComparison.Ordinal)
            ? refused : new NcmException("not_playable", refused?.Message ?? "没有找到可播放的音源");
    }

    /// <summary>音质 from the player: the song now playing switches to <paramref name="level"/> where it is, playing or paused
    /// as it was; the songs after it follow the new level.</summary>
    public Task ChangeLevelAsync(string level)
    {
        Level = level;
        if (Following is not null) return Task.CompletedTask;
        return Stream?.Level == "bili" ? Task.CompletedTask : ReloadAsync();
    }

    /// <summary>Another track of the Bilibili upload now playing (Hi-Res, Dolby or AAC), where the song is.</summary>
    public Task PickBiliAsync(int track)
    {
        if (Queue.Current is not { } song || Bili is null) return Task.CompletedTask;
        Bili.Pick(song.Id, track);
        return ReloadAsync();
    }

    private async Task ReloadAsync()
    {
        var level = Level;
        if (Queue.Current is not { } song || Dj.IsVoice(song.Id)) return;
        var at = Position;
        var playing = IsPlaying;
        try
        {
            var (_, stream) = await ResolveAsync(song, level, CancellationToken.None);
            if (Queue.Current?.Id != song.Id) return;
            Trial = stream.Trial;
            Stream = stream;
            var item = await ItemAsync(song, stream, CancellationToken.None);
            if (Queue.Current?.Id != song.Id) return;
            void Opened(MediaPlayer sender, object _)
            {
                sender.MediaOpened -= Opened;
                sender.PlaybackSession.Position = at;
                if (playing) sender.Play();
            }
            _player.MediaOpened += Opened;
            _player.Source = item;
            if (_tap is { } tap) _ = FeedAsync(tap, stream.Url, at, playing);
            StateChanged?.Invoke(this, EventArgs.Empty);
        }
        catch (Exception e) when (e is NcmException or HttpRequestException or TaskCanceledException)
        {
            Report(e is NcmException n ? n.Message : "网络没有回应，音质没有切换");
        }
    }

    /// <summary>The song's file as the player reads it now (CachedAudio), let go a little after the next one starts.</summary>
    private CachedAudio? _cached;

    /// <summary>The song from a copy on this machine (jumps are then at once), or from its address when the server
    /// will not give it in pieces or it is served on this machine already (StreamProxy).</summary>
    private async Task<MediaPlaybackItem> ItemAsync(Song song, AudioStream stream, CancellationToken ct)
    {
        CachedAudio? cached = null;
        var mime = CachedAudio.MimeOf(stream.Type, stream.Url);
        if (mime is not null && !stream.Url.IsLoopback)
        {
            // A server slow to answer gets the player instead of holding the song back.
            using var limit = CancellationTokenSource.CreateLinkedTokenSource(ct);
            limit.CancelAfter(TimeSpan.FromSeconds(6));
            try { cached = await CachedAudio.OpenAsync(stream.Url, stream.Headers, limit.Token); }
            catch (HttpRequestException) { }
            catch (OperationCanceledException) when (!ct.IsCancellationRequested) { }
        }
        var old = _cached;
        _cached = cached;
        if (old is not null) _ = Task.Delay(3000).ContinueWith(_ => old.Dispose(), TaskScheduler.Default);
        if (ct.IsCancellationRequested) { cached?.Dispose(); _cached = null; ct.ThrowIfCancellationRequested(); }
        var source = cached is not null
            ? MediaSource.CreateFromStream(cached.AsRandomAccessStream(), mime!)
            : MediaSource.CreateFromUri(stream.Url);
        return Item(song, source);
    }

    private static MediaPlaybackItem Item(Song song, AudioStream stream) => Item(song, MediaSource.CreateFromUri(stream.Url));

    private static MediaPlaybackItem Item(Song song, MediaSource source)
    {
        var item = new MediaPlaybackItem(source);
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

    // 跟随其他播放器: 网易云音乐 / QQ 音乐 desktop playing on this computer are shown here as if GluSpot played them

    private ExternalPlayers? _external;
    private Song? _followSong;
    private CancellationTokenSource? _following;

    /// <summary>The other player followed now: the song, its play state and position are its, and play, pause, the next
    /// and previous song (and seek, where it allows) go to it. Null when GluSpot plays its own.</summary>
    public ExternalPlayer? Following { get; private set; }

    /// <summary>跟随其他播放器 (on by default): when one begins to play, GluSpot pauses its own song and follows it.</summary>
    public bool FollowExternal
    {
        get => _followExternal;
        set
        {
            _followExternal = value;
            if (!value && Following is not null) Unfollow(true);
            else if (value && Following is null && _external?.Players.FirstOrDefault(p => p.Playing) is { } playing) Follow(playing);
        }
    }
    private bool _followExternal = true;

    public ExternalPlayers? External
    {
        get => _external;
        set
        {
            _external = value;
            if (value is null) return;
            value.Changed += OnExternal;
            if (FollowExternal && value.Players.FirstOrDefault(p => p.Playing) is { } playing) Follow(playing);
        }
    }

    private void OnExternal(ExternalPlayer p, ExternalChange change)
    {
        if (!FollowExternal) return;
        switch (change)
        {
            case ExternalChange.Playing when Following != p:
                Follow(p);
                break;
            case ExternalChange.Playing or ExternalChange.Song when Following == p:
                if (p.Title != _followSong?.Title || p.Artist != _followedArtist) _ = FollowSongAsync(p);
                else
                {
                    // The same song, its own cover now in (or put right): shown where NetEase had none.
                    if (_followSong is { } bare && bare.Id.StartsWith("ext:", StringComparison.Ordinal) && p.Cover.Length > 0 && p.Cover != bare.ArtworkUrl)
                    {
                        _followSong = bare with { ArtworkUrl = p.Cover };
                        _ = LoadExtrasAsync(_followSong, noLyrics: true);
                    }
                    StateChanged?.Invoke(this, EventArgs.Empty);
                }
                break;
            case ExternalChange.State when Following == p:
                StateChanged?.Invoke(this, EventArgs.Empty);
                break;
            case ExternalChange.Gone when Following == p:
                Unfollow(true);
                break;
        }
    }

    private string _followedArtist = "";

    private void Follow(ExternalPlayer p)
    {
        if (OwnPlaying) _player.Pause();
        Following = p;
        _ = FollowSongAsync(p);
    }

    /// <summary>The followed song: first as the player names it, then as NetEase knows it (from 网易云's own queue, or a
    /// search) so its lyrics, cover and colours come too.</summary>
    private async Task FollowSongAsync(ExternalPlayer p)
    {
        _following?.Cancel();
        var cts = _following = new CancellationTokenSource();
        _followedArtist = p.Artist;
        var named = new Song("ext:" + p.App + ":" + p.Title, p.Title, p.Artist, p.Album, p.Cover, (int)p.Duration.TotalMilliseconds);
        _followSong = named;
        _extras?.Cancel();
        Lyrics = LyricSheet.Empty;
        LyricsLoading = p.Title.Length > 0;
        Plan = SeaPlan.Plain;
        ExtrasChanged?.Invoke(this, EventArgs.Empty);
        StateChanged?.Invoke(this, EventArgs.Empty);
        Song? found = null;
        try
        {
            // 网易云 writes its queue a moment after the song starts: looked at again before searching.
            if (p.App == "netease" && (found = NeteaseBridge.Queued(p.Title, p.Artist)) is null)
            {
                await Task.Delay(1500, cts.Token);
                found = NeteaseBridge.Queued(p.Title, p.Artist);
            }
            if (found is null && p.Title.Length > 0)
            {
                found = await _api.MatchAsync(named, cts.Token);
                // Only the same song: the same title by one of the same singers. A hit by artist and length alone, or a
                // common title by someone else, would bring another song's lyrics and cover.
                if (found is not null && (Charts.Norm(Charts.CoreTitle(found.Title)) != Charts.Norm(Charts.CoreTitle(p.Title)) || !SameSinger(found.Artist, p.Artist))) found = null;
            }
        }
        catch (Exception e) when (e is NcmException or HttpRequestException or OperationCanceledException) { }
        if (cts.IsCancellationRequested || Following != p) return;
        if (found is null)
        {
            // No lyrics to be had; the colours come from the player's own cover where it gave one.
            LyricsLoading = false;
            ExtrasChanged?.Invoke(this, EventArgs.Empty);
            if (_followSong is { ArtworkUrl.Length: > 0 } own) _ = LoadExtrasAsync(own, noLyrics: true);
            return;
        }
        // The player's own names stay (a match may be spelt differently); the length is the player's where it gives one.
        _followSong = found with { Title = p.Title.Length > 0 ? p.Title : found.Title, Artist = p.Artist.Length > 0 ? p.Artist : found.Artist };
        if (p.Duration <= TimeSpan.Zero && found.DurationMs > 0) p.Duration = TimeSpan.FromMilliseconds(found.DurationMs);
        StateChanged?.Invoke(this, EventArgs.Empty);
        _ = LoadExtrasAsync(_followSong);
    }

    private static bool SameSinger(string a, string b)
    {
        static HashSet<string> Names(string s) => [.. s.Split(['/', ',', '、', '&', ';', '，']).Select(x => Charts.Norm(x.Trim())).Where(x => x.Length > 0)];
        var theirs = Names(b);
        return theirs.Count == 0 || Names(a).Overlaps(theirs);
    }

    private void Unfollow(bool restore)
    {
        if (Following is null) return;
        _following?.Cancel();
        Following = null;
        _followSong = null;
        if (restore)
        {
            if (Queue.Current is { } own) _ = LoadExtrasAsync(own);
            else
            {
                _extras?.Cancel();
                Lyrics = LyricSheet.Empty;
                LyricsLoading = false;
                Plan = SeaPlan.Plain;
                ExtrasChanged?.Invoke(this, EventArgs.Empty);
            }
        }
        StateChanged?.Invoke(this, EventArgs.Empty);
    }

    private async Task SeekFollowedAsync(ExternalPlayer f, TimeSpan to)
    {
        if (await f.SeekAsync(to < TimeSpan.Zero ? TimeSpan.Zero : to)) StateChanged?.Invoke(this, EventArgs.Empty);
    }

    public void Dispose()
    {
        _loading?.Cancel();
        _external?.Dispose();
        _extras?.Cancel();
        _drift.Dispose();
        var (tap, sender) = TakeGroup();
        tap?.Dispose();
        sender?.Dispose();
        _player.Dispose();
    }

    // 多设备合唱 (docs/windows-airplay-group.md)

    private readonly object _groupGate = new();
    private readonly Timer _drift;
    private GroupSender? _group;
    private PcmTap? _tap;
    private int _groupGeneration;

    /// <summary>The installation's AirPlay sender identity (MAC-like); the app keeps it in settings.</summary>
    public string SourceId { get; set; } = AirPlayGroup.NewSourceId();

    /// <summary>同步微调 per Windows output (Core Audio endpoint ID → ms, positive later): the endpoint clock does not
    /// see a Bluetooth codec's or a speaker's own delay, so the listener aligns such an output by ear. The app
    /// stores it; a running group takes a change at once.</summary>
    public Dictionary<string, int> LocalOffsets { get; set; } = new(StringComparer.OrdinalIgnoreCase);

    public int OffsetFor(string endpoint) => LocalOffsets.TryGetValue(endpoint, out var ms) ? ms : 0;

    public void SetLocalOffset(string endpoint, int ms)
    {
        ms = Math.Clamp(ms, -AirPlayGroup.MaxOffsetMs, AirPlayGroup.MaxOffsetMs);
        if (ms == 0) LocalOffsets.Remove(endpoint); else LocalOffsets[endpoint] = ms;
        if (_group is { } g && g.Members.Any(m => string.Equals(m.WindowsEndpoint, endpoint, StringComparison.OrdinalIgnoreCase)))
            g.SetLocalOffset(endpoint, ms);
    }

    /// <summary>Raised when the group starts, stops, connects or changes its delay.</summary>
    public event EventHandler? GroupChanged;

    /// <summary>The outputs of the running or connecting group; empty when there is none.</summary>
    public IReadOnlyList<GroupMember> GroupMembers { get; private set; } = [];

    /// <summary>What the group is doing, in words for the menu: connecting, playing, or why it stopped.</summary>
    public string? GroupStatus { get; private set; }

    public bool GroupConnecting { get; private set; }

    public bool GroupActive => _group is not null;

    public TimeSpan GroupDelay => _group?.Delay ?? TimeSpan.Zero;

    /// <summary>Plays to <paramref name="members"/> together: every AirPlay receiver and every chosen Windows output
    /// sound the same samples at the same moment, about two seconds after they are decoded. The song holds while
    /// the receivers connect, so nothing is skipped or heard twice. Throws (Chinese message) when it cannot start.</summary>
    public async Task StartGroupAsync(IReadOnlyList<GroupMember> members)
    {
        if (AirPlayGroup.Validate(members) is { } why) throw new InvalidOperationException(why);
        var helper = GroupSender.FindHelper() ?? throw new InvalidOperationException("找不到合唱助手 GluSpotAirPlay.exe");
        StopGroup(null);
        int generation;
        lock (_groupGate) generation = ++_groupGeneration;
        GroupMembers = members;
        GroupConnecting = true;
        GroupStatus = "正在连接…";
        GroupChanged?.Invoke(this, EventArgs.Empty);
        var wasPlaying = IsPlaying;
        if (wasPlaying) _player.Pause();
        GroupSender? sender = null;
        PcmTap? tap = null;
        try
        {
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(30));
            sender = await GroupSender.StartAsync(helper, SourceId, members, LocalOffsets, timeout.Token);
            await sender.Ready.WaitAsync(timeout.Token);
            var feeding = sender;
            tap = await PcmTap.CreateAsync(pcm =>
            {
                if (!feeding.Submit(pcm)) _ = Task.Run(() => StopGroupIf(feeding, "合唱助手不再接收音频，已停止"));
            });
            lock (_groupGate)
            {
                if (generation != _groupGeneration) throw new OperationCanceledException();
                _group = sender;
                _tap = tap;
            }
            sender.Ended += (s, message) => _ = Task.Run(() => StopGroupIf((GroupSender)s!, AirPlayGroup.Explain(message)));
            sender.Changed += (_, _) => GroupChanged?.Invoke(this, EventArgs.Empty);
            _player.IsMuted = true;
            if (Stream is { } stream) await FeedAsync(tap, stream.Url, _player.PlaybackSession.Position, wasPlaying);
            if (wasPlaying) _player.Play();
            _drift.Change(TimeSpan.FromSeconds(1), TimeSpan.FromSeconds(1));
            GroupConnecting = false;
            GroupStatus = $"合唱中（{members.Count} 个设备）";
            GroupChanged?.Invoke(this, EventArgs.Empty);
            StateChanged?.Invoke(this, EventArgs.Empty);
        }
        catch (Exception e)
        {
            var mine = false;
            lock (_groupGate)
            {
                if (generation == _groupGeneration)
                {
                    mine = true;
                    if (_group == sender) { _group = null; _tap = null; }
                }
            }
            tap?.Dispose();
            if (sender is not null) _ = Task.Run(sender.Dispose);
            if (!mine) return;
            _player.IsMuted = false;
            GroupMembers = [];
            GroupConnecting = false;
            GroupStatus = null;
            if (wasPlaying) _player.Play();
            GroupChanged?.Invoke(this, EventArgs.Empty);
            throw e switch
            {
                OperationCanceledException => new InvalidOperationException("连接 AirPlay 设备超时"),
                InvalidOperationException => e,
                _ => new InvalidOperationException("无法开始合唱：" + e.Message, e),
            };
        }
    }

    /// <summary>Back to this computer's own output alone. <paramref name="why"/> stays in the menu when it is an error.</summary>
    public void StopGroup(string? why = null)
    {
        var (tap, sender) = TakeGroup();
        var had = tap is not null || sender is not null || GroupConnecting;
        tap?.Dispose();
        if (sender is not null) _ = Task.Run(sender.Dispose);
        _player.IsMuted = false;
        GroupMembers = [];
        GroupConnecting = false;
        GroupStatus = why;
        if (had || why is not null)
        {
            GroupChanged?.Invoke(this, EventArgs.Empty);
            StateChanged?.Invoke(this, EventArgs.Empty);
        }
    }

    private void StopGroupIf(GroupSender sender, string why)
    {
        if (_group == sender) StopGroup(why);
    }

    private (PcmTap?, GroupSender?) TakeGroup()
    {
        lock (_groupGate)
        {
            _groupGeneration++;
            var taken = (_tap, _group);
            _tap = null;
            _group = null;
            _drift.Change(Timeout.Infinite, Timeout.Infinite);
            return taken;
        }
    }

    private async Task FeedAsync(PcmTap tap, Uri url, TimeSpan at, bool play)
    {
        try { await tap.SetSourceAsync(url, at, play); }
        catch (Exception)
        {
            // The song plays on (muted) without reaching the group: say so rather than go silent unexplained.
            if (_tap == tap) StopGroup("合唱无法读取这首歌，已停止");
            return;
        }
        FollowTap();
    }

    /// <summary>The tap follows the player's state and position: the player stays the clock for the bar, the
    /// queue and the system media controls.</summary>
    private void FollowTap()
    {
        if (_tap is not { } tap) return;
        var session = _player.PlaybackSession;
        tap.Follow(session.PlaybackState == MediaPlaybackState.Playing, session.Position);
    }

    /// <summary>The two decoders run on the same device clock, so they barely drift; a stall in one (network
    /// buffering) is caught here and the tap jumps to the player.</summary>
    private void CheckDrift()
    {
        if (_tap is not { } tap || !IsPlaying || tap.Position is not { } at) return;
        var player = _player.PlaybackSession.Position;
        if (Math.Abs((at - player).TotalMilliseconds) > 250) tap.Seek(player);
    }
}
