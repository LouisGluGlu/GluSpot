using GluSpot.Core.Colors;
using GluSpot.Windows;
using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using FontWeight = global::Windows.UI.Text.FontWeight;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using global::Windows.Foundation;
using global::Windows.UI;

namespace GluSpot.App;

/// <summary>A feature card on 推荐 (FeatureCard): two colours turning slowly about each other with a soft light drifting
/// across (LivingGradient), the platform mark, title, a line and the covers piled on the right. Laid out for the room
/// it really has.</summary>
public sealed partial class FeatureCard : Grid
{
    private readonly LinearGradientBrush _wash = new();
    private readonly RadialGradientBrush _light = new();
    private readonly GradientStop _top = new() { Offset = 0 }, _bottom = new() { Offset = 1 };
    private readonly Grid _inside = new();
    private readonly string _title, _mark;
    private string _subtitle;
    private readonly (Rgb Top, Rgb Bottom) _plain;
    private IReadOnlyList<string> _arts = [];
    private readonly DateTime _start = DateTime.Now;
    private bool _on;

    public FeatureCard(string title, string subtitle, (Rgb, Rgb) plain, string mark, Action open)
    {
        _title = title;
        _subtitle = subtitle;
        _mark = mark;
        _plain = plain;
        CornerRadius = new CornerRadius(24);
        _wash.GradientStops.Add(_top);
        _wash.GradientStops.Add(_bottom);
        _light.GradientStops.Add(new GradientStop { Offset = 0, Color = Color.FromArgb(41, 255, 255, 255) });
        _light.GradientStops.Add(new GradientStop { Offset = 1, Color = Color.FromArgb(0, 255, 255, 255) });
        Background = _wash;
        Children.Add(new Border { Background = _light, IsHitTestVisible = false });
        Children.Add(_inside);
        Paint(null);
        SizeChanged += (_, _) => Lay();
        Loaded += (_, _) => Run(true);
        Unloaded += (_, _) => Run(false);
        Ui.Pressable(this, open);
    }

    /// <summary>The covers shown on the card; the first one's colour becomes the card's.</summary>
    public async void SetArts(IReadOnlyList<string> arts)
    {
        _arts = arts;
        Lay();
        if (arts.Count == 0) { Paint(null); return; }
        try
        {
            var (_, album) = await CoverTint.ColoursAsync(arts[0], CancellationToken.None);
            Paint(album);
        }
        catch (Exception e)
        {
            CrashLog.Write("card tint", e);
        }
    }

    private void Paint(Rgb? tint)
    {
        var top = tint?.Mixed(Rgb.Black, 0.12) ?? _plain.Top;
        var bottom = tint?.Mixed(Rgb.Black, 0.6) ?? _plain.Bottom;
        _top.Color = Ink.Ui(top);
        _bottom.Color = Ink.Ui(bottom);
    }

    private void Run(bool on)
    {
        if (on == _on) return;
        _on = on;
        if (on) CompositionTarget.Rendering += Frame;
        else CompositionTarget.Rendering -= Frame;
    }

    private TimeSpan _last;

    private void Frame(object? sender, object e)
    {
        // Fifteen frames a second are plenty for something this slow.
        var now = ((RenderingEventArgs)e).RenderingTime;
        if (now - _last < TimeSpan.FromMilliseconds(66)) return;
        _last = now;
        var a = (DateTime.Now - _start).TotalSeconds % 28 / 14 * 2 * Math.PI;
        double x = 0.5 + 0.5 * Math.Cos(a), y = 0.5 + 0.5 * Math.Sin(a);
        _wash.StartPoint = new Point(x, y);
        _wash.EndPoint = new Point(1 - x, 1 - y);
        _light.Center = new Point(0.3 + 0.4 * Math.Sin(a * 0.5 + 1), 0.35 + 0.3 * Math.Cos(a));
        _light.GradientOrigin = _light.Center;
        var r = 0.6 * Math.Max(ActualWidth, ActualHeight) / Math.Max(1, ActualWidth);
        _light.RadiusX = r;
        _light.RadiusY = r * ActualWidth / Math.Max(1, ActualHeight);
    }

