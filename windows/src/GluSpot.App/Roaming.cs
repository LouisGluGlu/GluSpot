using GluSpot.Core.Library;
using GluSpot.Core.Net;
using GluSpot.Core.Settings;

namespace GluSpot.App;

/// <summary>网易云漫游 (AppModel.roamMode / djEnabled / roamBatch): the style, 私人 DJ and its voice, kept in settings;
/// the next batch with introductions when the DJ is on (a chosen style plays without it).</summary>
public static class Roaming
{
    private static IReadOnlyList<DjVoice> _voices = [];

    public static event Action? Changed;

    public static RoamMode Mode
    {
        get => RoamMode.Of(App.Settings.GetString(SettingKeys.RoamMode));
        set { App.Settings.SetString(SettingKeys.RoamMode, value.Id); App.Settings.Save(); Changed?.Invoke(); }
    }

    public static bool DjOn
    {
        get => App.Settings.GetBool(SettingKeys.Dj, false);
        set { App.Settings.SetBool(SettingKeys.Dj, value); App.Settings.Save(); Changed?.Invoke(); }
    }

    public static IReadOnlyList<DjVoice> Voices => _voices;

    /// <summary>The voice in use: the one picked, else the service's default, else the first.</summary>
    public static string Voice
    {
        get
        {
            var picked = App.Settings.GetString(SettingKeys.DjVoice);
            return _voices.FirstOrDefault(v => v.Id == picked)?.Id ?? _voices.FirstOrDefault(v => v.IsDefault)?.Id ?? _voices.FirstOrDefault()?.Id ?? "";
        }
        set { App.Settings.SetString(SettingKeys.DjVoice, value); App.Settings.Save(); Changed?.Invoke(); }
    }

    public static async Task LoadVoicesAsync()
    {
        if (_voices.Count > 0) return;
        try { _voices = await App.Netease.DjVoicesAsync(); }
        catch (Exception e) when (e is NcmException or HttpRequestException or TaskCanceledException) { CrashLog.Write("dj voices", e); }
    }

    public static async Task<IReadOnlyList<Song>> BatchAsync(CancellationToken ct = default)
    {
        if (DjOn && Mode.Id == "DEFAULT")
        {
            await LoadVoicesAsync();
            if (Voice is { Length: > 0 } v)
            {
                try
                {
                    var songs = await App.Netease.PersonalDjAsync(v, ct);
                    if (songs.Count > 0) return songs;
                }
                catch (Exception e) when (e is NcmException or HttpRequestException or TaskCanceledException) { CrashLog.Write("dj", e); }
            }
        }
        return await App.Netease.PersonalFmAsync(Mode, ct);
    }

    /// <summary>Starts roaming (from <paramref name="first"/> if a batch is at hand) and keeps it going.</summary>
    public static async Task PlayAsync(IReadOnlyList<Song>? first = null)
    {
        var songs = first is { Count: > 0 } ? first : await BatchAsync();
        if (songs.Count > 0) await App.Playback.PlayRoamAsync(songs, BatchAsync);
    }

    /// <summary>Development only (<c>GluSpot.exe --dj-preview</c>): asks for one 私人 DJ batch (the setting is left as it
    /// is), logs what came, plays it as roaming with the player up, and saves the window to shots\dj-*.png.</summary>
    public static async Task PreviewAsync(MainWindow window)
    {
        await Task.Delay(4000);
        try
        {
            await LoadVoicesAsync();
            CrashLog.Write("dj-preview", $"voices {Voices.Count}: {string.Join(" | ", Voices.Select(v => $"{v.Name}{(v.IsDefault ? "*" : "")}"))}");
            var songs = Voice.Length > 0 ? await App.Netease.PersonalDjAsync(Voice) : [];
            CrashLog.Write("dj-preview", $"batch {songs.Count}: {string.Join(" | ", songs.Select(s => s.Title))}");
            if (songs.Count == 0) return;
            var first = songs.ToList().FindIndex(s => Dj.IsVoice(s.Id));
            await App.Playback.PlayRoamAsync(first > 0 ? songs.Skip(first).ToList() : songs, BatchAsync);
            window.OpenPlayer();
            var shots = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "GluSpot", "shots");
            Directory.CreateDirectory(shots);
            foreach (var (n, wait) in new[] { ("dj-1", 2500), ("dj-2", 3000) })
            {
                await Task.Delay(wait);
                CrashLog.Write("dj-preview", $"{n}: now {App.Playback.Current?.Title} playing {App.Playback.IsPlaying} roaming {App.Playback.Roaming} error {App.Playback.Error}");
                var pos = window.AppWindow.Position;
                var size = window.AppWindow.Size;
                if (GluSpot.Windows.Island.ScreenSampler.Grab(pos.X, pos.Y, size.Width, size.Height) is { } px)
                    GluSpot.Windows.Island.PngFile.Write(Path.Combine(shots, n + ".png"), px, size.Width, size.Height);
            }
        }
        catch (Exception e) { CrashLog.Write("dj-preview", e); }
    }
}
