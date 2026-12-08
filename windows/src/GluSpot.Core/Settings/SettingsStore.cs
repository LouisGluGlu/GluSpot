using System.Text.Json;
using System.Text.Json.Nodes;

namespace GluSpot.Core.Settings;

/// <summary>The app's settings: one JSON object on disk. Typed accessors normalise what they read;
/// keys this version does not know are kept untouched, so a newer file survives an older app.</summary>
public sealed class SettingsStore
{
    public const string DefaultFallbackColor = "#16BCFF";

    private static readonly JsonSerializerOptions WriteOptions = new() { WriteIndented = true };
    private readonly JsonObject _values;

    public string Path { get; }

    /// <summary>Set when the file existed but could not be read; it was moved aside to this path.</summary>
    public string? RecoveredFrom { get; private set; }

    private SettingsStore(string path, JsonObject values)
    {
        Path = path;
        _values = values;
    }

    public static SettingsStore Load(string path)
    {
        if (!File.Exists(path))
        {
            return new SettingsStore(path, []);
        }
        try
        {
            if (JsonNode.Parse(File.ReadAllText(path)) is JsonObject values)
            {
                return new SettingsStore(path, values);
            }
        }
        catch (JsonException)
        {
        }
        catch (IOException)
        {
            // Unreadable right now (locked); start from defaults without touching the file.
            return new SettingsStore(path, []);
        }
        // Not a JSON object: keep the evidence beside it rather than overwriting it later.
        var aside = $"{path}.unreadable-{DateTime.UtcNow:yyyyMMddHHmmss}";
        File.Move(path, aside);
        return new SettingsStore(path, []) { RecoveredFrom = aside };
    }

    public bool Contains(string key) => _values.ContainsKey(key);

    public void Save()
    {
        var directory = System.IO.Path.GetDirectoryName(System.IO.Path.GetFullPath(Path));
        if (!string.IsNullOrEmpty(directory))
        {
            Directory.CreateDirectory(directory);
        }
        var temp = Path + ".tmp";
        File.WriteAllText(temp, _values.ToJsonString(WriteOptions));
        File.Move(temp, Path, overwrite: true);
    }

    // Typed settings. Defaults follow the Apple app where the setting exists there.

    public ThemeMode Theme
    {
        get => SettingValues.ParseTheme(GetString(SettingKeys.Theme));
        set => _values[SettingKeys.Theme] = SettingValues.Token(value);
    }

    public BackgroundStyle Background
    {
        get => SettingValues.ParseBackground(GetString(SettingKeys.BackgroundStyle));
        set => _values[SettingKeys.BackgroundStyle] = SettingValues.Token(value);
    }

    /// <summary>The Windows audio output picked in 更多 › 输出设备 (a device id); empty follows the system default.</summary>
    public string OutputDevice
    {
        get => GetString("output_device") ?? "";
        set => _values["output_device"] = value;
    }

    public bool ShowTranslation
    {
        get => GetBool(SettingKeys.Translation, true);
        set => _values[SettingKeys.Translation] = value;
    }

    public bool IslandEnabled
    {
        get => GetBool(SettingKeys.Island, true);
        set => _values[SettingKeys.Island] = value;
    }

    public IslandAppearance IslandAppearance
    {
        get => GetBool(SettingKeys.IslandSolid, false) ? IslandAppearance.Solid : IslandAppearance.Glass;
        set => _values[SettingKeys.IslandSolid] = value == IslandAppearance.Solid;
    }

    public IslandPlacement IslandPlacement
    {
        get => SettingValues.ParsePlacement(GetString(SettingKeys.IslandPlace));
        set => _values[SettingKeys.IslandPlace] = SettingValues.Token(value);
    }

    public FinderBarStyle FinderBarStyle
    {
        get => SettingValues.ParseFinderBarStyle(GetString(SettingKeys.IslandFinderBarStyle));
        set => _values[SettingKeys.IslandFinderBarStyle] = SettingValues.Token(value);
    }

    public double FinderBarCenter
    {
        get => SettingValues.ClampRatio(GetDouble(SettingKeys.IslandFinderBarCenter) ?? 0.5);
        set => _values[SettingKeys.IslandFinderBarCenter] = SettingValues.ClampRatio(value);
    }

    /// <summary>随栏隐藏: the island hides and shows with its bar.</summary>
    public bool HideWithBar
    {
        get => GetBool(SettingKeys.IslandHideWithBar, true);
        set => _values[SettingKeys.IslandHideWithBar] = value;
    }

    public bool WatchMyDockFinder
    {
        get => GetBool(SettingKeys.IslandWatchMyDockFinder, true);
        set => _values[SettingKeys.IslandWatchMyDockFinder] = value;
    }

    public string IslandFallbackColor
    {
        get => SettingValues.NormalizeHexColor(GetString(SettingKeys.IslandFallbackColor)) ?? DefaultFallbackColor;
        set => _values[SettingKeys.IslandFallbackColor] = SettingValues.NormalizeHexColor(value) ?? DefaultFallbackColor;
    }

    public string? GetString(string key) =>
        _values[key] is JsonValue v && v.TryGetValue(out string? s) ? s : null;

    public void SetString(string key, string value) => _values[key] = value;

    public void SetBool(string key, bool value) => _values[key] = value;

    public void SetDouble(string key, double value) => _values[key] = value;

    public void Remove(string key) => _values.Remove(key);

    public bool GetBool(string key, bool fallback) =>
        _values[key] is JsonValue v && v.TryGetValue(out bool b) ? b : fallback;

    public double? GetDouble(string key) =>
        _values[key] is JsonValue v && v.TryGetValue(out double d) ? d : null;
}
