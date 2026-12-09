using System.Numerics;
using System.Text.Json;
using GluSpot.Core.Library;
using GluSpot.Core.Net;
using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace GluSpot.App;

/// <summary>导入歌单 (the phone's ImportPage): paste a share link of 汽水, 网易云, QQ 音乐, 酷狗 or 酷我, or a song list
/// ("歌名 - 歌手" per line), or pick a CSV / M3U / TXT file. While a link is read the services circle; then every song is
/// matched on the signed-in platforms (待处理), looked through, and stored as a GluSpot playlist.</summary>
public static class ImportPage
{
    public static Route Open() => new("import", Build);

    private static readonly string File = Path.Combine(Path.GetDirectoryName(GluSpot.Windows.AppFolders.SettingsFile)!, "imports.json");
    private static List<ImportedList>? _lists;

    /// <summary>Lists imported before songs were matched (kept by name, played from their NetEase copies).</summary>
    public static List<ImportedList> Lists
    {
        get
        {
            if (_lists is not null) return _lists;
            try { _lists = System.IO.File.Exists(File) ? JsonSerializer.Deserialize<List<ImportedList>>(System.IO.File.ReadAllText(File)) ?? [] : []; }
            catch (Exception e) { CrashLog.Write("imports", e); _lists = []; }
            return _lists;
        }
    }

    private static void Save()
    {
        try { System.IO.File.WriteAllText(File, JsonSerializer.Serialize(Lists)); }
        catch (Exception e) { CrashLog.Write("imports save", e); }
    }

    public static Route Songs(ImportedList l) =>
        new(l.Key, pane => ListPages.Songs(pane, l.Name, l.Songs.Select(s => s.ArtworkUrl).FirstOrDefault(a => a.Length > 0) ?? "",
            _ => Task.FromResult(l.Songs)));

    public static Route Session(ImportSession s) => new($"import:{s.Key}", pane => SessionPage(pane, s));

    private static string When(long ms) => DateTimeOffset.FromUnixTimeMilliseconds(ms).ToLocalTime().ToString("MM-dd HH:mm");

    private static TextBlock Heading(string text)
    {
        var t = Ui.Text(text, 20, FontWeights.Bold);
        t.Margin = new Thickness(4, 12, 0, 4);
        return t;
    }

    private static FrameworkElement Build(Pane pane)
    {
        var page = new ListScaffold(pane);
        var col = page.Column;
        var head = new StackPanel { Spacing = 2, Margin = new Thickness(4, 8, 0, 0) };
        head.Children.Add(Ui.Text("导入歌单", 34, FontWeights.Black));
        head.Children.Add(Ui.Text("粘贴汽水、网易云、QQ 音乐、酷狗、酷我的歌单分享链接，或者每行一首“歌名 - 歌手”", 13, null, Ink.Secondary, 2));
        col.Children.Add(head);

        var box = new TextBox
        {
            AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MinHeight = 120, MaxHeight = 260, CornerRadius = new CornerRadius(12),
            PlaceholderText = "https://music.163.com/playlist?id=…\n或者：\n晴天 - 周杰伦\n后来 - 刘若英",
        };
        ScrollViewer.SetVerticalScrollBarVisibility(box, ScrollBarVisibility.Auto);
        col.Children.Add(box);
        var keys = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12 };
        var read = Ui.Bordered("add", "识别", () => { }, true);
        var pick = Ui.Bordered("", "选择文件…", () => { });
        keys.Children.Add(read);
        keys.Children.Add(pick);
        col.Children.Add(keys);

