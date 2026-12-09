using System.Runtime.InteropServices;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;

namespace GluSpot.App;

/// <summary>A see-through window background: the desktop shows wherever the island draws nothing.
/// The system backdrop takes a Windows.UI.Composition brush, whose compositor needs a system dispatcher
/// queue on this thread.</summary>
internal sealed partial class TransparentBackdrop : SystemBackdrop
{
    private static global::Windows.UI.Composition.Compositor? _compositor;
    private static object? _queue;

    [StructLayout(LayoutKind.Sequential)]
    private struct DispatcherQueueOptions { public int dwSize, threadType, apartmentType; }

    [DllImport("CoreMessaging.dll")]
    private static extern int CreateDispatcherQueueController(DispatcherQueueOptions options, out nint controller);

    protected override void OnTargetConnected(ICompositionSupportsSystemBackdrop connectedTarget, XamlRoot xamlRoot)
    {
        base.OnTargetConnected(connectedTarget, xamlRoot);
        if (global::Windows.System.DispatcherQueue.GetForCurrentThread() is null && _queue is null)
        {
            var o = new DispatcherQueueOptions { dwSize = Marshal.SizeOf<DispatcherQueueOptions>(), threadType = 2, apartmentType = 2 };
            if (CreateDispatcherQueueController(o, out var c) == 0) _queue = c;
        }
        _compositor ??= new global::Windows.UI.Composition.Compositor();
        connectedTarget.SystemBackdrop = _compositor.CreateColorBrush(global::Windows.UI.Color.FromArgb(0, 255, 255, 255));
    }

    /// <summary>A theme change asks the backdrop to follow it; the base answer is for the system's own materials and
    /// throws (参数错误) on a plain brush, so the clear brush simply stays.</summary>
    protected override void OnDefaultSystemBackdropConfigurationChanged(ICompositionSupportsSystemBackdrop target, XamlRoot xamlRoot) { }

    protected override void OnTargetDisconnected(ICompositionSupportsSystemBackdrop disconnectedTarget)
    {
        base.OnTargetDisconnected(disconnectedTarget);
        disconnectedTarget.SystemBackdrop = null;
    }
}
