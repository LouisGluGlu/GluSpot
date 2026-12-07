namespace GluSpot.App;

/// <summary>Appends startup and unhandled failures to %LOCALAPPDATA%\GluSpot\crash.log so a crash leaves a trace.</summary>
internal static class CrashLog
{
    public static string FilePath { get; } = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "GluSpot", "crash.log");

    public static void Write(string stage, object? error)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(FilePath)!);
            File.AppendAllText(FilePath, $"[{DateTime.Now:yyyy-MM-dd HH:mm:ss}] {stage}: {error}{Environment.NewLine}");
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }
}
