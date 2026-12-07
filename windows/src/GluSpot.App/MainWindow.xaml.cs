using System.Globalization;
using System.Numerics;
using GluSpot.Core.Net;
using GluSpot.Core.Settings;
using GluSpot.Windows;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media.Imaging;
using QRCoder;
using global::Windows.Storage.Streams;
using VirtualKey = global::Windows.System.VirtualKey;

namespace GluSpot.App;

public sealed partial class MainWindow : Window
{
    private readonly DispatcherQueue _ui;
    private CancellationTokenSource? _qr;
    private string? _barArtwork;
    private readonly DispatcherQueueTimer _clock;
    private IReadOnlyList<Song> _paneSongs = [];
    private CancellationTokenSource? _paneLoad;
    private bool _themeLoading;

    public MainWindow()
    {
        InitializeComponent();
        _ui = DispatcherQueue.GetForCurrentThread();
        // Content runs under the title bar, as on the Mac: the capsules sit in the window's top strip
        // and the rest of that strip drags the window.
        ExtendsContentIntoTitleBar = true;
        SetTitleBar(DragRegion);
        AppWindow.Resize(new global::Windows.Graphics.SizeInt32(1200, 780));

        SettingsInfo.Text = AppFolders.SettingsFile;
        _themeLoading = true;
        ThemeChoice.SelectedIndex = App.Settings.Theme switch { ThemeMode.Light => 1, ThemeMode.Dark => 2, _ => 0 };
        BarLyricsSwitch.IsOn = App.Settings.GetBool(SettingKeys.BarLyrics, false);
        LoadIslandSettings();
        _themeLoading = false;
        // Closing the window while a song is loaded leaves the island (island and window are one player);
        // 退出 on the island's menu quits.
        AppWindow.Closing += (_, e) =>
        {
            if (App.Quitting || !App.Settings.IslandEnabled || App.Playback.Current is null) return;
            e.Cancel = true;
            AppWindow.Hide();
        };
        App.Playback.StateChanged += (_, _) => _ui.TryEnqueue(UpdatePlayBar);
        _clock = _ui.CreateTimer();
        _clock.Interval = TimeSpan.FromMilliseconds(500);
        _clock.Tick += (_, _) =>
        {
            var d = App.Playback.Duration;
            BarProgress.Value = d > TimeSpan.Zero ? Math.Clamp(App.Playback.Position / d, 0, 1) : 0;
            UpdateBarLine();
        };
        _clock.Start();
        Root.Loaded += async (_, _) =>
        {
            if (Environment.GetCommandLineArgs().Contains("--smoke")) await SmokeAsync();
            await RefreshAccountAsync();
        };
    }

    /// <summary>CI's walk-through: every tab, the pane, the player page and its layouts. A crash fails the run.</summary>
    private async Task SmokeAsync()
    {
        for (var i = 0; i < 4; i++) { SelectTab(i); await Task.Delay(150); }
        SelectTab(0);
        TabColumn.Width = new GridLength(44, GridUnitType.Star);
        PaneColumn.Width = new GridLength(56, GridUnitType.Star);
        Pane.Visibility = Visibility.Visible;
        await Task.Delay(200);
        ClosePane();
        OpenPlayer();
        await Task.Delay(500);
        await Player.SmokeAsync();
        AppWindow.Resize(new global::Windows.Graphics.SizeInt32(700, 700));
        await Task.Delay(300);
        Player.NextLayout();
        Player.NextLayout();
        await Task.Delay(300);
        AppWindow.Resize(new global::Windows.Graphics.SizeInt32(1200, 780));
        ClosePlayer();
        await Task.Delay(500);
        SelectTab(3);
        await Task.Delay(300);
        if (IslandWindow.Instance is { } island) await island.SmokeAsync();
        SelectTab(0);
        CrashLog.Write("smoke", "walk-through finished");
    }

    // Player page: comes down from the top of the window; Esc, the chevron or Ctrl+Shift+P closes it.

