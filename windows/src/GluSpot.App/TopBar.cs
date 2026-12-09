using System.Numerics;
using GluSpot.Core.Lyrics;
using GluSpot.Core.Net;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Text;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using FontWeight = global::Windows.UI.Text.FontWeight;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using global::Windows.UI;
using Path = Microsoft.UI.Xaml.Shapes.Path;

namespace GluSpot.App;

/// <summary>The phone's tab bar (MacTabsBar): four tabs in a glass capsule, a lens sliding to the chosen one, hover
/// lighting the one under the pointer.</summary>
public sealed partial class TabsBar : Grid
{
    public static readonly string[] Labels = ["推荐", "歌单", "搜索", "我的"];
    private static readonly string[] Symbols = ["home", "list", "search", "person-circle"];
    private readonly Grid _row = new();
    private readonly Border _lens = new() { CornerRadius = new CornerRadius(20), Background = Ink.Fill(10) };
    private readonly List<(Grid Hit, IconView Icon, TextBlock Label)> _tabs = [];
    private readonly Border _glass;
    private int _index;
    private bool _placed;

    public event Action<int>? Picked;

    // 搜索, once its page has scrolled past its own field: the tab opens into that field (iOS 26's search tab).
    private readonly TextBox _dockField = new()
    {
        PlaceholderText = "歌曲、歌手、专辑", FontSize = 13, BorderThickness = new Thickness(0), Background = new SolidColorBrush(Colors.Transparent),
        Padding = new Thickness(0), VerticalAlignment = VerticalAlignment.Center, MinHeight = 0,
    };
    private readonly Grid _dockBox = new() { ColumnSpacing = 6, Padding = new Thickness(12, 0, 8, 0), Visibility = Visibility.Collapsed, Opacity = 0 };
    private bool _docked;

    /// <summary>The field the 搜索 tab opens into.</summary>
    public TextBox DockField => _dockField;
    public bool Docked => _docked;

    /// <summary>What takes a click; the rest of the capsule drags the window like a title bar.</summary>
    public IEnumerable<FrameworkElement> Hits => _tabs.Select(t => (FrameworkElement)t.Hit);

