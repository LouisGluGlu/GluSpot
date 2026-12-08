using System.Runtime.InteropServices;
using System.Text;

namespace GluSpot.Windows.Island;

/// <summary>The Win32 calls the island's desktop probe and window need.</summary>
public static partial class Native
{
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    [StructLayout(LayoutKind.Sequential)]
    public struct POINT { public int X, Y; }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct MONITORINFO { public int cbSize; public RECT rcMonitor, rcWork; public uint dwFlags; }

    [StructLayout(LayoutKind.Sequential)]
    public struct APPBARDATA { public int cbSize; public nint hWnd; public uint uCallbackMessage, uEdge; public RECT rc; public nint lParam; }

    [StructLayout(LayoutKind.Sequential)]
    public struct BITMAPINFOHEADER
    {
        public int biSize, biWidth, biHeight;
        public short biPlanes, biBitCount;
        public int biCompression, biSizeImage, biXPelsPerMeter, biYPelsPerMeter, biClrUsed, biClrImportant;
    }

    public delegate bool EnumProc(nint hwnd, nint lParam);

    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, nint lParam);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(nint parent, EnumProc cb, nint lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(nint hwnd, StringBuilder name, int max);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern nint FindWindow(string? cls, string? title);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern nint FindWindowEx(nint parent, nint after, string? cls, string? title);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(nint hwnd, out RECT r);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(nint hwnd);
    [DllImport("user32.dll")] public static extern bool IsIconic(nint hwnd);
    [DllImport("user32.dll")] public static extern nint GetForegroundWindow();
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(nint hwnd, out uint pid);
    [DllImport("user32.dll")] public static extern nint MonitorFromWindow(nint hwnd, uint flags);
    [DllImport("user32.dll")] public static extern nint MonitorFromPoint(POINT p, uint flags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern bool GetMonitorInfo(nint mon, ref MONITORINFO mi);
    [DllImport("user32.dll")] public static extern uint GetDpiForWindow(nint hwnd);
    [DllImport("shcore.dll")] public static extern int GetDpiForMonitor(nint mon, int type, out uint x, out uint y);
    [DllImport("shell32.dll")] public static extern nint SHAppBarMessage(uint msg, ref APPBARDATA data);
    [DllImport("shell32.dll")] public static extern int SHQueryUserNotificationState(out int state);
    [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(nint hwnd, int attr, out int value, int size);
    [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(nint hwnd, int attr, ref int value, int size);
    public delegate nint SubclassProc(nint hwnd, uint msg, nint wParam, nint lParam, nuint id, nuint data);
    [DllImport("comctl32.dll")] public static extern bool SetWindowSubclass(nint hwnd, SubclassProc proc, nuint id, nuint data);
    [DllImport("comctl32.dll")] public static extern nint DefSubclassProc(nint hwnd, uint msg, nint wParam, nint lParam);
    public const uint WM_NCCALCSIZE = 0x0083, WM_NCPAINT = 0x0085, WM_NCACTIVATE = 0x0086;

    // Kept alive for as long as the windows are.
    private static readonly SubclassProc NoFrameProc = (h, msg, w, l, _, _) => msg switch
    {
        // All of the window is client: nothing of a frame is left to draw (Windows 11 otherwise draws a 1 px line
        // along the top of a borderless window).
        WM_NCCALCSIZE when w != 0 => 0,
        WM_NCPAINT => 0,
        WM_NCACTIVATE => 1,
        _ => DefSubclassProc(h, msg, w, l),
    };

    public static void RemoveFrame(nint hwnd) => SetWindowSubclass(hwnd, NoFrameProc, 0x6C55, 0);
    [DllImport("user32.dll")] public static extern nint GetDC(nint hwnd);
    [DllImport("user32.dll")] public static extern int ReleaseDC(nint hwnd, nint dc);
    [DllImport("gdi32.dll")] public static extern nint CreateCompatibleDC(nint dc);
    [DllImport("gdi32.dll")] public static extern bool DeleteDC(nint dc);
    [DllImport("gdi32.dll")] public static extern nint CreateDIBSection(nint dc, ref BITMAPINFOHEADER bi, uint usage, out nint bits, nint section, uint offset);
    [DllImport("gdi32.dll")] public static extern nint SelectObject(nint dc, nint obj);
    [DllImport("gdi32.dll")] public static extern bool DeleteObject(nint obj);
    [DllImport("gdi32.dll")] public static extern bool BitBlt(nint dst, int x, int y, int w, int h, nint src, int sx, int sy, uint rop);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] public static extern nint GetWindowLongPtr(nint hwnd, int index);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")] public static extern nint SetWindowLongPtr(nint hwnd, int index, nint value);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(nint hwnd, nint after, int x, int y, int w, int h, uint flags);
    [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT p);
    [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int key);
    [DllImport("gdi32.dll")] public static extern nint CreateRoundRectRgn(int l, int t, int r, int b, int w, int h);
    [DllImport("user32.dll")] public static extern int SetWindowRgn(nint hwnd, nint rgn, bool redraw);

    [StructLayout(LayoutKind.Sequential)]
    public struct MARGINS { public int Left, Right, Top, Bottom; }

    [DllImport("dwmapi.dll")] public static extern int DwmExtendFrameIntoClientArea(nint hwnd, ref MARGINS m);
    [DllImport("user32.dll", EntryPoint = "SetClassLongPtrW")] public static extern nint SetClassLongPtr(nint hwnd, int index, nint value);

    public const long WS_POPUP = 0x80000000, WS_VISIBLE = 0x10000000, WS_CLIPCHILDREN = 0x02000000, WS_CLIPSIBLINGS = 0x04000000;
    public const int GCLP_HBRBACKGROUND = -10;
    [DllImport("gdi32.dll")] public static extern nint GetStockObject(int i);
    public const int BLACK_BRUSH = 4;
    [DllImport("gdi32.dll")] public static extern nint CreateRectRgn(int l, int t, int r, int b);
    [DllImport("gdi32.dll")] public static extern int CombineRgn(nint dst, nint a, nint b, int mode);
    public const int RGN_OR = 2;
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint flags, int dx, int dy, uint data, nint extra);
    public const uint MOUSEEVENTF_LEFTDOWN = 2, MOUSEEVENTF_LEFTUP = 4;
    public const uint MONITOR_DEFAULTTONEAREST = 2;
    public const uint ABM_GETSTATE = 4, ABM_GETTASKBARPOS = 5;
    public const int ABS_AUTOHIDE = 1;
    public const int DWMWA_CLOAKED = 14;
    public const int GWL_EXSTYLE = -20, GWL_STYLE = -16;
    public const long WS_EX_TOOLWINDOW = 0x80, WS_EX_NOACTIVATE = 0x08000000, WS_EX_TRANSPARENT = 0x20, WS_EX_LAYERED = 0x80000, WS_EX_TOPMOST = 0x8;
    public const uint SWP_NOSIZE = 1, SWP_NOMOVE = 2, SWP_NOZORDER = 4, SWP_NOACTIVATE = 0x10, SWP_FRAMECHANGED = 0x20, SWP_SHOWWINDOW = 0x40;
    public static readonly nint HWND_TOPMOST = -1;
    public const uint SRCCOPY = 0x00CC0020, CAPTUREBLT = 0x40000000;

    public static string ClassOf(nint hwnd)
    {
        var sb = new StringBuilder(128);
        GetClassName(hwnd, sb, sb.Capacity);
        return sb.ToString();
    }

    [DllImport("user32.dll")] public static extern bool GetClientRect(nint hwnd, out RECT r);
    [DllImport("user32.dll")] public static extern bool MapWindowPoints(nint from, nint to, ref RECT r, int count);

    /// <summary>WinUI lays its content window one pixel below the top of a borderless window (room for a top border
    /// it no longer has); the row above it shows as a white line. This puts every direct child back over the whole
    /// client area. Returns what it found, for the CI log.</summary>
    public static string FitContent(nint hwnd, string? only = null)
    {
        if (!GetClientRect(hwnd, out var client)) return "no client";
        var found = new StringBuilder();
        EnumChildWindows(hwnd, (child, _) =>
        {
            if (GetParent(child) != hwnd) return true;
            if (only is not null && !ClassOf(child).Contains(only, StringComparison.Ordinal)) return true;
            GetWindowRect(child, out var r);
            MapWindowPoints(0, hwnd, ref r, 2);
            found.Append($"{ClassOf(child)} {r.Left},{r.Top} {r.Right - r.Left}x{r.Bottom - r.Top}; ");
            // WinUI moves it back below the top whenever the window moves: the child is held in place for good.
            if (Pinned.Add(child)) SetWindowSubclass(child, PinProc, 0x6C56, 0);
            if (r.Left != 0 || r.Top != 0 || r.Right - r.Left != client.Right || r.Bottom - r.Top != client.Bottom)
                SetWindowPos(child, 0, 0, 0, client.Right, client.Bottom, SWP_NOZORDER | SWP_NOACTIVATE);
            return true;
        }, 0);
        return found.ToString();
    }

    private static readonly HashSet<nint> Pinned = [];

    [StructLayout(LayoutKind.Sequential)]
    private struct WINDOWPOS { public nint hwnd, hwndInsertAfter; public int x, y, cx, cy; public uint flags; }

    private const uint WM_WINDOWPOSCHANGING = 0x0046;

    // Kept alive for as long as the windows are. Any move or resize of a pinned child is turned into "the whole
    // client area of its parent".
    private static readonly SubclassProc PinProc = (h, msg, w, l, _, _) =>
    {
        if (msg == WM_WINDOWPOSCHANGING && l != 0 && GetParent(h) is var parent && parent != 0 && GetClientRect(parent, out var client))
        {
            var pos = Marshal.PtrToStructure<WINDOWPOS>(l);
            if ((pos.flags & SWP_NOMOVE) == 0) { pos.x = 0; pos.y = 0; }
            if ((pos.flags & SWP_NOSIZE) == 0) { pos.cx = client.Right; pos.cy = client.Bottom; }
            Marshal.StructureToPtr(pos, l, false);
        }
        return DefSubclassProc(h, msg, w, l);
    };

    [DllImport("user32.dll")] public static extern nint GetParent(nint hwnd);

    public static bool Cloaked(nint hwnd) => DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, out var v, 4) == 0 && v != 0;
}
