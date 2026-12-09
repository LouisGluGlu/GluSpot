using System.Numerics;
using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Color = global::Windows.UI.Color;
using Point = global::Windows.Foundation.Point;

namespace GluSpot.App;

/// <summary>Colours of the verdicts (apple ImportPage stateColor).</summary>
public static class Verdict
{
    public static Color Of(MatchState s) => s switch
    {
        MatchState.Exact => Color.FromArgb(255, 0x2F, 0xB3, 0x6D),
        MatchState.Likely => Color.FromArgb(255, 0xE5, 0xA1, 0x00),
        MatchState.None => Color.FromArgb(255, 0xE5, 0x48, 0x4D),
        _ => Color.FromArgb(90, 128, 128, 128),
    };
}

/// <summary>Up to four covers as one square (apple Collage).</summary>
public sealed partial class Collage : Grid
{
    public Collage(IReadOnlyList<string> arts, double size, double radius = 12)
    {
        Width = Height = size;
        CornerRadius = new CornerRadius(radius);
        var a = arts.Where(x => x.Length > 0).Distinct().Take(4).ToList();
        if (a.Count == 0)
        {
            Background = Ink.Fill(12);
            Children.Add(new CatIdle { Width = size * 0.72, Height = size * 0.72, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center });
            return;
        }
        if (a.Count < 4) { Children.Add(new CoverView(a[0], 0, (int)Math.Max(120, size * 2))); return; }
        for (var k = 0; k < 2; k++)
        {
            RowDefinitions.Add(new RowDefinition());
            ColumnDefinitions.Add(new ColumnDefinition());
        }
        for (var k = 0; k < 4; k++)
        {
            var c = new CoverView(a[k], 0, (int)Math.Max(100, size));
            SetRow(c, k / 2);
            SetColumn(c, k % 2);
            Children.Add(c);
        }
    }
}

/// <summary>A frame loop for the page's own drawings, stopped while unloaded.</summary>
internal static class Frames
{
    public static void Run(FrameworkElement owner, Action<double> step)
    {
        var start = DateTime.Now;
        void Tick(object? s, object e) => step((DateTime.Now - start).TotalSeconds);
        owner.Loaded += (_, _) => CompositionTarget.Rendering += Tick;
        owner.Unloaded += (_, _) => CompositionTarget.Rendering -= Tick;
    }
}

/// <summary>While a link is read: the services circling, the one being read drawn into the middle, rings going out
/// (apple Orbit).</summary>
public sealed partial class Orbit : Grid
{
    private static readonly string[] Shown = ["汽水音乐", "网易云音乐", "QQ 音乐", "酷狗音乐", "酷我音乐", "Apple Music", "Spotify"];
    private readonly Canvas _board = new();
    private readonly List<(string Name, FrameworkElement Mark, ScaleTransform Scale)> _marks = [];
    private readonly Ellipse[] _rings = new Ellipse[3];
    private readonly CatLoader _cat = new() { Width = 84, Height = 84, Visibility = Visibility.Collapsed };
    private double _mid = 0;

    public string Reading { get; set; } = "";

    public Orbit()
    {
        Height = 210;
        Clip = null;
        IsHitTestVisible = false;
        var accent = Ink.AccentRgb;
        Background = new RadialGradientBrush
        {
            GradientStops =
            {
                new GradientStop { Color = Ink.Ui(accent, 0.22), Offset = 0 },
                new GradientStop { Color = Ink.Ui(accent, 0), Offset = 1 },
            },
            RadiusX = 0.5, RadiusY = 0.62,
        };
        Children.Add(_board);
        for (var k = 0; k < 3; k++)
        {
            _rings[k] = new Ellipse { StrokeThickness = 1.5, Stroke = new SolidColorBrush(Ink.Ui(accent)) };
            _board.Children.Add(_rings[k]);
        }
        foreach (var name in Shown)
        {
            var mark = Ui.Marks([ImportCenter.Code(name)]);
            var scale = new ScaleTransform();
            mark.RenderTransform = scale;
            mark.RenderTransformOrigin = new Point(0.5, 0.5);
            _board.Children.Add(mark);
            _marks.Add((name, mark, scale));
        }
        _board.Children.Add(_cat);
        SizeChanged += (_, e) => Clip = new RectangleGeometry { Rect = new global::Windows.Foundation.Rect(0, 0, e.NewSize.Width, e.NewSize.Height) };
        Frames.Run(this, Step);
    }