    public TabsBar()
    {
        Width = 330;
        Height = 50;
        _row.Padding = new Thickness(4);
        for (var i = 0; i < 4; i++) _row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        _row.Children.Add(_lens);
        for (var i = 0; i < 4; i++)
        {
            var at = i;
            var icon = Icons.Make(Symbols[i], 15);
            var label = Ui.Text(Labels[i], 13, FontWeights.Medium);
            var content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
            _contents.Add(content);
            content.Children.Add(icon);
            content.Children.Add(label);
            var hit = new Grid
            {
                CornerRadius = new CornerRadius(21), Background = new SolidColorBrush(Colors.Transparent),
                BackgroundTransition = new BrushTransition { Duration = TimeSpan.FromMilliseconds(150) },
            };
            hit.Children.Add(content);
            Grid.SetColumn(hit, i);
            ToolTipService.SetToolTip(hit, $"{Labels[i]}（Ctrl+{i + 1}）");
            hit.PointerEntered += (_, _) => { if (at != _index) hit.Background = Ink.Fill(5); };
            hit.PointerExited += (_, _) => hit.Background = new SolidColorBrush(Colors.Transparent);
            hit.Tapped += (_, _) =>
            {
                if (_docked && at == 2) { _dockField.Focus(FocusState.Pointer); return; }
                Picked?.Invoke(at);
            };
            Ui.Springy(hit, 0.94f);
            _row.Children.Add(hit);
            _tabs.Add((hit, icon, label));
        }
        Ui.Bare(_dockField);
        _dockBox.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        _dockBox.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        _dockBox.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        _dockIcon = Icons.Make("search", 14, Ink.Accent);
        _dockIcon.VerticalAlignment = VerticalAlignment.Center;
        _dockBox.Children.Add(_dockIcon);
        Grid.SetColumn(_dockField, 1);
        _dockBox.Children.Add(_dockField);
        var clear = new Grid { Width = 22, Height = 22, Background = new SolidColorBrush(Colors.Transparent), VerticalAlignment = VerticalAlignment.Center, Visibility = Visibility.Collapsed };
        clear.Children.Add(Icons.Make("close-circle", 14, Ink.Tertiary));
        ((FrameworkElement)clear.Children[0]).HorizontalAlignment = HorizontalAlignment.Center;
        ((FrameworkElement)clear.Children[0]).VerticalAlignment = VerticalAlignment.Center;
        Ui.Pressable(clear, () => { _dockField.Text = ""; _dockField.Focus(FocusState.Pointer); });
        _dockField.TextChanged += (_, _) => clear.Visibility = _dockField.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        Grid.SetColumn(clear, 2);
        _dockBox.Children.Add(clear);
        _dockBox.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(200) };
        _tabs[2].Hit.Children.Add(_dockBox);
        _glass = Glass.Make(_row, 25);
        Children.Add(_glass);
        _row.SizeChanged += (_, _) => { Shape(); Place(); };
        Ink.Changed += Paint;
        Glass.StyleChanged += Shape;
        Shape();
        Paint();
    }

    private readonly List<StackPanel> _contents = [];
    private IconView _dockIcon = null!;
    private Microsoft.UI.Xaml.Media.Animation.Storyboard? _widen;

    /// <summary>Opens the 搜索 tab into a field (wider bar, 210 for the field) or closes it back into the tab; not on the
    /// phone's bottom bar.</summary>
    public void Dock(bool on, string text)
    {
        on &= !_phone && _index == 2;
        if (on == _docked) return;
        _docked = on;
        if (on && _dockField.Text != text) _dockField.Text = text;
        _row.ColumnDefinitions[2].Width = on ? new GridLength(210) : new GridLength(1, GridUnitType.Star);
        _contents[2].Visibility = on ? Visibility.Collapsed : Visibility.Visible;
        _dockBox.Visibility = Visibility.Visible;
        _dockBox.Opacity = on ? 1 : 0;
        if (!on) DispatcherQueue.TryEnqueue(() => { if (!_docked) _dockBox.Visibility = Visibility.Collapsed; });
        // The bar widens on the same lively spring as the Mac (.compose(0.82, 380)), here an ease that settles.
        _widen?.Stop();
        var grow = new Microsoft.UI.Xaml.Media.Animation.DoubleAnimation
        {
            From = ActualWidth > 0 ? ActualWidth : (on ? 330 : 480), To = on ? 480 : 330, Duration = TimeSpan.FromMilliseconds(380),
            EnableDependentAnimation = true,
            EasingFunction = new Microsoft.UI.Xaml.Media.Animation.BackEase { Amplitude = 0.15, EasingMode = Microsoft.UI.Xaml.Media.Animation.EasingMode.EaseOut },
        };
        Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTarget(grow, this);
        Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTargetProperty(grow, "Width");
        _widen = new Microsoft.UI.Xaml.Media.Animation.Storyboard();
        _widen.Children.Add(grow);
        _widen.Completed += (_, _) => { Width = on ? 480 : 330; Place(); };
        _widen.Begin();
    }
    private bool _phone;

    /// <summary>The phone's tab bar (RootView.TabsBar) for a narrow window: across the bottom, 64 tall, the icon over its
    /// label; otherwise the desktop's capsule beside the play bar.</summary>
    public void Phone(bool on)
    {
        if (on == _phone) return;
        if (on && _docked)
        {
            _widen?.Stop();
            Dock(false, "");
        }
        _phone = on;
        Width = on ? double.NaN : 330;
        Height = on ? 64 : 50;
        HorizontalAlignment = on ? HorizontalAlignment.Stretch : HorizontalAlignment.Left;
        foreach (var c in _contents)
        {
            c.Orientation = on ? Orientation.Vertical : Orientation.Horizontal;
            c.Spacing = on ? 2 : 5;
        }
        foreach (var t in _tabs)
        {
            t.Icon.Size = on ? 20 : 15;
            t.Label.FontSize = on ? 11 : 13;
            t.Icon.HorizontalAlignment = on ? HorizontalAlignment.Center : HorizontalAlignment.Left;
        }
        Glass.SetRadius(_glass, on ? 32 : 25);
        Shape();
    }

    /// <summary>Glass: the lens is a capsule, as on the Mac. Fluent: Windows 11's small corners (4 inside the card's 8),
    /// as a selected item in its navigation.</summary>
    private void Shape()
    {
        // Never more than half the lens's height (40 inside the glass's 1 px rim, not 42): corners that overlap drew a
        // bright hairline down the lens.
        var half = _row.ActualHeight > 8 ? (_row.ActualHeight - 8) / 2 : 20;
        var r = new CornerRadius(Glass.Fluent ? 4 : Math.Min(_phone ? 28 : 21, half));
        _lens.CornerRadius = r;
        foreach (var t in _tabs) t.Hit.CornerRadius = r;
    }

    public int Index
    {
        get => _index;
        set
        {
            _index = value;
            Place();
            Paint();
        }
    }

    private void Place()
    {
        if (_row.ActualWidth <= 8) return;
        var cols = _row.ColumnDefinitions;
        var w = cols[_index].ActualWidth;
        if (w <= 0) w = (_row.ActualWidth - 8) / 4;
        var x = 0.0;
        for (var k = 0; k < _index; k++) x += cols[k].ActualWidth;
        _lens.Width = w;
        _lens.HorizontalAlignment = HorizontalAlignment.Left;
        var to = new Vector3((float)x, 0, 0);
        if (!_placed) { _lens.Translation = to; _placed = true; }
        else
        {
            // The lens slides over on a lively spring (.compose(0.62, 380)), overshooting a little.
            Motion.To(_lens, "Translation", to, Spring.Compose(0.62, 380));
        }
        Grid.SetColumnSpan(_lens, 4);
    }

    private void Paint()
    {
        for (var i = 0; i < _tabs.Count; i++)
        {
            var ink = i == _index ? Ink.Accent : Ink.Primary;
            _tabs[i].Icon.Ink = ink;
            _tabs[i].Label.Foreground = ink;
            if (i == _index) _tabs[i].Hit.Background = new SolidColorBrush(Colors.Transparent);
        }
    }
}

