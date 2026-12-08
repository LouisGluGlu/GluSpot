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
/// ("歌名 - 歌手" per line), or pick a CSV / M3U / TXT file. What was read is kept here; its songs play from their
/// NetEase copies, matched when each comes up.</summary>
public static class ImportPage
{
    public static Route Open() => new("import", Build);

    private static readonly string File = Path.Combine(Path.GetDirectoryName(GluSpot.Windows.AppFolders.SettingsFile)!, "imports.json");
    private static List<ImportedList>? _lists;

    /// <summary>The imported lists, newest first, kept between runs.</summary>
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

    private static void Keep(ImportedList list)
    {
        Lists.RemoveAll(l => l.Key == list.Key);
        Lists.Insert(0, list);
        Save();
    }

    private static void Save()
    {
        try { System.IO.File.WriteAllText(File, JsonSerializer.Serialize(Lists)); }
        catch (Exception e) { CrashLog.Write("imports save", e); }
    }

    public static Route Songs(ImportedList l) =>
        new(l.Key, pane => ListPages.Songs(pane, l.Name, l.Songs.Select(s => s.ArtworkUrl).FirstOrDefault(a => a.Length > 0) ?? "",
            _ => Task.FromResult(l.Songs)));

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
            AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MinHeight = 120, MaxHeight = 260, CornerRadius = new CornerRadius(Glass.Fluent ? 4 : 16),
            PlaceholderText = "https://music.163.com/playlist?id=…\n或者：\n晴天 - 周杰伦\n后来 - 刘若英",
        };
        ScrollViewer.SetVerticalScrollBarVisibility(box, ScrollBarVisibility.Auto);
        col.Children.Add(box);
        var status = Ui.Text("", 13, null, Ink.Secondary, 3);
        var keys = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12 };
        var read = Ui.Bordered("add", "读取", () => { }, true);
        var pick = Ui.Bordered("", "选择文件…", () => { });
        keys.Children.Add(read);
        keys.Children.Add(pick);
        col.Children.Add(keys);
        col.Children.Add(status);
        var shelf = new StackPanel { Spacing = 6 };
        col.Children.Add(shelf);

        void Shelf()
        {
            shelf.Children.Clear();
            if (Lists.Count == 0) return;
            var t = Ui.Text("已导入", 20, FontWeights.Bold);
            t.Margin = new Thickness(4, 12, 0, 4);
            shelf.Children.Add(t);
            foreach (var l in Lists.ToList()) shelf.Children.Add(Row(l, Shelf));
        }

        var busy = false;
        async void Read()
        {
            if (busy) return;
            var text = box.Text ?? "";
            var links = PlaylistImport.Links(text);
            if (links.Count == 0 && text.Trim().Length == 0) { status.Text = "先粘贴一个分享链接或歌曲列表"; return; }
            busy = true;
            read.IsEnabled = false;
            var got = new List<ImportedList>();
            var failed = new List<string>();
            try
            {
                if (links.Count > 0)
                    foreach (var url in links)
                    {
                        status.Text = $"正在读取 {PlaylistImport.Platform(url)} 的歌单…";
                        try { got.Add(await ImportSources.LinkAsync(url, App.Netease)); }
                        catch (Exception e) when (e is NcmException or HttpRequestException or TaskCanceledException)
                        {
                            failed.Add($"{PlaylistImport.Platform(url)}：{(e is NcmException ? e.Message : "网络没有回应")}");
                        }
                    }
                else
                {
                    var l = PlaylistImport.Text(text);
                    if (l.Songs.Count > 0) got.Add(l);
                }
            }
            finally
            {
                busy = false;
                read.IsEnabled = true;
            }
            Done(got, failed);
        }

        void Done(List<ImportedList> got, List<string> failed)
        {
            foreach (var l in Enumerable.Reverse(got)) Keep(l);
            var words = new List<string>();
            if (got.Count > 0) words.Add($"已导入 {string.Join("、", got.Select(l => $"《{l.Name}》{l.Songs.Count} 首"))}，播放时自动在网易云找到对应的歌");
            words.AddRange(failed);
            if (words.Count == 0) words.Add("没有读到歌曲");
            status.Text = string.Join("\n", words);
            if (got.Count > 0) box.Text = "";
            Shelf();
            Motion.FadeIn(shelf, 200);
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
                Done(PlaylistImport.File(file.Name, raw).Where(l => l.Songs.Count > 0).ToList(), []);
            }
            catch (Exception e)
            {
                CrashLog.Write("import file", e);
                status.Text = "这个文件读不了（需要 UTF-8 的 CSV、M3U 或 TXT）";
            }
        }

        read.Click += (_, _) => Read();
        pick.Click += (_, _) => Pick();
        Shelf();
        return page;
    }

    private static FrameworkElement Row(ImportedList l, Action changed)
    {
        var g = new Grid { Height = 64, Padding = new Thickness(8, 0, 8, 0), CornerRadius = new CornerRadius(Glass.Fluent ? 4 : 14), ColumnSpacing = 12, Background = new SolidColorBrush(Colors.Transparent) };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(48) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var art = l.Songs.Select(s => s.ArtworkUrl).FirstOrDefault(a => a.Length > 0) ?? "";
        g.Children.Add(new CoverView(art, 10, 120) { Width = 48, Height = 48, VerticalAlignment = VerticalAlignment.Center });
        var words = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 2 };
        words.Children.Add(Ui.Text(l.Name, 15, FontWeights.SemiBold));
        words.Children.Add(Ui.Text(l.Total > l.Songs.Count ? $"{l.Platform} · {l.Songs.Count} / {l.Total} 首" : $"{l.Platform} · {l.Songs.Count} 首", 12, null, Ink.Secondary));
        Grid.SetColumn(words, 1);
        g.Children.Add(words);
        var keys = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        keys.Children.Add(Ui.Bordered("play", "", () => _ = App.Playback.PlayAsync(l.Songs, 0)));
        keys.Children.Add(Ui.Bordered("trash-outline", "", () =>
        {
            Lists.RemoveAll(x => x.Key == l.Key);
            Save();
            changed();
        }));
        Grid.SetColumn(keys, 2);
        g.Children.Add(keys);
        Ui.Hover(g, 6);
        g.Tapped += (_, e) =>
        {
            if (e.OriginalSource is DependencyObject d && Ui.Ancestor<Button>(d) is not null) return;
            App.Window?.Open(Songs(l));
        };
        return g;
    }
}