    private void Step(double t)
    {
        var w = ActualWidth;
        var cx = w / 2;
        var cy = ActualHeight / 2;
        if (w <= 0) return;
        for (var k = 0; k < 3; k++)
        {
            var q = (t / 1.5 + k / 3.0) % 1;
            var r = 34 + q * 92;
            var ring = _rings[k];
            ring.Width = ring.Height = r * 2;
            ring.Opacity = (1 - q) * 0.22;
            Canvas.SetLeft(ring, cx - r);
            Canvas.SetTop(ring, cy - r);
        }
        var known = Shown.Contains(Reading);
        // The one being read moves to the middle on a soft spring.
        _mid += ((known ? 1 : 0) - _mid) * 0.12;
        for (var i = 0; i < _marks.Count; i++)
        {
            var (name, mark, scale) = _marks[i];
            var mine = name == Reading;
            var a = (t / 26 + (double)i / _marks.Count) * 2 * Math.PI;
            var depth = Math.Sin(a);
            var pull = mine ? _mid : 0;
            var x = cx + Math.Cos(a) * w * 0.37 * (1 - pull);
            var y = cy + depth * 62 * (1 - pull);
            var s = 2.3 * (mine ? 0.82 + 0.18 * depth + (1.35 - 0.82 - 0.18 * depth) * pull : 0.82 + 0.18 * depth);
            scale.ScaleX = scale.ScaleY = s;
            mark.Opacity = mine ? 0.35 + 0.65 * pull : (0.62 + 0.38 * (depth + 1) / 2) * 0.35;
            Canvas.SetLeft(mark, x - 9);
            Canvas.SetTop(mark, y - 9);
            Canvas.SetZIndex(mark, mine ? 200 : (int)(depth * 100) + 100);
        }
        _cat.Visibility = known || Reading.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
        Canvas.SetLeft(_cat, cx - 42);
        Canvas.SetTop(_cat, cy - 42);
    }
}

/// <summary>The covers of a list being matched, passing like a reel; each settles with its verdict (apple CoverReel).</summary>
public sealed partial class CoverReel : Grid
{
    private readonly ImportSession _s;
    private readonly double _size;
    private readonly Canvas _board = new();
    private readonly Dictionary<int, (Grid Box, PlaneProjection Turn, ScaleTransform Scale, Border Badge, MatchState Shown, CoverView Cover)> _shown = [];
    private double _pos;

    public CoverReel(ImportSession s, double size)
    {
        _s = s;
        _size = size;
        Height = size + 52;
        IsHitTestVisible = false;
        Children.Add(_board);
        _pos = At();
        SizeChanged += (_, e) => Clip = new RectangleGeometry { Rect = new global::Windows.Foundation.Rect(0, 0, e.NewSize.Width, e.NewSize.Height) };
        Frames.Run(this, _ => Step());
    }

    /// <summary>The song in the middle: the last one settled.</summary>
    private int At() => Math.Clamp(_s.Done - 1, 0, Math.Max(0, _s.Rows.Count - 1));

    private (Grid, PlaneProjection, ScaleTransform, Border, MatchState, CoverView) Make(int i)
    {
        var box = new Grid { Width = _size, Height = _size };
        var cover = new CoverView(_s.Rows[i].Art, _size * 0.17, 300) { Width = _size, Height = _size };
        box.Children.Add(cover);
        var badge = new Border
        {
            CornerRadius = new CornerRadius(10), Padding = new Thickness(8, 3, 8, 3), Margin = new Thickness(_size * 0.055),
            HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom, Visibility = Visibility.Collapsed,
            Child = Ui.Text("", 11, FontWeights.Bold, Ink.White),
        };
        box.Children.Add(badge);
        var turn = new PlaneProjection();
        box.Projection = turn;
        var scale = new ScaleTransform { CenterX = _size / 2, CenterY = _size / 2 };
        box.RenderTransform = scale;
        _board.Children.Add(box);
        return (box, turn, scale, badge, MatchState.Waiting, cover);
    }