    private Border Badge(double size) => new()
    {
        Width = size, Height = size, CornerRadius = new CornerRadius(size * 0.3), VerticalAlignment = VerticalAlignment.Center,
        Background = new SolidColorBrush(_arts.Count == 0 ? Color.FromArgb(64, 255, 255, 255) : _mark == "网" ? Ui.Netease : _mark == "Q" ? Ui.Qq : Ui.GluSpot),
        Child = new TextBlock { Text = _mark, FontSize = size * 0.5, FontWeight = FontWeights.Black, Foreground = Ink.White, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
    };

    /// <summary>Covers one behind another, the first in front.</summary>
    private Grid Pile(double size, int most, double step)
    {
        var n = Math.Max(1, Math.Min(most, _arts.Count));
        var g = new Grid { Width = size + step * (n - 1), Height = size, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Center };
        for (var i = n - 1; i >= 0; i--)
        {
            var c = new CoverView(_arts[i], size * 0.16, 300) { Width = size, Height = size, HorizontalAlignment = HorizontalAlignment.Left, Opacity = 1 - 0.2 * i };
            c.WithShadow(10, 0.25f, 0);
            c.RenderTransformOrigin = new Point(0.5, 0.5);
            c.RenderTransform = new CompositeTransform { ScaleX = 1 - 0.09 * i, ScaleY = 1 - 0.09 * i, TranslateX = step * (n - 1 - i) };
            g.Children.Add(c);
        }
        return g;
    }

    /// <summary>Clear down to <paramref name="from"/>, then darkening to <paramref name="most"/> at the bottom.</summary>
    private static LinearGradientBrush Shade(double from, double most)
    {
        var shade = new LinearGradientBrush { StartPoint = new Point(0, 0), EndPoint = new Point(0, 1) };
        shade.GradientStops.Add(new GradientStop { Offset = from, Color = Colors.Transparent });
        shade.GradientStops.Add(new GradientStop { Offset = 1, Color = Color.FromArgb((byte)(255 * most), 0, 0, 0) });
        return shade;
    }

    /// <summary>The line under the title, once known (the charts' top three).</summary>
    public void SetSubtitle(string subtitle)
    {
        if (subtitle == _subtitle) return;
        _subtitle = subtitle;
        Lay();
    }

    private void Lay()
    {
        double w = ActualWidth, h = ActualHeight;
        if (w <= 0 || h <= 0) return;
        _inside.Children.Clear();
        var white = Ink.White;
        bool low = h < 118, slim = w < 118;
        if (low && slim)
        {
            // A small square: its cover fills it, the name over a shade at the bottom.
            if (_arts.Count > 0) _inside.Children.Add(new CoverView(_arts[0], 0, 300));
            _inside.Children.Add(new Border { Background = Shade(0.25, 0.72) });
            var badge = Badge(16);
            badge.HorizontalAlignment = HorizontalAlignment.Left;
            badge.VerticalAlignment = VerticalAlignment.Top;
            badge.Margin = new Thickness(8);
            _inside.Children.Add(badge);
            var t = Ui.Text(_title, Math.Min(14, Math.Max(11, w / 6.6)), FontWeights.Bold, white, 2);
            t.Margin = new Thickness(8);
            t.VerticalAlignment = VerticalAlignment.Bottom;
            _inside.Children.Add(t);
            return;
        }
        if (low)
        {
            // A strip (the narrow column beside a page, or a short block): covers on the left, then the words.
            var side = h - 20;
            var row = new Grid { Padding = new Thickness(10), ColumnSpacing = 12 };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            if (_arts.Count > 0)
            {
                var pile = Pile(side, w > 520 ? 5 : w > 300 ? 3 : 1, side * 0.3);
                pile.HorizontalAlignment = HorizontalAlignment.Left;
                row.Children.Add(pile);
            }
            var words = new StackPanel { Spacing = 4, VerticalAlignment = VerticalAlignment.Center };
            var line = new Grid { ColumnSpacing = 6 };
            line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            line.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            line.Children.Add(Badge(16));
            var t = Ui.Text(_title, w > 240 ? 17 : 14, FontWeights.Bold, white);
            Grid.SetColumn(t, 1);
            line.Children.Add(t);
            words.Children.Add(line);
            if (h > 56)
            {
                var sub = Ui.Text(_subtitle, 11, null, white, h > 90 ? 2 : 1);
                sub.Opacity = 0.8;
                words.Children.Add(sub);
            }
            Grid.SetColumn(words, 1);
            row.Children.Add(words);
            _inside.Children.Add(row);
            return;
        }
        if (slim || h > w * 1.3)
        {
            // Narrow and tall: the cover (or the pile) on top, the words under it; the taller, the more subtitle.
            var col = new Grid { Padding = new Thickness(slim ? 9 : 14), RowSpacing = 4 };
            col.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            col.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
            col.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            col.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var inner = w - 2 * (slim ? 9 : 14);
            if (_arts.Count > 0)
            {
                if (slim) col.Children.Add(new CoverView(_arts[0], 14, 300) { Width = inner, Height = inner });
                else
                {
                    var side = inner * 0.78;
                    var pile = Pile(side, 3, side * 0.12);
                    pile.HorizontalAlignment = HorizontalAlignment.Center;
                    col.Children.Add(pile);
                }
            }
            var line = new Grid { ColumnSpacing = 6 };
            line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            line.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            if (!slim) line.Children.Add(Badge(18));
            var t = Ui.Text(_title, slim ? 13 : 18, FontWeights.Bold, white, 2);
            Grid.SetColumn(t, slim ? 0 : 1);
            if (slim) Grid.SetColumnSpan(t, 2);
            line.Children.Add(t);
            Grid.SetRow(line, 2);
            col.Children.Add(line);
            if (!slim || h > 190)
            {
                var sub = Ui.Text(_subtitle, slim ? 10 : 12, null, white, slim ? 2 : Math.Min(6, Math.Max(3, (int)((h - w) / 26))));
                sub.Opacity = 0.8;
                Grid.SetRow(sub, 3);
                col.Children.Add(sub);
            }
            _inside.Children.Add(col);
            return;
        }
        if (w > h * 1.45)
        {
            // The long block: words on the left, a fan of covers on the right.
            var row = new Grid { Padding = new Thickness(16), ColumnSpacing = 12 };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var words = new Grid { RowSpacing = 8 };
            words.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            words.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            words.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
            words.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var badge = Badge(22);
            badge.HorizontalAlignment = HorizontalAlignment.Left;
            words.Children.Add(badge);
            var t = Ui.Text(_title, h > 260 ? 30 : w > 280 ? 23 : 18, FontWeights.Bold, white, 2);
            Grid.SetRow(t, 1);
            words.Children.Add(t);
            var sub = Ui.Text(_subtitle, h > 260 ? 15 : 13, null, white, h > 260 ? 3 : 2);
            sub.Opacity = 0.8;
            Grid.SetRow(sub, 3);
            words.Children.Add(sub);
            row.Children.Add(words);
            if (_arts.Count > 0)
            {
                var side = Math.Min(h - 44, w * 0.34);
                var wide = w > h * 2.4;
                var pile = Pile(side, wide ? 5 : 3, side * (wide ? 0.22 : 0.16));
                Grid.SetColumn(pile, 1);
                row.Children.Add(pile);
            }
            _inside.Children.Add(row);
        }
        else
        {
            // A square or tall block: covers stacked on top, words at the bottom over a shade.
            if (_arts.Count > 0)
            {
                var side = Math.Min(w, h) * 0.6;
                var pile = Pile(side, 3, side * 0.12);
                pile.HorizontalAlignment = HorizontalAlignment.Center;
                pile.VerticalAlignment = VerticalAlignment.Top;
                pile.Margin = new Thickness(0, 14, 0, 0);
                _inside.Children.Add(pile);
            }
            _inside.Children.Add(new Border { Background = Shade(0.5, 0.62) });
            var words = new StackPanel { Spacing = 3, Padding = new Thickness(14), VerticalAlignment = VerticalAlignment.Bottom };
            var line = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 7 };
            line.Children.Add(Badge(20));
            line.Children.Add(Ui.Text(_title, 17, FontWeights.Bold, white));
            words.Children.Add(line);
            var sub = Ui.Text(_subtitle, 11, null, white);
            sub.Opacity = 0.8;
            words.Children.Add(sub);
            _inside.Children.Add(words);
        }
    }
}

