import XCTest
import UIKit
@testable import GluSpot

/// Ported from Android's NcmCryptoTest, LyricsTest, SeaColorsTest and SeaClimaxTest, with the same expected values.
final class CoreTests: XCTestCase {
    func testEapi() {
        XCTAssertEqual(NcmCrypto.eapi(uri: "/api/song/lyric/v1", json: #"{"id":"186016","e_r":false}"#)["params"],
            "04AE33D34A93FE3EC22DA8FA305D290AB337D0FE5F36D211DE0D338CC6AA89D0CA9EDAC952AB97471C639FF084828F50E794FD12AFDE3A6A9E486FE65854C9000E496C37995220F32432DE608B7AD34EE85185CBECD0484FCE590A1C1281495A4CB86C3C3AF02FCEBD7079FC1FC1F25F")
    }

    func testWeapi() {
        let out = NcmCrypto.weapi(#"{"type":3,"csrf_token":""}"#, secretKey: "abcdefghijklmnop")
        XCTAssertEqual(out["params"], "hF6PNHJUfpyQ63BomrD9i6sXEl/V/fqlWv5Gp/XPf1samRTRnO6XuhmaZv1dEHl2")
        XCTAssertEqual(out["encSecKey"], "d15a1683c992095d0c234c19966605c5c5964911268bbeda8cb8d08d834913e59d53b32358903a121b5fca784c1f5ae44951fd02524df58ecc98e52cc7cf8689b42c2e93ddf05b0592512d87f5960467e2f086c018849d76014d323500e30f13ef4cafbb0cf5a66731a3f1776c75ca35d0062dac70a3e33245afabcf47938487")
    }

    private func lines(yrc: String = "", lrc: String = "", translation: String = "") -> [LyricLine] {
        Lyrics.parse(LyricSource(yrc: yrc, lrc: lrc, translation: translation)).lines
    }

    func testYrcWordsKeepTheirOwnTiming() {
        let l = Lyrics.parse(LyricSource(yrc: "{\"t\":0,\"c\":[{\"tx\":\"作词: \"}]}\n[1000,2000](1000,500,0)你(1500,700,0)好(2200,800,0)啊\n[3500,1000](3500,1000,0)Hello world"))
        XCTAssertEqual(l.lines.map(\.text), ["你好啊", "Hello world"])
        XCTAssertEqual(l.lines[0].words[1].startMs, 1500)
        XCTAssertEqual(l.lines[0].endMs, 3000)
        XCTAssertEqual([l.index(at: 2000), l.index(at: 500), l.index(at: 9000)], [0, -1, 1])
    }

    func testMalformedYrcFallsBackToLrc() {
        let l = lines(yrc: "garbage", lrc: "[00:01.00]first\n[00:03.50][00:10.000]repeat\n[00:05.5]third",
                      translation: "[00:01.10]第一\n[00:05.50]第三")
        XCTAssertEqual(l.map(\.startMs), [1000, 3500, 5500, 10000])
        XCTAssertEqual(l.prefix(3).map(\.translation), ["第一", "", "第三"])
    }

    func testCreditsAreDropped() {
        XCTAssertEqual(lines(lrc: "[00:00.00]作词：A\n[00:00.50]作曲 : B\n[00:12.00]real line").map(\.text), ["real line"])
    }

    func testBackingVocal() {
        let l = lines(yrc: "[1000,3000](1000,300,0)You (1300,300,0)wanna (1600,300,0)get (1900,500,0)high (2600,800,0)(High)")
        XCTAssertEqual(l.first?.text, "You wanna get high")
        XCTAssertEqual(l.first?.aside, "High")
        XCTAssertEqual(l.first?.asideWords.map(\.startMs), [2600])
        XCTAssertEqual(l.first?.words.count, 4)
    }

    func testUntimedAside() {
        let l = lines(lrc: "[00:01.00]我在这里（我在这里）\n[00:05.00]keep () going")
        XCTAssertEqual(l.map(\.text), ["我在这里", "keep () going"])
        XCTAssertEqual(l.map(\.aside), ["我在这里", ""])
    }

    func testStandaloneBracketJoins() {
        let l = lines(yrc: "[1000,2000](1000,1000,0)And I ain't (2000,1000,0)your girlfriend\n[3100,900](3100,900,0)(Girlfriend)\n[4200,2000](4200,2000,0)But you")
        XCTAssertEqual(l.count, 2)
        XCTAssertEqual(l[0].aside, "Girlfriend")
        XCTAssertEqual([l[0].asideStartMs, l[0].asideEndMs], [3100, 4000])
    }

    func testStraddledBracket() {
        let l = lines(yrc: "[0,2000](0,1000,0)stay with (1000,1000,0)me(oh)")
        XCTAssertEqual(l.first?.text, "stay with me")
        XCTAssertEqual(l.first?.asideWords.first?.startMs, 1500)
    }

    func testChorus() throws {
        let v1 = ["walking down the empty street tonight", "every window shining like a star", "I keep the radio low and bright", "counting all the miles to where you are"]
        let pre = ["and the city hums along", "like it always knew the song"]
        let chorus = ["hold me under the neon rain", "say my name like the first time again", "we are burning in the slow lane", "hold me under the neon rain now"]
        let v2 = ["morning comes and paints the harbour gold", "seagulls arguing above the pier", "every story that we never told", "waiting in the quiet of the year"]
        let bridge = ["if the night forgets", "I will still remember it"]
        let all = v1 + pre + chorus + v2 + pre + chorus + bridge + chorus
        let song = all.enumerated().map { SeaClimax.Line(ms: $0.offset * 4000 + 2000, text: $0.element) }
        let s = try XCTUnwrap(SeaClimax.lyricSection(song, durationMs: 120_000))
        XCTAssertEqual(s.pickMs, song[6].ms)
        XCTAssertEqual(s.headMs, song[4].ms)
    }

    func testChoose() {
        let s = SeaClimax.Section(pickMs: 26_000, headMs: 18_000, endMs: 38_000, unbroken: false)
        XCTAssertEqual(SeaClimax.choose(20_000, s, durationMs: 200_000), 20_000)
        XCTAssertEqual(SeaClimax.choose(60_000, s, durationMs: 200_000), 26_000)
        XCTAssertEqual(SeaClimax.choose(50_000, nil, durationMs: 200_000), 50_000)
        XCTAssertNil(SeaClimax.choose(190_000, nil, durationMs: 200_000))
    }

    func testFillers() {
        XCTAssertEqual(SeaClimax.normal("Oh oh oh (yeah)"), "")
        XCTAssertEqual(SeaClimax.normal("Hold me (hold me)"), "holdme")
        XCTAssertEqual(SeaClimax.lyricLines([.init(ms: 0, text: "作词：某人"), .init(ms: 1, text: "real words here")]).count, 1)
    }

    /// Android's Palette leaves out near-black, near-white and skin-like colours before counting.
    func testPaletteFilter() {
        let parts: [(rgb: [UInt8], n: Int)] = [([0, 0, 0], 40), ([255, 255, 255], 30), ([200, 152, 112], 20), ([16, 64, 200], 10)]
        var px: [UInt8] = []
        for p in parts { for _ in 0..<p.n { px += p.rgb + [255] } }
        let pool = CoverPalette.swatches(px)
        XCTAssertEqual(pool, [SeaColors.Swatch(color: Rgb(r: 16.0 / 255, g: 64.0 / 255, b: 200.0 / 255), share: 1)])
    }

    /// Past sixteen colours boxes are split, and every counted pixel stays in one of them.
    func testPaletteQuantizes() {
        var px: [UInt8] = []
        for i in 0..<32 { for j in 0..<32 { px += [64, UInt8(i * 8), UInt8(j * 8), 255] } }
        let pool = CoverPalette.swatches(px)
        XCTAssertTrue(pool.count > 8 && pool.count <= 16)
        XCTAssertEqual(pool.reduce(0) { $0 + $1.share }, 1, accuracy: 1e-9)
    }

    func testPushGlowFollowsTheChange() {
        var p = SeaPlan.plain
        XCTAssertEqual(p.pushGlow(10_000), 0)
        p.changeEndMs = 10_000
        XCTAssertEqual([p.pushGlow(7_600), p.pushGlow(10_700)], [0, 0])
        XCTAssertTrue(stride(from: 7_800, to: 10_000, by: 20).allSatisfy { (0...1).contains(p.pushGlow($0)) })
        XCTAssertTrue(p.pushGlow(9_000) > 0.2)
    }

    /// Android's LyricView constants: row opacity, the pieces of untimed lines, the highlight wave's ends.
    func testReading() {
        XCTAssertEqual([0, 1, 2, 3, 9].map { Reading.alpha(active: $0 == 0, distance: $0) }, [1, 0.25, 0.175, 0.10, 0.10])
        XCTAssertEqual(Reading.pieces("hi 你好").map(\.text), ["hi", "你", "好"])
        XCTAssertEqual(Reading.glyph(0, 0, 5), Reading.GlyphFrame(scale: 1, lift: 0, read: 0, glow: 0))
        XCTAssertEqual(Reading.glyph(1, 4, 5), Reading.GlyphFrame(scale: 1, lift: 1, read: 1, glow: 0))
    }

    func testAccentStandsOutFromThePage() {
        for dark in [true, false] {
            let base = dark ? Ambient.darkBase : Ambient.lightBase
            for hue in stride(from: 0.0, to: 360, by: 30) {
                XCTAssertTrue(SeaColors.contrast(Tint.accent(.hsv(hue, 0.8, 0.6), base: base, dark: dark), base) >= 2.99)
            }
        }
    }

    /// GlyphFrameTest: values from the desktop's sparse_glyph_frame.
    func testGlyphFrameMatchesDesktop() {
        let rows: [(Double, Int, Int, Double, Double, Double, Double)] = [
            (0.3, 1, 5, 1.0257, 1.981325 / 5.2, 1, 0.3084), (0.5, 2, 5, 1.0375, 2.6 / 5.2, 1, 0.45),
            (0.62, 4, 5, 1.006705, 1.359718 / 5.2, 1, 0.080458), (0.9, 0, 3, 1, 1, 1, 0), (0.25, 3, 7, 1, 0.0377 / 5.2, 0.5, 0)]
        for (p, i, n, scale, lift, read, glow) in rows {
            let f = Reading.glyph(p, i, n)
            for (a, b) in [(f.scale, scale), (f.lift, lift), (f.read, read), (f.glow, glow)] { XCTAssertEqual(a, b, accuracy: 1e-4) }
        }
    }

    /// The bars never fold from a wavering finger, and fold or open whole once a steady one has gone far enough:
    /// they never rest half way.
    @MainActor func testBarsFold() {
        let t = Bars(reach: 36)
        for _ in 0..<50 { t.scrolled(10, atEnd: false); t.scrolled(-10, atEnd: false) }
        XCTAssertEqual(t.fold, 0)
        for _ in 0..<3 { t.scrolled(10, atEnd: false) }
        XCTAssertEqual(t.fold, 0, "short of the reach: unchanged")
        t.scrolled(10, atEnd: false)
        XCTAssertEqual(t.fold, 1, "past the reach: folded whole")
        for _ in 0..<20 { t.scrolled(10, atEnd: false) }
        XCTAssertEqual(t.fold, 1)
        t.scrolled(-10, atEnd: false)
        XCTAssertEqual(t.fold, 1)
        // A finger that stops half way leaves the bars where they were.
        t.scrolled(-20, atEnd: false)
        t.rest(atTop: false, atEnd: false)
        XCTAssertEqual(t.fold, 1)
        for _ in 0..<4 { t.scrolled(-10, atEnd: false) }
        XCTAssertEqual(t.fold, 0, "back up past the reach: open whole")
        for _ in 0..<20 { t.scrolled(10, atEnd: true) }
        XCTAssertEqual(t.fold, 0, "the end of the page does not fold")
        for _ in 0..<4 { t.scrolled(10, atEnd: false) }
        t.rest(atTop: true, atEnd: false)
        XCTAssertEqual(t.fold, 0, "at the top: open")
    }

    /// A gap between timed words, wherever it sits and whatever space it is, parts the words
    /// (NetEase's yrc for "Liberian Girl" spaces with U+00A0, which glued the line together).
    func testWordGapsOfAnyKind() {
        let nbsp = Lyrics.parseYrc("[125030,1770](125030,150,0)With\u{A0}(125180,180,0)two\u{A0}(125360,510,0)lovers\u{A0}(125870,120,0)in\u{A0}(125990,90,0)a\u{A0}(126080,720,0)scene")
        let u = Reading.units(nbsp[0].words)
        XCTAssertEqual(u.map(\.text), ["With", "two", "lovers", "in", "a", "scene"])
        XCTAssertEqual(u.map(\.spaceAfter), [true, true, true, true, true, false])
        let leading = [LyricWord(text: "With", startMs: 0, durationMs: 100), LyricWord(text: " two", startMs: 100, durationMs: 100),
                       LyricWord(text: " ", startMs: 200, durationMs: 10), LyricWord(text: "lovers", startMs: 210, durationMs: 100),
                       LyricWord(text: "in\u{3000}", startMs: 310, durationMs: 100), LyricWord(text: "a", startMs: 410, durationMs: 100)]
        XCTAssertEqual(Reading.units(leading).map(\.text), ["With", "two", "lovers", "in", "a"])
        XCTAssertEqual(Reading.units(leading).map(\.spaceAfter), [true, true, false, true, false])
        XCTAssertEqual(Reading.pieces("With\u{A0}two lovers").map(\.text), ["With", "two", "lovers"])
    }

    /// An inline aside is spread over its whole window; a separately timed one keeps its word clock.
    func testAsideUnits() {
        let inline = LyricLine(startMs: 0, endMs: 1000, text: "a", words: [], aside: "hold me tight")
        let u = Reading.asideUnits(inline, (start: 100, end: 1100))
        XCTAssertEqual(u.map(\.text), ["hold", "me", "tight"])
        XCTAssertEqual([u[0].startMs, u[2].startMs + u[2].durationMs], [100, 1100])
        var timed = inline
        timed.asideStartMs = 500
        timed.asideEndMs = 900
        timed.asideWords = [LyricWord(text: "hold ", startMs: 500, durationMs: 400)]
        XCTAssertEqual(Reading.asideUnits(timed, (start: 500, end: 900)).map(\.startMs), [500])
        XCTAssertTrue(Reading.asideLive(timed, nil, 900 + Reading.dissolveMs))
        XCTAssertTrue(!Reading.asideLive(timed, nil, 900 + Reading.dissolveMs + 500))
    }

    func testBlocksPack() {
        // Two halves side by side, then a full row under them, then one that fits nowhere higher.
        let p = BlockPacking.place([.init(w: 2, height: 200), .init(w: 2, height: 100), .init(w: 2, height: 80), .init(w: 4, height: 50)], cols: 4, gap: 10)
        XCTAssertEqual(p.spots.map(\.col), [0, 2, 2, 0])
        XCTAssertEqual(p.spots.map(\.top), [0, 0, 110, 210])
        XCTAssertEqual(p.height, 260)
        // A pulled block stays in its column.
        XCTAssertEqual(BlockPacking.place([.init(w: 1, height: 10, column: 3)], cols: 4, gap: 0).spots[0].col, 3)
    }

    func testPulledCornerCommits() {
        XCTAssertEqual([2.2, 2.31, 3.4].map { BlockPacking.next(2, $0) }, [2, 3, 4])
        XCTAssertEqual([1.3, 1.2].map { BlockPacking.next(2, $0) }, [2, 1])
        let s = BlockPacking.nearest(1, 3, cols: 4, current: (w: 1, h: 2))
        // Android's cost: 1x2 (one short, and the size it has) is 11, 2x3 is 10.
        XCTAssertEqual([s.w, s.h], [2, 3])
        // Wider grids offer every width, up to four rows tall.
        let t = BlockPacking.nearest(5, 6, cols: 6, current: (w: 4, h: 2))
        XCTAssertEqual([t.w, t.h], [5, 4])
    }

    func testStackPose() {
        XCTAssertEqual(StackPose(0), StackPose(-0.0))
        XCTAssertEqual(StackPose(1).x, 0.56, accuracy: 1e-9)
        XCTAssertEqual(StackPose(-2).turn, 52, accuracy: 1e-9)
        XCTAssertTrue(StackPose(3).x - StackPose(2).x < StackPose(2).x - StackPose(1).x)
    }

    // MARK: FLAC

    /// A fixed-blocksize frame header (4096 samples, rate and depth from STREAMINFO) with its checksum.
    private func flacFrame(_ number: Int) -> [UInt8] {
        var b: [UInt8] = [0xFF, 0xF8, 0xC0, 0x10]
        if number < 0x80 { b.append(UInt8(number)) } else { b += [0xC0 | UInt8(number >> 6), 0x80 | UInt8(number & 63)] }
        var c: UInt8 = 0
        for x in b { c ^= x; for _ in 0..<8 { c = c & 128 != 0 ? (c << 1) ^ 7 : c << 1 } }
        return b + [c]
    }

    /// 1000 frames of uneven size at 44100 Hz, with bytes inside that look like frames but are not.
    private func flacFile() -> Data {
        var info: [UInt8] = [0x10, 0, 0x10, 0] + [UInt8](repeating: 0, count: 6) + [0x0A, 0xC4, 0x42, 0xF0]
        let samples = 1000 * 4096
        info += (0..<4).map { UInt8(samples >> (24 - 8 * $0) & 255) } + [UInt8](repeating: 7, count: 16)
        var out = Array("fLaC".utf8) + [0, 0, 0, 34] + info + [0x84, 0, 0, 4, 1, 2, 3, 4]
        for i in 0..<1000 {
            out += flacFrame(i)
            out += [UInt8](repeating: 0x55, count: 300 + (i * 37) % 900) + [0xFF, 0xF8, 0xC0, 0x10, 0x05, 0x00]
        }
        return Data(out)
    }

    func testFlacInfoAndPrefix() throws {
        let file = flacFile()
        let i = try XCTUnwrap(Flac.info(file.prefix(4096), length: file.count))
        XCTAssertEqual([i.rate, i.block, i.samples, i.audioStart], [44100, 4096, 4_096_000, 50])
        let p = Flac.prefix(i, from: .init(offset: 50, sample: 4096 * 250))
        let again = try XCTUnwrap(Flac.info(p + Data(count: 64), length: 1000))
        XCTAssertEqual(again.samples, 4096 * 750)
        XCTAssertNil(Flac.info(Data("ID3 not a flac, but long enough to look at anyway".utf8), length: 1000))
    }

    func testFlacLocatesTheFrame() async throws {
        let file = flacFile()
        let i = try XCTUnwrap(Flac.info(file.prefix(4096), length: file.count))
        for target in [0, 4095, 4096, 1_000_000, 2_222_222, 4_095_999] {
            var read = 0
            let f = try await Flac.locate(target, i, window: 8192) { at, n in read += 1; return file.subdata(in: at..<(at + n)) }
            XCTAssertEqual(f?.sample, target / 4096 * 4096)
            XCTAssertTrue(read <= 8)
        }
    }

    @MainActor func testPlayHistory() {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let defaults = UserDefaults(suiteName: "test-" + UUID().uuidString)!
        let h = PlayHistory(file: file, defaults: defaults)
        func song(_ id: String) -> Song { Song(id: id, title: id, artist: "", album: "", artworkUrl: "", durationMs: 0, playable: nil) }
        for id in ["1", "2", "1"] { h.record(song(id)) }
        XCTAssertEqual(h.entries.map(\.song.id), ["1", "2"])
        XCTAssertEqual(h.entries.map(\.count), [2, 1])
        for _ in 0..<8 { h.heard(250, "123") }
        XCTAssertEqual(h.listenMs, ["netease": 2000])
        XCTAssertEqual(["qq:x", "12", "gs-1"].map { PlayHistory.platform($0) }, ["qq", "netease", "other"])
    }

    // MARK: ported from Android's QrcTest, TrackMatchTest, QqMusicTest and BiliMatchTest (now SourceMatch)

    func testQrcDecryptsWhatTheDesktopDecrypts() throws {
        let hex = "C90DB2E3F6940A43538B45865EB6753863C981F936A71A093B450246D48B65F00E18C3F4862A65A894F936992C633D0FF4D53DAD7B0E16CCECDAD4369797CD4C825FAE98805C9369"
        let text = try Qrc.decrypt(hex)
        XCTAssertEqual(text, "<Lyric_1 LyricType=\"1\" LyricContent=\"[1000,2000]你(1000,500)好(1500,1500)\n\"/>")
        let lines = Lyrics.parseQrc(text)
        XCTAssertEqual(lines.map(\.text), ["你好"])
        XCTAssertEqual(lines.first?.words.last?.startMs, 1500)
        // Cut short, or not a QRC at all: refused, never half a lyric.
        XCTAssertNil(try? Qrc.decrypt(String(hex.dropLast(16))))
        XCTAssertNil(try? Qrc.decrypt("00112233445566778899AABBCCDDEEFF"))
        XCTAssertNil(try? Qrc.decrypt("xyz"))
    }

    func testTrackMatch() {
        func s(_ t: String, _ a: String, _ ms: Int, _ t2: String, _ a2: String, _ ms2: Int) -> Int { TrackMatch.score(t, a, ms, t2, a2, ms2) }
        XCTAssertTrue(s("晴天", "周杰伦", 269_000, "晴天", "周杰伦", 269_500) >= 98)
        XCTAssertTrue(s("Hello, World (feat. B)", "A / B", 200_000, "Hello World", "A", 201_000) >= TrackMatch.exact)
        XCTAssertTrue(s("月光（轻音乐）", "蔡遇夏", 116_000, "月光", "蔡遇夏", 0) >= TrackMatch.likely)
        XCTAssertTrue(s("晴天", "周杰伦", 269_000, "晴天 (Live)", "周杰伦", 268_000) < TrackMatch.exact)
        XCTAssertEqual(s("晴天", "周杰伦", 269_000, "晴天", "某某某", 269_000), 0)
        XCTAssertEqual(s("晴天", "周杰伦", 269_000, "晴天", "周杰伦", 420_000), 0)
        XCTAssertEqual(s("夜曲", "周杰伦", 226_000, "七里香", "周杰伦", 226_000), 0)
        XCTAssertTrue(s("Alive", "Sia", 263_000, "Alive", "Sia", 263_000) >= 98)
    }

    func testQqSong() throws {
        let item = #"{"id":102065756,"mid":"001Qu4I30eVFYb","name":"晴天","interval":269,"file":{"media_mid":"0039MnYb0qxYhV"},"singer":[{"name":"周杰伦"}],"album":{"mid":"000MkMni19ClKG","name":"叶惠美"}}"#
        let song = try XCTUnwrap(QqSong.song(try XCTUnwrap(JsonText.object(Data(item.utf8)))))
        XCTAssertEqual(song.id, "qq:001Qu4I30eVFYb:0039MnYb0qxYhV:102065756")
        XCTAssertEqual(song.artist, "周杰伦")
        XCTAssertEqual(song.durationMs, 269_000)
        XCTAssertEqual(QqSong.mids(song.id)?.mid, "001Qu4I30eVFYb")
        XCTAssertEqual(QqSong.mids(song.id)?.media, "0039MnYb0qxYhV")
        XCTAssertEqual(QqSong.number(song.id), "102065756")
        XCTAssertEqual(NcmCrypto.md5Hex("abc"), "900150983cd24fb0d6963f7d28e17f72")
    }

    func testSourceMatch() {
        let sunny = SourceMatch.Song(title: "晴天", artist: "周杰伦", durationMs: 269_000)
        func v(_ id: String, _ t: String, _ a: String, _ ms: Int, _ plays: Int, _ c: String) -> SourceMatch.Candidate { .init(id: id, title: t, artist: a, durationMs: ms, plays: plays, category: c) }
        let found = [v("BV1BZbSzZEGT", "【𝐇𝐢-𝐑𝐞𝐬无损音质】｜《晴天》- 周杰伦 -‘故事的小黄花’", "VV音乐局", 270_000, 3_595_167, "音乐综合"),
                     v("BV1d4411N7zD", "【4K修复】周杰伦 - 晴天MV 2160P修复版", "zyl2012_音乐无限", 317_000, 17_755_047, "MV"),
                     v("BV1nnWFzGEJQ", "周杰伦——《晴天》", "寻意zzzz", 267_000, 536_149, "音乐综合"),
                     v("BV1k1Gcz9ETR", "【4K Hi-Res】晴天-周杰伦", "如歌如梦", 270_000, 1_302_830, "音乐综合"),
                     v("BVpiano", "《晴天》周杰伦-钢琴教程（4/5级）", "梦露piano", 0, 35_762, "")]
        // The rules BiliMatch had, unchanged for upload-style providers.
        XCTAssertEqual(SourceMatch.best(sunny, found)?.id, "BV1BZbSzZEGT")
        XCTAssertTrue(SourceMatch.score(sunny, found[1]) < SourceMatch.accept)
        XCTAssertTrue(SourceMatch.score(sunny, found[4]) < SourceMatch.accept)
        XCTAssertNil(SourceMatch.best(sunny, [v("BVc", "晴天 周杰伦 翻唱 女声版", "someone", 268_000, 900_000, "翻唱")]))
        XCTAssertNil(SourceMatch.best(sunny, [v("BVx", "晴天（完整版）", "某歌手", 269_000, 2_000_000, "音乐综合")]))
        XCTAssertEqual(SourceMatch.score(sunny, v("BVo", "周杰伦 - 稻香", "周杰伦", 223_000, 9_000_000, "音乐综合")), -.infinity)
        // Structured answers (a Subsonic server): the artist field counts, a plain title is enough.
        XCTAssertEqual(SourceMatch.best(sunny, [v("s1", "晴天", "周杰倫", 269_500, 0, ""), v("s2", "晴天", "某翻唱", 269_000, 0, "")])?.id, "s1")
        XCTAssertGreaterThanOrEqual(SourceMatch.score(SourceMatch.Song(title: "Hey Jude", artist: "The Beatles", durationMs: 0), v("x", "Hey Jude (Remastered 2015)", "The Beatles", 431_000, 0, "")), SourceMatch.accept)
        // Order: the quality asked for, then the score, then the user's order.
        let wanted = 2
        XCTAssertTrue(SourceMatch.prefer(.init(quality: 2, score: 75, order: 1), .init(quality: 1, score: 99, order: 0), wanted: wanted))
        XCTAssertTrue(SourceMatch.prefer(.init(quality: 1, score: 75, order: 1), .init(quality: 0, score: 99, order: 0), wanted: wanted))
        XCTAssertTrue(SourceMatch.prefer(.init(quality: 3, score: 90, order: 1), .init(quality: 2, score: 80, order: 0), wanted: wanted))
        XCTAssertTrue(SourceMatch.prefer(.init(quality: 2, score: 80, order: 0), .init(quality: 3, score: 80, order: 1), wanted: wanted))
    }

    static let manifestHead = """
    /* @gluspot-provider
    {
      "apiVersion": 1,
      "id": "test-src",           // a comment
      "name": "测试音源",
      "hosts": ["api.example.com", "192.168.1.20:4533"],
      "capabilities": ["search", "resolve"],
      "qualities": ["lossless", "standard", "dolby"]
    }
    */

    """

    func testBundledQuickJsLicense() throws {
        let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let shipped = try Data(contentsOf: here.appending(path: "../GluSpot/App/Licenses/QuickJS-ng-LICENSE.txt"))
        XCTAssertEqual(shipped, try Data(contentsOf: here.appending(path: "../../third_party/quickjs-ng/LICENSE")), "the app's copy must match the vendored license")
        XCTAssertNotNil(Bundle.main.url(forResource: "QuickJS-ng-LICENSE", withExtension: "txt"))
    }

    func testProviderManifest() throws {
        let m = try ProviderManifest.parse(Self.manifestHead + "export function search() { return [] }")
        XCTAssertEqual(m.id, "test-src")
        XCTAssertEqual(m.qualities, ["lossless", "standard"])
        XCTAssertEqual(m.login, "none")
        XCTAssertTrue(m.allows(URL(string: "https://api.example.com/rest?x=1")!))
        XCTAssertFalse(m.allows(URL(string: "http://api.example.com/rest")!), "http only on the local network")
        XCTAssertFalse(m.allows(URL(string: "https://evil.example.com/")!))
        XCTAssertFalse(m.allows(URL(string: "https://api.example.com.evil.net/")!))
        XCTAssertTrue(m.allows(URL(string: "http://192.168.1.20:4533/rest")!))
        XCTAssertFalse(m.allows(URL(string: "http://192.168.1.20:8080/rest")!), "the declared port only")
        XCTAssertTrue(ProviderManifest.isLocal("10.0.0.2"))
        XCTAssertTrue(ProviderManifest.isLocal("nas.local"))
        XCTAssertFalse(ProviderManifest.isLocal("172.32.0.1"))
        XCTAssertFalse(ProviderManifest.isLocal("8.8.8.8"))
        XCTAssertThrowsError(try ProviderManifest.parse("export function search() {}"))
        XCTAssertThrowsError(try ProviderManifest.parse(Self.manifestHead.replacingOccurrences(of: "test-src", with: "Bad ID")))
        XCTAssertThrowsError(try ProviderManifest.parse(Self.manifestHead.replacingOccurrences(of: "\"apiVersion\": 1", with: "\"apiVersion\": 2")))
        XCTAssertEqual(ProviderHost.clean("GET https://a.example/x?token=secret ok"), "GET https://a.example/x?… ok")
        let stream = try ProviderStore.stream(["url": "https://cdn.example.net/a.flac", "quality": "lossless", "format": "FLAC", "headers": ["Referer": "x"]], m)
        XCTAssertEqual(stream.level, "lossless")
        XCTAssertEqual(stream.mime, "audio/flac")
        XCTAssertEqual(stream.headers["Referer"], "x")
        XCTAssertThrowsError(try ProviderStore.stream(["url": "http://cdn.example.net/a.mp3"], m))
        XCTAssertEqual(ProviderStore.providerQuality("jymaster"), "hires")
        XCTAssertEqual(ProviderStore.providerQuality("higher"), "standard")
    }

    private func engine(_ body: String) throws -> ProviderEngine { try load(Self.manifestHead + body) }

    private func load(_ source: String) throws -> ProviderEngine {
        let m = try ProviderManifest.parse(source)
        return try ProviderEngine(source: source, manifest: m, host: ProviderHost(manifest: m, log: { _ in }))
    }

    /// docs/providers/conformance: the scripts every platform's tests run, with the same expectations.
    private func conformance(_ name: String) throws -> ProviderEngine {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../docs/providers/conformance/\(name)")
        return try load(String(contentsOf: url, encoding: .utf8))
    }

    private func outcome(_ e: ProviderEngine, _ f: String = "search", _ arg: Any = ["title": "晴天"], seconds: Double = 3) async -> Result<Any, Error> {
        do { return .success(try await e.call(f, .init(value: arg), seconds: seconds).value) } catch { return .failure(error) }
    }

    func testProviderSandbox() async throws {
        let e = try conformance("sandbox.js")
        let found = try await e.call("search", .init(value: ["title": "晴天"]), seconds: 3).value as? [[String: Any]]
        XCTAssertEqual(found?.first?["title"] as? String, "晴天")
        XCTAssertEqual(found?.first?["artist"] as? String, "900150983cd24fb0d6963f7d28e17f72")
        let r = try await e.call("resolve", .init(value: ["id": "7", "quality": "lossless"]), seconds: 3).value as? [String: Any]
        XCTAssertEqual(r?["url"] as? String, "https://x.example/7")
        for f in ["evil", "ctor", "dyn", "out"] {
            if case .success(let v) = await outcome(e, f) { XCTFail("\(f) should fail, got \(v)") }
        }
        if case .failure(let why) = await outcome(e, "out") { XCTAssertTrue(why.localizedDescription.contains("清单没有声明"), why.localizedDescription) }
        let started = Date()
        if case .success = await outcome(e, "spin", seconds: 1) { XCTFail("an endless loop must be stopped") }
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
        if case .success = await outcome(e, "hog", seconds: 5) { XCTFail("memory must be limited") }
        let frozen = try await e.call("frozen", .init(value: NSNull()), seconds: 3).value as? String
        XCTAssertEqual(frozen, "function")
        let globals = try await e.call("globals", .init(value: NSNull()), seconds: 3).value as? String
        XCTAssertEqual(globals, "undefined,undefined,undefined,undefined,undefined")
        // Still usable after all that.
        let again = try await e.call("search", .init(value: ["title": "a"]), seconds: 3).value as? [Any]
        XCTAssertNotNil(again)
        XCTAssertThrowsError(try engine("export function search( {"))
    }

    /// The example Subsonic provider end to end, against a local test server on 127.0.0.1:4533 (skipped
    /// when none runs): add, sign in, 音源智能匹配, quality order, and a stream that really plays bytes.
    @MainActor func testSubsonicExample() async throws {
        let ping = URLRequest(url: URL(string: "http://127.0.0.1:4533/seen")!, timeoutInterval: 0.5)
        let up = (try? await URLSession.shared.data(for: ping)) != nil
        try XCTSkipUnless(up, "no test Subsonic server on 127.0.0.1:4533")
        let folder = FileManager.default.temporaryDirectory.appending(path: "providers-\(UUID().uuidString)")
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../docs/providers/subsonic.js")
        let source = try String(contentsOf: script, encoding: .utf8).replacingOccurrences(of: "192.168.1.20:4533", with: "127.0.0.1:4533")
        let store = ProviderStore(folder: folder)
        let (wasOn, wasOk) = (store.smartMatch, store.consented)
        defer { store.remove("subsonic"); store.smartMatch = wasOn; store.consented = wasOk; try? FileManager.default.removeItem(at: folder) }
        store.consented = false
        store.smartMatch = false
        _ = try await store.save(source, origin: "test")
        XCTAssertEqual(store.entries.map(\.id), ["subsonic"])
        let bad = try await store.login("subsonic", ["fields": ["server": "http://127.0.0.1:4533", "username": "me", "password": "wrong"]])
        XCTAssertNotEqual(bad["state"] as? String, "done")
        let r = try await store.login("subsonic", ["fields": ["server": "http://127.0.0.1:4533", "username": "me", "password": "test-pass"]])
        XCTAssertEqual(r["state"] as? String, "done")
        await store.refreshAccount("subsonic")
        XCTAssertEqual(store.status["subsonic"]?.account, "me @ 127.0.0.1:4533")
        let song = Song(id: "123", title: "晴天", artist: "周杰伦", album: "", artworkUrl: "", durationMs: 12_000, playable: nil)
        let off = await store.match(song, level: "lossless")
        XCTAssertNil(off, "off until consented and switched on")
        store.consented = true
        store.smartMatch = true
        let l = await store.match(song, level: "lossless")
        let lossless = try XCTUnwrap(l)
        XCTAssertEqual(lossless.level, "lossless")
        XCTAssertEqual(lossless.mime, "audio/wav")
        XCTAssertEqual(lossless.via, "我的 Subsonic")
        XCTAssertEqual(store.choices("123").map(\.candidate.id), ["1"], "the piano version is not the song")
        let st = await store.match(song, level: "standard")
        let standard = try XCTUnwrap(st)
        XCTAssertEqual(standard.level, "standard")
        XCTAssertTrue(standard.url.absoluteString.contains("maxBitRate=128"))
        let (bytes, _) = try await URLSession.shared.data(from: lossless.url)
        XCTAssertEqual(String(decoding: bytes.prefix(4), as: UTF8.self), "RIFF")
        let imported = try await store.imported(Song(id: "ext:subsonic:1", title: "晴天", artist: "", album: "", artworkUrl: "", durationMs: 0, playable: nil), level: "exhigh")
        XCTAssertEqual(imported.provider, "subsonic")
        do { _ = try await store.imported(Song(id: "kg:bvBV1xx", title: "x", artist: "", album: "", artworkUrl: "", durationMs: 0, playable: nil), level: "exhigh"); XCTFail() }
        catch { XCTAssertEqual(error.localizedDescription, "需要添加对应的自定义音源") }
    }

    func testProviderStorageAndCrypto() async throws {
        defer { ProviderHost.forget("test-src") }
        let e = try conformance("storage-crypto.js")
        let r = try await e.call("search", .init(value: NSNull()), seconds: 3).value as? [Any]
        XCTAssertEqual(r?[0] as? String, "me")
        XCTAssertTrue(r?[1] is NSNull)
        XCTAssertEqual(r?[2] as? Bool, true)
        XCTAssertEqual(r?[3] as? String, "你好")
        XCTAssertEqual(r?[4] as? String, "ba7816bf")
        XCTAssertEqual(r?[5] as? Int, 64)
        XCTAssertEqual(r?[6] as? String, "hé")
        XCTAssertEqual(r?[7] as? Int, 8)
    }
    func testSearchMerge() {
        func s(_ id: String, _ t: String, _ a: String, _ p: Bool?) -> Song { Song(id: id, title: t, artist: a, album: "", artworkUrl: "", durationMs: 0, playable: p) }
        let lists = [(name: "netease", songs: [s("1", "晴天", "周杰伦", false), s("2", "稻香", "周杰伦", true)]),
                     (name: "qq", songs: [s("qq:a", "晴天 (Remaster)", "周杰伦 / 某人", true)]), (name: "apple", songs: [s("am:9", "夜曲", "周杰伦", nil)])]
        let anyone = MoreSearch.merge(lists, signedIn: [])
        XCTAssertEqual(anyone.map(\.song.id), ["1", "am:9", "2"])
        XCTAssertEqual(anyone[0].platforms, ["netease", "qq"])
        XCTAssertEqual(MoreSearch.merge(lists, signedIn: ["netease", "qq"])[0].song.id, "qq:a")
        XCTAssertEqual(Hans.of("周杰倫"), "周杰伦")
    }

    /// Windows MoreSearchTests: the original that several platforms put near the top leads, versions keep their own
    /// row, the copy that plays is the singer most platforms name, and a title's namesake is no singer card.
    func testSearchRanking() {
        func s(_ id: String, _ t: String, _ a: String) -> Song { Song(id: id, title: t, artist: a, album: "", artworkUrl: "", durationMs: 240_000, playable: nil) }
        let north = MoreSearch.merge([(name: "netease", songs: [s("1", "一路向北", "李风风"), s("2", "一路向北 (钢琴版)", "纪钧瀚"), s("3", "一路向北", "冷漠")]),
                                      (name: "qq", songs: [s("qq:a::1", "一路向北", "周杰伦"), s("qq:b::2", "一路向北", "冷漠")]),
                                      (name: "apple", songs: [s("am:1", "一路向北", "周杰伦"), s("am:2", "一路向北", "冷漠")]),
                                      (name: "kugou", songs: [s("kg:1", "一路向北", "周杰伦")])], signedIn: [], query: "一路向北")
        XCTAssertEqual(north.prefix(3).map(\.song.artist), ["周杰伦", "冷漠", "李风风"])
        XCTAssertEqual(north[0].platforms, ["qq", "apple", "kugou"])
        XCTAssertEqual(MoreSearch.merge([(name: "netease", songs: [s("1", "A", "x"), s("2", "B", "y")]),
                                         (name: "qq", songs: [s("qq:c::3", "C", "z"), s("qq:d::4", "D", "w")])], signedIn: []).map(\.song.title),
                       ["A", "C", "B", "D"])

        let lucky = [(name: "netease", songs: [s("1", "小幸运 (催泪版)", "cici_"), s("2", "小幸运", "胡夏")]),
                     (name: "qq", songs: [s("qq:a::1", "小幸运", "田馥甄"), s("qq:b::2", "小幸运 (催泪版)", "cici_")]),
                     (name: "apple", songs: [s("am:1", "小幸运 (催泪版)", "cici_"), s("am:2", "小幸运", "田馥甄")]),
                     (name: "kugou", songs: [s("kg:1", "小幸运", "田馥甄"), s("kg:2", "小幸运 (催泪版)", "cici_")])]
        XCTAssertEqual(MoreSearch.merge(lucky, signedIn: [], query: "小幸运")[0].song.artist, "田馥甄")
        XCTAssertEqual(MoreSearch.merge(Array(lucky.prefix(2)), signedIn: [], query: "小幸运 催泪版")[0].song.artist, "cici_")

        let rice = MoreSearch.merge([(name: "netease", songs: [s("1", "稻香(治愈版)", "周杰伦. / 街道办GDC"), s("2", "稻香", "周杰伦.")]),
                                     (name: "qq", songs: [s("qq:a::1", "稻香", "周杰伦")]), (name: "apple", songs: [s("am:1", "稻香", "周杰倫")]),
                                     (name: "kugou", songs: [s("kg:1", "稻香", "周杰伦")])], signedIn: ["netease"], query: "稻香")
        XCTAssertEqual(rice[0].song.title, "稻香")
        XCTAssertFalse(["1", "2"].contains(rice[0].song.id))

        func who(_ n: String, _ alias: [String] = []) -> ArtistInfo { ArtistInfo(id: n.count, name: n, avatar: "", alias: alias, songCount: 0, albumCount: 0) }
        XCTAssertNil(MoreSearch.singer("一路向北", [who("星小北", ["一路向北"]), who("一路向北")], north))
        XCTAssertEqual(MoreSearch.singer("周杰伦", [who("周杰伦")], north)?.name, "周杰伦")

        XCTAssertTrue(TrackMatch.sameSinger("邓紫棋", "G.E.M.邓紫棋"))
        XCTAssertTrue(TrackMatch.sameSinger("周杰倫", "周杰伦"))
        XCTAssertTrue(TrackMatch.sameSinger("周杰伦", "林俊杰 / 周杰伦"))
        XCTAssertFalse(TrackMatch.sameSinger("田馥甄", "田馥甄的小迷妹"))
        XCTAssertFalse(TrackMatch.sameSinger("周杰伦", "李风风"))
        XCTAssertTrue(TrackMatch.sameVersion("稻香", "稻香"))
        XCTAssertFalse(TrackMatch.sameVersion("稻香", "稻香(治愈版)"))
        XCTAssertFalse(TrackMatch.sameVersion("晴天", "晴天 (Live)"))
        XCTAssertFalse(TrackMatch.sameVersion("一路向北", "一路向北 (钢琴版)"))
    }


    func testQqPushPackets() throws {
        for v in [0, 127, 128, 16_383, 16_384, 2_097_151] {
            let r = try XCTUnwrap(try QqPush.readVarInt([0] + QqPush.varInt(v), 1))
            XCTAssertEqual(r.value, v)
        }
        XCTAssertNil(try QqPush.readVarInt([0x80], 0))
        let p = QqPush.connectPacket("1", "code")
        XCTAssertEqual(Array(p.prefix(1)) + Array(p[2..<8]), [0x10] + [0, 4] + Array("MQTT".utf8))
        // A user property, then a server reference.
        let props: [UInt8] = [0x26, 0, 4] + Array("type".utf8) + [0, 7] + Array("scanned".utf8) + [0x1C, 0, 3] + Array("a:1".utf8)
        let x = try QqPush.properties(QqPush.varInt(props.count) + props + [9], 0)
        XCTAssertEqual(x.users["type"], "scanned")
        XCTAssertEqual(x.reference, "a:1")
        XCTAssertEqual(x.end, 1 + props.count)
        // Cut short: refused, never read past the end.
        XCTAssertNil(try? QqPush.properties(QqPush.varInt(props.count) + Array(props.dropLast(4)), 0))
    }

    func testChartsJoinPlatforms() {
        func a(_ n: String, _ r: Int, id: Int = 0, last: Int = 0) -> ChartArtist { ChartArtist(id: id, name: n, avatar: "", rank: r, lastRank: last) }
        let m = Charts.merge([(name: "netease", list: [a("甲", 1, id: 7, last: 3), a("乙 (B)", 2)]), (name: "qq", list: [a("乙", 1), a("丙", 2)])])
        // 乙: 1/2 + 1; 甲: 1; 丙: 1/2.
        XCTAssertEqual(m.map(\.name), ["乙", "甲", "丙"])
        XCTAssertEqual(m[0].ranks, ["netease": 2, "qq": 1])
        XCTAssertEqual(m[1].trend, 2)
        XCTAssertEqual(m[1].neteaseId, 7)
        XCTAssertNil(m[2].trend)
    }

    func testMvStart() {
        func mv(_ name: String, _ ms: Int) -> Mv { Mv(id: 1, name: name, still: "", durationMs: ms) }
        XCTAssertTrue(MvMatch.own(mv("晴天", 1)))
        XCTAssertFalse(MvMatch.own(mv("晴天 Live", 1)))
        XCTAssertFalse(MvMatch.own(mv("演唱会花絮", 1)))
        XCTAssertEqual(MvMatch.of("晴天 (Deluxe)", [mv("晴天 现场", 1), mv("晴天", 2)])?.durationMs, 2)
        XCTAssertEqual(MvMatch.start(mv("a", 200_000), songMs: 198_000, chorus: 60_000), 60_000)
        XCTAssertEqual(MvMatch.start(mv("a", 260_000), songMs: 200_000, chorus: 60_000), 120_000)
        XCTAssertEqual(MvMatch.start(mv("a", 100_000), songMs: 200_000, chorus: 98_000), 47_500)
        XCTAssertEqual(MvMatch.start(mv("a", 100_000), songMs: 0, chorus: nil), 47_500)
    }

    /// MosaicTest.coversEveryCellOnceWithEverySong.
    func testMosaicCoversEveryCellOnce() {
        let counts = [40, 30, 12, 9, 5, 3, 2, 2, 1, 1, 1, 1, 1], cols = 6
        let tiles = Mosaic.layout(counts, cols: cols, seed: 7)
        let rows = tiles.map { $0.row + $0.span }.max() ?? 0
        var seen: Set<[Int]> = []
        for t in tiles { for y in t.row..<(t.row + t.span) { for x in t.col..<(t.col + t.span) { XCTAssertTrue(seen.insert([x, y]).inserted) } } }
        XCTAssertEqual(seen.count, cols * rows)
        XCTAssertEqual(Set(tiles.map(\.index)), Set(counts.indices))
        XCTAssertEqual(tiles.first { $0.index == 0 }?.span, 3)
    }

    /// Round653Test.planeIsGaplessEverywhere.
    func testPlaneIsGapless() {
        let plane = WallPlane((0..<37).map { 40 - $0 }, cols: 6, seed: 5)
        for (c, r) in [(0, 0), (-50, -300), (70, 400), (-33, 250), (90, -120)] {
            var hits: [[Int]: Int] = [:]
            for t in plane.visible(c, r, c + 9, r + 12) { for x in t.col..<(t.col + t.span) { for y in t.row..<(t.row + t.span) { hits[[x, y], default: 0] += 1 } } }
            for x in c...(c + 9) { for y in r...(r + 12) { XCTAssertEqual(hits[[x, y]], 1, "\(x),\(y)") } }
        }
    }

    /// Round653Test.grownBlockLeavesWholeCells.
    func testGrownBlockLeavesWholeCells() {
        let plane = WallPlane((0..<40).map { 41 - $0 }, cols: 7, seed: 9)
        for t in plane.visible(-10, -10, 12, 14).prefix(60) { for n in 3...5 {
            let a = WallPlane.area(t, n)
            XCTAssertTrue(t.col >= a.col && t.row >= a.row && t.col + t.span <= a.col + a.cells && t.row + t.span <= a.row + a.cells)
            let touched = plane.visible(a.col, a.row, a.col + a.cells - 1, a.row + a.cells - 1)
            let fills = WallPlane.fills(a, touched, albums: 40)
            XCTAssertFalse(fills.contains { a.has($0.col, $0.row) })
            let want = touched.filter { $0.span > 1 }.flatMap { q in (0..<q.span).flatMap { x in (0..<q.span).map { y in [q.col + x, q.row + y] } } }.filter { !a.has($0[0], $0[1]) }
            XCTAssertEqual(Set(want), Set(fills.map { [$0.col, $0.row] }))
        } }
    }

    /// Round653Test.albumsGatherTheirSongs.
    func testAlbumsGatherTheirSongs() {
        func e(_ id: String, _ album: String, _ artist: String, _ n: Int, _ art: String = "") -> PlayHistory.Entry {
            PlayHistory.Entry(song: Song(id: id, title: "t" + id, artist: artist, album: album, artworkUrl: art, durationMs: 1000, playable: nil), playedAt: Date(timeIntervalSince1970: 0), count: n, firstAt: Date(timeIntervalSince1970: 0))
        }
        let l = WallAlbum.gather([e("1", "叶惠美", "周杰伦", 2), e("2", "叶惠美 (Deluxe)", "A/周杰伦", 5), e("3", "", "x", 1), e("4", "", "x", 1), e("5", "叶惠美", "别人", 1),
                                  e("6", "合辑", "甲", 1, "https://p1.music.126.net/a/b.jpg?param=1y1"), e("7", "合辑", "乙", 1, "http://p2.music.126.net/a/b.jpg")])
        XCTAssertEqual(l.count, 5)
        XCTAssertEqual(l.first?.songs.map(\.song.id), ["2", "1"])
        XCTAssertEqual(Set(l.first { $0.songs.contains { $0.song.id == "6" } }?.songs.map(\.song.id) ?? []), ["6", "7"])
    }

    /// BroadcastIndicatorTest.blinksLandWhereTheDesktopsDo.
    @MainActor func testBlinks() {
        for (a, b) in zip([1.4, 3.3, 3.54, 5.44, 5.68, 7.58], DjFace.blinks) { XCTAssertEqual(a, b, accuracy: 1e-4) }
    }

    func testDjKeepsOnlyIntroductionsOfTheNextSong() {
        func song(_ id: Int) -> Json { ["type": "song", "value": ["songId": id, "songData": ["id": id, "name": "s\(id)"] as Json] as Json] }
        func voice(_ id: String, _ about: [Int]) -> Json {
            ["type": "audio", "value": ["audioList": [["audioId": id, "audioUrl": "http://a.b/\(id).mp3", "duration": 3.5, "introductionRelatedSongIds": about] as Json]] as Json]
        }
        let l = Dj.batch([voice("a", [1]), song(1), voice("b", [1]), song(2), voice("c", [3])])
        XCTAssertEqual(l.map(\.id), ["dj:a", "1", "2"])
        XCTAssertEqual(l.first?.durationMs, 3500)
        XCTAssertEqual(Dj.url("dj:a")?.absoluteString, "https://a.b/a.mp3")
    }

    // MARK: GsDocumentTest, PlaylistSourcesTest

    private func gsong(_ key: String, _ added: Int, _ deleted: Int = 0, _ ids: [String: String] = [:]) -> GsSong {
        GsSong(key: key, title: key, artist: "a", album: "", durationMs: 0, art: "", ids: ids, addedAt: added, deletedAt: deleted)
    }
    private func gl(_ id: String, _ name: String, _ c: Int, _ u: Int, _ songs: [GsSong]) -> GsPlaylist { GsPlaylist(id: id, name: name, createdAt: c, updatedAt: u, songs: songs) }

    func testGsKeyIgnoresBracketsCaseAndFeatured() { XCTAssertEqual(GsSong.key("Waves of Blue", "Majid Jordan"), GsSong.key("waves of blue (Live)", "Majid Jordan / Someone")) }

    func testGsMergeKeepsBothAndLaterWins() {
        XCTAssertEqual(Set(GsDocument.merge([gl("p", "收藏", 1, 1, [gsong("x", 10)])], [gl("p", "收藏", 1, 1, [gsong("y", 20)])]).first!.liveSongs.map(\.key)), ["x", "y"])
        let removed = [gl("p", "n", 1, 1, [gsong("x", 10, 30)])], kept = [gl("p", "n", 1, 1, [gsong("x", 10)])]
        XCTAssertFalse(GsDocument.merge(kept, removed).first!.songs.first!.alive)
        XCTAssertTrue(GsDocument.merge(removed, [gl("p", "n", 1, 1, [gsong("x", 40)])]).first!.songs.first!.alive)
        let m = GsDocument.merge([gl("p", "old", 1, 5, [gsong("x", 10, 0, ["netease": "1"])])], [gl("p", "new", 1, 9, [gsong("x", 10, 0, ["qq": "qq:m:m:2"])])]).first!
        XCTAssertEqual(m.name, "new")
        XCTAssertEqual(m.songs.first!.ids, ["netease": "1", "qq": "qq:m:m:2"])
        let lists = [GsPlaylist(id: "p", name: "收藏", createdAt: 1, updatedAt: 2, songs: [gsong("x", 10, 3, ["netease": "1"])])]
        XCTAssertEqual(GsDocument.fromJson(GsDocument.toJson(lists)), lists)
    }

    private func tmp() -> URL { FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".json") }
    @MainActor private func store() -> GsStore { GsStore(file: tmp()) }
    private func ps(_ t: String, _ a: String, _ p: String, _ id: String) -> GsSong { GsSong(key: GsSong.key(t, a), title: t, artist: a, album: "", durationMs: 1000, art: "", ids: [p: id], addedAt: 1) }
    private let ne1 = PlSource(platform: "netease", id: "1", name: "网易云一"), ne2 = PlSource(platform: "netease", id: "2", name: "网易云二"), qs = PlSource(platform: "soda", id: "u", name: "汽水一", url: "u")
    @MainActor private func of(_ p: GsStore, _ s: PlSource) -> GsPlaylist { p.lists.first { $0.sources.contains { $0.key == s.key } }! }
    @MainActor private func titles(_ p: GsStore, _ id: String) -> Set<String> { Set(p.list(id)!.liveSongs.map(\.title)) }
    private func pause() { Thread.sleep(forTimeInterval: 0.003) }

    @MainActor func testMirrorsOnceAndStaysDeleted() {
        let p = store()
        p.mirror([ne1, ne2]); p.mirror([ne1, ne2])
        XCTAssertEqual(p.live.filter { !$0.sources.isEmpty }.count, 2)
        p.delete(of(p, ne1).id); p.mirror([ne1, ne2])
        XCTAssertFalse(of(p, ne1).alive)
        var n = ne2; n.name = "新名"; p.mirror([n]); XCTAssertEqual(of(p, ne2).name, "新名")
        p.rename(of(p, ne2).id, "我起的"); n.name = "又改"; p.mirror([n]); XCTAssertEqual(of(p, ne2).name, "我起的")
    }

    @MainActor func testPullKeepsWhatTheUserRemoved() {
        let p = store(); p.mirror([ne1]); let id = of(p, ne1).id
        let a = ps("a", "x", "netease", "1"), b = ps("b", "x", "netease", "2"), c = ps("c", "x", "netease", "3")
        XCTAssertEqual(p.pull(id, ne1, [a, b], drop: false).added.count, 2)
        XCTAssertEqual(of(p, ne1).liveSongs.map(\.title), ["a", "b"])
        p.remove(id, a.key)
        XCTAssertEqual(p.pull(id, ne1, [c, a, b], drop: false).added.count, 1)
        XCTAssertEqual(Set(of(p, ne1).liveSongs.map(\.title)), ["b", "c"])
        p.pull(id, ne1, [c], drop: false); XCTAssertEqual(of(p, ne1).liveSongs.count, 2)
        p.pull(id, ne1, [c, b], drop: false)
        XCTAssertEqual(p.pull(id, ne1, [c], drop: true).gone, 1); XCTAssertEqual(of(p, ne1).liveSongs.map(\.title), ["c"])
    }

    @MainActor func testMergesAcrossPlatforms() {
        let p = store(); p.mirror([ne1, ne2, qs])
        p.pull(of(p, ne1).id, ne1, [ps("a", "x", "netease", "1"), ps("b", "x", "netease", "2")], drop: false)
        p.pull(of(p, ne2).id, ne2, [ps("b", "x", "netease", "2"), ps("另一个名字", "x", "netease", "1"), ps("c", "x", "netease", "3")], drop: false)
        p.pull(of(p, qs).id, qs, [ps("C (feat. y)", "x", "import", "kg:1"), ps("d", "x", "import", "kg:2")], drop: false)
        let one = of(p, ne1).id, two = of(p, ne2).id, soda = of(p, qs).id
        let m = p.merge(two, into: one, remove: true)
        XCTAssertEqual(m.added.count, 1); XCTAssertEqual(m.same, 2)
        XCTAssertEqual(p.list(one)!.platforms, ["netease"]); XCTAssertFalse(p.list(two)!.alive)
        let m2 = p.merge(soda, into: one, remove: false)
        XCTAssertEqual(m2.added.count, 1); XCTAssertEqual(m2.same, 1)
        XCTAssertEqual(p.list(one)!.platforms, ["netease", "soda"])
        XCTAssertEqual(p.list(one)!.merges.map(\.name), ["网易云二", "汽水一"])
        XCTAssertEqual(Set(p.list(one)!.songs.first { $0.title == "c" }!.ids.keys), ["netease", "import"])
        let n = p.lists.count; p.mirror([ne1, ne2, qs]); XCTAssertEqual(p.lists.count, n)
        let again = GsDocument.fromJson(GsDocument.toJson(p.lists))
        XCTAssertEqual(again, p.lists)
        XCTAssertEqual(Set(GsDocument.merge(again, p.lists).first { $0.id == one }!.sources.map(\.key)), Set(p.list(one)!.sources.map(\.key)))
        XCTAssertEqual(GsDocument.merge(again, p.lists).first { $0.id == one }!.merges, p.list(one)!.merges)
    }

    @MainActor private func two() -> (GsStore, String, String) {
        let p = store(); p.mirror([ne1, ne2]); let a = of(p, ne1).id, b = of(p, ne2).id
        p.pull(a, ne1, [ps("a", "x", "netease", "1"), ps("b", "x", "netease", "2")], drop: false)
        p.pull(b, ne2, [ps("b", "x", "netease", "2"), ps("c", "x", "netease", "3")], drop: false)
        return (p, a, b)
    }

    @MainActor func testUndoMergePutsBothBack() {
        let (p, a, b) = two(), log = UndoLog(file: tmp())
        let was = p.list(a)!
        _ = p.recorded(log, "merge", a, "m") { p.merge(b, into: a, remove: true) }
        let st = log.steps.first!
        XCTAssertEqual(log.steps.count, 1); XCTAssertEqual(st.added.count, 1); XCTAssertEqual(st.before.map(\.title), ["b"]); XCTAssertEqual(st.deleted, [b])
        p.pull(a, ne2, [ps("b", "x", "netease", "2"), ps("c", "x", "netease", "3"), ps("d", "x", "netease", "4")], drop: false)
        p.revert(log.pop()!)
        XCTAssertEqual(titles(p, a), ["a", "b"]); XCTAssertEqual(p.list(a)!.sources.map(\.key), was.sources.map(\.key)); XCTAssertEqual(p.list(a)!.merges, was.merges)
        XCTAssertTrue(p.list(b)!.alive); XCTAssertEqual(titles(p, b), ["b", "c"])
        XCTAssertEqual(p.merge(b, into: a, remove: false).added.filter { $0.title == "c" }.count, 1)
    }

    @MainActor func testUndoOthersAndKeepsFive() {
        let (p, a, _) = two(), log = UndoLog(file: tmp())
        p.recorded(log, "rename", a, "r") { p.rename(a, "新") }
        p.recorded(log, "remove", a, "x") { p.remove(a, of(p, ne1).liveSongs.first { $0.title == "a" }!.key) }
        p.recorded(log, "delete", a, "d") { p.delete(a) }
        var made = ""; p.recorded(log, "create", "", "c") { made = p.create("z") }
        p.recorded(log, "none", a, "n") { }
        XCTAssertEqual(log.steps.map(\.label), ["c", "d", "x", "r"])
        for i in 0..<3 { p.recorded(log, "rename", made, "k\(i)") { p.rename(made, "z\(i)") } }
        XCTAssertEqual(log.steps.count, 5)
        for _ in 0..<5 { p.revert(log.pop()!) }
        XCTAssertFalse(p.list(made)!.alive); XCTAssertTrue(of(p, ne1).alive)
        log.limit = 1; for i in 0..<3 { p.recorded(log, "rename", a, "q\(i)") { p.rename(a, "y\(i)") } }
        XCTAssertEqual(log.steps.map(\.label), ["q2"]); log.limit = 9; XCTAssertEqual(log.limit, 5)
    }

    @MainActor func testUndoSurvivesARestart() {
        let f = tmp(), (p, a, b) = two(), log = UndoLog(file: f); log.limit = 3
        _ = p.recorded(log, "merge", a, "m") { p.merge(b, into: a, remove: true) }
        let again = UndoLog(file: f)
        XCTAssertEqual(again.limit, 3); XCTAssertEqual(again.steps, log.steps)
    }

    @MainActor func testSplitsAPlatformOutAgain() {
        let (p, a, b) = two(), log = UndoLog(file: tmp())
        p.merge(b, into: a, remove: true)
        let r = p.recorded(log, "split", a, "s") { p.splitOff(a, ne2, [ps("b", "x", "netease", "2"), ps("c", "x", "netease", "3"), ps("e", "x", "netease", "5")]) }
        XCTAssertEqual(r.id, b); XCTAssertEqual(r.taken, 1); XCTAssertEqual(r.shared, 1)
        XCTAssertEqual(titles(p, a), ["a", "b"]); XCTAssertEqual(titles(p, b), ["b", "c", "e"]); XCTAssertEqual(p.list(a)!.sources.map(\.key), [ne1.key])
        p.revert(log.pop()!)
        XCTAssertEqual(titles(p, a), ["a", "b", "c"])
    }

    @MainActor func testRestoresBesideWithANumber() {
        let (p, a, b) = two(); p.merge(b, into: a, remove: false)
        let s = [ps("c", "x", "netease", "3")]
        let one = p.restoreAsNew(ne2, s); pause(); let two = p.restoreAsNew(ne2, s)
        XCTAssertEqual(p.list(one)!.name, "网易云二1"); XCTAssertEqual(p.list(two)!.name, "网易云二2"); XCTAssertEqual(titles(p, one), ["c"])
        p.delete(b); p.delete(one); p.delete(two); pause(); XCTAssertEqual(p.list(p.restoreAsNew(ne2, s))!.name, "网易云二")
    }

    @MainActor func testTrashLeavesOutWhatIsHereAgain() {
        let (p, a, b) = two()
        p.delete(a); XCTAssertEqual(p.trash().map(\.id), [a])
        let again = p.restoreAsNew(ne1, p.list(a)!.songs)
        XCTAssertEqual(p.trash().map(\.id), [])
        pause(); p.delete(again); XCTAssertEqual(p.trash().count, 1)
        p.merge(b, into: p.create("合"), remove: true); XCTAssertFalse(p.trash().contains { $0.id == b })
        let x = p.create("自建"); p.addAll(x, [ps("a", "x", "netease", "1")]); pause()
        let y = p.create("自建"); p.addAll(y, [ps("a", "x", "netease", "1")]); pause()
        let z = p.create("自建"); p.addAll(z, [ps("q", "x", "netease", "9")])
        _ = y
        p.delete(x); p.delete(z)
        let t = p.trash().map(\.id)
        XCTAssertFalse(t.contains(x)); XCTAssertTrue(t.contains(z))
    }

    /// PlaylistImportTest.
    func testImportLinksInShareText() {
        XCTAssertEqual(PlaylistImport.links("歌单｜钢琴 https://qishui.douyin.com/s/iXHhKHhY/ @汽水音乐\nhttps://example.com/x https://open.spotify.com/playlist/abc?si=1，"),
                       ["https://qishui.douyin.com/s/iXHhKHhY/", "https://open.spotify.com/playlist/abc?si=1"])
        XCTAssertNil(PlaylistImport.platform("https://evil-y.qq.com.example.com/"))
        XCTAssertEqual(PlaylistImport.platform("https://i.y.qq.com/n2/m/share/details/taoge.html?id=1"), "QQ 音乐")
    }

    func testImportCsvFromSoundiizAndTuneMyMusic() {
        let a = PlaylistImport.file("我的.csv", "\u{FEFF}title,artist,album,isrc\n\"Hello, World\",\"A, B\",X,1\r\n晴天,周杰伦,叶惠美,2\n")
        XCTAssertEqual(a.count, 1)
        XCTAssertEqual(a[0].name, "我的"); XCTAssertEqual(a[0].tracks.map(\.title), ["Hello, World", "晴天"]); XCTAssertEqual(a[0].tracks[0].artist, "A / B")
        XCTAssertEqual(PlaylistImport.file("x.csv", "Track name,Artist name,Album,Playlist name,Type,ISRC\na,b,c,P1,Playlist,\nd,e,f,P2,Playlist,\n").map(\.name), ["P1", "P2"])
        XCTAssertEqual(PlaylistImport.file("m.m3u8", "#EXTM3U\n#EXTINF:215,歌手 - 歌名\nx.mp3").first?.tracks.first?.durationMs, 215_000)
    }

    func testImportPlainText() {
        let t = PlaylistImport.text("1. 晴天 - 周杰伦\n\n夜曲\n99 Luftballons - Nena")
        XCTAssertEqual(t.tracks.prefix(2).map { [$0.title, $0.artist] }, [["晴天", "周杰伦"], ["夜曲", ""]])
        XCTAssertTrue(t.tracks[0].unsure)
    }

    /// The sleep timer's lengths, as Android's slider maps them.
    @MainActor func testSleepLengths() {
        XCTAssertEqual(SleepTimer.minutes(at: 0), 1)
        XCTAssertEqual(SleepTimer.minutes(at: 1), 401)
        XCTAssertEqual(SleepTimer.minutes(at: SleepTimer.position(of: 30)), 30)
        XCTAssertEqual(SleepTimer.length(30), "30 分钟"); XCTAssertEqual(SleepTimer.length(120), "2 小时"); XCTAssertEqual(SleepTimer.length(401), "6 小时 41 分")
        XCTAssertEqual(SleepTimer.clock(61_000), "01:01"); XCTAssertEqual(SleepTimer.clock(3_600_000), "1:00:00"); XCTAssertEqual(SleepTimer.clock(-5), "00:00")
        let t = SleepTimer()
        t.start(30); XCTAssertEqual(t.totalMs, 1_800_000)
        t.pauseTimer(); XCTAssertTrue(t.paused); t.extend(10); XCTAssertEqual(t.totalMs, 2_400_000); XCTAssertEqual(t.label(), "已暂停")
        t.resumeTimer(); XCTAssertFalse(t.paused)
        t.cancel(); XCTAssertEqual(t.mode, "off"); XCTAssertEqual(t.label(), "")
    }

    // 6.54 播放顺序
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    func testShuffleRounds() {
        for seed in 0..<50 as Range<UInt64> {
            var r = Seeded(state: seed)
            var o = ShuffleOrder(count: 7, current: 3, using: &r)
            var heard = [o.current]
            for _ in 0..<20 { o.forward(using: &r); heard.append(o.current) }
            // Every round plays each song once, starting from the one playing.
            XCTAssertEqual(heard[0], 3)
            XCTAssertEqual(Set(heard[0..<7]), Set(0..<7))
            XCTAssertEqual(Set(heard[7..<14]), Set(0..<7))
            XCTAssertEqual(Set(heard[14..<21]), Set(0..<7))
            // Never the same song twice in a row, across rounds too.
            for k in 1..<heard.count { XCTAssertNotEqual(heard[k], heard[k - 1]) }
            // Back goes the way they were heard, and forward again replays the same.
            o.back(); XCTAssertEqual(o.current, heard[19]); o.back(); XCTAssertEqual(o.current, heard[18])
            o.forward(using: &r); XCTAssertEqual(o.current, heard[19])
        }
    }

    func testShuffleInsertAndJump() {
        var r = Seeded(state: 9)
        var o = ShuffleOrder(count: 5, current: 0, using: &r)
        o.forward(using: &r)
        let playing = o.current
        // A song put after the one playing (queue index playing + 1) comes next; later indices shift.
        o.inserted(at: playing + 1)
        XCTAssertEqual(o.upNext, playing + 1)
        XCTAssertEqual(o.current, playing)
        // The next rounds deal the inserted song too: six songs now, each once per round.
        for _ in 0..<12 { o.forward(using: &r) }
        let last = Array(o.order.suffix(6))
        XCTAssertEqual(Set(last), Set(0..<6))
        // Jumping to a song plays it now and it is not dealt again in this round.
        var j = ShuffleOrder(count: 6, current: 0, using: &r)
        let later = j.order[4]
        j.jumped(to: later)
        XCTAssertEqual(j.current, later)
        XCTAssertEqual(j.before, 0)
        XCTAssertEqual(j.order.prefix(6).filter { $0 == later }.count, 1)
    }

    /// 网页登录 keeps only a real session: a visitor's cookies sign no one in.
    func testWebSession() async {
        let c = NcmClient()
        let before = await c.loggedIn
        await c.adoptWebSession(["MUSIC_A": "visitor", "NMTID": "x"])
        let visitor = await c.loggedIn
        XCTAssertEqual(visitor, before)
        await c.adoptWebSession(["MUSIC_U": "token", "__csrf": "csrf", "_ntes_nuid": "page"])
        let signed = await c.loggedIn
        XCTAssertTrue(signed)
        await c.clearSession()
    }

    /// MiSans when the build fetched it, else the system font: either way the size and the weight hold.
    func testLyricFont() {
        let f = LyricFont.ui(30, .bold)
        XCTAssertEqual(f.pointSize, 30)
        if LyricFont.bundled {
            XCTAssertEqual(f.fontName, "MiSansVF_Bold")
            XCTAssertEqual(LyricFont.ui(30, .black).fontName, "MiSansVF_Heavy")
            XCTAssertEqual(LyricFont.ui(30, .regular).fontName, "MiSansVF")
            XCTAssertNotNil(LyricFont.agreement)
        } else {
            XCTAssertEqual(f.fontName, UIFont.systemFont(ofSize: 30, weight: .bold).fontName)
        }
    }

    @MainActor func testBarsPinned() {
        let b = Bars(reach: 36)
        b.scrolled(50, atEnd: false)
        XCTAssertEqual(b.fold, 1)
        // 固定底栏 opens them and keeps them open through any scroll.
        b.pinned = true
        XCTAssertEqual(b.fold, 0)
        b.scrolled(200, atEnd: false)
        XCTAssertEqual(b.fold, 0)
        b.pinned = false
        b.scrolled(50, atEnd: false)
        XCTAssertEqual(b.fold, 1)
        XCTAssertEqual(BarLayout(rawValue: "compact"), .compact)
        XCTAssertEqual(BarLayout.allCases.map(\.label), ["上下分布", "合并", "单行紧凑"])
    }

    func testBackgroundNone() {
        // 无 is stored as "none", next to the desktop's names, and is neither 纯色 nor 灵动.
        XCTAssertEqual(Background(rawValue: "none"), Background.none)
        XCTAssertFalse(Background.none.solidFamily)
        XCTAssertEqual(Background.none.family, .none)
        // The pickers: 纯色 starts with 随副歌变色 on; staying in 纯色 keeps 随副歌变色 as it was.
        XCTAssertEqual(Background.none.with(.solid), .sea)
        XCTAssertEqual(Background.solid.with(.solid), .solid)
        XCTAssertEqual(Background.sea.with(.none), Background.none)
        XCTAssertEqual(Background.dynamic.with(.dynamic), .dynamic)
        XCTAssertEqual(Background.Family.allCases.map(\.rawValue), ["纯色", "灵动", "无"])
    }

    func testRepeatModeCycle() {
        XCTAssertEqual(RepeatMode.all.next(roaming: false), .shuffle)
        XCTAssertEqual(RepeatMode.shuffle.next(roaming: false), .one)
        XCTAssertEqual(RepeatMode.one.next(roaming: false), .all)
        // 私人漫游: only its own order and 单曲循环.
        XCTAssertEqual(RepeatMode.all.next(roaming: true), .one)
        XCTAssertEqual(RepeatMode.one.next(roaming: true), .all)
        XCTAssertEqual(RepeatMode.shuffle.next(roaming: true), .one)
        // Values saved before 6.54 still read.
        XCTAssertEqual(RepeatMode(rawValue: "all"), .all)
        XCTAssertEqual(RepeatMode(rawValue: "one"), .one)
    }
}
