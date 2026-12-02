import CoreMotion
import Foundation
import Observation
import UIKit

/// 睡眠定时 and 入睡检测, side by side (Android SleepTimer.kt).
///
/// The timer stops the music after a set time (1 min .. 6 h 41 min); it can be held and resumed, cancelled,
/// or (播完再停止) let the playing song end first. 入睡检测 is a switch of its own: while music plays with
/// the phone locked (or GluSpot in the background) and no movement on the accelerometer or gyroscope for 30
/// minutes, the music fades out and stops. iOS gives apps no light sensor, and the proximity sensor only in
/// the foreground, so the dark-room and face-down shortcuts of Android are not here. A shake during a fade
/// buys 10 more minutes (or starts the stillness again). The music keeps the app running, so this does too.
@MainActor @Observable
final class SleepTimer {
    static let maxMinutes = 401
    static let stillMs = 30 * 60_000
    private static let timerFade = 30_000, sleepFade = 60_000
    /// m/s² beyond gravity that counts as handling the phone; a deliberate shake; rad/s of turning.
    private static let moveG = 0.6 / 9.81, shakeG = 11 / 9.81, turn = 0.35

    /// off, timer, song (the time is up, the song plays to its end).
    private(set) var mode = "off"
    private(set) var endAt = 0
    private(set) var totalMs = 0
    private(set) var paused = false
    private(set) var leftMs = 0
    var finishSong = UserDefaults.standard.bool(forKey: "sleep.finish") { didSet { UserDefaults.standard.set(finishSong, forKey: "sleep.finish") } }
    private(set) var detect = false
    private(set) var stillSince = 0
    private(set) var neededMs = SleepTimer.stillMs
    /// Fading now (0..1 of the fade done), and why ("timer" or "sleep").
    private(set) var fading = 0.0
    private(set) var fadeBy = ""
    private(set) var shookAt = 0

    @ObservationIgnored private weak var player: Player?
    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var moved = 0
    @ObservationIgnored private var shakes: [Int] = []

    init() {}

    func attach(_ p: Player) {
        player = p
        if UserDefaults.standard.bool(forKey: "sleep.detect") { setDetect(true) }
    }

    /// What the player's menu row says, or "" when nothing is on.
    func label(_ now: Int = nowMs()) -> String {
        if mode == "timer" { return paused ? "已暂停" : Self.clock(endAt - now) }
        return mode == "song" ? "本首结束" : detect ? "入睡检测" : ""
    }

    static func clock(_ ms: Int) -> String {
        let s = (max(0, ms) + 999) / 1000
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%02d:%02d", s / 60, s % 60)
    }

    /// Slider position → minutes (1..401), finer at the short end.
    static func minutes(at p: Double) -> Int { min(maxMinutes, max(1, Int(1 + Double(maxMinutes - 1) * pow(min(1, max(0, p)), 2) + 1e-6))) }
    static func position(of m: Int) -> Double { (Double(m - 1) / Double(maxMinutes - 1)).squareRoot() }
    static func length(_ m: Int) -> String { m < 60 ? "\(m) 分钟" : m % 60 == 0 ? "\(m / 60) 小时" : "\(m / 60) 小时 \(m % 60) 分" }

    func start(_ minutes: Int) {
        let ms = min(Self.maxMinutes, max(1, minutes)) * 60_000
        restore()
        mode = "timer"; endAt = nowMs() + ms; totalMs = ms; paused = false; leftMs = 0; fading = 0; fadeBy = ""
        run()
    }

    func extend(_ minutes: Int) {
        guard mode == "timer" else { return start(minutes) }
        restore()
        if paused { leftMs += minutes * 60_000 } else { endAt += minutes * 60_000; fading = 0; fadeBy = "" }
        totalMs += minutes * 60_000
    }

    func pauseTimer() {
        guard mode == "timer", !paused else { return }
        restore()
        paused = true; leftMs = max(1000, endAt - nowMs()); fading = 0; fadeBy = ""
    }