/// <summary>The phone's play bar on top (MacMusicBar): the record turns while playing; the title, and the artist or the
/// sung line; a click opens the player page. Previous shows on hover. A hairline along the bottom is the progress.</summary>
public sealed partial class MusicBar : Grid
{
    private readonly CoverView _cover = new(17, 120) { Width = 34, Height = 34 };
    private readonly TextBlock _title = Ui.Text("", 13, FontWeights.SemiBold);
    private readonly TextBlock _line = Ui.Text("", 11, null, Ink.Secondary);
    // The sung line as on the phone's bar (BarLyric): what has been sung at full ink, the rest at half.
    private readonly Run _sung = new(), _rest = new();
    private readonly SolidColorBrush _half = new();
    private int _cut = -1;
    private bool _swapping;
    private bool _phone;
    private readonly Grid _prev;
    private readonly Path _playGlyph;
    private bool? _glyphPlaying;
    private readonly Border _glass;
    private readonly Border _hairline = new() { Height = 2, CornerRadius = new CornerRadius(1), Background = Ink.Accent, HorizontalAlignment = HorizontalAlignment.Left };
    private readonly Grid _hairTrack = new() { Height = 2, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(22, 0, 22, 3), IsHitTestVisible = false };
    private Visual? _spin;
    private bool _turning;
    private int _lineIndex = -2;

    public event Action? OpenRequested;

    private readonly List<FrameworkElement> _hits = [];

    /// <summary>What takes a click (the song, the keys); the capsule's edges drag the window.</summary>
    public IEnumerable<FrameworkElement> Hits => _hits;

