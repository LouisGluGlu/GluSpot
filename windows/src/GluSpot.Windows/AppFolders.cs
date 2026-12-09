using GluSpot.Core.Settings;

namespace GluSpot.Windows;

/// <summary>The real folders on this machine, handed to the platform-free settings code.</summary>
public static class AppFolders
{
    public static string RoamingAppData => Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);

    public static string SettingsFile => SettingsLocation.SettingsFile(RoamingAppData);

    /// <summary>The NetEase session, encrypted for this Windows user, beside the settings.</summary>
    public static string NeteaseSessionFile => Path.Combine(Path.GetDirectoryName(SettingsFile)!, "netease.bin");

    /// <summary>QQ 音乐's session and device identity, and Bilibili's sign-in, encrypted as NetEase's is.</summary>
    public static string QqSessionFile => Path.Combine(Path.GetDirectoryName(SettingsFile)!, "qq.bin");
    public static string QqDeviceFile => Path.Combine(Path.GetDirectoryName(SettingsFile)!, "qq-device.bin");
    public static string BilibiliSessionFile => Path.Combine(Path.GetDirectoryName(SettingsFile)!, "bilibili.bin");

    /// <summary>GluSpot's own playlists (歌单), the same document as the Mac's and Android's.</summary>
    public static string PlaylistsFile => Path.Combine(Path.GetDirectoryName(SettingsFile)!, "playlists.json");

    /// <summary>Opens the 6.53 settings, reading 6.52's in the first time. A failed import is not an
    /// error: the app starts with defaults and leaves the old file alone.</summary>
    public static SettingsStore OpenSettings(string? legacyProgramDirectory = null)
    {
        var store = SettingsStore.Load(SettingsFile);
        var result = LegacySettingsImport.ImportFirstFound(
            store, LegacySettingsImport.CandidateFiles(RoamingAppData, legacyProgramDirectory));
        if (result == LegacySettingsImport.Result.Imported)
        {
            store.Save();
        }
        return store;
    }
}
