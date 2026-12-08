# GluSpot desktop spec (macOS and Windows)

Status: draft, 2026-12-02. One product on two desktops. The macOS SwiftUI target (`apple/GluSpotMac`,
branch `apple-mac` → `apple`) and the Windows app (`local/`, branch `win`) both follow this page. Where
they differ, the difference is listed under **Platform** and is only about system integration.

Sources of authority, in order: the user's decisions (dated below), the iOS app on `apple`
(`apple/GluSpot/UI`), the Android app, then `README.md`. Anything marked **待定** is not decided yet:
do not invent it, ask.

## 1. Direction

- Decided 2026-12-02: the desktop app is "a landscape Android GluSpot" — the phone's structure and
  feel — plus desktop control (pointer, hover, right-click, keyboard, menu bar / tray), the island
  and the status-bar state.
- The user dislikes the current Windows and macOS desktop UIs and likes the iOS app. New desktop UI
  takes the iOS/Android look, not the previous desktop look.
- macOS and Windows must not become two different products: same layout, same pages, same player
  page, same layouts and gestures, same shortcuts.

## 2. Main window

- Along the top, right of the window buttons: the phone's tab bar (推荐 / 歌单 / 搜索 / 我的) as a
  glass capsule, and the phone's play bar beside it (turning cover, title or the sung line, previous on
  hover, play/pause, next, thin progress). Clicking the play bar opens the player page.
- The top bar is real Liquid Glass: page content scrolls underneath it. No solid strip behind it.
- Partial two-pane: a tab page fills the window. Opening a playlist, daily songs, charts, history, an
  artist… slides it in as a right pane; the tab page (or the previous route) stays on the left at about
  44 % width. Opening from the right pane pushes it left. Esc / back returns one level; re-selecting the
  current tab returns to its top.
- Background: cover-tinted, as on iOS (纯色 or 灵动 setting).
- Song rows: hover lights the row, click selects, double-click or Return plays from it, ↑/↓ move the
  selection, right-click has the rest (play next, add to playlist, artist, album…).

## 3. Player page

Same functions as the iOS player page except the sleep timer (decided 2026-12-02).

### Layouts

Revised 2026-12-02 (supersedes the four-in-one button):

- Three layouts on **button one** and on a click on the cover, in this order: **仅专辑封面** →
  **专辑外歌词** (cover + lyrics) → **播放列表** (cover + queue) → back. The glyph morphs into the next.
  No lyrics: button one toggles 仅专辑封面 ↔ 播放列表. 封面内歌词 is removed.
- **专辑块** is a mode, not a fourth layout: **button two** enters and leaves it. Gestures:
  - Trackpad pinch anywhere on the player page; mouse wheel only while the pointer is over the cover
    (whole page in 仅专辑封面). Wheel up = zoom in, wheel down = zoom out. On lyrics and the queue the
    wheel still scrolls.
  - Zoom out: the cover shrinks elastically with the gesture, the other covers slowly come in around
    it, then it springs smaller and back up to its tile size and the wall is in place.
  - Zoom in: the cover grows to a cap; past a threshold it carries on to that cap by itself whether or
    not the gesture continues, then shrinks while the surrounding covers jump in, landing in the wall.
  - Released before the threshold: springs back, nothing changes.
- In 专辑块:
  - Contents: the covers of the current queue (one tile per album, the playing one marked), repeated
    so the wall is endless.
  - A mouse drag (click and drag) or a two-finger trackpad scroll, with its momentum, pans; it pans
    without bounds (revised 2026-12-02).
  - Click on the playing tile: back to the player page, the tile growing into the cover.
  - Zoom on a tile (revised 2026-12-02): a pinch zooms the wall about the pointer; past ×1.3 in or ×0.72
    out it carries on by itself into the tile under the pointer and its player page; released before
    that it springs back. A mouse wheel notch either way does the same at once. A tile that is not
    playing changes song first, as a click does.
  - Click on another tile = change song: a queue song → jump to it; otherwise → play now (inserted
    after the current song).