        // While a link is read: the services circling.
        var orbit = new Orbit { Visibility = Visibility.Collapsed };
        var reading = Ui.Text("", 18, FontWeights.Bold);
        reading.HorizontalAlignment = HorizontalAlignment.Center;
        var reader = new StackPanel { Spacing = 4, Visibility = Visibility.Collapsed };
        reader.Children.Add(orbit);
        reader.Children.Add(reading);
        col.Children.Add(reader);
        var errors = Ui.Text("", 13, null, new SolidColorBrush(Verdict.Of(MatchState.None)), 4);
        col.Children.Add(errors);
        var pending = new StackPanel { Spacing = 6 };
        col.Children.Add(pending);
        var done = new StackPanel { Spacing = 6 };
        col.Children.Add(done);
        var foot = Ui.Text("只读取歌名等信息，不登录对方平台，也不下载对方的音频。私密歌单请先设为公开，或导出成 CSV / M3U / TXT 文件。" +
            "每首歌会在已登录的网易云、QQ 音乐里逐首比对；没找到的按歌名保留，播放时再找。", 12, null, Ink.Tertiary, 4);
        foot.Margin = new Thickness(4, 12, 0, 0);
        col.Children.Add(foot);

        void Show()
        {
            var on = ImportCenter.Reading.Length > 0;
            if (on != (reader.Visibility == Visibility.Visible))
            {
                reader.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
                if (on) Motion.FadeIn(reader, 260);
            }
            orbit.Reading = ImportCenter.Reading;
            reading.Text = on ? $"正在读取 {ImportCenter.Reading}" : "";
            errors.Text = string.Join("\n", ImportCenter.Errors);
            errors.Visibility = ImportCenter.Errors.Count == 0 ? Visibility.Collapsed : Visibility.Visible;
            pending.Children.Clear();
            if (ImportCenter.Sessions.Count > 0)
            {
                pending.Children.Add(Heading("待处理"));
                foreach (var s in ImportCenter.Sessions) pending.Children.Add(SessionRow(s));
            }
            done.Children.Clear();
            var records = ImportCenter.Records.ToList();
            if (records.Count + Lists.Count > 0) done.Children.Add(Heading("已导入"));
            foreach (var r in records) done.Children.Add(RecordRow(r));
            foreach (var l in Lists.ToList()) done.Children.Add(OldRow(l, Show));
        }
        ImportCenter.Changed += Show;
        page.Unloaded += (_, _) => ImportCenter.Changed -= Show;
        page.Loaded += (_, _) => { ImportCenter.Changed -= Show; ImportCenter.Changed += Show; Show(); };

        async void Read()
        {
            var text = box.Text ?? "";
            if (text.Trim().Length == 0) { ImportCenter.Errors.Clear(); ImportCenter.Errors.Add("先粘贴一个分享链接或歌曲列表"); Show(); return; }
            read.IsEnabled = false;
            try
            {
                var links = PlaylistImport.Links(text).Count;
                if (links > 0 || ImportCenter.Errors.Count == 0) box.Text = "";
                var s = await ImportCenter.ReadAsync(text);
                if (s is not null) App.Window?.Open(Session(s));
            }
            finally { read.IsEnabled = true; }
        }

