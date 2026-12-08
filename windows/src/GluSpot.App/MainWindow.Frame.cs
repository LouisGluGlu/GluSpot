using System.Runtime.InteropServices;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using N = GluSpot.Windows.Island.Native;

namespace GluSpot.App;

/// <summary>The window as a bare popup, so its rounded corners can be see-through. A window with a sizing frame
/// (WS_THICKFRAME) is always filled white under its content, whatever backdrop it has; so the frame is left off and
/// the edges size the window as the non-client border regions. Windows keeps a popup see-through only over the area
/// it was last shown at: when the window grows past it, it is shown again (hidden and shown in place, unactivated).</summary>
public sealed partial class MainWindow
{
    private const long WS_SYSMENU = 0x00080000, WS_MINIMIZEBOX = 0x00020000, WS_MAXIMIZEBOX = 0x00010000;
    private const uint WM_GETMINMAXINFO = 0x0024, WM_ENTERSIZEMOVE = 0x0231, WM_EXITSIZEMOVE = 0x0232;
    private const double Grip = 6;

    private N.SubclassProc? _frameProc;
    private nint _hwnd;
    private int _shownW, _shownH;
    private bool _sizing, _reshowing, _force;
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? _settle;

    [StructLayout(LayoutKind.Sequential)] private struct Pt { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] private struct MinMax { public Pt Reserved, MaxSize, MaxPosition, MinTrack, MaxTrack; }
    [StructLayout(LayoutKind.Sequential)] private struct Box4 { public int L, T, R, B; }
    [StructLayout(LayoutKind.Sequential)] private struct MonitorInfo { public int Size; public Box4 Monitor, Work; public uint Flags; }

    [DllImport("user32.dll")] private static extern nint MonitorFromWindow(nint h, uint flags);
    [DllImport("user32.dll")] private static extern bool GetMonitorInfo(nint m, ref MonitorInfo info);
    [DllImport("user32.dll")] private static extern bool ShowWindow(nint h, int cmd);
    [DllImport("user32.dll")] private static extern uint GetDpiForWindow(nint h);

    /// <summary>Before the window is first shown: the popup style, the frame proc and the border regions.</summary>
    private void Frameless()
    {
        _hwnd = WinRT.Interop.WindowNative.GetWindowHandle(this);
        if (AppWindow.Presenter is OverlappedPresenter p)
        {
            p.SetBorderAndTitleBar(false, false);
            // Not resizable to the presenter, or it would put the sizing frame back; the edges size it instead.
            p.IsResizable = false;
            p.IsMaximizable = true;
            p.IsMinimizable = true;
        }
        Popup();
        _frameProc = FrameProc;
        N.SetWindowSubclass(_hwnd, _frameProc, 0x6C57, 0);
        N.SetWindowPos(_hwnd, 0, 0, 0, 0, 0, N.SWP_NOMOVE | N.SWP_NOSIZE | N.SWP_NOZORDER | N.SWP_NOACTIVATE | N.SWP_FRAMECHANGED);
        _settle = DispatcherQueue.CreateTimer();
        _settle.Interval = TimeSpan.FromMilliseconds(120);
        _settle.IsRepeating = false;
        _settle.Tick += (_, _) => Reshow();
        AppWindow.Changed += (_, e) =>
        {
            if (e.DidPresenterChange) { Popup(); Borders(); }
            if (e.DidSizeChange || e.DidPresenterChange) { Borders(); Grown(e.DidPresenterChange); }
            if (e.DidVisibilityChange && AppWindow.IsVisible && !_reshowing) { _shownW = AppWindow.Size.Width; _shownH = AppWindow.Size.Height; }
        };
        // WinUI puts its content one pixel below the top of a window without a caption: it is held over the whole
        // window (the input window for the edges is left as it is). The top row stays white even so (see TopRow).
        void Fit() => N.FitContent(_hwnd, "DesktopChildSiteBridge");
        Outer.Loaded += (_, _) => Fit();
        Outer.SizeChanged += (_, _) => Fit();
        Activated += First;
        void First(object _, Microsoft.UI.Xaml.WindowActivatedEventArgs __)
        {
            Activated -= First;
            _shownW = AppWindow.Size.Width;
            _shownH = AppWindow.Size.Height;
            Borders();
        }
    }

    /// <summary>WS_POPUP with the system menu and the minimize and maximize boxes (Win+arrows, the taskbar), never the
    /// sizing frame. The presenter may change the style on its way in or out of full screen: it is put back.</summary>
    private void Popup()
    {
        if (AppWindow.Presenter.Kind != AppWindowPresenterKind.Overlapped) return;
        var old = (long)N.GetWindowLongPtr(_hwnd, N.GWL_STYLE);
        var keep = old & (N.WS_VISIBLE | 0x01000000L /* maximized */ | 0x20000000L /* minimized */);
        var style = N.WS_POPUP | N.WS_CLIPCHILDREN | N.WS_CLIPSIBLINGS | WS_SYSMENU | WS_MINIMIZEBOX | WS_MAXIMIZEBOX | keep;
        if (style == old) return;
        N.SetWindowLongPtr(_hwnd, N.GWL_STYLE, (nint)style);
        N.SetWindowPos(_hwnd, 0, 0, 0, 0, 0, N.SWP_NOMOVE | N.SWP_NOSIZE | N.SWP_NOZORDER | N.SWP_NOACTIVATE | N.SWP_FRAMECHANGED);
    }

