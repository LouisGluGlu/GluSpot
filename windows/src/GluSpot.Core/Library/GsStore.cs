using System.Collections.Immutable;

namespace GluSpot.Core.Library;

/// <summary>GluSpot's own playlists, kept in one file (GsStore in GsPlaylists.swift). "收藏" always exists.</summary>
public sealed class GsStore
{
    public const string Favorites = "favorites";
    public static string MirrorId(PlSource s) => "src:" + s.Key;

    private readonly string? _file;

    public IReadOnlyList<GsPlaylist> Lists { get; private set; } = [];

    /// <summary>After every change made here.</summary>
    public event Action? Changed;

    /// <param name="file">Where the document lives; null keeps it in memory (tests).</param>
    public GsStore(string? file)
    {
        _file = file;
        List<GsPlaylist> loaded = [];
        if (file is not null && File.Exists(file))
        {
            try { loaded = GsDocument.FromJson(File.ReadAllText(file)); }
            catch (IOException) { }
        }
        Lists = loaded.Any(l => l.Id == Favorites) ? loaded : [new GsPlaylist(Favorites, "收藏", 0, 0), .. loaded];
    }

    public IReadOnlyList<GsPlaylist> Live => Lists.Where(l => l.Alive).ToList();

    public GsPlaylist? List(string id) => Lists.FirstOrDefault(l => l.Id == id);

    public void ReplaceAll(IReadOnlyList<GsPlaylist> l, bool notify = false)
    {
        Lists = l;
        Store();
        if (notify) Changed?.Invoke();
    }

