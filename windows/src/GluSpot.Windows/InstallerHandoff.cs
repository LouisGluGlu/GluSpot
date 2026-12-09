using System.Runtime.InteropServices;
using System.Text.RegularExpressions;

namespace GluSpot.Windows;

/// <summary>The installer's last step (6.52's <c>local/installer_handoff.py</c>): Setup starts the app with
/// <c>--installer-sync &lt;token&gt;</c> and owns three events, <c>Local\GluSpot.InstallerHandoff.&lt;token&gt;.ready</c>,
/// <c>.reveal</c> and <c>.painted</c>. The app says it is <c>ready</c>, keeps its window back until Setup has flown to
/// the top of the screen (<c>reveal</c>), and says <c>painted</c> once its first frame is up, which closes Setup. Without
/// that last word Setup waited 30 s and said the app had not shown. The events are only opened, never created: an
/// absent installer means an ordinary start.</summary>
public sealed partial class InstallerHandoff : IDisposable
{
    private const uint Synchronize = 0x00100000, ModifyState = 0x0002;
    private readonly IntPtr _ready, _reveal, _painted;

    private InstallerHandoff(IntPtr ready, IntPtr reveal, IntPtr painted)
    {
        _ready = ready;
        _reveal = reveal;
        _painted = painted;
    }

    /// <summary>The handoff this run was started for, or null for an ordinary start.</summary>
    public static InstallerHandoff? FromArguments(IReadOnlyList<string> args)
    {
        var at = -1;
        for (var i = 0; i < args.Count; i++) if (args[i] == "--installer-sync") at = i;
        if (at < 0 || at + 1 >= args.Count || !Token().IsMatch(args[at + 1])) return null;
        var token = args[at + 1];
        var handles = new IntPtr[3];
        var roles = new[] { "ready", "reveal", "painted" };
        for (var k = 0; k < 3; k++)
        {
            handles[k] = OpenEventW(Synchronize | ModifyState, false, $@"Local\GluSpot.InstallerHandoff.{token}.{roles[k]}");
            if (handles[k] == IntPtr.Zero)
            {
                foreach (var h in handles) if (h != IntPtr.Zero) CloseHandle(h);
                return null;
            }
        }
        var handoff = new InstallerHandoff(handles[0], handles[1], handles[2]);
        SetEvent(handoff._ready);
        return handoff;
    }

    /// <summary>Waits (off the UI thread) until Setup has arrived and the window may show; at most 30 s, so an
    /// abandoned installer cannot keep the app hidden.</summary>
    public Task WaitForRevealAsync() => Task.Run(() => WaitForSingleObject(_reveal, 30_000));

    /// <summary>The first frame is up: Setup closes.</summary>
    public void Painted() => SetEvent(_painted);

    public void Dispose()
    {
        CloseHandle(_ready);
        CloseHandle(_reveal);
        CloseHandle(_painted);
    }

    [GeneratedRegex("^[0-9]{1,10}-[0-9]{1,10}$")]
    private static partial Regex Token();

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr OpenEventW(uint access, bool inherit, string name);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool SetEvent(IntPtr handle);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern uint WaitForSingleObject(IntPtr handle, uint milliseconds);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr handle);
}
