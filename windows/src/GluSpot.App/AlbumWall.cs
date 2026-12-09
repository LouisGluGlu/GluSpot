using GluSpot.Core.Library;
using GluSpot.Core.Net;
using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using global::Windows.Foundation;
using global::Windows.UI;

namespace GluSpot.App;

/// <summary>How 专辑块 is entered: the button, the cover shrinking (start close in) or growing (further in).</summary>
public enum WallEntrance { Button, Shrink, Grow }

/// <summary>专辑块 (desktop spec § Layouts; the Mac's MacAlbumWall): the queue's albums as one endless mosaic, the
/// playing album's place grown large with its neighbours filled in around it. A mouse drag pans without bounds
/// and carries on with the flick; a click on the playing album leaves for the player page, a click on another
/// changes the song; a wheel turn pushes in on the playing album and leaves.</summary>
public sealed partial class AlbumWall : Grid
{
    /// <summary>A spring with no overshoot (Android's ratio 1, stiffness 110), stepped exactly.</summary>
    private struct Spring(double x)
    {
        public double X = x, V, To = x;
        private const double W = 10.488088481701515; // sqrt(110)

        public void Step(double dt)
        {
            double a = X - To, b = V + W * a, e = Math.Exp(-W * dt);
            X = To + (a + b * dt) * e;
            V = (b - W * (a + b * dt)) * e;
        }

        public void Snap(double n) { X = n; V = 0; To = n; }
        public readonly bool Still(double eps) => Math.Abs(X - To) < eps && Math.Abs(V) < eps * 20;
    }

    /// <summary>A spring that overshoots a little: the zoom settling into the wall (stiffness 170, ratio 0.55).</summary>
    private struct Bouncy(double x)
    {
        public double X = x, V, To = x;

        public void Step(double dt)
        {
            const double k = 170;
            var c = 2 * 0.55 * Math.Sqrt(k);
            for (var t = dt; t > 0; t -= 1.0 / 240)
            {
                var h = Math.Min(t, 1.0 / 240);
                V += (-k * (X - To) - c * V) * h;
                X += V * h;
            }
        }

        public void Snap(double n) { X = n; V = 0; To = n; }
        public readonly bool Still(double eps) => Math.Abs(X - To) < eps && Math.Abs(V) < eps * 20;
    }

    private sealed class Riser(WallTile tile, WallArea area)
    {
        public WallTile Tile { get; } = tile;
        public WallArea Area { get; } = area;
        public Spring G = new(0);
        public required Grid Box { get; init; }
        public required ScaleTransform Scale { get; init; }
        public required Border Shade { get; init; }
        public List<(WallFill Fill, Border Cover)> Fills { get; } = [];
        public LoopVideo? Movie;
    }

    public event EventHandler<WallAlbum>? AlbumTapped;
    public event EventHandler? LeaveRequested;

    private readonly Canvas _world = new();
    private readonly CompositeTransform _view = new();
    private readonly Dictionary<(int, int, int), (WallTile Tile, FrameworkElement Cover, Border Shade)> _shown = [];
    private readonly List<Riser> _risers = [];
    private IReadOnlyList<WallAlbum> _albums = [];
    private WallPlane _plane = new([], 6, 0);
    private readonly long _seed = DateTime.Now.Ticks;
    private double _cell = 60, _limit = 1.5;
    private int _cells = 4;
    private Spring _eyeX = new(0), _eyeY = new(0);
    private Bouncy _zoom = new(1);
    private Point _fling;
    private bool _running, _dragging, _leaving, _entered;
    private double _moved;
    private (Point P, ulong T)? _lastDrag;
    private TimeSpan _last;
    private Size _laid;
    private (int, int, int, int) _seen = (int.MinValue, 0, 0, 0);
    private Song? _song;
    private WallEntrance _entry = WallEntrance.Button;

    public AlbumWall()
    {
        Background = new SolidColorBrush(Colors.Transparent);
        _world.RenderTransform = _view;
        Children.Add(_world);
        SizeChanged += (_, e) =>
        {
            Clip = new RectangleGeometry { Rect = new Rect(0, 0, e.NewSize.Width, e.NewSize.Height) };
            if (e.NewSize != _laid && e.NewSize.Width > 0) { _laid = e.NewSize; Rebuild(); }
        };
        PointerPressed += OnPressed;
        PointerMoved += OnMoved;
        PointerReleased += OnReleased;
        PointerCanceled += (_, _) => _dragging = false;
        PointerWheelChanged += OnWheel;
        Unloaded += (_, _) => Run(false);
    }

