using System.Numerics;
using GluSpot.Core.Net;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using FontWeight = global::Windows.UI.Text.FontWeight;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using global::Windows.Foundation;

namespace GluSpot.App;

/// <summary>Which pane a page is shown in: the left keeps the tab (or the route before), the right is what was opened.</summary>
public enum Pane { Full, Left, Right }

/// <summary>Something opened in the right pane: a key (so the same thing is not opened twice) and how to build its page.</summary>
public sealed record Route(string Key, Func<Pane, FrameworkElement> Build);

/// <summary>A list's main picture (MainCover): its cover with two of its songs' standing out behind, or four songs' as one.</summary>
public sealed partial class MainCover : Grid
{
    private readonly List<(FrameworkElement Cover, CompositeTransform Turn)> _fan = [];

    /// <summary>The covers behind fan out from under the front one, overshooting a little (the Mac's spread on
    /// compose(0.82, 420)).</summary>
    public void Open()
    {
        if (_fan.Count == 0) return;
        var board = new Storyboard();
        var ease = new BackEase { EasingMode = EasingMode.EaseOut, Amplitude = 0.35 };
        foreach (var (cover, turn) in _fan)
        {
            foreach (var (prop, to) in new[] { ("Rotation", turn.Rotation), ("TranslateX", turn.TranslateX), ("TranslateY", turn.TranslateY) })
            {
                var a = new DoubleAnimation { From = 0, To = to, Duration = TimeSpan.FromMilliseconds(520), EasingFunction = ease, EnableDependentAnimation = true };
                Storyboard.SetTarget(a, turn);
                Storyboard.SetTargetProperty(a, prop);
                board.Children.Add(a);
            }
            var o = new DoubleAnimation { From = 0, To = cover.Opacity, Duration = TimeSpan.FromMilliseconds(220) };
            Storyboard.SetTarget(o, cover);
            Storyboard.SetTargetProperty(o, "Opacity");
            board.Children.Add(o);
        }
        board.Begin();
    }

    public MainCover(string own, IReadOnlyList<string> songs, double size, double corner, bool spread)
    {
        Width = Height = size;
        var s = spread ? 1.0 : 0.0;
        var rest = songs.Where(a => a != own).ToList();
        var behind = (own.Length == 0 && rest.Count > 4 ? rest.Skip(4) : rest).Take(2).ToList();
        for (var i = behind.Count - 1; i >= 0; i--)
        {
            var dir = i == 0 ? 1 : -1;
            var c = new CoverView(behind[i], corner, 400) { Width = size, Height = size, Opacity = Math.Min(1, s * 3) };
            // No composition shadow: it does not turn with the card, and its black casting shape shows as a square.
            c.RenderTransformOrigin = new Point(0.5, 0.5);
            var turn = new CompositeTransform
            {
                ScaleX = 0.86, ScaleY = 0.86, Rotation = dir * 8 * s,
                TranslateX = dir * size * 0.17 * s, TranslateY = -size * 0.015 * s,
            };
            c.RenderTransform = turn;
            _fan.Add((c, turn));
            Children.Add(c);
        }
        FrameworkElement front;
        if (own.Length > 0 || songs.Count < 4)
        {
            var c = new CoverView(own.Length > 0 ? own : songs.FirstOrDefault() ?? "", corner, 600) { Width = size, Height = size };
            c.WithShadow((float)(8 + 14 * s), (float)(0.1 + 0.1 * s), (float)(2 + 4 * s));
            front = c;
        }
        else
        {
            var g = new Grid { Width = size, Height = size, CornerRadius = new CornerRadius(corner) };
            for (var k = 0; k < 2; k++)
            {
                g.RowDefinitions.Add(new RowDefinition());
                g.ColumnDefinitions.Add(new ColumnDefinition());
            }
            for (var k = 0; k < 4; k++)
            {
                var c = new CoverView(songs[k], 0, 300);
                Grid.SetRow(c, k / 2);
                Grid.SetColumn(c, k % 2);
                g.Children.Add(c);
            }
            front = g;
        }
        Children.Add(front);
    }
}

