import ActivityKit
import UIKit

/// Keeps the lock-screen card and the Dynamic Island in step with the player (Android's widget and island).
/// Sent when the song, play / pause, the colour or the sung line changes, never more than once a second.
/// Without the widget extension (a signing tool may strip it) requests fail and nothing else changes.
@MainActor
final class LiveActivityKeeper {
    private var activity: Activity<PlayingAttributes>?
    private var sent: PlayingAttributes.ContentState?
    private var coverFor = ""
    private var cover: Data?
    private var loop: Task<Void, Never>?
    private var last = Date.distantPast

    func start(_ model: AppModel) {
        let player = model.player
        PlayingControl.run = { what in
            switch what {
            case "toggle": player.toggle()
            case "next": player.next()
            default: player.previous()
            }
        }
        // One left over from a previous run is taken over.
        activity = Activity<PlayingAttributes>.activities.first
        loop = Task { [weak self, weak model] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, let model else { return }
                await self.step(model)
            }
        }
    }

    private func step(_ model: AppModel) async {
        let p = model.player
        guard model.island, let song = p.current else { await end(); return }
        if coverFor != song.id, let art = p.artwork {
            coverFor = song.id
            cover = Self.thumb(art)
        }
        let pos = p.livePositionMs
        var line = ""
        if model.barLyrics {
            let i = p.lyrics.index(at: pos + Reading.leadMs)
            if i >= 0 { line = p.lyrics.lines[i].text }
        }
        let state = PlayingAttributes.ContentState(title: song.title, artist: song.artist, line: String(line.prefix(80)), playing: p.playing,
                                                   tint: (p.tint ?? Rgb(hex: 0x6E6E73)).hex, cover: coverFor == song.id ? cover : nil,
                                                   start: Date().addingTimeInterval(-Double(pos) / 1000), durationMs: p.durationMs, positionMs: pos)
        if let s = sent, s.title == state.title, s.artist == state.artist, s.line == state.line, s.playing == state.playing, s.tint == state.tint,
           s.cover == state.cover, s.durationMs == state.durationMs, abs(s.start.timeIntervalSince(state.start)) < 2 || !state.playing && s.positionMs / 1000 == pos / 1000 { return }
        if Date().timeIntervalSince(last) < 1 { return }
        last = Date()
        sent = state
        let content = ActivityContent(state: state, staleDate: nil)
        if let a = activity, a.activityState == .active { await a.update(content) }
        else {
            guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            activity = try? Activity.request(attributes: PlayingAttributes(), content: content)
        }
    }

    private func end() async {
        guard let a = activity else { return }
        activity = nil
        sent = nil
        await a.end(nil, dismissalPolicy: .immediate)
    }

    /// The cover small enough for the 4 KB the whole state may take.
    private static func thumb(_ i: UIImage) -> Data? {
        for side in [96.0, 72, 56] {
            let r = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
            let small = r.image { _ in i.draw(in: CGRect(x: 0, y: 0, width: side, height: side)) }
            if let d = small.jpegData(compressionQuality: 0.6), d.count < 2600 { return d }
        }
        return nil
    }
}
