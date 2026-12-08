using GluSpot.Core.Playback;
using GluSpot.Core.Settings;
using GluSpot.Windows;
using GluSpot.Windows.AirPlay;
using GluSpot.Windows.Island;
using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using global::Windows.Foundation;
using global::Windows.System;
using global::Windows.UI;

namespace GluSpot.App;

/// <summary>输出设备 › 多设备合唱: a glass card under 更多, laid out as the Mac's and iPhone's AirPlay picker: each
/// output a row with its icon, name and a round check; a ticked Windows output gets 同步微调 under it (the endpoint
/// clock does not see a Bluetooth codec's or a speaker's own delay, so it is aligned by ear). One capsule at the
/// bottom starts, updates or stops the group (docs/windows-airplay-group.md).</summary>
internal sealed partial class GroupPanel : Grid
{
    private const double PanelWidth = 360;
    private static readonly SolidColorBrush Warn = new(Color.FromArgb(255, 255, 99, 89));

    private readonly PlaybackService _playback = App.Playback;
    private readonly HashSet<string> _chosen = new(StringComparer.OrdinalIgnoreCase);
    private readonly Dictionary<string, GroupMember> _known = new(StringComparer.OrdinalIgnoreCase);
    private readonly StackPanel _local = new() { Spacing = 2 };
    private readonly StackPanel _airplay = new() { Spacing = 2 };
    private readonly TextBlock _status = Ui.Text("", 12, null, Ink.Secondary, 3);
    private readonly Border _action = new() { Height = 40 };
    /// <summary>A Windows output's device id, by its member id: tapping its row plays there alone.</summary>
    private readonly Dictionary<string, string> _outputIds = new(StringComparer.OrdinalIgnoreCase);
    private string _playingId = "";
    private bool _checkTapped;
    private readonly TextBlock _actionText = Ui.Text("", 14, FontWeights.SemiBold);
    private readonly ProgressRing _actionRing = new() { Width = 16, Height = 16, IsActive = false, Visibility = Visibility.Collapsed };
    private readonly Button _rescan;
    private readonly Microsoft.UI.Dispatching.DispatcherQueueTimer _save;
    private IReadOnlyList<GroupMember> _locals = [];
    private IReadOnlyList<AirPlayReceiver> _receivers = [];
    private bool _scanning, _starting;
    private string? _error;
    private string _rowsDrawn = "";
    private Popup? _popup;