    private nint FrameProc(nint h, uint msg, nint w, nint l, nuint id, nuint data)
    {
        switch (msg)
        {
            // All of the window is client: no frame left to draw.
            case N.WM_NCCALCSIZE when w != 0: return 0;
            case N.WM_NCPAINT: return 0;
            case N.WM_NCACTIVATE: return 1;
            case WM_ENTERSIZEMOVE: _sizing = true; break;
            case WM_EXITSIZEMOVE:
                _sizing = false;
                _settle?.Stop();
                _settle?.Start();
                break;
            case WM_GETMINMAXINFO when l != 0:
            {
                // Maximized it fills the work area (a popup would cover the taskbar); never smaller than a phone.
                var info = Marshal.PtrToStructure<MinMax>(l);
                var m = new MonitorInfo { Size = Marshal.SizeOf<MonitorInfo>() };
                if (GetMonitorInfo(MonitorFromWindow(h, 2), ref m))
                {
                    info.MaxPosition = new Pt { X = m.Work.L - m.Monitor.L, Y = m.Work.T - m.Monitor.T };
                    info.MaxSize = new Pt { X = m.Work.R - m.Work.L, Y = m.Work.B - m.Work.T };
                }
                var k = GetDpiForWindow(h) / 96.0;
                info.MinTrack = new Pt { X = (int)(360 * k), Y = (int)(560 * k) };
                Marshal.StructureToPtr(info, l, false);
                return 0;
            }
        }
        return N.DefSubclassProc(h, msg, w, l);
    }

    /// <summary>The window's top row of pixels is white whatever is drawn there (Windows keeps it for a frame line
    /// the popup has not got). Under 玻璃 the window's region leaves it out; under Fluent the system border covers it
    /// and the region would cost the system's rounded corner, so there is none.</summary>
    private void TopRow(bool cut)
    {
        if (_hwnd == 0) return;
        if (!cut) { N.SetWindowRgn(_hwnd, 0, true); _cutTop = default; return; }
        var size = (AppWindow.Size.Width, AppWindow.Size.Height);
        if (size == _cutTop) return;
        _cutTop = size;
        N.SetWindowRgn(_hwnd, N.CreateRectRgn(0, 1, size.Width, size.Height), true);
    }

    private (int Width, int Height) _cutTop;

    /// <summary>The edges that size the window: a strip along each side, none when it fills the screen.</summary>
    private void Borders()
    {
        if (_hwnd == 0) return;
        var source = InputNonClientPointerSource.GetForWindowId(AppWindow.Id);
        var free = AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Restored };
        int cw = AppWindow.ClientSize.Width, ch = AppWindow.ClientSize.Height;
        var g = (int)Math.Ceiling(Grip * GetDpiForWindow(_hwnd) / 96.0);
        global::Windows.Graphics.RectInt32[] Strip(int x, int y, int sw, int sh) => free ? [new(x, y, sw, sh)] : [];
        source.SetRegionRects(NonClientRegionKind.LeftBorder, Strip(0, 0, g, ch));
        source.SetRegionRects(NonClientRegionKind.RightBorder, Strip(cw - g, 0, g, ch));
        source.SetRegionRects(NonClientRegionKind.TopBorder, Strip(0, 0, cw, g));
        source.SetRegionRects(NonClientRegionKind.BottomBorder, Strip(0, ch - g, cw, g));
    }

    /// <summary>Past the area last shown at, the new part would be white: shown again once the size settles (at the end
    /// of a drag, or just after a programmatic change such as maximize). A change of presenter (full screen and back)
    /// restyles the window, after which it is always shown again.</summary>
    private void Grown(bool always)
    {
        if (_reshowing || !AppWindow.IsVisible) return;
        if (!always && AppWindow.Size.Width <= _shownW && AppWindow.Size.Height <= _shownH) return;
        _force |= always;
        if (_sizing) return;
        _settle?.Stop();
        _settle?.Start();
    }

    private void Reshow()
    {
        if (!AppWindow.IsVisible || _sizing) return;
        if (!_force && AppWindow.Size.Width <= _shownW && AppWindow.Size.Height <= _shownH) return;
        _force = false;
        _reshowing = true;
        ShowWindow(_hwnd, 0);   // SW_HIDE
        ShowWindow(_hwnd, 8);   // SW_SHOWNA: in place, as it was, without taking focus
        _reshowing = false;
        _shownW = AppWindow.Size.Width;
        _shownH = AppWindow.Size.Height;
    }
}