    /// <summary>The phone's mini player (RootView.MiniPlayer) for a narrow window: across the width, over the tab bar.</summary>
    public void Phone(bool on)
    {
        _phone = on;
        // The phone's sizes: a larger record and title; its progress is the sung line, so no hairline.
        _cover.Width = _cover.Height = on ? 42 : 34;
        _cover.Radius = on ? 21 : 17;
        if (_spin is not null) _spin.CenterPoint = new Vector3(on ? 21 : 17, on ? 21 : 17, 0);
        _title.FontSize = on ? 16 : 13;
        _line.FontSize = on ? 12 : 11;
        _hairTrack.Opacity = on ? 0 : 1;
        Height = on ? 56 : 50;
        MaxWidth = on ? double.PositiveInfinity : 560;
        Glass.SetRadius(_glass, on ? 28 : 25);
    }

    public MusicBar()
    {
        Height = 50;
        MaxWidth = 560;
        var content = new Grid { Padding = new Thickness(8, 0, 10, 0), ColumnSpacing = 0 };
        content.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        for (var i = 0; i < 3; i++) content.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var song = new Grid { ColumnSpacing = 10, Background = new SolidColorBrush(Colors.Transparent) };
        song.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        song.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        _cover.VerticalAlignment = VerticalAlignment.Center;
        song.Children.Add(_cover);
        var words = new StackPanel { Spacing = 1, VerticalAlignment = VerticalAlignment.Center };
        words.Children.Add(_title);
        _line.Inlines.Add(_sung);
        _line.Inlines.Add(_rest);
        _line.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(150) };
        words.Children.Add(_line);
        Grid.SetColumn(words, 1);
        song.Children.Add(words);
        ToolTipService.SetToolTip(song, "打开播放页（Ctrl+Shift+P）");
        song.Tapped += (_, _) => OpenRequested?.Invoke();
        content.Children.Add(song);