/// <summary>Covers stacked from the centre out, running to the edges (CoverStack, Android CoverStack.kt): a drag or the
/// wheel slides them; the one in the middle opens, a side one comes to the middle. Only the covers that can be seen exist.</summary>
public sealed record StackItem(string Art, string Title, string Sub, Action Open);

public sealed partial class CoverStack : Canvas
{
    private readonly IReadOnlyList<StackItem> _items;
    private readonly double _size;
    private readonly Dictionary<int, Grid> _shown = [];
    private double _at;
    private double? _from;
    private double _pressX;
    private bool _dragged;
    private double _target;
    private double _v;
    private bool _gliding;
    private int _centre;

    private bool Loop => _items.Count >= 5;

    /// <summary>The cover each row last had in the middle, by row: the page is built again on coming back to it, and
    /// the row should still show the one that was opened.</summary>
    private static readonly Dictionary<string, int> Kept = [];
    private readonly string? _key;

    public CoverStack(IReadOnlyList<StackItem> items, double size, string? key = null)
    {
        _items = items;
        _size = size;
        _key = key;
        Height = size + 28;
        Background = new SolidColorBrush(Colors.Transparent);
        _centre = Loop ? 0 : Math.Min(2, items.Count - 1);
        if (key is not null && Kept.TryGetValue(key, out var kept) && items.Count > 0)
            _centre = Loop ? ((kept % items.Count) + items.Count) % items.Count : Math.Clamp(kept, 0, items.Count - 1);
        _at = _target = _centre;
        SizeChanged += (_, e) =>
        {
            _pad.Width = e.NewSize.Width;
            _pad.Height = e.NewSize.Height;
            Pose();
        };
        // A horizontal-only scroller over the stack, chained to the page's: a precision touchpad's two fingers (and
        // touch) are handed to it by the system, sideways to the stack, up and down on to the page
        // (HomePage.listenWheel: "Up and down on a trackpad stay the page's").
        _pad.Content = _padContent;
        _pad.ViewChanging += OnPadChanging;
        _pad.ViewChanged += OnPadChanged;
        _pad.Loaded += (_, _) => Recentre();
        _padContent.PointerWheelChanged += OnWheel;
        Canvas.SetZIndex(_pad, 5000);
        Children.Add(_pad);
        AddHandler(PointerPressedEvent, new PointerEventHandler((_, e) =>
        {
            _from = _at;
            _pressX = e.GetCurrentPoint(this).Position.X;
            _dragged = false;
            CapturePointer(e.Pointer);
        }), true);
        AddHandler(PointerMovedEvent, new PointerEventHandler((_, e) =>
        {
            if (_from is not { } from) return;
            // The press was lost (its release went elsewhere): a hover is not a drag.
            if (!e.GetCurrentPoint(this).Properties.IsLeftButtonPressed && e.Pointer.PointerDeviceType == Microsoft.UI.Input.PointerDeviceType.Mouse)
            {
                _from = null;
                if (_dragged) Settle(Math.Round(_at));
                return;
            }
            var x = e.GetCurrentPoint(this).Position.X - _pressX;
            if (Math.Abs(x) > 6 && !_dragged)
            {
                _dragged = true;
                Wheel.Release();
            }
            if (!_dragged) return;
            _gliding = false;
            _at = Clamp(from - x / (_size * 0.56));
            Pose();
        }), true);
        AddHandler(PointerReleasedEvent, new PointerEventHandler((_, e) =>
        {
            ReleasePointerCapture(e.Pointer);
            if (_from is null) return;
            _from = null;
            if (_dragged) Settle(Math.Round(_at));
            else
            {
                Wheel.Release();
                Tap(e.GetCurrentPoint(this).Position);
            }
        }), true);
        PointerCanceled += (_, _) => _from = null;
        // Capture can go before the release arrives (the scroller under the covers takes it); the release still
        // decides, so losing it ends nothing.
        Unloaded += (_, _) => Glide(false);
    }

