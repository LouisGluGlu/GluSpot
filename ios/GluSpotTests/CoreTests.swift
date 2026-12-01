import XCTest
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

    func testGreyCover() {
        let p = SeaColors.pick([.init(color: Rgb(r: 0.5, g: 0.5, b: 0.5), share: 1)])
        XCTAssertEqual([p.before.ink, p.after.ink], [.white, .black])
    }

    func testMatchesDesktopPickColors() {
        let p = SeaColors.pick([.init(color: Rgb(r: 0.10, g: 0.25, b: 0.70), share: 0.7), .init(color: Rgb(r: 0.95, g: 0.55, b: 0.10), share: 0.2)])
        for (c, e) in [(p.before.color, [0x68, 0x7a, 0x18]), (p.after.color, [0xeb, 0x7c, 0x00])] {
            for (v, x) in zip([c.r, c.g, c.b], e) { XCTAssertEqual(v * 255, Double(x), accuracy: 3.5) }
        }
        XCTAssertEqual([p.before.ink, p.after.ink], [.white, .black])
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

    /// Round653Test: the bars never fold from a wavering finger, and follow a steady one.
    @MainActor func testBarsFold() {
        let t = Bars(range: 100)
        for _ in 0..<50 { t.scrolled(10, atEnd: false); t.scrolled(-10, atEnd: false) }
        XCTAssertEqual(t.fold, 0)
        for _ in 0..<4 { t.scrolled(10, atEnd: false) }
        XCTAssertTrue(t.fold > 0.1 && t.fold < 0.5)
        for _ in 0..<20 { t.scrolled(10, atEnd: false) }
        XCTAssertEqual(t.fold, 1)
        t.scrolled(-10, atEnd: false)
        XCTAssertEqual(t.fold, 1)
        for _ in 0..<20 { t.scrolled(-10, atEnd: false) }
        XCTAssertEqual(t.fold, 0)
        for _ in 0..<20 { t.scrolled(10, atEnd: true) }
        XCTAssertEqual(t.fold, 0)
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

    // MARK: ported from Android's QrcTest, TrackMatchTest, QqMusicTest and BiliMatchTest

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

    func testBiliMatch() {
        let sunny = BiliMatch.Song(title: "晴天", artist: "周杰伦", durationMs: 269_000)
        func v(_ id: String, _ t: String, _ a: String, _ ms: Int, _ plays: Int, _ c: String) -> BiliMatch.Video { .init(bvid: id, title: t, author: a, durationMs: ms, plays: plays, category: c) }
        let found = [v("BV1BZbSzZEGT", "【𝐇𝐢-𝐑𝐞𝐬无损音质】｜《晴天》- 周杰伦 -‘故事的小黄花’", "VV音乐局", 270_000, 3_595_167, "音乐综合"),
                     v("BV1d4411N7zD", "【4K修复】周杰伦 - 晴天MV 2160P修复版", "zyl2012_音乐无限", 317_000, 17_755_047, "MV"),
                     v("BV1nnWFzGEJQ", "周杰伦——《晴天》", "寻意zzzz", 267_000, 536_149, "音乐综合"),
                     v("BV1k1Gcz9ETR", "【4K Hi-Res】晴天-周杰伦", "如歌如梦", 270_000, 1_302_830, "音乐综合"),
                     v("BVpiano", "《晴天》周杰伦-钢琴教程（4/5级）", "梦露piano", 0, 35_762, "")]
        XCTAssertEqual(BiliMatch.best(sunny, found)?.bvid, "BV1BZbSzZEGT")
        XCTAssertTrue(BiliMatch.score(sunny, found[1]) < BiliMatch.accept)
        XCTAssertTrue(BiliMatch.score(sunny, found[4]) < BiliMatch.accept)
        XCTAssertNil(BiliMatch.best(sunny, [v("BVc", "晴天 周杰伦 翻唱 女声版", "someone", 268_000, 900_000, "翻唱")]))
        XCTAssertNil(BiliMatch.best(sunny, [v("BVx", "晴天（完整版）", "某歌手", 269_000, 2_000_000, "音乐综合")]))
        XCTAssertEqual(BiliMatch.score(sunny, v("BVo", "周杰伦 - 稻香", "周杰伦", 223_000, 9_000_000, "音乐综合")), -.infinity)
        let pages = [BiliMatch.Part(cid: 1, name: "01 七里香", durationMs: 299_000), .init(cid: 2, name: "02 晴天", durationMs: 270_000), .init(cid: 3, name: "03 稻香", durationMs: 223_000)]
        XCTAssertEqual(BiliMatch.part(pages, videoTitle: "周杰伦经典合集", title: "晴天", durationMs: 269_000), 2)
        XCTAssertNil(BiliMatch.part([.init(cid: 9, name: "", durationMs: 600_000)], videoTitle: "晴天 周杰伦", title: "晴天", durationMs: 269_000))
        XCTAssertEqual(BiliMatch.part([.init(cid: 9, name: "", durationMs: 275_000)], videoTitle: "晴天 周杰伦", title: "晴天", durationMs: 269_000), 9)
        XCTAssertEqual(BiliMatch.queries(sunny), ["晴天 周杰伦 无损", "周杰伦 晴天 无损", "晴天 无损"])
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

    /// BiliMatchTest.signingHelpers.
    func testBiliHelpers() {
        XCTAssertEqual(Bilibili.enc("a b~c/d"), "a%20b~c%2Fd")
        XCTAssertEqual(Bilibili.clockMs("4:30"), 270_000)
        XCTAssertEqual(Bilibili.clockMs("1:02:03"), 3_723_000)
        XCTAssertEqual(Bilibili.clean("<em class=\"keyword\">晴天</em> - A&amp;B"), "晴天 - A&B")
        XCTAssertEqual(Bilibili.mixin("7cd084941338484aae1ad9425b84077c4932caff0ff746eab6f01bf08b70ac45").count, 32)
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
}