    private void Step()
    {
        var n = _s.Rows.Count;
        if (n == 0 || ActualWidth <= 0) return;
        _pos += (At() - _pos) * 0.16;
        var mid = (int)Math.Round(_pos);
        foreach (var gone in _shown.Keys.Where(k => k < mid - 4 || k > mid + 4).ToList())
        {
            _board.Children.Remove(_shown[gone].Box);
            _shown.Remove(gone);
        }
        var cx = ActualWidth / 2 - _size / 2;
        for (var i = Math.Max(0, mid - 4); i < Math.Min(n, mid + 5); i++)
        {
            if (!_shown.TryGetValue(i, out var v)) _shown[i] = v = Make(i);
            var d = i - _pos;
            var e = Math.Abs(d);
            v.Turn.RotationY = Math.Clamp(d * 20, -40, 40);
            var sc = 1 - 0.17 * Math.Min(e, 1) - 0.07 * Math.Min(4, Math.Max(0, e - 1));
            v.Scale.ScaleX = v.Scale.ScaleY = sc;
            var x = (d < 0 ? -1 : 1) * (Math.Min(e, 1) * _size * 0.62 + Math.Max(0, e - 1) * _size * 0.62 * 0.62);
            Canvas.SetLeft(v.Box, cx + x);
            Canvas.SetTop(v.Box, 26);
            v.Box.Opacity = Math.Clamp(1.3 - e * 0.27, 0, 1) * (d > 0.5 ? 0.72 : 1);
            Canvas.SetZIndex(v.Box, 100 - (int)(e * 10));
            var state = _s.Rows[i].State;
            if (state != v.Shown)
            {
                _shown[i] = v with { Shown = state };
                // A list without covers takes the found song's.
                if (v.Cover.Url != _s.Rows[i].Art) v.Cover.Url = _s.Rows[i].Art;
                var settled = state is not (MatchState.Waiting or MatchState.Working);
                v.Badge.Visibility = settled ? Visibility.Visible : Visibility.Collapsed;
                if (settled)
                {
                    v.Badge.Background = new SolidColorBrush(Verdict.Of(state));
                    ((TextBlock)v.Badge.Child).Text = _size > 110 ? MatchRow.Label(state) : "";
                    v.Badge.Scale = new Vector3(0.2f);
                    v.Badge.CenterPoint = new Vector3(30, 10, 0);
                    Motion.To(v.Badge, "Scale", Vector3.One, Spring.Compose(0.5, 420));
                    Motion.FadeIn(v.Badge, 200);
                }
            }
        }
    }
}

/// <summary>A ring drawing itself round, then a tick inside (apple DoneRing).</summary>
public sealed partial class DoneRing : Grid
{
    public DoneRing(double size, Color color)
    {
        Width = Height = size;
        var ink = new SolidColorBrush(color);
        var circumference = Math.PI * (size - size * 0.08) / (size * 0.08);
        var ring = new Ellipse
        {
            Stroke = ink, StrokeThickness = size * 0.08, StrokeDashArray = [circumference, circumference], StrokeDashOffset = circumference,
            StrokeDashCap = PenLineCap.Round, RenderTransformOrigin = new Point(0.5, 0.5), RenderTransform = new RotateTransform { Angle = -90 },
        };
        var tick = new Polyline
        {
            Points = { new Point(size * 0.3, size * 0.52), new Point(size * 0.44, size * 0.66), new Point(size * 0.7, size * 0.38) },
            Stroke = ink, StrokeThickness = size * 0.09, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round,
            StrokeLineJoin = PenLineJoin.Round, Opacity = 0,
        };
        var length = Math.Sqrt(2 * Math.Pow(size * 0.14, 2)) + Math.Sqrt(Math.Pow(size * 0.26, 2) + Math.Pow(size * 0.28, 2));
        var dash = length / (size * 0.09);
        tick.StrokeDashArray = [dash, dash];
        tick.StrokeDashOffset = dash;
        Children.Add(ring);
        Children.Add(tick);
        var begun = DateTime.MinValue;
        Frames.Run(this, t =>
        {
            var p = Math.Min(1, t / 0.7);
            var drawn = 1 - Math.Pow(1 - p, 2);
            ring.StrokeDashOffset = circumference * (1 - drawn);
            var k = Math.Max(0, drawn * 2 - 1);
            tick.Opacity = k > 0 ? 1 : 0;
            tick.StrokeDashOffset = dash * (1 - k);
        });
    }
}

