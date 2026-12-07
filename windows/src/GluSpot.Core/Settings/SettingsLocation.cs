namespace GluSpot.Core.Settings;

/// <summary>Where 6.53 keeps its own settings: a folder of its own under the GluSpot data folder, so
/// it never writes the 6.52 file while both versions are installed.</summary>
public static class SettingsLocation
{
    public static string SettingsFile(string appDataDirectory) =>
        Path.Combine(appDataDirectory, "GluSpot", "v6", "settings.json");
}