    /// <summary>Written whole each time; through a temporary file, so a crash mid-write leaves the old one.</summary>
    private void Store()
    {
        if (_file is null) return;
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(_file)!);
            var temp = _file + ".tmp";
            File.WriteAllText(temp, GsDocument.ToJson(Lists));
            File.Move(temp, _file, overwrite: true);
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }

    private void Edit(string id, Func<GsPlaylist, GsPlaylist> change) =>
        ReplaceAll(Lists.Select(p => p.Id == id ? change(p) : p).ToList(), notify: true);

    private string FreshId(string prefix)
    {
        var n = GsClock.Now();
        while (Lists.Any(l => l.Id == $"{prefix}{n}")) n++;
        return $"{prefix}{n}";
    }

    public string Create(string name)
    {
        var now = GsClock.Now();
        var id = FreshId("p");
        ReplaceAll([.. Lists, new GsPlaylist(id, string.IsNullOrWhiteSpace(name) ? "新歌单" : name.Trim(), now, now)], notify: true);
        return id;
    }

    public void Rename(string id, string name) => Edit(id, p => p with { Name = name, UpdatedAt = GsClock.Now() });

    public void Delete(string id) => Edit(id, p => p with { DeletedAt = GsClock.Now() });

    /// <summary>Undoes a delete (a later change of the list wins over the delete).</summary>
    public void Restore(string id) => Edit(id, p => p with { DeletedAt = 0, UpdatedAt = GsClock.Now() });

    /// <summary>Each of a platform's playlists is here: one list each, unless a list (deleted ones too: they stay
    /// deleted) already comes from it. Names follow the platform while the list has that one source and was not
    /// renamed here.</summary>
    public void Mirror(IReadOnlyList<PlSource> sources)
    {
        var now = GsClock.Now();
        var l = Lists.ToList();
        var changed = false;
        for (var i = 0; i < sources.Count; i++)
        {
            var src = sources[i];
            var h = l.FindIndex(p => p.Sources.Any(s => s.Key == src.Key));
            if (h < 0)
            {
                l.Add(new GsPlaylist(MirrorId(src), src.Name, now - i, 1) { Sources = [src] });
                changed = true;
                continue;
            }
            var holder = l[h];
            var old = holder.Sources.First(s => s.Key == src.Key);
            var fresh = src with { ReadAt = old.ReadAt };
            if (fresh == old) continue;
            l[h] = holder with
            {
                Name = holder.Sources.Count == 1 && holder.Name == old.Name ? src.Name : holder.Name,
                Sources = [.. holder.Sources.Select(s => s.Key == src.Key ? fresh : s)],
            };
            changed = true;
        }
        if (changed) ReplaceAll(l, notify: true);
    }

    public sealed record Pulled(IReadOnlyList<string> Added, int Gone);

    /// <summary>The song already there: the same by name, or the same one on a platform.</summary>
    private static GsSong? Match(IReadOnlyDictionary<string, GsSong> by, GsSong s)
    {
        if (by.TryGetValue(s.Key, out var x)) return x;
        var ids = s.Ids.Where(e => e.Key != "import").ToList();
        if (ids.Count == 0) return null;
        return by.Values.FirstOrDefault(o => ids.Any(e => o.Ids.TryGetValue(e.Key, out var v) && v == e.Value));
    }

    /// <summary>A source's songs as they are now, put into its list: new ones on top in its order; ones removed here
    /// stay removed. <paramref name="drop"/>: songs only this source had and no longer has go too.</summary>
    public Pulled Pull(string id, PlSource source, IReadOnlyList<GsSong> songs, bool drop)
    {
        var added = new List<string>();
        var gone = 0;
        var now = GsClock.Now();
        Edit(id, p =>
        {
            var keys = p.Songs.Select(s => s.Key).ToList();
            var by = new Dictionary<string, GsSong>();
            foreach (var s in p.Songs) by.TryAdd(s.Key, s);
            var seen = new HashSet<string>();
            for (var i = 0; i < songs.Count; i++)
            {
                var s = songs[i];
                var key = Match(by, s)?.Key ?? s.Key;
                if (!seen.Add(key)) continue;
                if (by.TryGetValue(key, out var old))
                    by[key] = old with { Ids = GsSong.Joined(old.Ids, s.Ids), From = old.From.Add(source.Key), Art = old.Art.Length == 0 ? s.Art : old.Art };
                else
                {
                    added.Add(s.Key);
                    by[key] = s with { AddedAt = now - i, DeletedAt = 0, From = [source.Key] };
                    keys.Add(key);
                }
            }
            foreach (var k in keys)
            {
                if (!by.TryGetValue(k, out var s) || !s.From.Contains(source.Key) || seen.Contains(k)) continue;
                s = s with { From = s.From.Remove(source.Key) };
                if (drop && s.From.IsEmpty && s.Alive) { gone++; s = s with { DeletedAt = Math.Max(now, s.AddedAt) }; }
                by[k] = s;
            }
            return p with
            {
                Songs = [.. keys.Where(by.ContainsKey).Select(k => by[k])],
                Sources = [.. p.Sources.Select(x => x.Key == source.Key ? x with { ReadAt = now, Count = songs.Count } : x)],
            };
        });
        return new Pulled(added, gone);
    }

    public sealed record Merged(IReadOnlyList<GsSong> Added, int Same);

    /// <summary>Pours <paramref name="from"/> into <paramref name="into"/>: every song once (by name or by its id on a
    /// platform), the sources of both, and a note of what was poured in.</summary>
    public Merged Merge(string from, string into, bool remove)
    {
        if (List(from) is not { } a) return new Merged([], 0);
        var now = GsClock.Now();
        var added = new List<GsSong>();
        var same = 0;
        Edit(into, p =>
        {
            var keys = p.Songs.Select(s => s.Key).ToList();
            var by = new Dictionary<string, GsSong>();
            foreach (var s in p.Songs) by.TryAdd(s.Key, s);
            var byId = new Dictionary<string, string>();
            foreach (var o in p.Songs) foreach (var (pf, i) in o.Ids) if (pf != "import") byId[$"{pf}:{i}"] = o.Key;
            var live = a.LiveSongs;
            for (var i = 0; i < live.Count; i++)
            {
                var s = live[i];
                var key = by.ContainsKey(s.Key) ? s.Key : s.Ids.Select(e => byId.GetValueOrDefault($"{e.Key}:{e.Value}")).FirstOrDefault(k => k is not null) ?? s.Key;
                if (by.TryGetValue(key, out var old))
                {
                    GsSong n;
                    if (!old.Alive)
                    {
                        n = old with { Ids = GsSong.Joined(old.Ids, s.Ids), AddedAt = now - i, From = old.From.Union(s.From) };
                        added.Add(n);
                    }
                    else
                    {
                        same++;
                        n = old with { Ids = GsSong.Joined(s.Ids, old.Ids), From = old.From.Union(s.From), Art = old.Art.Length == 0 ? s.Art : old.Art };
                    }
                    by[key] = n;
                }
                else
                {
                    var n = s with { AddedAt = now - i, DeletedAt = 0 };
                    by[key] = n;
                    keys.Add(key);
                    added.Add(n);
                    foreach (var (pf, id) in s.Ids) if (pf != "import") byId[$"{pf}:{id}"] = key;
                }
            }
            return p with
            {
                Songs = [.. keys.Select(k => by[k])],
                Sources = p.Sources.AddRange(a.Sources.Where(x => p.Sources.All(y => y.Key != x.Key))),
                Merges = p.Merges.AddRange(a.Merges).Add(new PlMerge(now, a.Name, [.. a.Platforms], live.Count, same)),
            };
        });
        if (remove) Delete(from);
        return new Merged(added, same);
    }

    /// <summary>Runs a change and notes what taking it back needs, seen from the one list <paramref name="id"/> it changes.</summary>
    public T Recorded<T>(UndoLog log, string kind, string id, string label, Func<T> change)
    {
        var was = Lists;
        var result = change();
        var now = Lists;
        var a = was.FirstOrDefault(p => p.Id == id);
        var b = now.FirstOrDefault(p => p.Id == id);
        var made = now.Where(n => was.All(w => w.Id != n.Id)).Select(n => n.Id).ToImmutableList();
        var deleted = was.Where(w => w.Alive && now.FirstOrDefault(n => n.Id == w.Id)?.Alive == false).Select(w => w.Id).ToImmutableList();
        var old = (a?.Songs ?? []).Select(s => s.Key).ToHashSet();
        var added = made.Contains(id) ? [] : (b?.Songs ?? []).Where(s => !old.Contains(s.Key)).Select(s => s.Key).ToImmutableList();
        var before = (a?.Songs ?? []).Where(s => b?.Songs.FirstOrDefault(x => x.Key == s.Key) is { } x && x != s).ToImmutableList();
        var step = new UndoStep(GsClock.Now(), kind, label, id)
        {
            Added = added, Before = before, Name = a?.Name == b?.Name ? null : a?.Name,
            Sources = SameList(a?.Sources, b?.Sources) ? null : a?.Sources,
            Merges = SameList(a?.Merges, b?.Merges) ? null : a?.Merges,
            Deleted = deleted, Made = made,
        };
        if (!added.IsEmpty || !before.IsEmpty || !made.IsEmpty || !deleted.IsEmpty || step.Name is not null || step.Sources is not null) log.Push(step);
        return result;
    }

    private static bool SameList<T>(IEnumerable<T>? a, IEnumerable<T>? b) => a is null ? b is null : b is not null && a.SequenceEqual(b);

    /// <summary>Takes a change back. Songs that came in are taken out; altered ones are as they were.</summary>
    public void Revert(UndoStep step)
    {
        var now = GsClock.Now();
        var lost = step.Sources is { } oldSources
            ? (List(step.ListId)?.Sources ?? []).Select(s => s.Key).Where(k => oldSources.All(o => o.Key != k)).ToHashSet()
            : [];
        var before = new Dictionary<string, GsSong>();
        foreach (var s in step.Before) before.TryAdd(s.Key, s);
        var gone = step.Added.ToHashSet();
        ReplaceAll(Lists.Select(p =>
        {
            var q = p;
            if (p.Id == step.ListId && !step.Made.Contains(p.Id))
            {
                if (step.Name is { } n) q = q with { Name = n, UpdatedAt = now };
                if (step.Sources is { } s) q = q with { Sources = s };
                if (step.Merges is { } m) q = q with { Merges = m };
                q = q with
                {
                    Songs = [.. q.Songs.Select(x =>
                    {
                        if (before.TryGetValue(x.Key, out var b)) return b;
                        // What came in with it, and what was read since from a source that goes with it.
                        if (gone.Contains(x.Key) || (!x.From.IsEmpty && x.From.IsSubsetOf(lost))) return x with { DeletedAt = Math.Max(now, x.AddedAt), From = [] };
                        return x;
                    })],
                };
            }
            if (step.Deleted.Contains(p.Id)) q = q with { DeletedAt = 0, UpdatedAt = now };
            if (step.Made.Contains(p.Id)) q = q with { DeletedAt = now + 1 };
            return q;
        }).ToList(), notify: true);
    }

    /// <summary>已删除, without what is here again (a living list with all its sources, or the same by name and nine in
    /// ten songs); of alike deleted ones only the last stays.</summary>
    public IReadOnlyList<GsPlaylist> Trash()
    {
        static HashSet<string> SongsOf(GsPlaylist l) => l.Songs.Where(s => s.AddedAt > s.DeletedAt || s.DeletedAt >= l.DeletedAt).Select(s => s.Key).ToHashSet();
        static string Stem(string s) => s.TrimEnd('0', '1', '2', '3', '4', '5', '6', '7', '8', '9');
        static bool Same(GsPlaylist a, GsPlaylist b)
        {
            if (!a.Sources.IsEmpty && a.Sources.Select(s => s.Key).ToHashSet().IsSubsetOf(b.Sources.Select(s => s.Key))) return true;
            if (Stem(a.Name) != Stem(b.Name)) return false;
            var x = SongsOf(a);
            var y = SongsOf(b);
            if (x.Count == 0 || y.Count == 0) return x.Count == 0 && y.Count == 0 && a.Name == b.Name;
            double lo = Math.Min(x.Count, y.Count), hi = Math.Max(x.Count, y.Count);
            return x.Intersect(y).Count() >= 0.9 * lo && lo >= 0.8 * hi;
        }
        var here = Lists.Where(l => l.Alive).ToList();
        var output = new List<GsPlaylist>();
        foreach (var l in Lists.Where(l => !l.Alive).OrderByDescending(l => l.DeletedAt))
            if (!here.Any(h => Same(l, h)) && !output.Any(o => Same(l, o) || Same(o, l))) output.Add(l);
        return output;
    }

    /// <summary>A name not in use: the name itself, else with 1, 2, 3… after it.</summary>
    public string FreeName(string name)
    {
        var used = Live.Select(l => l.Name).ToHashSet();
        if (!used.Contains(name)) return name;
        var n = 1;
        while (used.Contains($"{name}{n}")) n++;
        return $"{name}{n}";
    }

    /// <summary>A source's playlist as a list of its own beside the others.</summary>
    public string RestoreAsNew(PlSource src, IReadOnlyList<GsSong> songs)
    {
        var now = GsClock.Now();
        var id = FreshId("r");
        var seen = new HashSet<string>();
        var these = songs.Where(s => seen.Add(s.Key)).Select((x, i) => x with { AddedAt = now - i, DeletedAt = 0, From = [src.Key] });
        ReplaceAll([.. Lists, new GsPlaylist(id, FreeName(src.Name), now, now)
        {
            Songs = [.. these], Sources = [src with { ReadAt = now, Count = songs.Count }],
        }], notify: true);
        return id;
    }

    public sealed record SplitOff(string Id, int Taken, int Shared);

    /// <summary>Takes a source out of a merged list again: the songs only it brought leave, and its playlist is there
    /// again (the one merged away when still kept, else a new one).</summary>
    public SplitOff Split(string listId, PlSource src, IReadOnlyList<GsSong> songs)
    {
        var now = GsClock.Now();
        var keys = songs.Select(s => s.Key).ToHashSet();
        var ids = songs.SelectMany(s => s.Ids.Where(e => e.Key != "import").Select(e => $"{e.Key}:{e.Value}")).ToHashSet();
        bool InSource(GsSong s) => s.From.Contains(src.Key) || keys.Contains(s.Key) || s.Ids.Any(e => ids.Contains($"{e.Key}:{e.Value}"));
        if (List(listId) is not { } merged) return new SplitOff("", 0, 0);
        var others = merged.Sources.Where(s => s.Key != src.Key).Select(s => s.Key).ToHashSet();
        int taken = 0, shared = 0;
        Edit(listId, p => p with
        {
            Songs = [.. p.Songs.Select(s =>
            {
                if (!s.Alive || !InSource(s)) return s;
                if (s.From.Overlaps(others) || (s.From.IsEmpty && src.Url.Length == 0)) { shared++; return s with { From = s.From.Remove(src.Key) }; }
                taken++;
                return s with { DeletedAt = Math.Max(now, s.AddedAt), From = [] };
            })],
            Sources = p.Sources.RemoveAll(s => s.Key == src.Key),
            Merges = p.Merges.RemoveAll(m => m.Name == src.Name),
        });
        if (Lists.FirstOrDefault(l => l.Id != listId && !l.Alive && l.Sources.Count == 1 && l.Sources[0].Key == src.Key) is { } kept)
        {
            Restore(kept.Id);
            Pull(kept.Id, kept.Sources[0], songs, drop: false);
            return new SplitOff(kept.Id, taken, shared);
        }
        return new SplitOff(RestoreAsNew(src, songs), taken, shared);
    }

    public bool Contains(string id, GluSpot.Core.Net.Song song) =>
        List(id)?.Songs.Any(s => s.Key == GsSong.KeyOf(song.Title, song.Artist) && s.Alive) ?? false;

    /// <summary>Songs on top, in their order. Songs already there keep their place and gain ids; removed ones stay removed
    /// unless <paramref name="revive"/>. How many were new.</summary>
    public int AddAll(string id, IReadOnlyList<GsSong> songs, bool revive = false)
    {
        var fresh = 0;
        Edit(id, p =>
        {
            var keys = p.Songs.Select(s => s.Key).ToList();
            var by = new Dictionary<string, GsSong>();
            foreach (var s in p.Songs) by.TryAdd(s.Key, s);
            foreach (var s in songs)
            {
                if (!by.TryGetValue(s.Key, out var old)) { fresh++; by[s.Key] = s; keys.Add(s.Key); continue; }
                old = old with { Ids = GsSong.Joined(old.Ids, s.Ids) };
                old = revive && !old.Alive ? old with { AddedAt = s.AddedAt } : old with { From = old.From.Union(s.From) };
                by[s.Key] = old;
            }
            return p with { Songs = [.. keys.Select(k => by[k])] };
        });
        return fresh;
    }

    public void Remove(string id, string key) =>
        Edit(id, p => p with { Songs = [.. p.Songs.Select(s => s.Key == key ? s with { DeletedAt = GsClock.Now() } : s)] });

    /// <summary>Remembers ids found while matching, so the next play needs no search.</summary>
    public void RememberIds(IReadOnlyDictionary<string, IReadOnlyDictionary<string, string>> found)
    {
        if (found.Count == 0) return;
        ReplaceAll(Lists.Select(p => p with
        {
            Songs = [.. p.Songs.Select(s => found.TryGetValue(s.Key, out var f) ? s with { Ids = GsSong.Joined(s.Ids, f.ToImmutableDictionary()) } : s)],
        }).ToList(), notify: true);
    }
}