    private void OnBarTapped(object sender, TappedRoutedEventArgs e)
    {
        if (App.Playback.Current is not null) OpenPlayer();
    }

    public void OpenPlayer()
    {
        if (Player.IsOpen) return;
        Player.Translation = new Vector3(0, -(float)Root.ActualHeight, 0);
        Player.Visibility = Visibility.Visible;
        Player.Opened();
        SetTitleBar(Player.DragRegion);
        _ui.TryEnqueue(DispatcherQueuePriority.Low, () => Player.Translation = Vector3.Zero);
    }

    public void ClosePlayer()
    {
        if (!Player.IsOpen) return;
        Player.Closed();
        Player.Translation = new Vector3(0, -(float)Root.ActualHeight, 0);
        SetTitleBar(DragRegion);
        var hide = _ui.CreateTimer();
        hide.Interval = TimeSpan.FromMilliseconds(400);
        hide.IsRepeating = false;
        hide.Tick += (_, _) => { if (!Player.IsOpen) Player.Visibility = Visibility.Collapsed; };
        hide.Start();
    }

    private void OnPlayerCloseRequested(object? sender, EventArgs e) => ClosePlayer();

    // Keyboard (desktop spec section 4, Windows column).

    private void OnRootKeyDown(object sender, KeyRoutedEventArgs e)
    {
        var ctrl = Down(VirtualKey.Control);
        var shift = Down(VirtualKey.Shift);
        var alt = Down(VirtualKey.Menu);
        var typing = FocusManager.GetFocusedElement(Content.XamlRoot) is TextBox or AutoSuggestBox or PasswordBox;
        switch (e.Key)
        {
            case VirtualKey.Space when !ctrl && !alt && !typing:
                App.Playback.TogglePause();
                break;
            case VirtualKey.Right when ctrl && alt:
                App.Playback.SeekBy(TimeSpan.FromSeconds(10));
                break;
            case VirtualKey.Left when ctrl && alt:
                App.Playback.SeekBy(TimeSpan.FromSeconds(-10));
                break;
            case VirtualKey.Right when ctrl && !typing:
                _ = App.Playback.NextAsync();
                break;
            case VirtualKey.Left when ctrl && !typing:
                _ = App.Playback.PreviousAsync();
                break;
            case VirtualKey.L when ctrl && shift:
                _ = App.ToggleLikeAsync();
                break;
            case VirtualKey.P when ctrl && shift:
                if (Player.IsOpen) ClosePlayer(); else if (App.Playback.Current is not null) OpenPlayer();
                break;
            case VirtualKey.Tab when Player.IsOpen && !ctrl:
                Player.NextLayout();
                break;
            case VirtualKey.F when ctrl:
                if (Player.IsOpen) ClosePlayer();
                SelectTab(2);
                SearchBox.Focus(FocusState.Keyboard);
                break;
            case >= VirtualKey.Number1 and <= VirtualKey.Number4 when ctrl:
                if (Player.IsOpen) ClosePlayer();
                SelectTab(e.Key - VirtualKey.Number1);
                break;
            case VirtualKey.Escape:
                if (Player.IsOpen) ClosePlayer();
                else if (Pane.Visibility == Visibility.Visible) ClosePane();
                else return;
                break;
            default:
                return;
        }
        e.Handled = true;
    }

    private static bool Down(VirtualKey key) =>
        Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(key).HasFlag(global::Windows.UI.Core.CoreVirtualKeyStates.Down);

    private void SelectTab(int index)
    {
        var item = Tabs.Items[index];
        // Re-selecting the current tab returns to its top (and closes the pane).
        if (Tabs.SelectedItem == item) ClosePane();
        Tabs.SelectedItem = item;
    }

    // Two-pane: a playlist or 每日推荐 on the right.

    private async void OnPlaylistClick(object sender, ItemClickEventArgs e)
    {
        if (e.ClickedItem is not Playlist p) return;
        await OpenPaneAsync(p.Title, p.ArtworkUrl, ct => App.Netease.PlaylistTracksAsync(p.Id, ct));
    }