    /// <summary>Shows <paramref name="albums"/>, starting in on the playing album as <paramref name="entry"/> says.</summary>
    public void Show(IReadOnlyList<WallAlbum> albums, Song? playing, WallEntrance entry)
    {
        _entry = entry;
        _entered = false;
        _leaving = false;
        _song = playing;
        _albums = albums;
        Rebuild();
    }

    public void Now(Song? s)
    {
        var changed = s?.Id != _song?.Id;
        _song = s;
        if (changed) Follow(jump: false);
        foreach (var r in _risers) if (r.Movie is not null) r.Movie.Playing = App.Playback.IsPlaying;
    }

    /// <summary>One album per tile; a song not yet played counts once.</summary>
    public static List<WallAlbum> AlbumsOf(IReadOnlyList<Song> queue)
    {
        var seen = new HashSet<string>();
        return WallAlbum.Gather(queue.Where(s => s.ArtworkUrl.Length > 0 && seen.Add(s.Id)).Select(s => new WallEntry(s, 1)).ToList());
    }

    private void Rebuild()
    {
        if (_laid.Width <= 0) return;
        var cols = Math.Min(16, Math.Max(4, (int)(_laid.Width / 96)));
        var shorter = Math.Min(_laid.Width, _laid.Height);
        _cell = Math.Ceiling(_laid.Width / cols);
        _cells = Math.Min(5, Math.Max(3, (int)Math.Round(shorter * 0.5 / _cell)));
        _limit = Math.Min(1.6, Math.Max(1.25, shorter * 0.84 / (_cells * _cell)));
        _plane = new WallPlane(_albums.Select(a => a.Count).ToList(), cols, _seed);
        _world.Children.Clear();
        _shown.Clear();
        _risers.Clear();
        _seen = (int.MinValue, 0, 0, 0);
        Follow(jump: true);
        Arrive();
        Place();
        Run(true);
    }

    /// <summary>First layout: the wall starts in on the playing album and springs out to rest, with a bounce.</summary>
    private void Arrive()
    {
        if (_entered) return;
        _entered = true;
        _zoom.Snap(_entry switch { WallEntrance.Shrink => _limit, WallEntrance.Grow => _limit * 1.25, _ => 1.12 });
        _zoom.To = 1;
        foreach (var r in _risers) r.G.Snap(1);
    }

    private int? Mine => _song is { } s ? _albums.Select((a, i) => (a, i)).Where(x => x.a.Songs.Any(e => e.Song.Id == s.Id)).Select(x => (int?)x.i).FirstOrDefault() : null;

    private Point Mid(WallTile t)
    {
        var a = WallPlane.Area(t, _cells);
        return new Point((a.Col + a.Cells / 2.0) * _cell, (a.Row + a.Cells / 2.0) * _cell);
    }

    private WallTile? Nearest(int album)
    {
        int cx = (int)Math.Floor(_eyeX.X / _cell), cy = (int)Math.Floor(_eyeY.X / _cell);
        double Far(WallTile t) { var m = Mid(t); return Math.Sqrt(Math.Pow(m.X - _eyeX.X, 2) + Math.Pow(m.Y - _eyeY.X, 2)); }
        foreach (var reach in new[] { 8, 16, 40, 90 })
        {
            var hits = _plane.Visible(cx - reach, cy - reach, cx + reach, cy + reach).Where(t => t.Album == album).ToList();
            if (hits.Count > 0) return hits.MinBy(Far);
        }
        return null;
    }

    /// <summary>The playing album's place grows, the old one closes, and the wall comes to it (never under a drag).</summary>
    private void Follow(bool jump)
    {
        if (_laid.Width <= 0) return;
        if (Mine is not { } m) { Raise(null); return; }
        var held = _risers.FirstOrDefault(r => r.Tile.Album == m && (r.G.X > 0.3 || r.G.To > 0));
        var t = held?.Tile ?? Nearest(m);
        Raise(t);
        if (t is { } tile && !_dragging)
        {
            var c = Mid(tile);
            if (jump) { _eyeX.Snap(c.X); _eyeY.Snap(c.Y); } else { _eyeX.To = c.X; _eyeY.To = c.Y; }
            _fling = default;
        }
        Run(true);
    }

