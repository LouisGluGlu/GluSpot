import Foundation

/// NetEase word timing, then AMLL word timing, then NetEase lines, then LRCLIB.
struct LyricService: Sendable {
    let api: NeteaseApi

    func load(_ song: Song) async -> Lyrics {
        var own = Lyrics.empty
        if let raw = try? await api.lyrics(song.id) { own = Lyrics.parse(raw) }
        if own.wordTimed { return own }
        if let a = await amll(song), a.wordTimed { return a }
        if !own.lines.isEmpty { return own }
        return await lrclib(song) ?? .empty
    }

    private func get(_ url: String) async -> Data? {
        guard let u = URL(string: url) else { return nil }
        var r = URLRequest(url: u, timeoutInterval: 8)
        r.setValue("GluSpot-iOS (lyrics and artwork lookup)", forHTTPHeaderField: "User-Agent")
        guard let (d, resp) = try? await URLSession.shared.data(for: r),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return d
    }

    /// Accepted only when the database echoes the same NetEase id.
    private func amll(_ song: Song) async -> Lyrics? {
        guard let d = await get("https://api.amll.dev/v1/lyrics/get?ncmMusicId=\(song.id)"), let o = JsonText.object(d),
              o.int("status") == 200 else { return nil }
        let data = o.obj("data")
        let ids = (data["ncmMusicIds"] as? [Any] ?? []).map { "\($0)" }
        guard data.str("format") == "ttml", ids.contains(song.id) else { return nil }
        return Lyrics.parse(LyricSource(ttml: data.str("lyrics")))
    }

    /// The exact lookup only; Android's fuzzy search and scoring are not ported yet.
    private func lrclib(_ song: Song) async -> Lyrics? {
        let url = "https://lrclib.net/api/get?track_name=\(NcmClient.enc(song.title))&artist_name=\(NcmClient.enc(song.artist))&duration=\(song.durationMs / 1000)"
        guard let d = await get(url), let o = JsonText.object(d) else { return nil }
        if song.durationMs > 0, abs(Double(song.durationMs) - o.double("duration") * 1000) > 3000 { return nil }
        let synced = o.str("syncedLyrics")
        return synced.isEmpty ? nil : Lyrics.parse(LyricSource(lrc: synced))
    }
}
