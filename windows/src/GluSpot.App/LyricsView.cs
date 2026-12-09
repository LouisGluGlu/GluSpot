using System.Numerics;
using GluSpot.Core.Lyrics;
using Microsoft.UI;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Text;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Hosting;
using global::Windows.UI;

namespace GluSpot.App;

/// <summary>Lyrics that follow the song (desktop spec § Lyrics, the Mac's MacLyricsView): the sung line bright
/// and full size, its words filling as they are sung; the rest smaller, softer and further away. The wheel
/// reads ahead; three seconds after the last scroll it returns to the sung line. Click a line to play from it.</summary>
public sealed partial class LyricsView : UserControl
{
    private const double SungAt = 0.38;
    private readonly ScrollViewer _scroll = new()
    {
        HorizontalScrollMode = ScrollMode.Disabled,
        HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
        VerticalScrollBarVisibility = ScrollBarVisibility.Hidden,
    };
    private readonly StackPanel _stack = new();
    private readonly Border _top = new(), _bottom = new();
    private readonly List<Row> _rows = [];
    /// <summary>While the song's lyrics are on their way: lines of no words, breathing where the lyrics will be.</summary>
    private readonly StackPanel _skeleton = new() { IsHitTestVisible = false, Opacity = 0, VerticalAlignment = VerticalAlignment.Top };
    private bool _loading;
    private readonly DispatcherQueueTimer _back;
    private LyricSheet _sheet = LyricSheet.Empty;
    private int _shown = -2;
    private bool _browsing;
    private bool _translation;
    private Color _ink = Colors.White;
    private double _size = 30;

    /// <summary>Asks for the song's position in ms (read from the player on every tick).</summary>
    public Func<int> Position { get; set; } = () => 0;
    public event EventHandler<int>? SeekRequested;

    /// <summary>How much of the view's top and bottom the page covers (its keys, its control card): the rows fade out
    /// before they reach them instead of showing through.</summary>
    public void Insets(double top, double bottom)
    {
        _view.InsertScalar("T", (float)Math.Max(0, top));
        _view.InsertScalar("B", (float)Math.Max(0, bottom));
    }

    private sealed class Row
    {
        public required LyricLine Line { get; init; }
        public required StackPanel Panel { get; init; }
        public required BlurText Main { get; init; }
        public required BlurText Aside { get; init; }
        /// <summary>When the aside is read (its own clock), and whether it has been: read, it rests blurred.</summary>
        public (int Start, int End) AsideAt { get; init; }
        public bool AsideDone { get; set; }
        public AsideDissolve? AsideDust { get; set; }
        /// <summary>Where the read and dissolving aside sit, in the plain aside's place: one cell, so the read words
        /// can stay up over the grains until those have first been drawn (a frame later), instead of a blank frame.</summary>
        public Grid? AsideHost { get; set; }
        public required BlurText Translation { get; init; }
        public bool Current { get; set; }
        /// <summary>The row's fade by distance from the sung line.</summary>
        public double Look { get; set; } = 1;
        public required LyricLine? Next { get; init; }
        public ReadingLine? Reading { get; set; }
        public ReadingLine? AsideReading { get; set; }
        /// <summary>The row's slot in the list: it carries the row's moves and its fade at the view's edges.</summary>
        public required Border Box { get; init; }
        public required Visual Visual { get; init; }
        /// <summary>"Top" (in the list) and "Half" (height), kept current for the edge fade.</summary>
        public required CompositionPropertySet Place { get; init; }
        /// <summary>The row's moves, added up into its Translation: each move is its own spring in the next slot, so a
        /// new one starts while the last is still settling without cutting it short.</summary>
        public required CompositionPropertySet Moves { get; init; }
        public int Slot { get; set; }
    }

    private const int MoveSlots = 4;

    private readonly Compositor _c = Microsoft.UI.Xaml.Media.CompositionTarget.GetCompositorForCurrentThread();
    /// <summary>"H": the view's height, for the edge fade.</summary>
    private readonly CompositionPropertySet _view;
    private CompositionPropertySet? _scrolled;