    private void Raise(WallTile? t)
    {
        foreach (var r in _risers) if (t is null || r.Tile.Key != t.Value.Key) r.G.To = 0;
        if (t is { } tile)
        {
            var r = _risers.FirstOrDefault(x => x.Tile.Key == tile.Key) ?? Make(tile);
            r.G.To = 1;
        }
        Run(true);
    }

    private Riser Make(WallTile t)
    {
        var area = WallPlane.Area(t, _cells);
        var side = _cell * area.Cells;
        var scale = new ScaleTransform();
        var box = new Grid { Width = side, Height = side, RenderTransform = scale };
        box.Children.Add(Cover(t.Album, 800, side));
        var e = _albums[t.Album].Songs.FirstOrDefault(x => x.Song.Id == _song?.Id)?.Song ?? _albums[t.Album].Top;
        var shade = new Border
        {
            Background = new LinearGradientBrush
            {
                StartPoint = new Point(0.5, 0), EndPoint = new Point(0.5, 1),
                GradientStops = { new GradientStop { Color = Colors.Transparent, Offset = 0.62 }, new GradientStop { Color = Color.FromArgb(168, 0, 0, 0), Offset = 1 } },
            },
            Opacity = 0,
        };
        var words = new StackPanel { VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(14, 0, 14, 12) };
        words.Children.Add(new TextBlock { Text = e.Title, FontSize = 17, FontWeight = FontWeights.Bold, Foreground = new SolidColorBrush(Colors.White), TextTrimming = TextTrimming.CharacterEllipsis });
        words.Children.Add(new TextBlock { Text = e.Artist, FontSize = 13, Foreground = new SolidColorBrush(Color.FromArgb(190, 255, 255, 255)), TextTrimming = TextTrimming.CharacterEllipsis });
        shade.Child = words;
        box.Children.Add(shade);
        Canvas.SetZIndex(box, 2);
        var r = new Riser(t, area) { Box = box, Scale = scale, Shade = shade };
        var touched = _plane.Visible(area.Col, area.Row, area.Col + area.Cells - 1, area.Row + area.Cells - 1);
        foreach (var f in WallPlane.Fills(area, touched, _albums.Count))
        {
            var c = Cover(f.Album, 200, _cell);
            Canvas.SetLeft(c, f.Col * _cell);
            Canvas.SetTop(c, f.Row * _cell);
            Canvas.SetZIndex(c, 1);
            c.Opacity = 0;
            _world.Children.Add(c);
            r.Fills.Add((f, c));
        }
        _world.Children.Add(box);
        _risers.Add(r);
        // A moving cover plays in the playing album's block (the phone's wall).
        if (t.Album == Mine && _song is { } song) Moving(r, song);
        return r;
    }

    private async void Moving(Riser r, Song song)
    {
        if (await LoopVideo.UrlAsync(song) is not { } url || !_risers.Contains(r) || r.Movie is not null) return;
        r.Movie = new LoopVideo(url) { Playing = App.Playback.IsPlaying };
        r.Box.Children.Insert(1, r.Movie);
    }

    private void Close(Riser r)
    {
        r.Movie?.Stop();
        _world.Children.Remove(r.Box);
        foreach (var (_, c) in r.Fills) _world.Children.Remove(c);
    }

    private Border Cover(int album, int px, double side) => new()
    {
        Width = side,
        Height = side,
        Background = new SolidColorBrush(Color.FromArgb(255, 33, 33, 33)),
        Child = album >= 0 && album < _albums.Count ? new Image { Source = Art(_albums[album].Art, px), Stretch = Stretch.UniformToFill } : null,
    };

    // One decoded bitmap per cover and size, shared by every tile showing it: an album repeats all over the wall,
    // and each tile fetching and decoding its own copy (again whenever it scrolled back in) made the wall crawl.
    private static readonly Dictionary<string, ImageSource?> Bitmaps = [];

    private static ImageSource? Art(string url, int px)
    {
        var key = $"{px}|{url}";
        if (!Bitmaps.TryGetValue(key, out var s))
        {
            if (Bitmaps.Count > 800) Bitmaps.Clear();
            s = Format.Cover(url, px);
            Bitmaps[key] = s;
        }
        return s;
    }

    // Motion

    private void Run(bool on)
    {
        if (on == _running) return;
        _running = on;
        _last = TimeSpan.Zero;
        if (on) CompositionTarget.Rendering += OnFrame;
        else CompositionTarget.Rendering -= OnFrame;
    }

