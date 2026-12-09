using GluSpot.Core.Net;
using GluSpot.Core.Settings;
using GluSpot.Windows;
using Microsoft.UI.Xaml;

namespace GluSpot.App;

public partial class App : Application
{
    private MainWindow? _window;

    public static SettingsStore Settings { get; private set; } = null!;
    public static NeteaseApi Netease { get; private set; } = null!;
    public static PlaybackService Playback { get; private set; } = null!;
    public static QqMusic Qq { get; private set; } = null!;
    public static Bilibili Bili { get; private set; } = null!;
    /// <summary>The signed-in QQ 音乐 and Bilibili accounts, or null.</summary>
    public static Account? QqAccount { get; set; }
    public static BiliAccount? BiliAccount { get; set; }
    public static event EventHandler? AccountsChanged;
    public static void RaiseAccountsChanged() => AccountsChanged?.Invoke(null, EventArgs.Empty);
    public static MainWindow? Window { get; private set; }
    /// <summary>退出 was chosen: the window really closes instead of leaving the island.</summary>
    public static bool Quitting { get; private set; }

    /// <summary>Quits the app: the island, the window and playback.</summary>
    public static void Quit()
    {
        Quitting = true;
        try { Tray.Stop(); } catch (Exception e) { CrashLog.Write("quit", e); }
        try { IslandWindow.Instance?.Close2(); } catch (Exception e) { CrashLog.Write("quit", e); }
        Window?.Close();
        Current.Exit();
    }

    /// <summary>The signed-in NetEase account, or null.</summary>
    public static Account? Account { get; set; }
    /// <summary>The account's liked song ids (我喜欢的音乐).</summary>
    public static HashSet<string> Liked { get; set; } = [];
    public static event EventHandler? LikedChanged;

    /// <summary>Every song listened to here, and the time heard (我的 · 播放历史, 最近播放).</summary>
    public static GluSpot.Core.Library.PlayHistory History { get; private set; } = null!;

    /// <summary>Likes or unlikes the playing song.</summary>
    public static Task ToggleLikeAsync() => Playback.Current is { } song ? ToggleLikeAsync(song) : Task.CompletedTask;

    /// <summary>Likes or unlikes <paramref name="song"/>.</summary>
    public static async Task ToggleLikeAsync(Song song)
    {
        if (Account is null || GluSpot.Core.Library.Dj.IsVoice(song.Id)) return;
        var on = !Liked.Contains(song.Id);
        try
        {
            await Netease.LikeAsync(song.Id, on);
            if (on) Liked.Add(song.Id); else Liked.Remove(song.Id);
            LikedChanged?.Invoke(null, EventArgs.Empty);
        }
        catch (NcmException e)
        {
            Window?.ShowError(e.Message);
        }
    }

    /// <summary>QQ 音乐's and Bilibili's accounts as they are now (a session QQ no longer takes signs out).</summary>
    /// <summary>跟随其他播放器: watches 网易云音乐 and QQ 音乐 desktop from the start.</summary>
    private static async Task FollowOthersAsync()
    {
        var others = new GluSpot.Windows.ExternalPlayers();
        await others.StartAsync();
        Playback.External = others;
    }

    public static async Task LoadAccountsAsync()
    {
        try
        {
            var qq = Qq.AccountAsync();
            var bili = Bili.AccountAsync();
            QqAccount = await qq;
            BiliAccount = await bili;
        }
        catch (Exception e) { CrashLog.Write("accounts", e); }
        RaiseAccountsChanged();
    }

    /// <summary>浅色 / 深色 / 跟随系统 from the settings, on the whole window.</summary>
    public static void ApplyTheme()
    {
        if (Window?.Content is FrameworkElement root)
        {
            root.RequestedTheme = Settings.Theme switch
            {
                ThemeMode.Light => ElementTheme.Light,
                ThemeMode.Dark => ElementTheme.Dark,
                _ => ElementTheme.Default,
            };
        }
    }

    public App()
    {
        AppDomain.CurrentDomain.UnhandledException += (_, e) => CrashLog.Write("domain", e.ExceptionObject);
        UnhandledException += (_, e) => CrashLog.Write("xaml", e.Exception);
        try { InitializeComponent(); }
        catch (Exception ex) { CrashLog.Write("init", ex); throw; }
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        try { Launch(); }
        catch (Exception ex) { CrashLog.Write("launch", ex); throw; }
    }