    private const double PadMiddle = 100_000;
    private readonly ScrollViewer _pad = new()
    {
        HorizontalScrollMode = ScrollMode.Enabled,
        HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden,
        VerticalScrollMode = ScrollMode.Disabled,
        VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
        IsHorizontalRailEnabled = true,
        IsVerticalScrollChainingEnabled = true,
        IsTabStop = false,
        ZoomMode = ZoomMode.Disabled,
    };
    private readonly Border _padContent = new() { Width = 2 * PadMiddle, Background = new SolidColorBrush(Colors.Transparent) };
    private bool _padding;
    private double _padFrom, _padAt;
    private bool _recentring;
    private DispatcherTimer? _rest;

    /// <summary>Puts the pad back in the middle without it counting as a move.</summary>
    private void Recentre()
    {
        _recentring = true;
        _pad.ChangeView(PadMiddle, null, null, true);
    }

    private void OnPadChanging(object? sender, ScrollViewerViewChangingEventArgs e)
    {
        if (_recentring) return;
        if (!_padding)
        {
            _padding = true;
            _padFrom = _pad.HorizontalOffset;
            _padAt = _at;
            Glide(false);
        }
        _at = Clamp(_padAt + (e.NextView.HorizontalOffset - _padFrom) / (_size * 0.56));
        Pose();
    }