    private void OnFrame(object? sender, object e)
    {
        var now = ((RenderingEventArgs)e).RenderingTime;
        var dt = _last == TimeSpan.Zero ? 1 / 120.0 : Math.Min(0.05, (now - _last).TotalSeconds);
        _last = now;
        if (dt <= 0) return;
        if (!_dragging)
        {
            if (_fling != default)
            {
                var k = Math.Pow(0.998, dt * 1000);
                _eyeX.Snap(_eyeX.X - _fling.X * dt / _zoom.X);
                _eyeY.Snap(_eyeY.X - _fling.Y * dt / _zoom.X);
                _fling = new Point(_fling.X * k, _fling.Y * k);
                if (Math.Sqrt(_fling.X * _fling.X + _fling.Y * _fling.Y) < 8) _fling = default;
            }
            else { _eyeX.Step(dt); _eyeY.Step(dt); }
        }
        _zoom.Step(dt);
        foreach (var r in _risers) r.G.Step(dt);
        foreach (var r in _risers.Where(r => r.G.To == 0 && r.G.X < 0.01).ToList()) { Close(r); _risers.Remove(r); }
        Place();
        if (_leaving && _zoom.X >= _limit * 0.97) { _leaving = false; LeaveRequested?.Invoke(this, EventArgs.Empty); }
        var rest = !_dragging && _fling == default && _eyeX.Still(0.3) && _eyeY.Still(0.3) && _zoom.Still(0.001) && _risers.All(r => r.G.Still(0.002));
        if (rest) Run(false);
    }

    private void Place()
    {
        if (_laid.Width <= 0) return;
        double z = _zoom.X, hw = _laid.Width / z / 2, hh = _laid.Height / z / 2;
        _view.ScaleX = z;
        _view.ScaleY = z;
        _view.TranslateX = _laid.Width / 2 - _eyeX.X * z;
        _view.TranslateY = _laid.Height / 2 - _eyeY.X * z;
        int F(double v) => (int)Math.Floor(v / _cell);
        var view = (F(_eyeX.X - hw), F(_eyeY.X - hh), F(_eyeX.X + hw), F(_eyeY.X + hh));
        var dark = 0.28 * (_risers.Count == 0 ? 0 : _risers.Max(r => r.G.X));
        if (view != _seen)
        {
            _seen = view;
            var tiles = _plane.Visible(view.Item1 - 1, view.Item2 - 1, view.Item3 + 1, view.Item4 + 1);
            var keys = tiles.Select(t => t.Key).ToHashSet();
            foreach (var k in _shown.Keys.Where(k => !keys.Contains(k)).ToList()) { _world.Children.Remove(_shown[k].Cover); _shown.Remove(k); }
            foreach (var t in tiles)
            {
                if (_shown.ContainsKey(t.Key) || t.Album < 0 || t.Album >= _albums.Count) continue;
                var side = _cell * t.Span;
                var cover = new Grid { Width = side, Height = side };
                cover.Children.Add(Cover(t.Album, t.Span > 1 ? 500 : 200, side));
                var shade = new Border { Background = new SolidColorBrush(Colors.Black), Opacity = dark, IsHitTestVisible = false };
                cover.Children.Add(shade);
                Canvas.SetLeft(cover, t.Col * _cell);
                Canvas.SetTop(cover, t.Row * _cell);
                _world.Children.Insert(0, cover);
                _shown[t.Key] = (t, cover, shade);
            }
        }
        foreach (var s in _shown.Values) if (Math.Abs(s.Shade.Opacity - dark) > 0.001) s.Shade.Opacity = dark;
        foreach (var r in _risers)
        {
            var g = Math.Clamp(r.G.X, 0, 1);
            var small = (double)r.Tile.Span / r.Area.Cells;
            var k = small + (1 - small) * g;
            Canvas.SetLeft(r.Box, (r.Area.Col + (r.Tile.Col - r.Area.Col) * (1 - g)) * _cell);
            Canvas.SetTop(r.Box, (r.Area.Row + (r.Tile.Row - r.Area.Row) * (1 - g)) * _cell);
            r.Scale.ScaleX = k;
            r.Scale.ScaleY = k;
            r.Shade.Opacity = Math.Clamp((g - 0.55) / 0.45, 0, 1);
            foreach (var (_, c) in r.Fills) c.Opacity = g;
        }
    }