    private async void OnOpenDaily(object sender, RoutedEventArgs e) =>
        await OpenPaneAsync("每日推荐", "", ct => App.Netease.DailySongsAsync(ct));

    private async Task OpenPaneAsync(string title, string artwork, Func<CancellationToken, Task<IReadOnlyList<Song>>> load)
    {
        _paneLoad?.Cancel();
        var cts = _paneLoad = new CancellationTokenSource();
        TabColumn.Width = new GridLength(44, GridUnitType.Star);
        PaneColumn.Width = new GridLength(56, GridUnitType.Star);
        Pane.Visibility = Visibility.Visible;
        PaneTitle.Text = title;
        PaneInfo.Text = "";
        PaneCover.Source = Format.Cover(artwork, 240);
        PaneList.ItemsSource = null;
        PaneLoading.IsActive = true;
        try
        {
            var songs = await load(cts.Token);
            if (cts.IsCancellationRequested) return;
            _paneSongs = songs;
            PaneList.ItemsSource = songs;
            PaneInfo.Text = $"{songs.Count} 首";
            if (artwork.Length == 0 && songs.Count > 0) PaneCover.Source = Format.Cover(songs[0].ArtworkUrl, 240);
        }
        catch (OperationCanceledException) { }
        catch (NcmException ex)
        {
            ShowError(ex.Message);
        }
        finally
        {
            if (!cts.IsCancellationRequested) PaneLoading.IsActive = false;
        }
    }

    private void OnClosePane(object sender, RoutedEventArgs e) => ClosePane();

    private void ClosePane()
    {
        _paneLoad?.Cancel();
        PaneLoading.IsActive = false;
        Pane.Visibility = Visibility.Collapsed;
        TabColumn.Width = new GridLength(1, GridUnitType.Star);
        PaneColumn.Width = new GridLength(0);
    }

    private void OnPlayAll(object sender, RoutedEventArgs e)
    {
        if (_paneSongs.Count > 0) _ = App.Playback.PlayAsync(_paneSongs, 0);
    }

    // 显示歌词: the play bar's second row is the line being sung.

    private void UpdateBarLine()
    {
        var p = App.Playback;
        if (p.Current is not { } song) return;
        var lines = p.Lyrics.Lines;
        if (BarLyricsSwitch.IsOn && lines.Count > 0)
        {
            var i = p.Lyrics.IndexAt((int)p.Position.TotalMilliseconds + GluSpot.Core.Lyrics.Reading.LeadMs);
            BarArtist.Text = i >= 0 ? lines[i].Text : song.Artist;
        }
        else
        {
            BarArtist.Text = p.Trial ? $"{song.Artist} · 试听片段" : song.Artist;
        }
    }

    private void OnBarLyrics(object sender, RoutedEventArgs e)
    {
        if (_themeLoading) return;
        App.Settings.SetBool(SettingKeys.BarLyrics, BarLyricsSwitch.IsOn);
        App.Settings.Save();
        UpdateBarLine();
    }

    // Right-click on a song: the rest of what can be done with it (desktop spec section 2).

    private void OnSongRightTapped(object sender, RightTappedRoutedEventArgs e)
    {
        if (sender is not ListView list || (e.OriginalSource as FrameworkElement)?.DataContext is not Song song) return;
        var menu = new MenuFlyout();
        void Add(string text, string glyph, Action act, bool enabled = true)
        {
            var item = new MenuFlyoutItem { Text = text, Icon = new FontIcon { Glyph = glyph }, IsEnabled = enabled };
            item.Click += (_, _) => act();
            menu.Items.Add(item);
        }
        Add("播放", "\uE768", () =>
        {
            if (list.ItemsSource is IReadOnlyList<Song> songs) _ = App.Playback.PlayAsync(songs, songs.ToList().FindIndex(s => s.Id == song.Id));
        });
        Add("下一首播放", "\uE8A0", () => _ = App.Playback.PlayNextAsync(song));
        var liked = App.Liked.Contains(song.Id);
        Add(liked ? "取消喜欢" : "喜欢", liked ? "\uEA92" : "\uEB51", async () =>
        {
            try
            {
                await App.Netease.LikeAsync(song.Id, !liked);
                if (liked) App.Liked.Remove(song.Id); else App.Liked.Add(song.Id);
            }
            catch (NcmException ex) { ShowError(ex.Message); }
        }, App.Account is not null);
        menu.Items.Add(new MenuFlyoutSeparator());
        Add("搜索这位歌手", "\uE721", () =>
        {
            SelectTab(2);
            SearchBox.Text = song.Artist.Split(" / ")[0];
            _ = SearchForAsync(SearchBox.Text);
        });
        Add("复制歌名", "\uE8C8", () =>
        {
            var data = new global::Windows.ApplicationModel.DataTransfer.DataPackage();
            data.SetText($"{song.Title} - {song.Artist}");
            global::Windows.ApplicationModel.DataTransfer.Clipboard.SetContent(data);
        });
        menu.ShowAt(list, e.GetPosition(list));
        e.Handled = true;
    }