        async void Pick()
        {
            try
            {
                var picker = new global::Windows.Storage.Pickers.FileOpenPicker();
                foreach (var ext in new[] { ".csv", ".m3u", ".m3u8", ".txt" }) picker.FileTypeFilter.Add(ext);
                if (App.Window is { } w) WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(w));
                var file = await picker.PickSingleFileAsync();
                if (file is null) return;
                var raw = await global::Windows.Storage.FileIO.ReadTextAsync(file);
                if (ImportCenter.ReadFile(file.Name, raw) is { } s) App.Window?.Open(Session(s));
            }
            catch (Exception e)
            {
                CrashLog.Write("import file", e);
                ImportCenter.Errors.Clear();
                ImportCenter.Errors.Add("这个文件读不了（需要 UTF-8 的 CSV、M3U 或 TXT）");
                Show();
            }
        }

        read.Click += (_, _) => Read();
        pick.Click += (_, _) => Pick();
        return page;
    }

    private static Grid Line(FrameworkElement art, string title, string sub, FrameworkElement? tail, Action open)
    {
        var g = new Grid { Height = 66, Padding = new Thickness(8, 0, 8, 0), CornerRadius = new CornerRadius(12), ColumnSpacing = 12, Background = new SolidColorBrush(Colors.Transparent) };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        art.VerticalAlignment = VerticalAlignment.Center;
        g.Children.Add(art);
        var words = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 2 };
        words.Children.Add(Ui.Text(title, 15, FontWeights.SemiBold));
        words.Children.Add(Ui.Text(sub, 12, null, Ink.Secondary));
        Grid.SetColumn(words, 1);
        g.Children.Add(words);
        if (tail is not null)
        {
            tail.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(tail, 2);
            g.Children.Add(tail);
        }
        Ui.Hover(g, 6);
        g.Tapped += (_, e) =>
        {
            if (e.OriginalSource is DependencyObject d && Ui.Ancestor<Button>(d) is not null) return;
            open();
        };
        return g;
    }

    private static string Status(ImportSession s) => $"{s.List.Platform} · " + s.Phase switch
    {
        "match" => $"匹配 {s.Done}/{s.Rows.Count}", "stored" => "已导入", _ => "等你确认",
    };

    private static FrameworkElement SessionRow(ImportSession s)
    {
        var sub = Ui.Text(Status(s), 12, null, Ink.Secondary);
        var tail = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        var cat = new CatLoader { Width = 34, Height = 34, Visibility = s.Phase == "match" ? Visibility.Visible : Visibility.Collapsed };
        tail.Children.Add(cat);
        tail.Children.Add(Ui.Bordered("close-circle", "", () => ImportCenter.Drop(s)));
        var g = Line(new Collage(s.Rows.Select(r => r.Art).ToList(), 52), s.List.Name, "", tail, () => App.Window?.Open(Session(s)));
        // The line under the name follows the matching.
        var words = (StackPanel)g.Children[1];
        words.Children[1] = sub;
        void Changed()
        {
            sub.Text = Status(s);
            cat.Visibility = s.Phase == "match" ? Visibility.Visible : Visibility.Collapsed;
        }
        s.Changed += Changed;
        g.Unloaded += (_, _) => s.Changed -= Changed;
        return g;
    }

    private static FrameworkElement RecordRow(ImportRecord r)
    {
        var alive = ImportCenter.Alive(r);
        var arts = Gs.Store.List(r.GsId)?.LiveSongs.Select(x => x.Art).ToList() ?? [];
        var art = new Collage(arts, 48) { Opacity = alive ? 1 : 0.4 };
        var tail = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        tail.Children.Add(Ui.Marks([ImportCenter.Code(r.Platform)]));
        tail.Children.Add(Ui.Bordered("trash-outline", "", () => ImportCenter.Forget(r)));
        return Line(art, r.Name, alive ? $"{r.Count} 首 · {When(r.At)}" : "已删除", tail, () => { if (alive) App.Window?.Open(GsListPage.Open(r.GsId)); });
    }

    private static FrameworkElement OldRow(ImportedList l, Action changed)
    {
        var art = new CoverView(l.Songs.Select(s => s.ArtworkUrl).FirstOrDefault(a => a.Length > 0) ?? "", 10, 120) { Width = 48, Height = 48 };
        var keys = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        keys.Children.Add(Ui.Bordered("play", "", () => _ = App.Playback.PlayAsync(l.Songs, 0)));
        keys.Children.Add(Ui.Bordered("trash-outline", "", () =>
        {
            Lists.RemoveAll(x => x.Key == l.Key);
            Save();
            changed();
        }));
        return Line(art, l.Name, l.Total > l.Songs.Count ? $"{l.Platform} · {l.Songs.Count} / {l.Total} 首" : $"{l.Platform} · {l.Songs.Count} 首", keys, () => App.Window?.Open(Songs(l)));
    }

    // A list being matched

    private static FrameworkElement SessionPage(Pane pane, ImportSession s)
    {
        var root = new Grid();
        var page = new ListScaffold(pane);
        root.Children.Add(page);
        var col = page.Column;
        var head = new StackPanel { Spacing = 2, Margin = new Thickness(4, 8, 0, 0) };
        head.Children.Add(Ui.Text(s.List.Name, 28, FontWeights.Bold, null, 2));
        head.Children.Add(Ui.Text($"{s.List.Platform} · {s.Rows.Count} 首", 13, null, Ink.Secondary));
        col.Children.Add(head);

        // The reel and how far it is.
        var top = new StackPanel { Spacing = 6 };
        if (s.Rows.Count > 0) top.Children.Add(new CoverReel(s, pane == Pane.Left ? 110 : 138));
        var progressText = Ui.Text("", 15, FontWeights.SemiBold);
        progressText.HorizontalAlignment = HorizontalAlignment.Center;
        var bar = new ProgressBar { Maximum = Math.Max(1, s.Rows.Count), Margin = new Thickness(48, 0, 48, 0) };
        top.Children.Add(progressText);
        top.Children.Add(bar);
        col.Children.Add(top);

        // The share of each verdict, and the filters.
        var proportion = new Grid { Height = 8, ColumnSpacing = 2 };
        col.Children.Add(proportion);
        var filters = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        var filterScroll = new ScrollViewer { Content = filters, HorizontalScrollMode = ScrollMode.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden, VerticalScrollMode = ScrollMode.Disabled };
        col.Children.Add(filterScroll);
        if (s.List.Total > s.Rows.Count) col.Children.Add(Ui.Text($"原歌单 {s.List.Total} 项，视频等读不到", 12, null, Ink.Tertiary));
        var rowsHost = new StackPanel { Spacing = 4, Margin = new Thickness(0, 0, 0, 96) };
        col.Children.Add(rowsHost);
        var empty = Ui.Text("这一类没有歌曲", 14, null, Ink.Secondary);

        var filter = "all";
        int? opened = null;
        var cards = new Dictionary<int, RowCard>();
        bool Keep(MatchRow r) => filter switch
        {
            "all" => true, "here" => r.InLibrary.Length > 0,
            _ => r.State.ToString() == filter,
        };

        // The keys at the bottom: drop it, or store it.
        var dropKey = Ui.Bordered("", "不要了", () => ImportCenter.Drop(s));
        var storeKey = Ui.Bordered("", "", () => { }, true);
        var keyRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, Padding = new Thickness(10) };
        keyRow.Children.Add(dropKey);
        keyRow.Children.Add(storeKey);
        var keys = Glass.Make(keyRow, 26);
        keys.HorizontalAlignment = HorizontalAlignment.Center;
        keys.VerticalAlignment = VerticalAlignment.Bottom;
        keys.Margin = new Thickness(0, 0, 0, 22);
        root.Children.Add(keys);
        storeKey.Click += (_, _) =>
        {
            if (!ImportCenter.Store(s)) return;
            // The songs fly into their list.
            var flight = new ImportFlight(s, open =>
            {
                var id = s.StoredId;
                ImportCenter.Drop(s);
                if (open) App.Window?.Open(GsListPage.Open(id));
            });
            root.Children.Add(flight);
            keys.Visibility = Visibility.Collapsed;
            Motion.FadeIn(flight, 260);
        };

        void Filters()
        {
            filters.Children.Clear();
            void Chip(string key, string label, int n, Brush color)
            {
                var on = filter == key;
                var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5 };
                row.Children.Add(Ui.Text(label, 13, on ? FontWeights.SemiBold : FontWeights.Normal, on ? color : Ink.Primary));
                row.Children.Add(Ui.Text(n.ToString(), 13, FontWeights.Bold, color));
                var chip = new Border
                {
                    Child = row, Padding = new Thickness(12, 7, 12, 7), CornerRadius = new CornerRadius(16),
                    Background = on && color is SolidColorBrush b ? new SolidColorBrush(Color(b.Color, 0.18)) : Ink.Fill(6),
                };
                Ui.Pressable(chip, () => { filter = key; Fill(); });
                filters.Children.Add(chip);
            }
            Chip("all", "全部", s.Rows.Count, Ink.Primary);
            Chip("here", "曲库已有", s.Rows.Count(r => r.InLibrary.Length > 0), Ink.Accent);
            foreach (var m in new[] { MatchState.Exact, MatchState.Likely, MatchState.None })
                Chip(m.ToString(), MatchRow.Label(m), s.Count(m), new SolidColorBrush(Verdict.Of(m)));
        }

        static global::Windows.UI.Color Color(global::Windows.UI.Color c, double a) => global::Windows.UI.Color.FromArgb((byte)(a * 255), c.R, c.G, c.B);

        void Proportion()
        {
            proportion.Children.Clear();
            proportion.ColumnDefinitions.Clear();
            var parts = new[] { MatchState.Exact, MatchState.Likely, MatchState.None }.Select(m => (m, n: s.Count(m))).ToList();
            var rest = s.Rows.Count - parts.Sum(p => p.n);
            foreach (var (m, n) in parts.Append((MatchState.Waiting, rest)).Where(p => p.Item2 > 0))
            {
                proportion.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(n, GridUnitType.Star) });
                var piece = new Border { CornerRadius = new CornerRadius(4), Background = m == MatchState.Waiting ? Ink.Fill(12) : new SolidColorBrush(Verdict.Of(m)) };
                Grid.SetColumn(piece, proportion.ColumnDefinitions.Count - 1);
                proportion.Children.Add(piece);
            }
        }

        void Fill()
        {
            Filters();
            rowsHost.Children.Clear();
            foreach (var r in s.Rows.Where(Keep))
            {
                if (!cards.TryGetValue(r.N, out var c))
                {
                    c = new RowCard(s, r);
                    c.Toggled += () =>
                    {
                        var was = opened;
                        opened = opened == r.N ? null : r.N;
                        if (was is { } w && cards.TryGetValue(w, out var old)) old.Open(false);
                        if (opened is not null) c.Open(true);
                    };
                    cards[r.N] = c;
                }
                rowsHost.Children.Add(c);
            }
            if (rowsHost.Children.Count == 0) rowsHost.Children.Add(empty);
        }

        var shownPhase = "";
        void Changed()
        {
            var matching = s.Phase == "match";
            progressText.Text = matching ? $"正在逐首比对  {s.Done} / {s.Rows.Count}" : s.Phase == "stored" ? "已导入" : $"比对完成 · 已匹配 {s.Count(MatchState.Exact)} · 相似 {s.Count(MatchState.Likely)} · 未找到 {s.Count(MatchState.None)}";
            bar.Value = s.Done;
            bar.Visibility = matching ? Visibility.Visible : Visibility.Collapsed;
            foreach (var c in cards.Values) c.Refresh();
            var take = s.Rows.Count(r => !r.Skip);
            storeKey.Content = s.Phase == "ready" ? $"导入 {take} 首" : "不等了，直接导入";
            storeKey.IsEnabled = take > 0 && s.Phase != "stored";
            Proportion();
            Filters();
            if (shownPhase != s.Phase && shownPhase.Length > 0 && filter != "all") Fill();
            shownPhase = s.Phase;
        }
        // Taken away (不要了, its row's remove, or done after storing): the page goes with it.
        void Gone()
        {
            if (ImportCenter.Sessions.Contains(s)) return;
            ImportCenter.Changed -= Gone;
            App.Window?.Back();
        }
        s.Changed += Changed;
        ImportCenter.Changed += Gone;
        root.Unloaded += (_, _) => { s.Changed -= Changed; ImportCenter.Changed -= Gone; };
        root.Loaded += (_, _) =>
        {
            s.Changed -= Changed;
            s.Changed += Changed;
            ImportCenter.Changed -= Gone;
            ImportCenter.Changed += Gone;
            Changed();
        };
        Fill();
        Changed();
        return root;
    }

    /// <summary>One song of the list: what it is, what was found, and (open) the other candidates and the choices.</summary>
    private sealed partial class RowCard : StackPanel
    {
        private readonly ImportSession _s;
        private readonly MatchRow _r;
        private readonly Grid _mark = new() { Width = 28, Height = 28 };
        private readonly CoverView _cover;
        private readonly StackPanel _tags = new() { Orientation = Orientation.Horizontal, Spacing = 6 };
        private readonly StackPanel _more = new() { Spacing = 8, Visibility = Visibility.Collapsed, Margin = new Thickness(64, 4, 0, 6) };
        private MatchState? _shown;
        private bool _open;

        public event Action? Toggled;

        public RowCard(ImportSession s, MatchRow r)
        {
            _s = s;
            _r = r;
            Padding = new Thickness(8, 6, 8, 6);
            CornerRadius = new CornerRadius(12);
            Background = new SolidColorBrush(Colors.Transparent);
            var top = new Grid { ColumnSpacing = 12 };
            top.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            top.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            top.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            _cover = new CoverView(r.Art, 10, 150) { Width = 52, Height = 52 };
            top.Children.Add(_cover);
            var words = new StackPanel { Spacing = 3, VerticalAlignment = VerticalAlignment.Center };
            words.Children.Add(Ui.Text(r.Track.Title, 15, FontWeights.SemiBold));
            words.Children.Add(Ui.Text(string.Join(" · ", new[] { r.Track.Artist, r.Track.Album }.Where(x => x.Length > 0)), 12, null, Ink.Secondary));
            words.Children.Add(_tags);
            Grid.SetColumn(words, 1);
            top.Children.Add(words);
            _mark.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(_mark, 2);
            top.Children.Add(_mark);
            Children.Add(top);
            Children.Add(_more);
            Ui.Hover(this, 5);
            Tapped += (_, e) =>
            {
                if (e.OriginalSource is DependencyObject d && (Ui.Ancestor<Button>(d) is not null || IsIn(d, _more))) return;
                if (_r.State is MatchState.Waiting or MatchState.Working) return;
                Toggled?.Invoke();
            };
            Refresh();
        }

        private static bool IsIn(DependencyObject d, DependencyObject host)
        {
            for (var x = d; x is not null; x = VisualTreeHelper.GetParent(x)) if (x == host) return true;
            return false;
        }

        private static Border Badge(string text, global::Windows.UI.Color c) => new()
        {
            CornerRadius = new CornerRadius(6), Padding = new Thickness(6, 2, 6, 2),
            Background = new SolidColorBrush(global::Windows.UI.Color.FromArgb(33, c.R, c.G, c.B)),
            Child = Ui.Text(text, 11, FontWeights.SemiBold, new SolidColorBrush(c)),
        };

        public void Refresh()
        {
            Opacity = _r.Skip ? 0.45 : 1;
            if (_cover.Url != _r.Art) _cover.Url = _r.Art;
            _tags.Children.Clear();
            if (_r.InLibrary.Length > 0) _tags.Children.Add(Badge($"曲库已有 · {_r.InLibrary}", Ink.Ui(Ink.AccentRgb)));
            if (_r.Pick is { } p) _tags.Children.Add(Badge($"{ImportCenter.PlatformName(p.Platform)} {p.Score}%", Verdict.Of(_r.State)));
            _tags.Visibility = _tags.Children.Count == 0 ? Visibility.Collapsed : Visibility.Visible;
            if (_shown != _r.State)
            {
                var first = _shown is null;
                _shown = _r.State;
                _mark.Children.Clear();
                switch (_r.State)
                {
                    case MatchState.Working:
                        _mark.Children.Add(new CatLoader { Width = 28, Height = 28 });
                        break;
                    case MatchState.Waiting:
                        _mark.Children.Add(new Microsoft.UI.Xaml.Shapes.Ellipse { Width = 10, Height = 10, Fill = Ink.Fill(12) });
                        break;
                    default:
                        var dot = new Border
                        {
                            Width = 24, Height = 24, CornerRadius = new CornerRadius(12), Background = new SolidColorBrush(Verdict.Of(_r.State)),
                            Child = new TextBlock
                            {
                                Text = _r.State == MatchState.Exact ? "✓" : _r.State == MatchState.Likely ? "≈" : "?", FontSize = 13, FontWeight = FontWeights.Black,
                                Foreground = Ink.White, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
                            },
                        };
                        _mark.Children.Add(dot);
                        if (!first)
                        {
                            // The verdict pops in (.appleBouncy).
                            dot.Scale = new Vector3(0.3f);
                            dot.CenterPoint = new Vector3(12, 12, 0);
                            Motion.To(dot, "Scale", Vector3.One, Motion.Bouncy);
                            Motion.FadeIn(dot, 180);
                        }
                        break;
                }
            }
            if (_open) More();
        }

        public void Open(bool on)
        {
            _open = on;
            if (on) More();
            _more.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
            if (on) Motion.Arrive(_more, 0, -8, Motion.Smooth, 200);
        }

        private void More()
        {
            _more.Children.Clear();
            var found = Ui.Text(_r.Pick is { } p ? $"→ {ImportCenter.PlatformName(p.Platform)} · {p.Song.Title} - {p.Song.Artist}" : "没有找到，导入后播放时再按歌名找", 12, null, Ink.Secondary, 2);
            _more.Children.Add(found);
            var others = _r.Options.Where(o => o != _r.Pick).ToList();
            if (others.Count > 0) _more.Children.Add(Ui.Text("换成这些", 12, null, Ink.Tertiary));
            foreach (var o in others)
            {
                var g = new Grid { ColumnSpacing = 10, Padding = new Thickness(6, 4, 6, 4), CornerRadius = new CornerRadius(10), Background = new SolidColorBrush(Colors.Transparent) };
                g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                g.Children.Add(new CoverView(o.Song.ArtworkUrl, 8, 100) { Width = 38, Height = 38 });
                var w = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
                w.Children.Add(Ui.Text(o.Song.Title, 13));
                var len = o.Song.DurationMs > 0 ? $"{o.Song.DurationMs / 60000}:{o.Song.DurationMs / 1000 % 60:00}" : "";
                w.Children.Add(Ui.Text(string.Join(" · ", new[] { o.Song.Artist, o.Song.Album, len }.Where(x => x.Length > 0)), 11, null, Ink.Secondary));
                Grid.SetColumn(w, 1);
                g.Children.Add(w);
                var tag = Badge($"{ImportCenter.PlatformName(o.Platform)} {o.Score}%", global::Windows.UI.Color.FromArgb(255, 142, 142, 147));
                tag.VerticalAlignment = VerticalAlignment.Center;
                Grid.SetColumn(tag, 2);
                g.Children.Add(tag);
                Ui.Hover(g, 6);
                Ui.Pressable(g, () => ImportCenter.Choose(_s, _r.N, o));
                _more.Children.Add(g);
            }
            var keys = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
            keys.Children.Add(Ui.Bordered("", _r.Skip ? "恢复导入" : "不导入", () => ImportCenter.SkipRow(_s, _r.N, !_r.Skip)));
            if (_r.Pick is not null) keys.Children.Add(Ui.Bordered("", "都不对", () => ImportCenter.Choose(_s, _r.N, null)));
            _more.Children.Add(keys);
        }
    }
}
