using GluSpot.Core.Net;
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
        App.Playback.StateChanged += (_, _) => _ui.TryEnqueue(UpdatePlayBar);
        Root.Loaded += async (_, _) => await RefreshAccountAsync();
    }

    // Tabs

    private void OnTabChanged(SelectorBar sender, SelectorBarSelectionChangedEventArgs args)
    {
        var tag = (sender.SelectedItem as SelectorBarItem)?.Tag as string;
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

    private async void OnSearch(AutoSuggestBox sender, AutoSuggestBoxQuerySubmittedEventArgs args)
    {
        var query = args.QueryText.Trim();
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
        PlayGlyph.Glyph = p.IsPlaying ? "" : "";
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
            AccountText.Text = $"网易云：{account.Nickname}";
            LoginButton.Visibility = Visibility.Collapsed;
            LogoutButton.Visibility = Visibility.Visible;
            QrFrame.Visibility = Visibility.Collapsed;
            QrStatus.Text = "";
            HomeHint.Visibility = Visibility.Collapsed;
            DailyList.ItemsSource = await App.Netease.DailySongsAsync();
        }
        catch (NcmException e)
        {
            ShowError(e.Message);
        }
    }

    private void ShowSignedOut()
    {
        AccountText.Text = "未登录网易云。未登录时多数歌曲只能播放试听片段。";
        LoginButton.Visibility = Visibility.Visible;
        LogoutButton.Visibility = Visibility.Collapsed;
        HomeHint.Visibility = Visibility.Visible;
        DailyList.ItemsSource = null;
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

    private void ShowError(string message)
    {
        ErrorBar.Message = message;
        ErrorBar.IsOpen = true;
    }
}