    /// <summary>In on the playing album until its block fills the view the way the cover does, then the page.</summary>
    public void GoBack()
    {
        if (_leaving) return;
        if (Mine is { } m && (_risers.FirstOrDefault(r => r.Tile.Album == m)?.Tile ?? Nearest(m)) is { } t)
        {
            Raise(t);
            var c = Mid(t);
            _eyeX.To = c.X;
            _eyeY.To = c.Y;
            _fling = default;
        }
        _leaving = true;
        _zoom.To = _limit;
        Run(true);
    }

    // Pointer

    private int? AlbumAt(Point p)
    {
        int x = (int)Math.Floor((_eyeX.X + (p.X - _laid.Width / 2) / _zoom.X) / _cell);
        int y = (int)Math.Floor((_eyeY.X + (p.Y - _laid.Height / 2) / _zoom.X) / _cell);
        var up = _risers.Where(r => r.G.X > 0.5).ToList();
        var riser = up.FirstOrDefault(r => r.Area.Has(x, y));
        if (riser is not null) return riser.Tile.Album;
        foreach (var r in up) foreach (var (f, _) in r.Fills) if (f.Col == x && f.Row == y) return f.Album;
        var hit = _plane.Visible(x, y, x, y);
        return hit.Count > 0 ? hit[0].Album : null;
    }

    private void OnPressed(object sender, PointerRoutedEventArgs e)
    {
        // A press holds the wall still.
        _fling = default;
        _eyeX.Snap(_eyeX.X);
        _eyeY.Snap(_eyeY.X);
        _moved = 0;
        var pt = e.GetCurrentPoint(this);
        _lastDrag = (pt.Position, pt.Timestamp);
        CapturePointer(e.Pointer);
        e.Handled = true;
    }

    /// <summary>Two fingers on a touchpad pan the wall like a drag; a mouse wheel notch leaves it
    /// (MacAlbumWall.scrollWheel).</summary>
    private void OnWheel(object sender, PointerRoutedEventArgs e)
    {
        e.Handled = true;
        var pt = e.GetCurrentPoint(this);
        if (!Wheel.Precise(pt)) { GoBack(); return; }
        if (_leaving || _dragging) return;
        var d = pt.Properties.MouseWheelDelta;
        _fling = default;
        if (pt.Properties.IsHorizontalMouseWheel) _eyeX.Snap(_eyeX.X + d / _zoom.X);
        else _eyeY.Snap(_eyeY.X - d / _zoom.X);
        Place();
        Run(true);
    }

    private void OnMoved(object sender, PointerRoutedEventArgs e)
    {
        if (_lastDrag is not { } l || _leaving) return;
        var pt = e.GetCurrentPoint(this);
        if (!pt.Properties.IsLeftButtonPressed) return;
        _dragging = true;
        double dx = pt.Position.X - l.P.X, dy = pt.Position.Y - l.P.Y;
        var dt = Math.Max(0.001, (pt.Timestamp - l.T) / 1_000_000.0);
        _moved += Math.Sqrt(dx * dx + dy * dy);
        _eyeX.Snap(_eyeX.X - dx / _zoom.X);
        _eyeY.Snap(_eyeY.X - dy / _zoom.X);
        // Velocity, smoothed, for the flick when the button comes up.
        _fling = new Point(_fling.X * 0.6 + dx / dt * 0.4, _fling.Y * 0.6 + dy / dt * 0.4);
        _lastDrag = (pt.Position, pt.Timestamp);
        Place();
        Run(true);
    }

    private void OnReleased(object sender, PointerRoutedEventArgs e)
    {
        var pt = e.GetCurrentPoint(this);
        var wasDrag = _dragging && _moved > 4;
        _dragging = false;
        ReleasePointerCapture(e.Pointer);
        // A pause before letting go means no flick.
        if (_lastDrag is { } l && (pt.Timestamp - l.T) / 1_000_000.0 > 0.08) _fling = default;
        if (Math.Sqrt(_fling.X * _fling.X + _fling.Y * _fling.Y) < 60) _fling = default;
        _lastDrag = null;
        if (!wasDrag && !_leaving && AlbumAt(pt.Position) is { } album)
        {
            _fling = default;
            if (album == Mine) GoBack();
            else AlbumTapped?.Invoke(this, _albums[album]);
        }
        Run(true);
    }
}