/// <summary>Behind a list's top: its songs' covers drifting by in three rows, the middle one the other way
/// (CoverStream). Each row is moved by the compositor, so nothing is laid out again while they drift.</summary>
public sealed partial class CoverStream : Canvas
{
    private readonly IReadOnlyList<string> _arts;
    private readonly int _per;
    private double _side;
    private readonly List<StackPanel> _rows = [];

    public CoverStream(IReadOnlyList<string> arts)
    {
        _arts = arts;
        _per = Math.Max(8, Math.Min(14, arts.Count));
        IsHitTestVisible = false;
        SizeChanged += (_, e) => Fit(e.NewSize.Height);
    }

    private void Fit(double height)
    {
        var s = Math.Max(1, (height - 20) / 3);
        if (Math.Abs(s - _side) < 0.5 || _arts.Count == 0) return;
        _side = s;
        foreach (var r in _rows) Children.Remove(r);
        _rows.Clear();
        for (var r = 0; r < 3; r++)
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10 };
            // Three times over, so the end of one run is the start of the next.
            for (var i = 0; i < _per * 3; i++)
                row.Children.Add(new CoverView(_arts[(i % _per * 3 + r) % _arts.Count], 14, 200) { Width = s, Height = s });
            SetTop(row, r * (s + 10));
            Children.Add(row);
            _rows.Add(row);
            Drift(row, r);
        }
    }

    private void Drift(StackPanel row, int r)
    {
        var v = ElementCompositionPreview.GetElementVisual(row);
        var c = v.Compositor;
        float loop = (float)((_side + 10) * _per), shift = (float)(r * 0.37 * (_side + 10));
        var a = c.CreateScalarKeyFrameAnimation();
        var linear = c.CreateLinearEasingFunction();
        a.InsertKeyFrame(0, r == 1 ? -(loop + shift) : -shift, linear);
        a.InsertKeyFrame(1, r == 1 ? -shift : -(loop + shift), linear);
        a.Duration = TimeSpan.FromSeconds(_per * 5.2);
        a.IterationBehavior = AnimationIterationBehavior.Forever;
        // Offset is shared with layout; the translation is the compositor's own.
        ElementCompositionPreview.SetIsTranslationEnabled(row, true);
        v.StartAnimation("Translation.X", a);
    }
}

/// <summary>A list page (MacListScaffold): back, the header, the rows; behind the top, the list's songs' covers drifting
/// in three rows from the window's top edge under the tab bar, fading as the page scrolls on.</summary>
public sealed partial class ListScaffold : Grid
{
    public const double TopInset = 66;
    private readonly ScrollViewer _scroll;
    private readonly StackPanel _column;
    private Grid? _stream;

    public ListScaffold(Pane pane)
    {
        _column = new StackPanel { Spacing = 18, Padding = new Thickness(20, TopInset + 12, 20, 24) };
        if (pane == Pane.Right) _column.Children.Add(Ui.GlassButton("chevron-back", "返回", () => App.Window?.Back(), 38, "返回（Esc）"));
        _scroll = new ScrollViewer { Content = _column, VerticalScrollBarVisibility = ScrollBarVisibility.Hidden };
        _scroll.ViewChanged += (_, _) => Fade();
        // The drifting covers stay in this pane.
        SizeChanged += (_, e) => Clip = new RectangleGeometry { Rect = new global::Windows.Foundation.Rect(0, 0, e.NewSize.Width, e.NewSize.Height) };
        Children.Add(_scroll);
    }

    public StackPanel Column => _column;

    /// <summary>Up to 42 distinct covers of the songs, in order.</summary>
    public static List<string> Arts(IEnumerable<Song> songs) =>
        songs.Select(s => s.ArtworkUrl).Where(a => a.Length > 0).Distinct().Take(42).ToList();