    private void OnPadChanged(object? sender, ScrollViewerViewChangedEventArgs e)
    {
        if (e.IsIntermediate) return;
        if (_recentring)
        {
            _recentring = false;
            return;
        }
        if (!_padding) return;
        _padding = false;
        Settle(Math.Round(_at));
        Recentre();
    }

    /// <summary>A mouse wheel steps one cover a notch, either way; a touchpad that sends wheel messages slides the stack
    /// sideways and it settles when the fingers stop, while up and down go to the page.</summary>
    private void OnWheel(object sender, PointerRoutedEventArgs e)
    {
        var p = e.GetCurrentPoint(this);
        var d = p.Properties.MouseWheelDelta;
        e.Handled = true;
        if (d == 0) return;
        if (!Wheel.Precise(p))
        {
            // The page's scroll, begun on an empty part, carries on over the covers.
            if (Wheel.PageHeld && Ui.Ancestor<ScrollViewer>(_pad) is { } held)
            {
                Wheel.Page(held, d);
                return;
            }
            Settle(Math.Round(_target) + (d > 0 ? -1 : 1));
            return;
        }
        if (!p.Properties.IsHorizontalMouseWheel)
        {
            // Not ours: on to the page.
            if (Ui.Ancestor<ScrollViewer>(_pad) is { } page) page.ChangeView(null, page.VerticalOffset - d, null, true);
            return;
        }
        Glide(false);
        _at = Clamp(_at + d / (_size * 0.56));
        Pose();
        _rest ??= new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(140) };
        _rest.Stop();
        _rest.Tick -= Rest;
        _rest.Tick += Rest;
        _rest.Start();
    }

    private void Rest(object? sender, object e)
    {
        _rest?.Stop();
        Settle(Math.Round(_at));
    }

    private double Clamp(double x) => Loop ? x : Math.Min(_items.Count - 0.6, Math.Max(-0.4, x));

    private void Tap(Point p)
    {
        // The cover under the pointer: the nearest in front.
        var hit = _shown.Where(kv => kv.Value.Visibility == Visibility.Visible)
            .OrderBy(kv => Math.Abs(kv.Key - _at))
            .FirstOrDefault(kv =>
            {
                var t = kv.Value.TransformToVisual(this).TransformBounds(new Rect(0, 0, _size, _size));
                return t.Contains(p);
            });
        var now = Environment.TickCount64;
        var again = now - _tapAt < 450 && Math.Abs(p.X - _tapPoint.X) < 24 && Math.Abs(p.Y - _tapPoint.Y) < 24;
        _tapAt = now;
        _tapPoint = p;
        // A double click on a side cover: it carries on coming to the middle as it opens.
        if (again && _tapKey is { } side)
        {
            _tapKey = null;
            Open(side);
            return;
        }
        if (hit.Value is null) return;
        if (hit.Key == (int)Math.Round(_target))
        {
            _tapKey = null;
            // The second click of a double click on the middle one has already opened it.
            if (!again) Open(hit.Key);
        }
        else
        {
            // A side cover comes to the middle; a click on it there opens it.
            _tapKey = hit.Key;
            Settle(hit.Key);
        }
    }

    private long _tapAt;
    private Point _tapPoint;
    private int? _tapKey;
    private long _openedAt;

    private void Open(int key)
    {
        var now = Environment.TickCount64;
        if (now - _openedAt < 600) return;
        _openedAt = now;
        _items[((key % _items.Count) + _items.Count) % _items.Count].Open();
    }

    private void Settle(double to)
    {
        _target = Loop ? to : Math.Min(_items.Count - 1, Math.Max(0, to));
        if (_key is not null && _items.Count > 0) Kept[_key] = (int)Math.Round(_target);
        _v = 0;
        Glide(true);
    }

    private void Glide(bool on)
    {
        if (on == _gliding) return;
        _gliding = on;
        if (on) CompositionTarget.Rendering += Step;
        else CompositionTarget.Rendering -= Step;
    }

    private DateTime _last = DateTime.Now;

    private void Step(object? sender, object e)
    {
        var now = DateTime.Now;
        var dt = Math.Min(0.03, (now - _last).TotalSeconds);
        _last = now;
        var stiffness = Math.Abs(_target - _at) > 2 ? 90.0 : 160.0;
        var damping = 2 * 0.82 * Math.Sqrt(stiffness);
        for (var i = 0; i < 4; i++)
        {
            var a = -stiffness * (_at - _target) - damping * _v;
            _v += a * dt / 4;
            _at += _v * dt / 4;
        }
        if (Math.Abs(_at - _target) < 0.002 && Math.Abs(_v) < 0.01)
        {
            _at = _target;
            Glide(false);
        }
        Pose();
    }

    private Grid Face(StackItem item)
    {
        var small = _size < 120;
        var radius = small ? 14 : 20;
        var g = new Grid { Width = _size, Height = _size };
        var c = new CoverView(item.Art, radius, 400);
        // No composition shadow here: under the plane projection its layer shows as a pale square.
        g.Children.Add(c);
        var shade = new LinearGradientBrush { StartPoint = new Point(0, 0), EndPoint = new Point(0, 1) };
        shade.GradientStops.Add(new GradientStop { Offset = 0.4, Color = Colors.Transparent });
        shade.GradientStops.Add(new GradientStop { Offset = 1, Color = Color.FromArgb(209, 0, 0, 0) });
        g.Children.Add(new Border { Background = shade, CornerRadius = new CornerRadius(radius) });
        var words = new StackPanel { Spacing = 1, Padding = new Thickness(small ? 8 : 11), VerticalAlignment = VerticalAlignment.Bottom };
        words.Children.Add(Ui.Text(item.Title, small ? 12 : 14, FontWeights.Bold, Ink.White, 2));
        var sub = Ui.Text(item.Sub, small ? 10 : 12, null, Ink.White);
        sub.Opacity = 0.75;
        words.Children.Add(sub);
        g.Children.Add(words);
        // Side covers fall into shade.
        g.Children.Add(new Border { CornerRadius = new CornerRadius(radius), Background = new SolidColorBrush(Colors.Black), Opacity = 0, IsHitTestVisible = false });
        g.Projection = new PlaneProjection();
        g.RenderTransformOrigin = new Point(0.5, 0.5);
        g.RenderTransform = new CompositeTransform();
        return g;
    }

    /// <summary>Where a cover d places from the centre stands (StackPose).</summary>
    private static (double X, double Turn, double Scale) StackPose(double d)
    {
        double n = Math.Min(1, Math.Abs(d)), f = Math.Min(9, Math.Max(0, Math.Abs(d) - 1)), s = Math.Sign(d);
        return (s * (n * 0.56 + 0.30 * f / (1 + 0.12 * f)), -s * (n * 18 + Math.Min(1, f) * 34), 1 - 0.14 * n - 0.05 * Math.Min(5, f));
    }

    private void Pose()
    {
        if (_items.Count == 0 || ActualWidth <= 0) return;
        var w = ActualWidth;
        var spread = Math.Min(1.75, Math.Max(0.9, (w / 2 - _size * 0.34) / (_size * StackPose(4).X)));
        var c = (int)Math.Round(_at);
        _centre = c;
        var want = Loop ? Enumerable.Range(c - 5, 11).ToList() : Enumerable.Range(0, _items.Count).ToList();
        foreach (var k in _shown.Keys.Except(want).ToList())
        {
            Children.Remove(_shown[k]);
            _shown.Remove(k);
        }
        foreach (var i in want)
        {
            if (!_shown.TryGetValue(i, out var face))
            {
                face = Face(_items[((i % _items.Count) + _items.Count) % _items.Count]);
                _shown[i] = face;
                Children.Add(face);
            }
            var d = i - _at;
            var pose = StackPose(d);
            SetLeft(face, w / 2 - _size / 2);
            SetTop(face, 6);
            var t = (CompositeTransform)face.RenderTransform;
            t.ScaleX = t.ScaleY = pose.Scale;
            t.TranslateX = pose.X * spread * _size;
            ((PlaneProjection)face.Projection).RotationY = -pose.Turn;
            face.Opacity = Math.Clamp(5.4 - Math.Abs(d), 0, 1);
            Canvas.SetZIndex(face, (int)(1000 - Math.Abs(d) * 100));
            ((Border)face.Children[^1]).Opacity = Math.Min(0.5, Math.Abs(d) * 0.16);
        }
    }
}