    private void OnThemeChoice(object sender, SelectionChangedEventArgs e)
    {
        if (_themeLoading) return;
        App.Settings.Theme = ThemeChoice.SelectedIndex switch { 1 => ThemeMode.Light, 2 => ThemeMode.Dark, _ => ThemeMode.System };
        App.Settings.Save();
        App.ApplyTheme();
    }

    // Tabs

    private void OnTabChanged(SelectorBar sender, SelectorBarSelectionChangedEventArgs args)
    {
        var tag = (sender.SelectedItem as SelectorBarItem)?.Tag as string;
        ClosePane();
        HomeView.Visibility = tag == "home" ? Visibility.Visible : Visibility.Collapsed;
        PlaylistsView.Visibility = tag == "playlists" ? Visibility.Visible : Visibility.Collapsed;
        SearchView.Visibility = tag == "search" ? Visibility.Visible : Visibility.Collapsed;
        MeView.Visibility = tag == "me" ? Visibility.Visible : Visibility.Collapsed;
        if (tag == "search") SearchBox.Focus(FocusState.Programmatic);
    }

    // Songs: double-click or Return plays the list from that song (desktop-spec section 2).

    private void OnSongDoubleTapped(object sender, DoubleTappedRoutedEventArgs e) => PlayFromSelection((ListView)sender);