    /// <summary>Puts the drifting covers behind the top (with at least three covers).</summary>
    public void Stream(IReadOnlyList<string> arts)
    {
        if (_stream is not null) Children.Remove(_stream);
        _stream = null;
        if (arts.Count < 3) return;
        var band = TopInset + 300;
        var g = new Grid { Height = band, VerticalAlignment = VerticalAlignment.Top, IsHitTestVisible = false, Opacity = 0 };
        // The Mac's mask (.55, .62, .3, clear down the band) as a real alpha mask: the covers themselves fade out,
        // so whatever is behind the page (灵动, 纯色, the sea) shows through and the band has no edge. The stream
        // is drawn only through the mask; its own copy sits in a holder too faint to see (at 0 the compositor skips it,
        // and the mask would have nothing to show).
        var stream = new CoverStream(arts);
        var holder = new Grid { Opacity = 0.004 };
        holder.Children.Add(stream);
        g.Children.Add(holder);
        var masked = new Grid();
        g.Children.Add(masked);
        g.Loaded += (_, _) =>
        {
            try
            {
                var c = CompositionTarget.GetCompositorForCurrentThread();
                var surface = c.CreateVisualSurface();
                surface.SourceVisual = ElementCompositionPreview.GetElementVisual(stream);
                var source = c.CreateSurfaceBrush(surface);
                source.Stretch = CompositionStretch.None;
                source.HorizontalAlignmentRatio = 0;
                source.VerticalAlignmentRatio = 0;
                var mask = c.CreateLinearGradientBrush();
                mask.StartPoint = new Vector2(0.5f, 0);
                mask.EndPoint = new Vector2(0.5f, 1);
                foreach (var (at, keep) in new[] { (0f, 0.55), (0.35f, 0.62), (0.72f, 0.3), (1f, 0.0) })
                    mask.ColorStops.Add(c.CreateColorGradientStop(at, global::Windows.UI.Color.FromArgb((byte)Math.Round(keep * 255), 255, 255, 255)));
                var brush = c.CreateMaskBrush();
                brush.Source = source;
                brush.Mask = mask;
                var sprite = c.CreateSpriteVisual();
                sprite.Brush = brush;
                ElementCompositionPreview.SetElementChildVisual(masked, sprite);
                g.SizeChanged += (_, e) =>
                {
                    var size = new Vector2((float)e.NewSize.Width, (float)e.NewSize.Height);
                    surface.SourceSize = size;
                    sprite.Size = size;
                };
                surface.SourceSize = sprite.Size = new Vector2((float)g.ActualWidth, (float)g.ActualHeight);
            }
            catch (Exception e) { CrashLog.Write("cover-stream mask", e); }
        };
        g.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromSeconds(1.2) };
        _stream = g;
        Children.Insert(0, g);
        g.Loaded += (_, _) => Fade();
    }

    private Grid? _header;

    /// <summary>The header's height: a little over half the pane below the tab bar, at most 420 (MacArtistPage.page).</summary>
    public double HeaderHeight => Math.Min(420, Math.Max(0, ActualHeight - TopInset) * 0.56) + TopInset;

    public event Action? HeaderResized;

    /// <summary>A picture across the top, under the tab bar, behind the page (the artist's still and videos), fading
    /// into whatever is behind the page toward its bottom, and carried up as the page scrolls.</summary>
    /// <summary>The header's mask down its height, as (place, opacity).</summary>
    public static readonly (float At, double Keep)[] HeaderMask = [(0f, 1.0), (0.5f, 0.95), (0.78f, 0.5), (1f, 0.0)];

    public void Header(FrameworkElement backdrop, FrameworkElement? over = null)
    {
        if (_header is not null) Children.Remove(_header);
        var g = new Grid { VerticalAlignment = VerticalAlignment.Top, IsHitTestVisible = false };
        // As the cover stream: the picture is drawn only through an alpha mask, its own copy too faint to see.
        var holder = new Grid { Opacity = 0.004 };
        holder.Children.Add(backdrop);
        g.Children.Add(holder);
        var masked = new Grid();
        g.Children.Add(masked);
        // What masks itself (the videos, drawn frame by frame) goes over it as it is.
        if (over is not null) g.Children.Add(over);
        g.Loaded += (_, _) =>
        {
            try
            {
                var c = CompositionTarget.GetCompositorForCurrentThread();
                var surface = c.CreateVisualSurface();
                surface.SourceVisual = ElementCompositionPreview.GetElementVisual(backdrop);
                var source = c.CreateSurfaceBrush(surface);
                source.Stretch = CompositionStretch.None;
                source.HorizontalAlignmentRatio = 0;
                source.VerticalAlignmentRatio = 0;
                var mask = c.CreateLinearGradientBrush();
                mask.StartPoint = new Vector2(0.5f, 0);
                mask.EndPoint = new Vector2(0.5f, 1);
                foreach (var (at, keep) in HeaderMask)
                    mask.ColorStops.Add(c.CreateColorGradientStop(at, global::Windows.UI.Color.FromArgb((byte)Math.Round(keep * 255), 255, 255, 255)));
                var brush = c.CreateMaskBrush();
                brush.Source = source;
                brush.Mask = mask;
                var sprite = c.CreateSpriteVisual();
                sprite.Brush = brush;
                ElementCompositionPreview.SetElementChildVisual(masked, sprite);
                void Fit(global::Windows.Foundation.Size n)
                {
                    var size = new Vector2((float)n.Width, (float)n.Height);
                    surface.SourceSize = size;
                    sprite.Size = size;
                }
                g.SizeChanged += (_, e) => Fit(e.NewSize);
                Fit(new global::Windows.Foundation.Size(g.ActualWidth, g.ActualHeight));
            }
            catch (Exception e) { CrashLog.Write("header mask", e); }
        };
        _header = g;
        Children.Insert(0, g);
        void Size()
        {
            g.Height = HeaderHeight;
            HeaderResized?.Invoke();
        }
        SizeChanged += (_, _) => Size();
        Size();
        Fade();
    }

    private void Fade()
    {
        if (_header is not null)
        {
            var y = Math.Min(_scroll.VerticalOffset, _header.Height);
            _header.Translation = new Vector3(0, (float)-y, 0);
        }
        if (_stream is null) return;
        var away = Math.Clamp(_scroll.VerticalOffset / 260, 0, 1);
        _stream.Opacity = 1 - away;
        _stream.Translation = new Vector3(0, (float)(-(TopInset + 300) * 0.18 * away), 0);
    }
}

