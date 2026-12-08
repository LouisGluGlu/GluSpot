using System.Runtime.InteropServices;
using GluSpot.Windows.Island;

namespace GluSpot.App;

/// <summary>The notification-area icon (desktop spec § 5, Windows: tray icon; 6.52's tray menu): it stays while the
/// app runs, so music playing with the window closed is always one click away. A click shows or hides the window;
/// the menu has 显示 / 隐藏, 播放 / 暂停, MyDockFinder and 退出. The tooltip names the playing song.</summary>
internal static class Tray
{
    private const uint Callback = 0x8000 + 0x47; // WM_APP + 'G'
    private const uint NIM_ADD = 0, NIM_MODIFY = 1, NIM_DELETE = 2, NIM_SETVERSION = 4;
    private const uint NIF_MESSAGE = 1, NIF_ICON = 2, NIF_TIP = 4, NIF_SHOWTIP = 0x80;
    private const uint WM_LBUTTONUP = 0x0202, WM_RBUTTONUP = 0x0205, WM_CONTEXTMENU = 0x007B, NIN_SELECT = 0x0400, NIN_KEYSELECT = 0x0401;
    private const uint MF_STRING = 0, MF_SEPARATOR = 0x800, MF_CHECKED = 8, MF_GRAYED = 1;
    private const uint TPM_RETURNCMD = 0x100, TPM_RIGHTBUTTON = 2, TPM_BOTTOMALIGN = 0x20;
    private const int CmdShow = 1, CmdPlay = 2, CmdWatch = 3, CmdQuit = 9;

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct NOTIFYICONDATA
    {
        public int cbSize;
        public nint hWnd;
        public uint uID, uFlags, uCallbackMessage;
        public nint hIcon;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string szTip;
        public uint dwState, dwStateMask;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string szInfo;
        public uint uVersion;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string szInfoTitle;
        public uint dwInfoFlags;
        public Guid guidItem;
        public nint hBalloonIcon;
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] private static extern bool Shell_NotifyIcon(uint msg, ref NOTIFYICONDATA data);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] private static extern uint ExtractIconEx(string file, int index, nint[]? large, nint[] small, uint count);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern uint RegisterWindowMessage(string name);
    [DllImport("user32.dll")] private static extern nint CreatePopupMenu();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern bool AppendMenu(nint menu, uint flags, nint id, string? text);
    [DllImport("user32.dll")] private static extern int TrackPopupMenu(nint menu, uint flags, int x, int y, int reserved, nint hwnd, nint rect);
    [DllImport("user32.dll")] private static extern bool DestroyMenu(nint menu);
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(nint hwnd);
    [DllImport("user32.dll")] private static extern bool PostMessage(nint hwnd, uint msg, nint w, nint l);

    private static nint _hwnd;
    private static nint _icon;
    private static uint _taskbarCreated;
    private static string _tip = "GluSpot";
    // Kept alive for as long as the window is.
    private static readonly Native.SubclassProc Proc = OnMessage;

    /// <summary>Adds the icon, owned by the main window <paramref name="hwnd"/>.</summary>
    public static void Start(nint hwnd)
    {
        _hwnd = hwnd;
        var small = new nint[1];
        if (Environment.ProcessPath is { } exe && ExtractIconEx(exe, 0, null, small, 1) > 0) _icon = small[0];
        _taskbarCreated = RegisterWindowMessage("TaskbarCreated");
        Native.SetWindowSubclass(hwnd, Proc, 0x7471, 0);
        Add();
        App.Playback.StateChanged += (_, _) => App.Window?.DispatcherQueue.TryEnqueue(Retip);
    }

    public static void Stop()
    {
        if (_hwnd == 0) return;
        var d = Data(0);
        Shell_NotifyIcon(NIM_DELETE, ref d);
        _hwnd = 0;
    }

    private static NOTIFYICONDATA Data(uint flags) => new()
    {
        cbSize = Marshal.SizeOf<NOTIFYICONDATA>(),
        hWnd = _hwnd,
        uID = 1,
        uFlags = flags,
        uCallbackMessage = Callback,
        hIcon = _icon,
        szTip = _tip,
        szInfo = "",
        szInfoTitle = "",
    };

    private static void Add()
    {
        var d = Data(NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP);
        Shell_NotifyIcon(NIM_ADD, ref d);
        d.uVersion = 4;
        Shell_NotifyIcon(NIM_SETVERSION, ref d);
    }

    /// <summary>The tooltip: the playing song, else the app's name.</summary>
    private static void Retip()
    {
        if (_hwnd == 0) return;
        var s = App.Playback.Current;
        var tip = s is null ? "GluSpot" : $"{(App.Playback.IsPlaying ? "▶" : "❚❚")} {s.Title} — {s.Artist}";
        if (tip.Length > 127) tip = tip[..126] + "…";
        if (tip == _tip) return;
        _tip = tip;
        var d = Data(NIF_TIP | NIF_SHOWTIP);
        Shell_NotifyIcon(NIM_MODIFY, ref d);
    }

    private static nint OnMessage(nint hwnd, uint msg, nint w, nint l, nuint id, nuint data)
    {
        if (msg == _taskbarCreated && _taskbarCreated != 0)
        {
            // Explorer restarted: the icon has to be added again.
            Add();
        }
        else if (msg == Callback)
        {
            // Version 4: the event is in the low word of lParam; the pointer's place in wParam.
            var ev = (uint)(l & 0xFFFF);
            int x = (short)(w & 0xFFFF), y = (short)((w >> 16) & 0xFFFF);
            if (ev is NIN_SELECT or NIN_KEYSELECT or WM_LBUTTONUP) ShowOrHide();
            else if (ev is WM_CONTEXTMENU or WM_RBUTTONUP) Menu(x, y);
            return 0;
        }
        return Native.DefSubclassProc(hwnd, msg, w, l);
    }

    private static bool Shown => App.Window is { } win && win.AppWindow.IsVisible;

    private static void ShowOrHide()
    {
        if (App.Window is not { } win) return;
        if (Shown && win.AppWindow.Presenter is Microsoft.UI.Windowing.OverlappedPresenter { State: not Microsoft.UI.Windowing.OverlappedPresenterState.Minimized })
            win.AppWindow.Hide();
        else IslandWindow.OpenMain();
    }

    private static void Menu(int x, int y)
    {
        var menu = CreatePopupMenu();
        try
        {
            AppendMenu(menu, MF_STRING | (Shown ? MF_CHECKED : 0), CmdShow, "显示 / 隐藏");
            AppendMenu(menu, MF_STRING | (App.Playback.Current is null ? MF_GRAYED : 0), CmdPlay, App.Playback.IsPlaying ? "暂停" : "播放");
            AppendMenu(menu, MF_SEPARATOR, 0, null);
            AppendMenu(menu, MF_STRING | (App.Settings.WatchMyDockFinder ? MF_CHECKED : 0), CmdWatch, "监听 MyDockFinder");
            AppendMenu(menu, MF_SEPARATOR, 0, null);
            AppendMenu(menu, MF_STRING, CmdQuit, "退出");
            // The menu closes when clicking elsewhere only if its owner is in front.
            SetForegroundWindow(_hwnd);
            var cmd = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_BOTTOMALIGN, x, y, 0, _hwnd, 0);
            PostMessage(_hwnd, 0, 0, 0);
            switch (cmd)
            {
                case CmdShow: ShowOrHide(); break;
                case CmdPlay: App.Playback.TogglePause(); break;
                case CmdWatch:
                    App.Settings.WatchMyDockFinder = !App.Settings.WatchMyDockFinder;
                    App.Settings.Save();
                    break;
                case CmdQuit: App.Quit(); break;
            }
        }
        finally { DestroyMenu(menu); }
    }
}