    private void OnSongKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key == VirtualKey.Enter)
        {
            e.Handled = true;
            PlayFromSelection((ListView)sender);
        }
    }

    private void PlayFromSelection(ListView list)
    {
        if (list.SelectedIndex < 0 || list.ItemsSource is not IReadOnlyList<Song> songs) return;
        _ = App.Playback.PlayAsync(songs, list.SelectedIndex);
    }

    private async void OnSearch(AutoSuggestBox sender, AutoSuggestBoxQuerySubmittedEventArgs args) => await SearchForAsync(args.QueryText);

    private async Task SearchForAsync(string text)
    {
        var query = text.Trim();
        if (query.Length == 0) return;
        try
        {
            SearchList.ItemsSource = await App.Netease.SearchAsync(query);
            ErrorBar.IsOpen = false;
        }
        catch (NcmException e)
        {
            ShowError(e.Message);
        }
    }

    // Play bar

    private void OnPlayPause(object sender, RoutedEventArgs e) => App.Playback.TogglePause();
    private void OnNext(object sender, RoutedEventArgs e) => _ = App.Playback.NextAsync();
    private void OnPrevious(object sender, RoutedEventArgs e) => _ = App.Playback.PreviousAsync();

    private void UpdatePlayBar()
    {
        var p = App.Playback;
        var song = p.Queue.Current;
        BarTitle.Text = song?.Title ?? "未在播放";
        BarArtist.Text = song is null ? "" : p.Trial ? $"{song.Artist} · 试听片段" : song.Artist;
        PlayGlyph.Glyph = p.IsPlaying ? "\uE769" : "\uE768";
        if (song?.ArtworkUrl != _barArtwork)
        {
            _barArtwork = song?.ArtworkUrl;
            BarCover.Source = Uri.TryCreate(Art.Sized(_barArtwork ?? "", 96), UriKind.Absolute, out var art)
                ? new BitmapImage(art) { DecodePixelWidth = 68 }
                : null;
        }
        if (p.Error is { } error) ShowError(error);
    }

    // Account

    private async Task RefreshAccountAsync()
    {
        if (!App.Netease.Client.LoggedIn)
        {
            ShowSignedOut();
            return;
        }
        try
        {
            var account = await App.Netease.AccountAsync();
            if (account is null)
            {
                ShowSignedOut();
                return;
            }
            App.Account = account;
            AccountText.Text = $"网易云：{account.Nickname}";
            LoginButton.Visibility = Visibility.Collapsed;
            LogoutButton.Visibility = Visibility.Visible;
            QrFrame.Visibility = Visibility.Collapsed;
            QrStatus.Text = "";
            HomeHint.Visibility = Visibility.Collapsed;
            PlaylistsHint.Visibility = Visibility.Collapsed;
            DailyDay.Text = DateTime.Now.Day.ToString(CultureInfo.InvariantCulture);
            DailyCard.Visibility = Visibility.Visible;
            RecommendedTitle.Visibility = Visibility.Visible;
            RecommendedGrid.ItemsSource = await App.Netease.RecommendedPlaylistsAsync();
            MyPlaylistsGrid.ItemsSource = await App.Netease.PlaylistsAsync(account.UserId);
            App.Liked = await App.Netease.LikedIdsAsync(account.UserId);
        }
        catch (NcmException e)
        {
            ShowError(e.Message);
        }
        catch (Exception e)
        {
            // This runs from the Loaded handler (async void): anything escaping here ends the process
            // without a trace, so keep the window up and leave the details in crash.log.
            CrashLog.Write("account", e);
            ShowError("加载账号内容失败");
        }
    }

    private void ShowSignedOut()
    {
        AccountText.Text = "未登录网易云。未登录时多数歌曲只能播放试听片段。";
        LoginButton.Visibility = Visibility.Visible;
        LogoutButton.Visibility = Visibility.Collapsed;
        HomeHint.Visibility = Visibility.Visible;
        PlaylistsHint.Visibility = Visibility.Visible;
        DailyCard.Visibility = Visibility.Collapsed;
        RecommendedTitle.Visibility = Visibility.Collapsed;
        RecommendedGrid.ItemsSource = null;
        MyPlaylistsGrid.ItemsSource = null;
        App.Account = null;
        App.Liked = [];
    }

    private async void OnLogin(object sender, RoutedEventArgs e)
    {
        _qr?.Cancel();
        var cts = _qr = new CancellationTokenSource();
        try
        {
            var key = await App.Netease.QrKeyAsync(cts.Token);
            QrImage.Source = await QrBitmapAsync(NeteaseApi.QrUrl(key));
            QrFrame.Visibility = Visibility.Visible;
            QrStatus.Text = "用网易云音乐 App 扫码，并在手机上确认登录。";
            while (!cts.IsCancellationRequested)
            {
                await Task.Delay(2000, cts.Token);
                switch (await App.Netease.QrCheckAsync(key, cts.Token))
                {
                    case QrState.Scanned:
                        QrStatus.Text = "已扫码，请在手机上确认。";
                        break;
                    case QrState.Expired:
                        QrStatus.Text = "二维码已过期，请重新点击登录。";
                        QrFrame.Visibility = Visibility.Collapsed;
                        return;
                    case QrState.Confirmed:
                        await RefreshAccountAsync();
                        return;
                }
            }
        }
        catch (OperationCanceledException) { }
        catch (NcmException ex)
        {
            ShowError(ex.Message);
        }
    }

    private void OnLogout(object sender, RoutedEventArgs e)
    {
        _qr?.Cancel();
        App.Netease.Client.ClearSession();
        ShowSignedOut();
    }

    private static async Task<BitmapImage> QrBitmapAsync(string text)
    {
        using var generator = new QRCodeGenerator();
        using var data = generator.CreateQrCode(text, QRCodeGenerator.ECCLevel.M);
        var png = new PngByteQRCode(data).GetGraphic(8);
        using var stream = new InMemoryRandomAccessStream();
        using (var writer = new DataWriter(stream.GetOutputStreamAt(0)))
        {
            writer.WriteBytes(png);
            await writer.StoreAsync();
            await writer.FlushAsync();
        }
        var bitmap = new BitmapImage();
        await bitmap.SetSourceAsync(stream);
        return bitmap;
    }

    public void ShowError(string message)
    {
        ErrorBar.Message = message;
        ErrorBar.IsOpen = true;
    }

    // 灵动岛 settings

    private void LoadIslandSettings()
    {
        IslandSwitch.IsOn = App.Settings.IslandEnabled;
        IslandPlaceBox.Items.Clear();
        foreach (var p in new[] { IslandPlacement.Top, IslandPlacement.Free, IslandPlacement.Finder, IslandPlacement.Tasker })
            IslandPlaceBox.Items.Add(new ComboBoxItem { Content = IslandPlaceLabel(p), Tag = p });
        var current = App.Settings.IslandPlacement == IslandPlacement.Stick ? IslandPlacement.Tasker : App.Settings.IslandPlacement;
        IslandPlaceBox.SelectedIndex = current switch { IslandPlacement.Free => 1, IslandPlacement.Finder => 2, IslandPlacement.Tasker => 3, _ => 0 };
        IslandLookChoice.SelectedIndex = App.Settings.IslandAppearance == IslandAppearance.Solid ? 1 : 0;
        IslandFollowSwitch.IsOn = App.Settings.HideWithBar;
        IslandClearSwitch.IsOn = IslandWindow.Instance?.ClearBar ?? App.Settings.GetBool(SettingKeys.IslandClearBar, false);
        IslandDetectInfo.Text = IslandWindow.Instance?.Detected switch
        {
            GluSpot.Core.Island.BarTransparency.Clear => "自动检测：栏是透明的。检测只作建议，以你的选择为准。",
            GluSpot.Core.Island.BarTransparency.Translucent => "自动检测：栏是半透明的。检测只作建议，以你的选择为准。",
            GluSpot.Core.Island.BarTransparency.Solid => "自动检测：栏是不透明的。检测只作建议，以你的选择为准。",
            _ => "岛在状态栏或任务栏里时会检测栏是否透明，只作建议，以你的选择为准。",
        };
    }

    private static string IslandPlaceLabel(IslandPlacement p) => p switch
    {
        IslandPlacement.Top => "吸顶",
        IslandPlacement.Free => "自由",
        IslandPlacement.Finder => "状态栏（MyDockFinder）",
        _ => "任务栏（Windows）",
    };

    private void OnIslandToggled(object sender, RoutedEventArgs e) => SaveIslandSettings();

    private void OnIslandSetting(object sender, SelectionChangedEventArgs e) => SaveIslandSettings();

    private void SaveIslandSettings()
    {
        if (_themeLoading) return;
        App.Settings.IslandEnabled = IslandSwitch.IsOn;
        App.Settings.IslandAppearance = IslandLookChoice.SelectedIndex == 1 ? IslandAppearance.Solid : IslandAppearance.Glass;
        App.Settings.HideWithBar = IslandFollowSwitch.IsOn;
        App.Settings.Save();
        if (IslandPlaceBox.SelectedItem is ComboBoxItem { Tag: IslandPlacement p } && p != App.Settings.IslandPlacement)
            IslandWindow.Instance?.SetPlace(p);
        IslandWindow.Instance?.Refresh();
    }

    private void OnIslandClear(object sender, RoutedEventArgs e)
    {
        if (_themeLoading) return;
        if (IslandWindow.Instance is { } island) island.SetClearBar(IslandClearSwitch.IsOn);
        else { App.Settings.SetBool(SettingKeys.IslandClearBar, IslandClearSwitch.IsOn); App.Settings.Save(); }
    }
}