        _prev = Key(Ui.Twin(false, 17, Ink.Primary), () => _ = App.Playback.PreviousAsync(), "上一首（Ctrl+←）");
        _prev.Visibility = Visibility.Collapsed;
        _prev.Opacity = 0;
        _prev.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(150) };
        Grid.SetColumn(_prev, 1);
        content.Children.Add(_prev);
        _playGlyph = Ui.Glyph(IslandGlyphs.Kind.Play, 15, Ink.Primary);
        var play = Key(_playGlyph, () => App.Playback.TogglePause(), "播放 / 暂停（空格）");
        Grid.SetColumn(play, 2);
        content.Children.Add(play);
        var next = Key(Ui.Twin(true, 17, Ink.Primary), () => _ = App.Playback.NextAsync(), "下一首（Ctrl+→）");
        Grid.SetColumn(next, 3);
        content.Children.Add(next);
        _hits.AddRange(new FrameworkElement[] { song, _prev, play, next });

        _hairTrack.Children.Add(_hairline);
        var inside = new Grid();
        inside.Children.Add(content);
        inside.Children.Add(_hairTrack);
        _glass = Glass.Make(inside, 25);
        Children.Add(_glass);

        // 上一首 fades in under the pointer and fades out before it gives its room back.
        var over = false;
        PointerEntered += (_, _) => { over = true; _prev.Visibility = Visibility.Visible; _prev.Opacity = 1; };
        PointerExited += (_, _) =>
        {
            over = false;
            _prev.Opacity = 0;
            var later = DispatcherQueue.GetForCurrentThread().CreateTimer();
            later.Interval = TimeSpan.FromMilliseconds(160);
            later.IsRepeating = false;
            later.Tick += (_, _) => { if (!over) _prev.Visibility = Visibility.Collapsed; };
            later.Start();
        };
        Ink.Changed += Refresh;
        Loaded += (_, _) =>
        {
            _spin = ElementCompositionPreview.GetElementVisual(_cover);
            var c = (float)_cover.Width / 2;
            _spin.CenterPoint = new Vector3(c, c, 0);
            Refresh();
        };
    }

    private static Grid Key(Path glyph, Action tap, string tip)
    {
        glyph.HorizontalAlignment = HorizontalAlignment.Center;
        glyph.VerticalAlignment = VerticalAlignment.Center;
        var hit = new Grid { Width = 30, Height = 34, Background = new SolidColorBrush(Colors.Transparent), VerticalAlignment = VerticalAlignment.Center };
        hit.Children.Add(glyph);
        ToolTipService.SetToolTip(hit, tip);
        Ui.Pressable(hit, tap);
        return hit;
    }

    /// <summary>Song, play state, tint: called when playback changes.</summary>
    public void Refresh()
    {
        var p = App.Playback;
        var s = p.Current;
        _title.Text = s?.Title ?? "";
        _cover.Url = s?.ArtworkUrl ?? "";
        if (_glyphPlaying != p.IsPlaying)
        {
            var first = _glyphPlaying is null;
            _glyphPlaying = p.IsPlaying;
            _playGlyph.Data = IslandGlyphs.Build(p.IsPlaying ? IslandGlyphs.Kind.Pause : IslandGlyphs.Kind.Play, 15);
            if (!first) Motion.Replaced(_playGlyph);
        }
        Glass.SetTint(_glass, p.Tint is { } t ? Ink.Ui(t, 0.25) : null);
        var ink = Ink.Primary.Color;
        _half.Color = Color.FromArgb((byte)(ink.A / 2), ink.R, ink.G, ink.B);
        _lineIndex = -2;
        Tick();
        Turn(p.IsPlaying);
    }

    /// <summary>The record turns at 30° a second while playing and rests where it is when paused.</summary>
    private void Turn(bool on)
    {
        if (_spin is null || on == _turning) return;
        _turning = on;
        if (on)
        {
            var from = _spin.RotationAngleInDegrees % 360;
            var a = _spin.Compositor.CreateScalarKeyFrameAnimation();
            a.InsertKeyFrame(0, from, _spin.Compositor.CreateLinearEasingFunction());
            a.InsertKeyFrame(1, from + 360, _spin.Compositor.CreateLinearEasingFunction());
            a.Duration = TimeSpan.FromSeconds(12);
            a.IterationBehavior = AnimationIterationBehavior.Forever;
            _spin.StartAnimation("RotationAngleInDegrees", a);
        }
        else
        {
            _spin.StopAnimation("RotationAngleInDegrees");
        }
    }

    /// <summary>The progress hairline and the sung line, on the window's clock.</summary>
    public void Tick()
    {
        var p = App.Playback;
        var d = p.Duration;
        var f = d > TimeSpan.Zero ? Math.Clamp(p.Position / d, 0, 1) : 0;
        _hairline.Width = Math.Max(0, _hairTrack.ActualWidth * f);
        if (p.Current is not { } s) return;
        var lines = p.Lyrics.Lines;
        var ms = (int)p.Position.TotalMilliseconds;
        var i = lines.Count == 0 ? -1 : p.Lyrics.IndexAt(ms + Reading.LeadMs);
        if (i != _lineIndex)
        {
            var first = _lineIndex == -2;
            _lineIndex = i;
            _cut = -1;
            if (first || i < 0) Show(s, lines, i, ms);
            else
            {
                // A new line: the old one fades out, the new one in (MacBarLine's opacity change).
                _swapping = true;
                _line.Opacity = 0;
                var later = DispatcherQueue.GetForCurrentThread().CreateTimer();
                later.Interval = TimeSpan.FromMilliseconds(150);
                later.IsRepeating = false;
                later.Tick += (_, _) =>
                {
                    _swapping = false;
                    if (App.Playback.Current is { } now) Show(now, App.Playback.Lyrics.Lines, _lineIndex, (int)App.Playback.Position.TotalMilliseconds);
                    _line.Opacity = 1;
                };
                later.Start();
            }
            return;
        }
        if (i >= 0 && !_swapping) Sing(lines[i], ms);
    }

    private void Show(Song s, IReadOnlyList<LyricLine> lines, int i, int ms)
    {
        _cut = -1;
        if (i >= 0 && i < lines.Count)
        {
            _sung.Foreground = Ink.Primary;
            _rest.Foreground = _half;
            Sing(lines[i], ms);
            return;
        }
        // No line: the artist, in grey.
        _sung.Text = "";
        _rest.Foreground = Ink.Secondary;
        _rest.Text = App.Playback.Trial ? $"{s.Artist} · 试听片段" : s.Artist;
    }

    /// <summary>Moves the line's split to where the song is: by word when the lyrics time words, else by share of the line.</summary>
    private void Sing(LyricLine line, int ms)
    {
        int cut;
        if (line.Words.Count > 0)
        {
            cut = 0;
            foreach (var w in line.Words)
            {
                if (ms < w.StartMs) break;
                cut += w.Text.Length;
            }
        }
        else
        {
            var f = Math.Clamp((ms - line.StartMs) / (double)Math.Max(1, line.EndMs - line.StartMs), 0, 1);
            cut = (int)(line.Text.Length * f);
        }
        var text = line.Words.Count > 0 ? string.Concat(line.Words.Select(w => w.Text)) : line.Text;
        cut = Math.Clamp(cut, 0, text.Length);
        if (cut == _cut) return;
        _cut = cut;
        _sung.Text = text[..cut];
        _rest.Text = text[cut..];
    }

    /// <summary>Under the player page nothing here is seen: the hairline hides.</summary>
    public void Covered(bool covered) => _hairTrack.Visibility = covered ? Visibility.Collapsed : Visibility.Visible;
}