    /// <summary>Development only (<c>GluSpot.exe --group-preview</c>): opens the panel by the window's top-right
    /// corner, ticks this computer's output and the first HomePod found (nothing starts), and saves the window to
    /// %LOCALAPPDATA%\GluSpot\shots\group-panel-*.png, so its look can be checked without driving the desktop.</summary>
    public static async Task PreviewAsync(Window window)
    {
        await Task.Delay(2500);
        var host = window.Content switch { Panel p => p, Border { Child: Panel p } => p, _ => null };
        if (host is null) return;
        var anchor = new Border { Width = 40, Height = 40, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 8, 16, 0) };
        host.Children.Add(anchor);
        await Task.Delay(300);
        var panel = Open(anchor);
        await Task.Delay(6500);
        if (panel._receivers.FirstOrDefault(r => !r.Restricted) is { } first) panel._chosen.Add(first.Id);
        panel.Refresh();
        await Task.Delay(800);
        var shots = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "GluSpot", "shots");
        Directory.CreateDirectory(shots);
        var pos = window.AppWindow.Position;
        var size = window.AppWindow.Size;
        if (ScreenSampler.Grab(pos.X, pos.Y, size.Width, size.Height) is { } px)
            PngFile.Write(Path.Combine(shots, $"group-panel-{(Ink.Dark ? "dark" : "light")}.png"), px, size.Width, size.Height);
    }

    /// <summary>Opens the panel under <paramref name="anchor"/> (the 更多 button).</summary>
    public static void Show(FrameworkElement anchor) => Open(anchor);

    private static GroupPanel Open(FrameworkElement anchor)
    {
        var panel = new GroupPanel(anchor.DispatcherQueue);
        var root = anchor.XamlRoot;
        var at = anchor.TransformToVisual(null).TransformPoint(new Point(0, 0));
        var x = Math.Clamp(at.X + anchor.ActualWidth - PanelWidth, 12, Math.Max(12, root.Size.Width - PanelWidth - 12));
        var y = at.Y + anchor.ActualHeight + 8;
        panel.MaxHeight = Math.Max(240, root.Size.Height - y - 12);
        var popup = new Popup { XamlRoot = root, IsLightDismissEnabled = true, Child = panel, HorizontalOffset = x, VerticalOffset = y };
        panel._popup = popup;
        popup.Closed += (_, _) => panel.Detach();
        popup.IsOpen = true;
        Motion.Arrive(panel, 0, -10, Motion.Snappy, 200);
        _ = panel.LoadAsync();
        return panel;
    }

    private GroupPanel(Microsoft.UI.Dispatching.DispatcherQueue ui)
    {
        Width = PanelWidth;
        RequestedTheme = Ink.Dark ? ElementTheme.Dark : ElementTheme.Light;
        _save = ui.CreateTimer();
        _save.Interval = TimeSpan.FromMilliseconds(400);
        _save.IsRepeating = false;
        _save.Tick += (_, _) => SaveOffsets();

        var column = new StackPanel { Spacing = 10 };

        // Title, with 重新查找 on the right.
        var head = new Grid { ColumnSpacing = 10 };
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var badge = Round(new Border { Width = 34, Height = 34, Background = Ink.Accent }, 999);
        badge.Child = new FontIcon { Glyph = "", FontSize = 16, Foreground = new SolidColorBrush(Colors.White) };
        head.Children.Add(badge);
        var words = new StackPanel { Spacing = 1, VerticalAlignment = VerticalAlignment.Center };
        words.Children.Add(Ui.Text("播放到", 16, FontWeights.SemiBold));
        words.Children.Add(_status);
        Grid.SetColumn(words, 1);
        head.Children.Add(words);
        _rescan = Round(new Button
        {
            Width = 32, Height = 32, Padding = new Thickness(0), Background = Ink.Fill(8), BorderThickness = new Thickness(0),
            Content = Icons.Make("refresh", 15), VerticalAlignment = VerticalAlignment.Center,
        }, 999);
        ToolTipService.SetToolTip(_rescan, "重新查找 AirPlay 设备");
        _rescan.Click += async (_, _) => await ScanAsync();
        Ui.Springy(_rescan);
        Grid.SetColumn(_rescan, 2);
        head.Children.Add(_rescan);
        column.Children.Add(head);

        column.Children.Add(Label("这台电脑"));
        column.Children.Add(_local);
        column.Children.Add(Label("AirPlay"));
        column.Children.Add(_airplay);
        var note = Ui.Text("点一行只在那台设备播放；点右边的圆圈勾选两台或更多，一起播放（约晚 2 秒出声）。某台听着偏早或偏晚时，拖它下面的“同步微调”。", 11, null, Ink.Tertiary, 4);
        note.Margin = new Thickness(4, 2, 4, 0);
        column.Children.Add(note);

        // One capsule: 开始合唱 / 更新合唱 / 停止合唱.
        // A capsule: half the height (a larger radius on a Grid draws as an ellipse).
        Glass.Round(_action, -1, 4);
        var label = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        label.Children.Add(_actionRing);
        label.Children.Add(_actionText);
        _action.Child = label;
        Ui.Pressable(_action, () => _ = ActAsync());
        _action.Margin = new Thickness(0, 4, 0, 0);
        column.Children.Add(_action);

        var scroll = new ScrollViewer { Content = column, Padding = new Thickness(16), VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        // Denser than the bars' glass, as the system's AirPlay picker is: the rows stay legible over bright covers.
        Children.Add(Glass.Make(scroll, 26, Ink.Dark ? Color.FromArgb(168, 30, 30, 34) : Color.FromArgb(176, 248, 248, 250)));

        KeyDown += (_, e) => { if (e.Key == VirtualKey.Escape) _popup?.IsOpen = false; };
        _playback.GroupChanged += OnGroupChanged;
        foreach (var m in _playback.GroupMembers)
        {
            _chosen.Add(m.Id);
            _known[m.Id] = m;
        }
        Refresh();
    }

    private void Detach()
    {
        _playback.GroupChanged -= OnGroupChanged;
        if (_save.IsRunning) { _save.Stop(); SaveOffsets(); }
    }

    private void OnGroupChanged(object? sender, EventArgs e) => DispatcherQueue.TryEnqueue(Refresh);

    private async Task LoadAsync()
    {
        _local.Children.Add(Placeholder("正在查找…"));
        try
        {
            var outputs = await PlaybackService.OutputsAsync();
            var playing = _playingId = _playback.OutputId.Length > 0 ? _playback.OutputId
                : global::Windows.Media.Devices.MediaDevice.GetDefaultAudioRenderId(global::Windows.Media.Devices.AudioDeviceRole.Default);
            var locals = new List<GroupMember>();
            foreach (var (id, name) in outputs)
            {
                if (AirPlayGroup.EndpointFromDeviceId(id) is not { } endpoint) continue;
                var member = GroupMember.Windows(endpoint, name);
                _outputIds[member.Id] = id;
                locals.Add(member);
                _known[member.Id] = member;
                // With no group yet, the output playing now is where the group starts.
                if (!_playback.GroupActive && !_playback.GroupConnecting && string.Equals(id, playing, StringComparison.OrdinalIgnoreCase))
                    _chosen.Add(member.Id);
            }
            _locals = locals;
        }
        catch (Exception e) { CrashLog.Write("group outputs", e); }
        Refresh();
        await ScanAsync();
    }

    private async Task ScanAsync()
    {
        if (_scanning) return;
        _scanning = true;
        Refresh();
        try { _receivers = await AirPlayDiscovery.FindAsync(TimeSpan.FromSeconds(4)); }
        catch (Exception e) { CrashLog.Write("airplay discovery", e); }
        foreach (var r in _receivers) _known[r.Id] = GroupMember.AirPlay(r);
        _scanning = false;
        Refresh();
    }

    private IReadOnlyList<GroupMember> Chosen() =>
        _chosen.Select(id => _known.GetValueOrDefault(id)).OfType<GroupMember>()
            .OrderBy(m => m.Receiver is null ? 0 : 1).ToList();

    private bool SameAsRunning() =>
        _playback.GroupActive && _playback.GroupMembers.Select(m => m.Id).ToHashSet(StringComparer.OrdinalIgnoreCase).SetEquals(_chosen);

    private async Task ActAsync()
    {
        if (_starting || _playback.GroupConnecting) return;
        if (SameAsRunning())
        {
            _playback.StopGroup();
            return;
        }
        var chosen = Chosen();
        if (AirPlayGroup.Validate(chosen) is not null) return;
        _starting = true;
        _error = null;
        Refresh();
        try { await _playback.StartGroupAsync(chosen); }
        catch (Exception e)
        {
            CrashLog.Write("group start", e);
            _error = e.Message;
        }
        finally
        {
            _starting = false;
            Refresh();
        }
    }

    private void Refresh()
    {
        var shownAirplay = _receivers.Select(GroupMember.AirPlay)
            // A running group's receiver stays listed even when this browse missed its advert.
            .Concat(_playback.GroupMembers.Where(m => m.Receiver is not null && _receivers.All(r => r.Id != m.Id))).ToList();
        // Rows are rebuilt only when what they show changes: the helper's delay updates must not cut a slider drag.
        var drawn = string.Join('|', _locals.Concat(shownAirplay).Select(m => m.Id)) + '#' + string.Join('|', _chosen.Order())
            + '#' + string.Join('|', _playback.GroupMembers.Select(m => m.Id)) + '#' + _scanning + _playback.GroupActive + _playingId;
        if (drawn != _rowsDrawn)
        {
            _rowsDrawn = drawn;
            Fill(_local, _locals, "没有可用的输出设备", _locals.Count == 0 && _known.Count == 0 ? "正在查找…" : null);
            Fill(_airplay, shownAirplay, "没有找到 AirPlay 设备", _scanning && shownAirplay.Count == 0 ? "正在查找 AirPlay 设备…" : null);
        }
        _rescan.IsEnabled = !_scanning;
        _rescan.Opacity = _scanning ? 0.45 : 1;

        var connecting = _starting || _playback.GroupConnecting;
        var chosen = Chosen();
        var why = AirPlayGroup.Validate(chosen);
        string action;
        bool primary, enabled = !connecting;
        if (connecting) { action = "正在连接…"; primary = true; }
        else if (SameAsRunning()) { action = "停止合唱"; primary = false; }
        else
        {
            action = _playback.GroupActive ? "更新合唱" : "开始合唱";
            primary = true;
            enabled = why is null;
        }
        _actionText.Text = action;
        _actionText.Foreground = primary ? new SolidColorBrush(Colors.White) : Ink.Primary;
        _action.Background = primary ? Ink.Accent : Ink.Fill(10);
        _action.Opacity = enabled ? 1 : 0.4;
        _action.IsHitTestVisible = enabled;
        _actionRing.IsActive = connecting;
        _actionRing.Visibility = connecting ? Visibility.Visible : Visibility.Collapsed;
        // The capsule is for playing on several at once: it shows only once two are ticked, or while they play.
        _action.Visibility = connecting || _playback.GroupActive || chosen.Count >= 2 ? Visibility.Visible : Visibility.Collapsed;

        var failure = _error ?? (!_playback.GroupActive && !connecting ? _playback.GroupStatus : null);
        _status.Foreground = failure is not null ? Warn : Ink.Secondary;
        _status.Text = connecting ? "正在连接所选设备…"
            : failure ?? (_playback.GroupActive
                ? $"正在合唱 · {_playback.GroupMembers.Count} 个设备 · 晚约 {Math.Max(0.1, _playback.GroupDelay.TotalSeconds):0.0} 秒"
                : chosen.Count < 2 ? "点一台设备在那里播放，或勾选几台一起播放" : why ?? $"已选 {chosen.Count} 个设备，一起播放");
    }

    private void Fill(StackPanel into, IReadOnlyList<GroupMember> members, string none, string? searching)
    {
        into.Children.Clear();
        if (searching is not null) { into.Children.Add(Placeholder(searching, ring: true)); return; }
        if (members.Count == 0) { into.Children.Add(Placeholder(none)); return; }
        foreach (var m in members) into.Children.Add(Row(m));
    }

    private FrameworkElement Row(GroupMember m)
    {
        var restricted = m.Receiver?.Restricted == true;
        var on = _chosen.Contains(m.Id);
        var running = _playback.GroupActive && _playback.GroupMembers.Any(x => x.Id == m.Id);
        var playingHere = !_playback.GroupActive && _outputIds.TryGetValue(m.Id, out var outId) && string.Equals(outId, _playingId, StringComparison.OrdinalIgnoreCase);
        var box = Glass.Round(new StackPanel { Padding = new Thickness(8, 7, 10, 7), Spacing = 6, Background = on ? Ink.Fill(8) : new SolidColorBrush(Colors.Transparent) }, 16);

        var line = new Grid { ColumnSpacing = 12 };
        line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        line.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var icon = Round(new Border { Width = 34, Height = 34, Background = on ? Ink.Accent : Ink.Fill(10) }, 999);
        icon.Child = new FontIcon { Glyph = Glyph(m), FontSize = 15, Foreground = on ? new SolidColorBrush(Colors.White) : Ink.Primary };
        line.Children.Add(icon);
        var words = new StackPanel { Spacing = 1, VerticalAlignment = VerticalAlignment.Center };
        words.Children.Add(Ui.Text(m.Name, 14, FontWeights.Medium));
        var detail = restricted ? "只允许主人投放" : Kind(m) + (running ? " · 一起播放中" : playingHere ? " · 正在播放" : "");
        words.Children.Add(Ui.Text(detail, 11, null, Ink.Secondary));
        Grid.SetColumn(words, 1);
        line.Children.Add(words);
        var check = Round(new Border { Width = 22, Height = 22, VerticalAlignment = VerticalAlignment.Center }, 999);
        if (on)
        {
            check.Background = Ink.Accent;
            check.Child = Icons.Make("checkmark", 12, new SolidColorBrush(Colors.White));
        }
        else
        {
            check.BorderBrush = Ink.Fill(28);
            check.BorderThickness = new Thickness(1.5);
        }
        Grid.SetColumn(check, 2);
        line.Children.Add(check);
        box.Children.Add(line);

        if (on && m.WindowsEndpoint is { } endpoint) box.Children.Add(Calibration(endpoint));

        if (restricted) box.Opacity = 0.45;
        else
        {
            Ui.Hover(box, 5, () => _chosen.Contains(m.Id));
            line.Background = new SolidColorBrush(Colors.Transparent);
            void Toggle()
            {
                if (!_chosen.Remove(m.Id)) _chosen.Add(m.Id);
                _error = null;
                Refresh();
            }
            // The circle ticks it for playing together; the row itself plays on this output alone (an AirPlay
            // speaker only plays in a group, so its row ticks too).
            check.Background ??= new SolidColorBrush(Colors.Transparent);
            Ui.Pressable(check, () => { _checkTapped = true; Toggle(); });
            Ui.Pressable(line, () =>
            {
                if (_checkTapped) { _checkTapped = false; return; }
                if (m.WindowsEndpoint is not null) _ = SoloAsync(m);
                else Toggle();
            });
        }
        AutomationProperties(box, m, on);
        return box;
    }

    /// <summary>Plays on this computer's output alone: any group stops, and the output is kept for next time.</summary>
    private async Task SoloAsync(GroupMember m)
    {
        if (!_outputIds.TryGetValue(m.Id, out var id)) return;
        _playback.StopGroup();
        _chosen.Clear();
        _chosen.Add(m.Id);
        _error = null;
        try
        {
            await _playback.SetOutputAsync(id);
            App.Settings.OutputDevice = _playback.OutputId;
            App.Settings.Save();
            _playingId = id;
        }
        catch (Exception e) { CrashLog.Write("output", e); _error = "这台设备现在用不了"; }
        Refresh();
    }

    /// <summary>同步微调: −500…+500 ms in 10 ms steps, applied live and kept per output.</summary>
    private FrameworkElement Calibration(string endpoint)
    {
        var g = new Grid { ColumnSpacing = 10, Margin = new Thickness(46, 0, 0, 0) };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(84) });
        g.Children.Add(Ui.Text("同步微调", 11, null, Ink.Secondary));
        ((TextBlock)g.Children[0]).VerticalAlignment = VerticalAlignment.Center;
        var value = Ui.Text(AirPlayGroup.OffsetText(_playback.OffsetFor(endpoint)), 11, null, Ink.Secondary);
        value.VerticalAlignment = VerticalAlignment.Center;
        value.TextAlignment = TextAlignment.Right;
        var slider = new Slider
        {
            Minimum = -AirPlayGroup.UiOffsetMs, Maximum = AirPlayGroup.UiOffsetMs, StepFrequency = 10, SmallChange = 10, LargeChange = 50,
            Value = Math.Clamp(_playback.OffsetFor(endpoint), -AirPlayGroup.UiOffsetMs, AirPlayGroup.UiOffsetMs),
            IsThumbToolTipEnabled = false, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, -6, 0, -6),
        };
        Ui.Tinted(slider);
        ToolTipService.SetToolTip(slider, "向左：这台设备提前出声；向右：推迟。双击复位。");
        slider.ValueChanged += (_, e) =>
        {
            var ms = (int)Math.Round(e.NewValue / 10) * 10;
            _playback.SetLocalOffset(endpoint, ms);
            value.Text = AirPlayGroup.OffsetText(ms);
            _save.Stop();
            _save.Start();
        };
        slider.DoubleTapped += (_, _) => slider.Value = 0;
        Grid.SetColumn(slider, 1);
        g.Children.Add(slider);
        Grid.SetColumn(value, 2);
        g.Children.Add(value);
        return g;
    }

    private void SaveOffsets()
    {
        App.Settings.SetString(SettingKeys.AirPlayOffsets, AirPlayGroup.FormatOffsets(_playback.LocalOffsets));
        try { App.Settings.Save(); }
        catch (IOException e) { CrashLog.Write("group offsets", e); }
    }

    private static void AutomationProperties(FrameworkElement e, GroupMember m, bool on) =>
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(e, $"{m.Name}，{(on ? "已选择" : "未选择")}");

    private static string Kind(GroupMember m) => m.Receiver is { } r
        ? r.Kind switch { "homepod-mini" => "HomePod mini", "homepod" => "HomePod", _ => "AirPlay" }
        : "这台电脑";

    private static string Glyph(GroupMember m)
    {
        if (m.Receiver is { } r) return r.Kind.StartsWith("homepod") ? "" : r.Name.Contains("Mac", StringComparison.OrdinalIgnoreCase) ? "" : "";
        var n = m.Name;
        if (new[] { "耳机", "Headphone", "Headset", "AirPods", "Buds", "Hands-Free", "免提" }.Any(k => n.Contains(k, StringComparison.OrdinalIgnoreCase))) return "";
        if (new[] { "HDMI", "显示器", "Display", "TV", "电视" }.Any(k => n.Contains(k, StringComparison.OrdinalIgnoreCase))) return "";
        return "";
    }

    /// <summary>Rounded corners (999 for a circle or capsule), set directly so the card owns its shapes.</summary>
    private static T Round<T>(T e, double radius) where T : FrameworkElement
    {
        var r = new CornerRadius(radius);
        switch (e)
        {
            case Control c: c.CornerRadius = r; break;
            case Border b: b.CornerRadius = r; break;
            case Grid g: g.CornerRadius = r; break;
            case StackPanel sp: sp.CornerRadius = r; break;
        }
        return e;
    }

    private static TextBlock Label(string text)
    {
        var t = Ui.Text(text, 12, FontWeights.SemiBold, Ink.Secondary);
        t.Margin = new Thickness(6, 4, 0, -4);
        return t;
    }

    private static FrameworkElement Placeholder(string text, bool ring = false)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Padding = new Thickness(8, 10, 8, 10) };
        if (ring) row.Children.Add(new ProgressRing { Width = 14, Height = 14, IsActive = true });
        row.Children.Add(Ui.Text(text, 12, null, Ink.Secondary));
        return row;
    }
}
