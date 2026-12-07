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

    private void Launch()
    {
        Settings = AppFolders.OpenSettings();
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
        Playback = new PlaybackService(Netease);
        _window = new MainWindow();
        _window.Closed += (_, _) => Playback.Dispose();
        _window.Activate();
    }
}