/// <summary>The header of a list (MacListHead): the main cover with songs fanned behind it, the title, a line, buttons.</summary>
public sealed partial class ListHead : Grid
{
    private readonly Grid _coverSlot = new() { VerticalAlignment = VerticalAlignment.Bottom };
    private readonly TextBlock _sub;
    private readonly TextBlock _title;
    private readonly StackPanel _buttons = new() { Orientation = Orientation.Horizontal, Spacing = 8 };
    private readonly double _side;
    private readonly string _own;

    public ListHead(string own, string title, string sub, Pane pane)
    {
        _own = own;
        _side = pane == Pane.Left ? 120 : 180;
        ColumnSpacing = 22;
        Padding = new Thickness(0, 6, 0, 0);
        ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        _coverSlot.Margin = new Thickness(_side * 0.16, 0, _side * 0.16, 0);
        Children.Add(_coverSlot);
        SetArts([]);
        var words = new StackPanel { Spacing = 10, VerticalAlignment = VerticalAlignment.Bottom };
        _title = Ui.Text(title, pane == Pane.Left ? 20 : 28, FontWeights.Bold, null, 2);
        words.Children.Add(_title);
        _sub = Ui.Text(sub, 14, null, Ink.Secondary);
        words.Children.Add(_sub);
        words.Children.Add(_buttons);
        Grid.SetColumn(words, 1);
        Children.Add(words);
    }