- Only for a queue of more than 10 songs, or 私人漫游 (decided 2026-12-02). Otherwise button two is
  disabled with a tooltip and the gestures do nothing. If the queue stops qualifying while in the wall,
  the wall leaves back to the player page.
- The home page has no 专辑块 entry (decided 2026-12-02); listened albums are under 最近播放.
- Narrow window: the phone's portrait arrangement (small cover + title row on top, content below,
  transport at the bottom). Wide: the phone's landscape arrangement.

### Controls (from iOS `PlayerPage.swift`)

- Top: close (Esc), roam style picker while roaming, translation toggle (the user's 中/A mark from
  Windows `local/translation_icon.py`: each click turns it half a turn clockwise, arcs turning, 中 and A
  staying upright; on/off is told by the pose, not dimming), layout button, 专辑块 button,
  更多 menu.
- 更多: like / unlike, add to playlist, lyric and cover sources, cast and output, lyric font, background
  (纯色 / 灵动, 随副歌变色 for 纯色), light / dark, private DJ and its voice (while roaming).
- Bottom glass card: seek bar (drag to seek, thickens while dragged, dot where the sea changes colour),
  elapsed / remaining time, quality badge (actual quality and source; menu picks quality or Bili
  track), previous / play-pause / next.
- Artist name opens the artist page. Motion cover video plays when the source has one.
- Dragging (click and drag) on an empty part of the player page up, left or right carries the page with
  the pointer; past a quarter of the way, or a quick flick, it closes; otherwise it springs back
  (decided 2026-12-02; the phone's page drag). Covers, lyrics, the queue and controls keep their own
  drags.
- Idle: controls hide after 5 s of no pointer movement while playing, leaving a thin glowing progress
  line; moving the pointer brings them back.
- Trackpad / drag sideways on the cover: previous / next.

### Lyrics

- The phone's reading: the sung line full size, word-timed words fill left to right and rise with a
  highlight (iOS `ReadingLayer`, timings and sizes from the shared `Lyrics/Reading.swift`). Unread
  words show no fill at all. Other lines smaller, softer and blurred by distance.
- Lines move about 300 ms before they are sung; words keep the true time.
- Wheel / trackpad scroll reads ahead; 3 s after the last scroll it returns to the sung line. Clicking
  a line seeks to it. Hover highlight only while browsing, never on the sung line during playback.
- Bracketed (aside) vocals follow the phone exactly: each unit glows as it is read, at full ink even
  after its line; then it breaks into grains and rests as a blur where it was read.
- Line wrapping follows the Windows wrap rules (to be written here after study: **待定**).

## 4. Keyboard

The macOS column is implemented. The Windows column is a proposal (⌘ → Ctrl, ⌥ → Alt): **待定** until
confirmed against existing Windows shortcuts.

| Action | macOS | Windows |
| --- | --- | --- |
| Play / pause | Space | Space |
| Next / previous | ⌘→ / ⌘← | Ctrl+→ / Ctrl+← |
| Seek ±10 s | ⌥⌘→ / ⌥⌘← | Ctrl+Alt+→ / ← |
| Like | ⇧⌘L | Ctrl+Shift+L |
| Player page | ⇧⌘P | Ctrl+Shift+P |
| Next layout (three) | Tab | Tab |
| Search | ⌘F | Ctrl+F |
| Tabs | ⌘1–⌘4 | Ctrl+1–Ctrl+4 |
| Back / close player | Esc | Esc |

Media keys control playback on both. 专辑块 has no shortcut (decided 2026-12-02).

## 5. Island and status-bar state

- Both platforms have an island state and a status-bar state (decided 2026-12-02).
- Windows: the existing placement modes stay — Free, Top, 沉浸栏 (Finder Bar / Tasker Bar) — as
  described in `README.md` § Placement Modes; tray icon. Top has one place, the middle of the screen,
  decided as on macOS (`MacIsland.zone`, 2026-12-08): dragged along the top edge, the pointer over where
  the top island hangs (its width, plus slack: 36 px while already Top, 8 otherwise) is Top, held in the
  middle; anywhere else on the top edge is the status bar; below the top band, free.
- macOS (decided 2026-12-02). Two states, chosen in the menu-bar item's menu: 岛态, 状态栏态, or off.
  - **岛态, notched screen:** a black strip wraps the notch; the cover sits left of the notch and the wave
    right of it, as the iPhone island does.
  - **岛态, no notch:** the same notch shape, hanging from the top edge at the centre (flat top, rounded
    lower corners), in dark-tinted translucent Liquid Glass instead of solid black: cover left, sung line
    in the middle, wave right.
  - **状态栏态, notched screen:** 岛态 plus a lyric block (the sung line) in the menu bar. The user drags
    the block to either side of the notch. Where it joins the island, the black of the notch flows into
    the lyric block as Liquid Glass with a soft gradient edge (no hard seam). Dropped below the island,
    it becomes a taller island with the lyric on a second row (keep it as clean as the iPhone island).
  - **状态栏态, no notch:** no capsule; cover · sung line · wave in the menu bar, menu-bar colours,
    centred by default. It can be dragged sideways along the menu bar, and the place is kept per screen.
  - **Never cover anything:** in both 状态栏态 forms the lyric only uses the free gap between the app
    menus and the status icons. If the line is longer than the gap, it scrolls with both ends faded out.
    If the gap is too small, the lyric hides and only the island parts stay.
  - Hover or click on either state: a **mini player** (bigger cover, title and artist, two or three lyric
    lines, progress, previous / play-pause / next). Clicking it again opens the main window's player page.
  - The lyric uses the player page's reading. No lyrics: the title. Nothing playing: the cover alone.
  - **Menu-bar item:** a small icon plus the sung line (capped width). While 状态栏态 is on, the lyric is
    already in the bar, so the item shows only the icon. Its menu: cover and title, previous /
    play-pause / next, like, 岛态 / 状态栏态 / 关, open the main window, quit.
  - Mapping to Windows: 岛态 ≈ Top, 状态栏态 ≈ 沉浸栏 (Finder Bar). Windows keeps Free and its own
    placements.
  - Implementation notes: the free gap comes from the status-item windows (CGWindowList, no permission)
    and the front app's menu-bar items (Accessibility, which the user grants once). Without that grant,
    the lyric stays right of the notch, or centred, at a conservative width.
- The island's look follows the new player page (same cover, reading and glass), on both platforms.

## 6. Devices and sources

- Output / cast control is per platform. Windows keeps its device chooser and HomePod path
  (`README.md` § Audio Output Devices And HomePod). macOS: AirPlay route picker and local CoreAudio
  outputs; whether several AirPlay receivers can play at once from the app is to be checked honestly
  before any UI promises it (**待定**).
- Multi-source playback with fallback when a source fails: same rules on both (**待定**, to be written
  from the Android / iOS `Player` source order).

## 7. Platform differences (complete list)

| | macOS | Windows |
| --- | --- | --- |
| Toolkit | SwiftUI (`apple/GluSpotMac`), shares `apple/GluSpot` core with iOS | Python / Qt (`local/`) |
| Window chrome | hidden title bar, traffic lights left of the tab bar | own window buttons, same position logic |
| Menus | menu bar commands (播放, 显示) | tray menu + in-window menus |
| Status-bar state | 岛态 / 状态栏态 around the notch + menu-bar item (§5) | tray / taskbar (existing) |
| Haptics | trackpad haptics | none |
| Outputs | AirPlay + CoreAudio | WASAPI + HomePod sender |
| 界面风格 (Windows only) | Liquid Glass only | 我的 › 界面风格 · Windows 专有: 玻璃 (hand-drawn glass matching the Mac, default) or Fluent (Windows 11 acrylic cards, corners ≤ 8) |
