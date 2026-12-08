using GluSpot.Core.Playback;
using global::Windows.Devices.Enumeration;

namespace GluSpot.Windows.AirPlay;

/// <summary>Finds AirPlay receivers with Windows' own DNS-SD (mDNS) browser, the same adverts 6.52 read with
/// zeroconf: <c>_airplay._tcp</c> and <c>_raop._tcp</c> in <c>local</c>. No extra library, no listening socket.</summary>
public static class AirPlayDiscovery
{
    private const string DnssdProtocol = "{4526e8c1-8aac-4153-9b16-55e86ada0e54}";
    private const string HostName = "System.Devices.Dnssd.HostName";
    private const string InstanceName = "System.Devices.Dnssd.InstanceName";
    private const string Port = "System.Devices.Dnssd.PortNumber";
    private const string Text = "System.Devices.Dnssd.TextAttributes";
    private const string Addresses = "System.Devices.IpAddress";

    /// <summary>Browses for <paramref name="window"/> (adverts arrive over a few seconds) and returns what answered.</summary>
    public static async Task<IReadOnlyList<AirPlayReceiver>> FindAsync(TimeSpan window, CancellationToken cancel = default)
    {
        var found = new List<(string, AirPlayReceiver)>();
        var tasks = new[] { AirPlayGroup.AirPlayService, AirPlayGroup.RaopService }.Select(s => BrowseAsync(s, window, cancel)).ToList();
        foreach (var t in tasks)
        {
            try { found.AddRange(await t); }
            catch (Exception e) when (e is not OperationCanceledException) { }
        }
        cancel.ThrowIfCancellationRequested();
        return AirPlayGroup.Merge(found);
    }

    private static async Task<List<(string, AirPlayReceiver)>> BrowseAsync(string service, TimeSpan window, CancellationToken cancel)
    {
        var aqs = $"System.Devices.AepService.ProtocolId:=\"{DnssdProtocol}\" AND System.Devices.Dnssd.Domain:=\"local\" AND System.Devices.Dnssd.ServiceName:=\"{service}\"";
        var watcher = DeviceInformation.CreateWatcher(aqs, [HostName, InstanceName, Port, Text, Addresses], DeviceInformationKind.AssociationEndpointService);
        var seen = new Dictionary<string, DeviceInformation>();
        var gate = new object();
        watcher.Added += (_, d) => { lock (gate) seen[d.Id] = d; };
        watcher.Updated += (_, u) => { lock (gate) if (seen.TryGetValue(u.Id, out var d)) d.Update(u); };
        watcher.Removed += (_, u) => { lock (gate) seen.Remove(u.Id); };
        watcher.Start();
        try { await Task.Delay(window, cancel); }
        finally
        {
            if (watcher.Status is DeviceWatcherStatus.Started or DeviceWatcherStatus.EnumerationCompleted) watcher.Stop();
        }
        var result = new List<(string, AirPlayReceiver)>();
        List<DeviceInformation> list;
        lock (gate) list = seen.Values.ToList();
        foreach (var d in list)
        {
            var p = d.Properties;
            var name = p.TryGetValue(InstanceName, out var n) && n is string s1 && s1.Length > 0 ? s1 : d.Name;
            var port = p.TryGetValue(Port, out var pn) && pn is not null ? Convert.ToInt32(pn) : 0;
            var ips = p.TryGetValue(Addresses, out var a) && a is string[] arr ? arr : [];
            var txt = p.TryGetValue(Text, out var t) && t is string[] tx ? tx : [];
            if (AirPlayGroup.FromService(name, service, ips, port, txt) is { } r) result.Add((service, r));
        }
        return result;
    }
}