    public StackPanel Buttons => _buttons;
    public string Sub { set => _sub.Text = value; }
    public string Title { set => _title.Text = value; }

    public void SetArts(IReadOnlyList<string> arts)
    {
        _coverSlot.Children.Clear();
        var cover = new MainCover(_own, arts, _side, 16, arts.Count >= 2);
        _coverSlot.Children.Add(cover);
        cover.Open();
    }
}

/// <summary>The empty state (MacEmpty): the idle cat, a line, maybe a button.</summary>
public sealed partial class EmptyNote : StackPanel
{
    public EmptyNote(string text, (string Label, Action Act)? action = null)
    {
        Spacing = 14;
        Padding = new Thickness(0, 40, 0, 40);
        HorizontalAlignment = HorizontalAlignment.Stretch;
        Children.Add(new CatIdle { Width = 110, Height = 110, HorizontalAlignment = HorizontalAlignment.Center });
        var t = Ui.Text(text, 14, null, Ink.Secondary);
        t.HorizontalAlignment = HorizontalAlignment.Center;
        Children.Add(t);
        if (action is { } a)
        {
            var b = Ui.Bordered("", a.Label, a.Act, true);
            b.HorizontalAlignment = HorizontalAlignment.Center;
            Children.Add(b);
        }
    }
}

/// <summary>每日推荐, a playlist, 最近播放: the list scaffold with its songs (MacSongsPage / MacPlaylistPage).</summary>
public static class ListPages
{
    public static FrameworkElement Songs(Pane pane, string title, string own, Func<CancellationToken, Task<IReadOnlyList<Song>>> load, string empty = "这个歌单里没有歌")
    {
        var page = new ListScaffold(pane);
        var head = new ListHead(own, title, "", pane);
        page.Column.Children.Add(head);
        var rows = new Grid();
        rows.Children.Add(new SkeletonRows(8) { Margin = new Thickness(0, 12, 0, 0) });
        page.Column.Children.Add(rows);
        var cts = new CancellationTokenSource();
        page.Unloaded += (_, _) => cts.Cancel();
        page.Loaded += async (_, _) =>
        {
            if (rows.Tag is not null) return;
            rows.Tag = true;
            try
            {
                var songs = await load(cts.Token);
                rows.Children.Clear();
                if (songs.Count == 0) { rows.Children.Add(new EmptyNote(empty)); return; }
                var arts = ListScaffold.Arts(songs);
                head.SetArts(arts);
                page.Stream(arts);
                head.Sub = $"{songs.Count} 首";
                head.Buttons.Children.Add(Ui.Bordered("play", "播放", () => _ = App.Playback.PlayAsync(songs, 0), true));
                head.Buttons.Children.Add(Ui.Bordered("shuffle", "随机播放", () => _ = App.Playback.PlayAsync(songs.OrderBy(_ => Random.Shared.Next()).ToList(), 0)));
                rows.Children.Add(new SongTable(songs, pane == Pane.Left));
                Motion.Reveal(head.Buttons.Children, 60);
            }
            catch (OperationCanceledException) { }
            catch (NcmException e)
            {
                rows.Children.Clear();
                rows.Children.Add(new EmptyNote(e.Message));
            }
        };
        return page;
    }

    public static Route Playlist(Playlist p) =>
        new($"playlist:{p.Id}", pane => Songs(pane, p.Title, p.ArtworkUrl, ct => App.Netease.PlaylistTracksAsync(p.Id, ct)));

    public static Route Daily() =>
        new("daily", pane => Songs(pane, "每日推荐", "", ct => App.Netease.DailySongsAsync(ct), "登录网易云音乐后，这里是每日推荐"));

    public static Route History() =>
        new("history", pane => Songs(pane, "最近播放", "", _ => Task.FromResult<IReadOnlyList<Song>>(App.History.Entries.Take(300).Select(e => e.Song).ToList()),
            "播放过的歌曲将显示在这里"));
}