    private async Task ShowAfterSetupAsync(GluSpot.Windows.InstallerHandoff handoff)
    {
        try
        {
            await handoff.WaitForRevealAsync();
            _window!.Activate();
            // The second frame after showing is on screen; then Setup may go.
            var frames = 0;
            void Rendered(object? sender, object e)
            {
                if (++frames < 2) return;
                Microsoft.UI.Xaml.Media.CompositionTarget.Rendering -= Rendered;
                handoff.Painted();
                handoff.Dispose();
            }
            Microsoft.UI.Xaml.Media.CompositionTarget.Rendering += Rendered;
        }
        catch (Exception ex)
        {
            CrashLog.Write("installer handoff", ex);
            _window?.Activate();
        }
    }

    private void Launch()
    {
        Fonts.Start(Resources);
        // An installed 6.52 kept its settings in a GluSpot folder inside its program folder, which 6.53 now replaces.
        Settings = AppFolders.OpenSettings(AppContext.BaseDirectory);
        var client = new NcmClient(new DpapiCookieVault(AppFolders.NeteaseSessionFile),
            Settings.GetString("ncm.wnmcid"), Settings.GetString("ncm.deviceId"));
        // The device identity stays the same between runs, as NetEase's own clients keep it.
        if (Settings.GetString("ncm.wnmcid") is null || Settings.GetString("ncm.deviceId") is null)
        {
            Settings.SetString("ncm.wnmcid", client.Wnmcid);
            Settings.SetString("ncm.deviceId", client.DeviceId);
            Settings.Save();
        }
        Netease = new NeteaseApi(client);
        History = new GluSpot.Core.Library.PlayHistory(Path.GetDirectoryName(AppFolders.SettingsFile)!);
        GluSpot.Core.Library.Hans.Convert = Chinese.Simplified;
        Qq = new QqMusic(new DpapiCookieVault(AppFolders.QqSessionFile), new DpapiCookieVault(AppFolders.QqDeviceFile));
        Bili = new Bilibili(new DpapiCookieVault(AppFolders.BilibiliSessionFile));
        Playback = new PlaybackService(Netease)
        {
            Level = Settings.GetString(SettingKeys.Quality) ?? "exhigh",
            Qq = Qq,
            Bili = Bili,
            BiliFallback = Settings.GetBool(SettingKeys.BiliFallback, false),
            FollowExternal = Settings.GetBool(SettingKeys.FollowExternal, true),
        };
        _ = FollowOthersAsync();
        Gs.Start();
        _ = LoadAccountsAsync();
        if (Settings.OutputDevice.Length > 0) _ = Playback.SetOutputAsync(Settings.OutputDevice);
        // 多设备合唱's AirPlay sender identity stays the same between runs, as a device's would.
        var sourceId = Settings.GetString(SettingKeys.AirPlaySourceId);
        if (!GluSpot.Core.Playback.AirPlayGroup.IsSourceId(sourceId))
        {
            sourceId = GluSpot.Core.Playback.AirPlayGroup.NewSourceId();
            Settings.SetString(SettingKeys.AirPlaySourceId, sourceId);
            Settings.Save();
        }
        Playback.SourceId = sourceId!;
        Playback.LocalOffsets = GluSpot.Core.Playback.AirPlayGroup.ParseOffsets(Settings.GetString(SettingKeys.AirPlayOffsets));
        _window = Window = new MainWindow();
        ApplyTheme();
        _window.Closed += (_, _) => Playback.Dispose();
        // Started by Setup: the window shows once Setup has flown to the top of the screen, and Setup closes on its
        // first frame (InstallerHandoff).
        if (GluSpot.Windows.InstallerHandoff.FromArguments(Environment.GetCommandLineArgs()) is { } handoff) _ = ShowAfterSetupAsync(handoff);
        else _window.Activate();
        if (Environment.GetCommandLineArgs().Contains("--group-preview")) _ = GroupPanel.PreviewAsync(_window);
        if (Environment.GetCommandLineArgs().Contains("--corner-probe")) _ = _window.CornerProbeAsync();
        if (Environment.GetCommandLineArgs().Contains("--dj-preview")) _ = Roaming.PreviewAsync(_window);
        try { Tray.Start(Microsoft.UI.Win32Interop.GetWindowFromWindowId(_window.AppWindow.Id)); }
        catch (Exception ex) { CrashLog.Write("tray", ex); }
        try { IslandWindow.Start(); }
        catch (Exception ex) { CrashLog.Write("island", ex); }
    }
}