/// <summary>The songs stored: their covers fly in from below one after another, and the pile becomes the playlist's
/// cover (apple ImportFlight, Android Flight).</summary>
public sealed partial class ImportFlight : Grid
{
    public ImportFlight(ImportSession s, Action<bool> finish)
    {
        Background = new SolidColorBrush(Ink.Ui(Ink.Page, 0.96));
        var songs = s.Rows.Where(r => !r.Skip).ToList();
        var k = Math.Min(songs.Count, 28);
        var show = Enumerable.Range(0, k).Select(i => songs[i * songs.Count / Math.Max(1, k)]).ToList();
        var total = songs.Count >= 10 ? Math.Min(5.6, Math.Max(2.4, 1.6 + songs.Count * 0.06)) : 1.2;
        var stage = new Canvas { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Width = 0, Height = 0 };
        Children.Add(stage);
        var covers = show.Select((r, i) =>
        {
            var c = new CoverView(r.Art, 22, 400) { Width = 168, Height = 168, Opacity = 0 };
            var turn = new PlaneProjection();
            c.Projection = turn;
            var tf = new CompositeTransform { CenterX = 84, CenterY = 84 };
            c.RenderTransform = tf;
            Canvas.SetZIndex(c, i);
            stage.Children.Add(c);
            return (c, turn, tf);
        }).ToList();

        var words = new StackPanel { Spacing = 6, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(32, 320, 32, 0) };
        var title = Ui.Text(s.List.Name, 20, FontWeights.Bold);
        title.HorizontalAlignment = HorizontalAlignment.Center;
        var count = Ui.Text("", 14, null, Ink.Secondary);
        count.HorizontalAlignment = HorizontalAlignment.Center;
        words.Children.Add(title);
        words.Children.Add(count);
        Children.Add(words);

        var done = false;
        var green = Verdict.Of(MatchState.Exact);
        Frames.Run(this, now =>
        {
            if (done) return;
            var t = Math.Min(1, now / total);
            for (var i = 0; i < covers.Count; i++)
            {
                var (c, turn, tf) = covers[i];
                var seat = 0.82 * i / Math.Max(1, covers.Count);
                var p = Math.Clamp((t - seat) / 0.18, 0, 1);
                var e = 1 - Math.Pow(1 - p, 3);
                var side = i % 2 == 0 ? 1.0 : -1.0;
                var rest = ((i * 47) % 21 - 10) * 0.9;
                turn.RotationX = -50 * (1 - e);
                tf.Rotation = side * 46 * (1 - e) + rest;
                tf.ScaleX = tf.ScaleY = 0.55 + 0.45 * e;
                tf.TranslateX = -84 + side * (1 - e) * 190 * (0.5 + i * 29 % 50 / 100.0) + Math.Sin(e * Math.PI) * side * 24;
                tf.TranslateY = -84 + (1 - e) * 560 - 70 - Math.Sin(e * Math.PI) * 40;
                c.Opacity = p <= 0 ? 0 : 1;
            }
            var n = Math.Min(songs.Count, (int)(t / 0.97 * songs.Count));
            count.Text = $"正在导入 {n} / {songs.Count}";
            if (t < 1) return;
            done = true;
            // The pile becomes the playlist's cover.
            for (var i = 0; i < covers.Count - 4; i++) Motion.FadeOut(covers[i].c, 200);
            var cover = new Collage(songs.Select(r => r.Art).ToList(), 176, 24) { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 0, 140) };

            Children.Add(cover);
            cover.Scale = new Vector3(0.92f);
            cover.CenterPoint = new Vector3(88, 88, 0);
            Motion.To(cover, "Scale", Vector3.One, Spring.Compose(0.72, 180));
            Motion.FadeIn(cover, 220);
            count.Text = $"已导入 {songs.Count} 首";
            count.Foreground = new SolidColorBrush(green);
            count.FontWeight = FontWeights.SemiBold;
            var ring = new DoneRing(44, green) { Margin = new Thickness(0, 8, 0, 8), HorizontalAlignment = HorizontalAlignment.Center };
            words.Children.Add(ring);
            var keys = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, HorizontalAlignment = HorizontalAlignment.Center };
            keys.Children.Add(Ui.Bordered("", "完成", () => finish(false)));
            keys.Children.Add(Ui.Bordered("", "打开歌单", () => finish(true), true));
            words.Children.Add(keys);
            keys.Scale = new Vector3(0.8f);
            keys.CenterPoint = new Vector3(100, 18, 0);
            Motion.To(keys, "Scale", Vector3.One, Spring.Compose(0.72, 220));
            Motion.FadeIn(keys, 220);
        });
    }
}