/// <summary>The window's own keys, in place of the system's (desktop spec: 方案 A): 最小化 turns the window into the
/// island, the other key goes full screen and back. There is no close key: quitting is in the tray icon's menu.
/// In a glass capsule of their own (the library's top bar), or bare inside the player's capsule.</summary>
public sealed partial class WindowKeys : Grid
{
    private const string Enter = "M1,5 V1 H5 M9,1 H13 V5 M13,9 V13 H9 M5,13 H1 V9";
    private const string Leave = "M5,1 V5 H1 M13,5 H9 V1 M9,13 V9 H13 M1,9 H5 V13";
    private readonly Path _frame = new() { StrokeThickness = 1.6, Width = 14, Height = 14, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round, StrokeLineJoin = PenLineJoin.Round };
    private readonly Grid _frameKey;
    private readonly Rectangle _minus = new() { Width = 12, Height = 1.6, RadiusX = 0.8, RadiusY = 0.8 };
    private readonly Grid _minusKey;

    /// <summary>The two keys; the capsule around them drags the window.</summary>
    public IEnumerable<FrameworkElement> Hits => new FrameworkElement[] { _minusKey, _frameKey };

    public WindowKeys(bool glass)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        _minusKey = Key(_minus, "变为灵动岛", () => App.Window?.ShrinkToIsland());
        row.Children.Add(_minusKey);
        _frameKey = Key(_frame, "", () => App.Window?.ToggleFullScreen());
        row.Children.Add(_frameKey);
        if (glass) Children.Add(Glass.Make(row, 17));
        else Children.Add(row);
        VerticalAlignment = VerticalAlignment.Center;
        Loaded += (_, _) =>
        {
            Refresh();
            if (App.Window is { } w) w.FullScreenChanged += Refresh;
        };
        Unloaded += (_, _) => { if (App.Window is { } w) w.FullScreenChanged -= Refresh; };
        ActualThemeChanged += (_, _) => Paint();
        Paint();
    }

    private void Paint()
    {
        _frame.Stroke = global::GluSpot.App.Ink.Primary;
        _minus.Fill = global::GluSpot.App.Ink.Primary;
    }

    private void Refresh()
    {
        var full = App.Window?.IsFullScreen == true;
        _frame.Data = (Geometry)Microsoft.UI.Xaml.Markup.XamlBindingHelper.ConvertValue(typeof(Geometry), full ? Leave : Enter);
        ToolTipService.SetToolTip(_frameKey, full ? "退出全屏（F11）" : "全屏（F11）");
    }

    private static Grid Key(FrameworkElement mark, string tip, Action tap)
    {
        mark.HorizontalAlignment = HorizontalAlignment.Center;
        mark.VerticalAlignment = VerticalAlignment.Center;
        var hit = Glass.Round(new Grid { Width = 40, Height = 34 }, 17);
        hit.Children.Add(mark);
        Ui.Hover(hit, 8);
        if (tip.Length > 0) ToolTipService.SetToolTip(hit, tip);
        Ui.Pressable(hit, tap);
        return hit;
    }
}
