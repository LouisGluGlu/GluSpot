using GluSpot.Core.Playback;
using GluSpot.Windows;
using GluSpot.Windows.AirPlay;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace GluSpot.App;

/// <summary>输出设备 › 多设备合唱: tick this computer's outputs and the AirPlay receivers found on the network,
/// then 开始合唱. All of them play the same music together, about two seconds behind (docs/windows-airplay-group.md).</summary>
internal static class GroupDialog
{
    private sealed record Choice(GroupMember Member, CheckBox Box);

    public static async Task ShowAsync(XamlRoot root, ElementTheme theme)
    {
        var playback = App.Playback;
        var choices = new List<Choice>();
        var status = new TextBlock { TextWrapping = TextWrapping.Wrap, Opacity = 0.75, Margin = new Thickness(0, 4, 0, 0) };
        var local = new StackPanel();
        var airplay = new StackPanel();
        var rescan = new HyperlinkButton { Content = "重新查找", Padding = new Thickness(0), Margin = new Thickness(0, 2, 0, 0) };
        var note = new TextBlock
        {
            Text = "所有设备会一起晚约 2 秒出声，暂停和拖动进度也会晚约 2 秒生效。AirPlay 设备需要和这台电脑在同一网络，并允许 GluSpotAirPlay 通过 Windows 防火墙。",
            TextWrapping = TextWrapping.Wrap, Opacity = 0.6, FontSize = 12, Margin = new Thickness(0, 10, 0, 0),
        };
        var body = new StackPanel { Spacing = 2 };
        body.Children.Add(Header("这台电脑"));
        body.Children.Add(local);
        body.Children.Add(Header("AirPlay"));
        body.Children.Add(airplay);
        body.Children.Add(rescan);
        body.Children.Add(note);
        body.Children.Add(status);
        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = theme,
            Title = "多设备合唱",
            Content = new ScrollViewer { Content = body, MaxHeight = 420, Padding = new Thickness(0, 0, 12, 0) },
            PrimaryButtonText = playback.GroupActive ? "更新合唱" : "开始合唱",
            SecondaryButtonText = playback.GroupActive ? "停止合唱" : "",
            CloseButtonText = "取消",
            DefaultButton = ContentDialogButton.Primary,
            IsPrimaryButtonEnabled = false,
        };
        var current = playback.GroupMembers.Select(m => m.Id).ToHashSet();

        void Refresh()
        {
            var chosen = choices.Where(c => c.Box.IsChecked == true).Select(c => c.Member).ToList();
            var why = chosen.Count == 0 ? null : AirPlayGroup.Validate(chosen);
            dialog.IsPrimaryButtonEnabled = chosen.Count >= 2 && why is null;
            status.Text = why ?? (chosen.Count < 2 ? "选择两个或更多设备" : $"已选择 {chosen.Count} 个设备");
        }

        CheckBox Add(StackPanel into, GroupMember member, string label, bool on, bool enabled = true)
        {
            var box = new CheckBox { Content = label, IsChecked = on, IsEnabled = enabled };
            box.Checked += (_, _) => Refresh();
            box.Unchecked += (_, _) => Refresh();
            into.Children.Add(box);
            choices.Add(new Choice(member, box));
            return box;
        }

        // This computer's outputs, the one playing now ticked (as the start of a group).
        local.Children.Add(Placeholder("正在查找…"));
        try
        {
            var outputs = await PlaybackService.OutputsAsync();
            var playing = playback.OutputId.Length > 0 ? playback.OutputId
                : global::Windows.Media.Devices.MediaDevice.GetDefaultAudioRenderId(global::Windows.Media.Devices.AudioDeviceRole.Default);
            local.Children.Clear();
            foreach (var (id, name) in outputs)
            {
                if (AirPlayGroup.EndpointFromDeviceId(id) is not { } endpoint) continue;
                var member = GroupMember.Windows(endpoint, name);
                Add(local, member, name, current.Count > 0 ? current.Contains(member.Id) : string.Equals(id, playing, StringComparison.OrdinalIgnoreCase));
            }
            if (local.Children.Count == 0) local.Children.Add(Placeholder("没有可用的输出设备"));
        }
        catch (Exception e)
        {
            CrashLog.Write("group outputs", e);
            local.Children.Clear();
            local.Children.Add(Placeholder("无法读取输出设备"));
        }

        var scanning = false;
        async Task Scan()
        {
            if (scanning) return;
            scanning = true;
            rescan.IsEnabled = false;
            // Keep what is ticked across a rescan.
            var ticked = choices.Where(c => c.Member.Receiver is not null && c.Box.IsChecked == true).Select(c => c.Member.Id).ToHashSet();
            choices.RemoveAll(c => c.Member.Receiver is not null);
            airplay.Children.Clear();
            airplay.Children.Add(Placeholder("正在查找 AirPlay 设备…"));
            Refresh();
            IReadOnlyList<AirPlayReceiver> found;
            try { found = await AirPlayDiscovery.FindAsync(TimeSpan.FromSeconds(4)); }
            catch (Exception e)
            {
                CrashLog.Write("airplay discovery", e);
                found = [];
            }
            airplay.Children.Clear();
            foreach (var r in found)
            {
                var member = GroupMember.AirPlay(r);
                var label = r.Restricted ? r.Name + "（只允许主人投放）" : r.Name;
                Add(airplay, member, label, !r.Restricted && (ticked.Contains(member.Id) || current.Contains(member.Id)), enabled: !r.Restricted);
            }
            if (found.Count == 0) airplay.Children.Add(Placeholder("没有找到 AirPlay 设备"));
            rescan.IsEnabled = true;
            scanning = false;
            Refresh();
        }

        rescan.Click += async (_, _) => await Scan();
        dialog.PrimaryButtonClick += async (_, args) =>
        {
            var chosen = choices.Where(c => c.Box.IsChecked == true).Select(c => c.Member).ToList();
            var deferral = args.GetDeferral();
            dialog.IsPrimaryButtonEnabled = false;
            status.Text = "正在连接…";
            try
            {
                await playback.StartGroupAsync(chosen);
            }
            catch (Exception e)
            {
                CrashLog.Write("group start", e);
                status.Text = e.Message;
                dialog.IsPrimaryButtonEnabled = true;
                args.Cancel = true;
            }
            finally { deferral.Complete(); }
        };
        dialog.SecondaryButtonClick += (_, _) => playback.StopGroup();
        var shown = dialog.ShowAsync();
        Refresh();
        await Scan();
        await shown;
    }

    private static TextBlock Header(string text) => new()
    {
        Text = text, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Margin = new Thickness(0, 10, 0, 2),
    };

    private static TextBlock Placeholder(string text) => new() { Text = text, Opacity = 0.6, Margin = new Thickness(0, 4, 0, 4) };
}