    func resumeTimer() {
        guard mode == "timer", paused else { return }
        paused = false; endAt = nowMs() + leftMs
    }

    func cancel() {
        player?.stopAtEnd = false
        if fadeBy == "timer" { restore(); fading = 0; fadeBy = "" }
        mode = "off"; paused = false
        idle()
    }

    func setDetect(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: "sleep.detect")
        let now = nowMs()
        moved = now
        if !on, fadeBy == "sleep" { restore(); fading = 0; fadeBy = "" }
        detect = on; stillSince = now; neededMs = Self.stillMs
        if on { run() } else { idle() }
    }

    private func run() {
        listen()
        if loop != nil { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, self.tick() else { break }
            }
            self?.loop = nil
        }
    }

    private func idle() {
        if mode == "off", !detect { loop?.cancel(); loop = nil; motion.stopDeviceMotionUpdates() } else { listen() }
    }

    /// The phone's motion: handling it starts the stillness again; two hard jolts within a second are a shake.
    private func listen() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 0.1
        motion.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let self, let m else { return }
            let a = m.userAcceleration, r = m.rotationRate, now = nowMs()
            let g = (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot()
            if g > Self.moveG || (r.x * r.x + r.y * r.y + r.z * r.z).squareRoot() > Self.turn { self.moved = now }
            if g > Self.shakeG {
                self.shakes.removeAll { now - $0 > 1000 }
                if self.shakes.last.map({ now - $0 > 150 }) ?? true { self.shakes.append(now) }
                if self.shakes.count >= 2 { self.shakes = []; self.shook() }
            }
        }
    }

    private func shook() {
        guard fading > 0 else { return }
        let now = nowMs()
        if fadeBy == "timer" { extend(10) } else if fadeBy == "sleep" { moved = now; restore(); stillSince = now; fading = 0; fadeBy = "" }
        shookAt = now
        Haptics.confirm()
    }

    /// One step; false when nothing is left to watch.
    private func tick() -> Bool {
        guard let p = player else { return false }
        let now = nowMs()
        var fade = 0.0, by = ""
        if mode == "timer", !paused {
            let left = endAt - now
            if left <= 0 {
                // 播完再停止: the time is up, the song plays to its end, then stops.
                if finishSong, p.playing { mode = "song"; p.stopAtEnd = true } else { stop(p); return going }
            } else if !finishSong, left < Self.timerFade { fade = 1 - Double(left) / Double(Self.timerFade); by = "timer" }
        } else if mode == "song", !p.playing, !p.stopAtEnd {
            mode = "off"
            return going
        }
        if detect {
            // Only while music plays with the screen away; a look at the phone or a movement starts again.
            var since = max(stillSince, moved)
            if UIApplication.shared.applicationState == .active || !p.playing { since = now }
            stillSince = since
            neededMs = Self.stillMs
            let still = now - since
            if still >= neededMs {
                stop(p)
                stillSince = now
                return going
            }
            let f = still > neededMs - Self.sleepFade ? Double(still - (neededMs - Self.sleepFade)) / Double(Self.sleepFade) : 0
            if f > fade { fade = f; by = "sleep" }
        }
        if fade <= 0 { if fading > 0 { restore(); fading = 0; fadeBy = "" } }
        else {
            // An ear-friendly curve: most of the drop at the end.
            p.fade = Float((1 - fade) * (1 - fade))
            if abs(fading - fade) > 0.01 || fadeBy != by { fading = fade; fadeBy = by }
        }
        return going
    }

    private var going: Bool { mode != "off" || detect }

    private func restore() { player?.fade = 1 }

    private func stop(_ p: Player) {
        p.pause()
        p.stopAtEnd = false
        restore()
        if mode == "timer" || mode == "song" { mode = "off" }
        paused = false; fading = 0; fadeBy = ""
        Haptics.land()
        idle()
    }
}