    public LyricsView()
    {
        _view = _c.CreatePropertySet();
        _view.InsertScalar("H", 1);
        _view.InsertScalar("T", 0);
        _view.InsertScalar("B", 0);
        _stack.LayoutUpdated += (_, _) => Places();
        _stack.Children.Add(_top);
        _stack.Children.Add(_bottom);
        _scroll.Content = _stack;
        _skeleton.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(260) };
        var root = new Grid();
        root.Children.Add(_scroll);
        root.Children.Add(_skeleton);
        Content = root;
        Loaded += (_, _) => Skeleton.Breathe(_skeleton);
        _scroll.AddHandler(PointerWheelChangedEvent, new PointerEventHandler((_, _) => Browse()), true);
        _scroll.DirectManipulationStarted += (_, _) => Browse();
        _back = DispatcherQueue.GetForCurrentThread().CreateTimer();
        _back.Interval = TimeSpan.FromSeconds(3);
        _back.IsRepeating = false;
        _back.Tick += (_, _) => { _browsing = false; Restyle(); Follow(true); };
        SizeChanged += (_, e) =>
        {
            _view.InsertScalar("H", (float)Math.Max(1, e.NewSize.Height));
            _top.Height = e.NewSize.Height * SungAt;
            _bottom.Height = e.NewSize.Height * 0.5;
            Fit();
            Bones();
            Follow(false);
        };
        // The ends fade as MacLyricsView's mask does (clear over the top 12 % and the bottom 10 %): each row fades
        // itself by where it is drawn, on the compositor, so nothing is laid over the page's background.
        _scroll.Padding = new Thickness(8, 0, 8, 0);
    }

    public void SetInk(Color ink)
    {
        if (ink == _ink) return;
        _ink = ink;
        Build();
        Bones();
    }

    public bool ShowTranslation
    {
        get => _translation;
        set
        {
            if (value == _translation) return;
            _translation = value;
            // The rows grow or shrink on the toggle's spring with the sung line held still (MacLyricsView.toggle);
            // the translations fade in.
            Flip(() =>
            {
                foreach (var r in _rows)
                {
                    var shown = value && r.Line.Translation.Length > 0;
                    if (shown && r.Translation.Visibility != Visibility.Visible) { r.Translation.Opacity = 0; r.Translation.Visibility = Visibility.Visible; }
                    else if (!shown) r.Translation.Visibility = Visibility.Collapsed;
                }
            });
            DispatcherQueue.GetForCurrentThread().TryEnqueue(DispatcherQueuePriority.Low, () =>
            {
                foreach (var r in _rows) if (r.Translation.Visibility == Visibility.Visible) r.Translation.Opacity = r.Look;
            });
        }
    }

    private double _zoom = 1;

    /// <summary>The player page's scale for a window larger than the default one: the lyrics and their skeleton grow
    /// with it, drawn at their size rather than stretched.</summary>
    public double Zoom
    {
        get => _zoom;
        set
        {
            if (Math.Abs(value - _zoom) < 0.001) return;
            _zoom = value;
            Fit();
            Bones();
        }
    }

    /// <summary>The lyric column's width in the default 1180-wide window.</summary>
    private const double DefaultWidth = 644;

    private void Fit()
    {
        // Grown, the lyrics take the keys' scale: their size in the default window (its lyric column, 644 wide) times
        // the page's scale, not the wider column's own size.
        var width = _zoom > 1 ? Math.Min(ActualWidth / _zoom, DefaultWidth) : ActualWidth;
        var size = _zoom * Math.Min(40, Math.Max(24, width * 0.045));
        // A new size restyles the rows in place: rebuilding them all flashed while the window was dragged.
        if (Math.Abs(size - _size) > 0.5) { _size = size; Resize(); }
    }

    public void SetLyrics(LyricSheet sheet)
    {
        var waited = _skeleton.Opacity > 0;
        _sheet = sheet;
        _shown = -2;
        Build();
        _scroll.ChangeView(null, 0, null, true);
        Skeletal();
        // Out of the skeleton the lines come in softly instead of replacing it at once.
        if (waited && sheet.Lines.Count > 0) Motion.FadeIn(_stack, 320);
    }

    /// <summary>The lyrics are still being fetched: the skeleton shows while there are none.</summary>
    public bool Waiting
    {
        get => _loading;
        set { _loading = value; Skeletal(); }
    }

    private void Skeletal()
    {
        var on = _loading && _sheet.Lines.Count == 0;
        if (on && _skeleton.Children.Count == 0) Bones();
        _skeleton.Opacity = on ? 1 : 0;
    }

    /// <summary>Seven lines of differing length, the lyric size and the lyric ink, from where the sung line sits.</summary>
    private void Bones()
    {
        var width = ActualWidth - 40;
        if (width <= 0) return;
        _skeleton.Children.Clear();
        _skeleton.Spacing = _size * 0.95;
        _skeleton.Margin = new Thickness(20, ActualHeight * SungAt + _size * 0.2, 20, 0);
        var fill = new SolidColorBrush(Color.FromArgb((byte)Math.Round(Skeleton.Most * 2.55), _ink.R, _ink.G, _ink.B));
        foreach (var share in new[] { 0.72, 0.5, 0.86, 0.6, 0.78, 0.44, 0.66 })
            _skeleton.Children.Add(new Border
            {
                Width = Math.Min(width, 620 * _zoom) * share, Height = _size * 0.62, CornerRadius = new CornerRadius(_size * 0.18),
                Background = fill, HorizontalAlignment = HorizontalAlignment.Left,
            });
    }

    private void Build()
    {
        _rows.Clear();
        while (_stack.Children.Count > 2) _stack.Children.RemoveAt(1);
        var lines = _sheet.Lines;
        for (var i = 0; i < lines.Count; i++)
        {
            var line = lines[i];
            var row = MakeRow(line, i + 1 < lines.Count ? lines[i + 1] : null);
            _rows.Add(row);
            _stack.Children.Insert(_stack.Children.Count - 1, row.Box);
        }
        _shown = -2;
        Restyle();
    }

    private Row MakeRow(LyricLine line, LyricLine? next)
    {
        var brush = new SolidColorBrush(_ink);
        var main = new BlurText(new TextBlock { Text = line.Text, FontSize = _size, FontWeight = FontWeights.Bold, TextWrapping = TextWrapping.WrapWholeWords, Foreground = brush })
        {
            OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(260) },
        };
        // The bracketed vocal: smaller, in the unread ink, the line's own weight (MacLyricsView.aside).
        var aside = new BlurText(new TextBlock
        {
            Text = line.Aside,
            Foreground = new SolidColorBrush(Color.FromArgb((byte)(GluSpot.Core.Lyrics.Reading.Unread * 255), _ink.R, _ink.G, _ink.B)),
            FontSize = _size * 0.84, FontWeight = FontWeights.Bold, TextWrapping = TextWrapping.WrapWholeWords,
        })
        {
            Margin = new Thickness(0, _size * 0.18, 0, 0), Visibility = line.Aside.Length > 0 ? Visibility.Visible : Visibility.Collapsed,
            HorizontalAlignment = HorizontalAlignment.Left, KeepSize = true,
            OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(260) },
        };
        var translation = new BlurText(new TextBlock
        {
            Text = line.Translation, FontSize = _size * 0.5, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.WrapWholeWords,
            Foreground = new SolidColorBrush(Color.FromArgb(115, _ink.R, _ink.G, _ink.B)),
        })
        {
            Margin = new Thickness(0, _size * 0.25, 0, 0),
            Visibility = _translation && line.Translation.Length > 0 ? Visibility.Visible : Visibility.Collapsed,
            OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(260) },
        };
        var panel = new StackPanel
        {
            Padding = new Thickness(12, _size * (Reading.BlockGap - 1) / 2, 12, _size * (Reading.BlockGap - 1) / 2),
            CornerRadius = new CornerRadius(12),
            Background = new SolidColorBrush(Colors.Transparent),
            BackgroundTransition = new BrushTransition { Duration = TimeSpan.FromMilliseconds(150) },
            Scale = new Vector3((float)Reading.OtherScale, (float)Reading.OtherScale, 1),
        };
        panel.Children.Add(main);
        panel.Children.Add(aside);
        panel.Children.Add(translation);
        var box = new Border { Child = panel };
        ElementCompositionPreview.SetIsTranslationEnabled(box, true);
        var visual = ElementCompositionPreview.GetElementVisual(box);
        visual.Properties.InsertVector3("Translation", Vector3.Zero);
        var place = _c.CreatePropertySet();
        place.InsertScalar("Top", 0);
        place.InsertScalar("Half", 0);
        _scrolled ??= ElementCompositionPreview.GetScrollViewerManipulationPropertySet(_scroll);
        // Where the row's middle is drawn in the view, against the faded ends.
        const string at = "(p.Top + p.Half + s.Translation.Y + this.Target.Translation.Y)";
        var fade = _c.CreateExpressionAnimation($"Clamp(Min(({at} - v.T) / (v.H * 0.12), (v.H - v.B - {at}) / (v.H * 0.1)), 0, 1)");
        fade.SetReferenceParameter("p", place);
        fade.SetReferenceParameter("s", _scrolled);
        fade.SetReferenceParameter("v", _view);
        visual.StartAnimation("Opacity", fade);
        var moves = _c.CreatePropertySet();
        for (var k = 0; k < MoveSlots; k++) moves.InsertScalar($"M{k}", 0);
        var sum = _c.CreateExpressionAnimation("Vector3(0, m.M0 + m.M1 + m.M2 + m.M3, 0)");
        sum.SetReferenceParameter("m", moves);
        visual.StartAnimation("Translation", sum);
        var row = new Row { Line = line, Next = next, Panel = panel, Main = main, Aside = aside, AsideAt = line.Aside.Length > 0 ? Reading.AsideWindow(line, next) : (0, 0), Translation = translation, Box = box, Visual = visual, Place = place, Moves = moves };
        panel.Tapped += (_, _) => { SeekRequested?.Invoke(this, line.StartMs); _browsing = false; _back.Stop(); };
        panel.PointerEntered += (_, _) => { if (_browsing) panel.Background = new SolidColorBrush(Color.FromArgb(15, _ink.R, _ink.G, _ink.B)); };
        panel.PointerExited += (_, _) => panel.Background = new SolidColorBrush(Colors.Transparent);
        aside.SizeChanged += (_, _) => Centre(aside);
        panel.SizeChanged += (_, _) => panel.CenterPoint = new Vector3(0, (float)panel.ActualHeight / 2, 0);
        return row;
    }

    private void Browse()
    {
        _browsing = true;
        _back.Stop();
        _back.Start();
        Restyle();
    }

    /// <summary>Called on every tick: moves the sung line about 350 ms early and fills its words on time.</summary>
    public void Tick()
    {
        if (_rows.Count == 0) return;
        var pos = Position();
        var i = _sheet.IndexAt(pos + Reading.LeadMs);
        if (i != _shown)
        {
            _shown = i;
            Restyle();
            // Follow the rows as they will be: the sung row has just become a reading line and the one before plain
            // text again, and measured stale the view landed off its place, then snapped back mid-spring.
            _stack.UpdateLayout();
            Follow(true);
        }
        else Hold();
        if (i >= 0 && i < _rows.Count) _rows[i].Reading?.Tick(pos);
        // An aside reads on its own clock and may outlast its line: it fills left to right as each part is read, then
        // breaks into grains (MacAsideDissolve) and rests blurred where it was read.
        for (var k = 0; k < _rows.Count; k++)
        {
            var r = _rows[k];
            if (r.Line.Aside.Length == 0) continue;
            var w = r.AsideAt;
            var near = k >= i - 2 && k <= i + 2;
            var stage = !near || !Reading.AsideLive(r.Line, r.Next, pos) ? 0 : pos < w.End ? 1 : pos < w.End + Reading.DissolveMs ? 2 : 0;
            Aside(r, stage);
            if (stage == 1) r.AsideReading?.Tick(pos);
            else if (stage == 2 && r.AsideDust is { } dust)
            {
                dust.Rest = r.Look;
                dust.Phase = (pos - w.End) / (double)Reading.DissolveMs;
            }
            var done = pos >= w.End;
            if (done != r.AsideDone)
            {
                r.AsideDone = done;
                Rest(r);
            }
        }
    }

    /// <summary>Puts up what the aside is now: plain (0), read word by word (1) or breaking into grains (2).</summary>
    private void Aside(Row r, int stage)
    {
        var now = r.AsideReading is not null ? 1 : r.AsideDust is not null ? 2 : 0;
        if (now == stage) return;
        if (now == 1 && stage == 2 && r.AsideHost is { } cell && r.AsideReading is { } read)
        {
            // The grains go in under the read words, which leave once the grains are on screen.
            r.AsideReading = null;
            r.AsideDust = Dust(r);
            r.AsideDust.Drawn += () => cell.Children.Remove(read);
            cell.Children.Insert(0, r.AsideDust);
            return;
        }
        if (r.AsideHost is not null) r.Panel.Children.Remove(r.AsideHost);
        r.AsideHost = null;
        r.AsideReading = null;
        r.AsideDust = null;
        if (stage != 0)
        {
            // As wide as its words, as the plain aside is: its words grow from the text's middle, not the row's.
            r.AsideHost = new Grid { Margin = r.Aside.Margin, HorizontalAlignment = HorizontalAlignment.Left, IsHitTestVisible = false };
            if (stage == 1)
            {
                r.AsideReading = new ReadingLine { HorizontalAlignment = HorizontalAlignment.Left };
                r.AsideReading.Set(Reading.AsideUnits(r.Line, r.AsideAt), r.Aside.Text.FontSize, _ink, bloom: true);
                r.AsideHost.Children.Add(r.AsideReading);
            }
            else
            {
                r.AsideDust = Dust(r);
                r.AsideHost.Children.Add(r.AsideDust);
            }
            r.Panel.Children.Insert(r.Panel.Children.IndexOf(r.Aside) + 1, r.AsideHost);
        }
        r.Aside.Visibility = stage == 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private AsideDissolve Dust(Row r)
    {
        var dust = new AsideDissolve(r.Line.Aside, r.Aside.Text.FontSize, _ink, r.Aside.Text.FontWeight) { Rest = r.Look };
        dust.SizeChanged += (o, _) => Centre((FrameworkElement)o);
        Lifted(dust, true);
        return dust;
    }

    /// <summary>A read aside rests a little up and a little larger (Reading.sparseGrowth), blurred.</summary>
    private void Rest(Row r)
    {
        Lifted(r.Aside, r.AsideDone);
        r.Aside.Radius = r.AsideDone ? Math.Max(3, r.Main.Radius) : r.Main.Radius;
    }

    private void Lifted(FrameworkElement e, bool on)
    {
        var size = _size * 0.84;
        e.Translation = new Vector3(0, on ? -(float)(size * 0.08) : 0, 0);
        var g = on ? 1 + (float)Reading.SparseGrowth : 1f;
        e.Scale = new Vector3(g, g, 1);
        Centre(e);
    }

    /// <summary>An aside grows from its left edge, where the lines start, so growing never moves its first word.</summary>
    private static void Centre(FrameworkElement e) => e.CenterPoint = new Vector3(0, (float)e.ActualHeight / 2, 0);

    private void Restyle()
    {
        for (var k = 0; k < _rows.Count; k++)
        {
            var r = _rows[k];
            var current = k == _shown;
            var distance = Math.Abs(k - _shown);
            var look = Reading.Alpha(current, distance);
            // The row's fade is each part's own (MacLyricsView): an aside being read or breaking up keeps full ink
            // even once its line is past; fading the whole row dimmed it the moment the next line came.
            r.Look = _browsing ? Math.Max(0.5, look) : look;
            r.Panel.Opacity = 1;
            // The sung line grows on .compose(0.85, 220); the others shrink back on it too.
            if (current != r.Current)
            {
                r.Current = current;
                var s = current ? 1f : (float)Reading.OtherScale;
                Motion.To(r.Panel, "Scale", new Vector3(s, s, 1), Spring.Compose(0.85, 220));
            }
            // Half the phone's blur, by distance; none while browsing (MacLyricsView).
            var blur = current || _browsing || distance > 8 ? 0 : Reading.Blur(distance) * 0.5;
            r.Main.Radius = blur;
            r.Translation.Radius = blur;
            if (r.Line.Aside.Length > 0) r.Aside.Radius = r.AsideDone ? Math.Max(3, blur) : blur;
            // The sung line is read word by word; the others are plain text.
            if (current && r.Reading is null)
            {
                r.Reading = new ReadingLine();
                r.Reading.Set(Reading.Units(r.Line), _size, _ink, bloom: false);
                r.Panel.Children.Insert(0, r.Reading);
                r.Main.Visibility = Visibility.Collapsed;
            }
            else if (!current && r.Reading is not null)
            {
                r.Panel.Children.Remove(r.Reading);
                r.Reading = null;
                r.Main.Visibility = Visibility.Visible;
                // Its words had risen as they were read: the plain line starts there and settles, rather than dropping.
                r.Main.Translation = new Vector3(0, -(float)(ReadingLine.RiseLine * _size), 0);
                Motion.To(r.Main, "Translation", Vector3.Zero, Spring.Compose(0.9, 420));
            }
            Fade(r);
        }
    }

    private static void Fade(Row r)
    {
        r.Main.Opacity = r.Look;
        if (r.Reading is { } reading) reading.Opacity = r.Look;
        r.Translation.Opacity = r.Look;
        r.Aside.Opacity = r.Look;
    }

    /// <summary>A new text size from the view's width, applied to the rows in place.</summary>
    private void Resize()
    {
        var pad = _size * (Reading.BlockGap - 1) / 2;
        foreach (var r in _rows)
        {
            r.Main.Text.FontSize = _size;
            r.Aside.Text.FontSize = _size * 0.84;
            r.Aside.Margin = new Thickness(0, _size * 0.18, 0, 0);
            r.Translation.Text.FontSize = _size * 0.5;
            r.Translation.Margin = new Thickness(0, _size * 0.25, 0, 0);
            r.Panel.Padding = new Thickness(12, pad, 12, pad);
            r.Reading?.Set(Reading.Units(r.Line), _size, _ink, bloom: false);
            if (r.AsideHost is { } host) host.Margin = r.Aside.Margin;
            if (r.AsideReading is { } a) a.Set(Reading.AsideUnits(r.Line, r.AsideAt), r.Aside.Text.FontSize, _ink, bloom: true);
            if (r.AsideDust is not null) Aside(r, 0);
        }
    }

    private double Top(UIElement e) => e.TransformToVisual(_stack).TransformPoint(default).Y;

    /// <summary>For the walk-through's log: where the sung row is and where the view is scrolled.</summary>
    public string Describe()
    {
        var t = Math.Clamp(_shown, 0, Math.Max(0, _rows.Count - 1));
        return _rows.Count == 0 ? "no rows" : $"shown {_shown} top {Top(_rows[t].Box):0} offset {_scroll.VerticalOffset:0} scrollable {_scroll.ScrollableHeight:0} height {ActualHeight:0} browsing {_browsing} translation {_rows[t].Visual.Properties.TryGetVector3("Translation", out var v)} {v}";
    }

    /// <summary>Each row's place in the list for its edge fade (rows stack, so a running sum).</summary>
    private void Places()
    {
        var y = _top.ActualHeight;
        double sung = -1;
        for (var k = 0; k < _rows.Count; k++)
        {
            var r = _rows[k];
            var h = r.Box.ActualHeight;
            r.Place.InsertScalar("Top", (float)y);
            r.Place.InsertScalar("Half", (float)(h / 2));
            if (k == Math.Max(0, _shown)) sung = y;
            y += h;
        }
    }

    private long _followedAt;
    private long _heldAt;

    /// <summary>Rows that change height after the view followed (a new text size, rows laid out late) would leave the
    /// sung line off its place. Once the follow has settled, the view moves back to it on the same glide as a follow
    /// (it used to snap there, even in the middle of a follow's spring).</summary>
    private void Hold()
    {
        var now = Environment.TickCount64;
        if (_browsing || now - _followedAt < 900 || now - _heldAt < 250 || _rows.Count == 0 || ActualHeight <= 0) return;
        _heldAt = now;
        var target = Math.Max(0, _shown);
        if (target >= _rows.Count) return;
        var to = Math.Clamp(Top(_rows[target].Box) - ActualHeight * SungAt, 0, Math.Max(0, _scroll.ScrollableHeight));
        if (Math.Abs(to - _scroll.VerticalOffset) > 1.5) Follow(true);
    }

    /// <summary>Carries a row from <paramref name="from"/> (px below its place) back to it on a spring.</summary>
    private void Settle(Row r, float from, Spring s, TimeSpan delay = default)
    {
        // A row still on its way from the last move carries on: this move is added on top in a slot of its own
        // (restarting the one spring from the new offset threw the rest of the last move away, a snap on quick lines).
        r.Slot = (r.Slot + 1) % MoveSlots;
        var slot = $"M{r.Slot}";
        r.Moves.InsertScalar(slot, from);
        var a = _c.CreateSpringScalarAnimation();
        a.InitialValue = from;
        a.FinalValue = 0;
        a.DampingRatio = (float)s.Damping;
        a.Period = s.Period;
        a.DelayTime = delay;
        a.DelayBehavior = AnimationDelayBehavior.SetInitialValueBeforeDelay;
        r.Moves.StartAnimation(slot, a);
    }

    /// <summary>Runs <paramref name="change"/> (rows growing or shrinking), then carries the rows near the sung line
    /// from where they were to where they now are on the 翻译 spring, the sung line held at its place.</summary>
    private void Flip(Action change)
    {
        if (_rows.Count == 0 || ActualHeight <= 0) { change(); return; }
        var target = Math.Clamp(_shown, 0, _rows.Count - 1);
        var lo = Math.Max(0, target - 6);
        var hi = Math.Min(_rows.Count, target + 12);
        var before = new double[hi - lo];
        for (var k = lo; k < hi; k++) before[k - lo] = Top(_rows[k].Box) - _scroll.VerticalOffset;
        change();
        _scroll.UpdateLayout();
        var to = _scroll.VerticalOffset;
        if (!_browsing)
        {
            to = Math.Clamp(Top(_rows[target].Box) - ActualHeight * SungAt, 0, Math.Max(0, _scroll.ScrollableHeight));
            _scroll.ChangeView(null, to, null, true);
        }
        for (var k = lo; k < hi; k++)
        {
            var d = (float)(before[k - lo] - (Top(_rows[k].Box) - to));
            if (Math.Abs(d) < 0.5) continue;
            Settle(_rows[k], d, Motion.LyricToggle);
        }
    }

    /// <summary>Scrolls so the sung line sits at 38 % of the height, unless the reader is browsing.</summary>
    private void Follow(bool animate)
    {
        if (_browsing || _rows.Count == 0) return;
        var target = Math.Max(0, _shown);
        if (target >= _rows.Count) return;
        var y = Top(_rows[target].Box);
        var to = Math.Clamp(y - ActualHeight * SungAt, 0, Math.Max(0, _scroll.ScrollableHeight));
        var delta = (float)(to - _scroll.VerticalOffset);
        _scroll.ChangeView(null, to, null, true);
        _followedAt = Environment.TickCount64;
        if (!animate || Math.Abs(delta) < 0.5) return;
        // The lines follow one after another on a spring (Apple Music's lyrics): each starts where it was and
        // settles, the ones further down a little later.
        for (var k = Math.Max(0, target - 6); k < Math.Min(_rows.Count, target + 12); k++)
            Settle(_rows[k], delta, Motion.LyricFollow, TimeSpan.FromMilliseconds(Math.Max(0, k - target + 1) * 32));
    }
}
