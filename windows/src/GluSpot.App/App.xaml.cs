using GluSpot.Core.Settings;
using GluSpot.Windows;
using Microsoft.UI.Xaml;

namespace GluSpot.App;

public partial class App : Application
{
    private MainWindow? _window;

    public static SettingsStore Settings { get; private set; } = null!;

    public App()
    {
        InitializeComponent();
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        Settings = AppFolders.OpenSettings();
        _window = new MainWindow();
        _window.Activate();
    }
}
