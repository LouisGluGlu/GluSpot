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
  current tab returns to its top. 专辑块 covers both panes.
- Background: cover-tinted, as on iOS (纯色 or 灵动 setting).
- Song rows: hover lights the row, click selects, double-click or Return plays from it, ↑/↓ move the
  selection, right-click has the rest (play next, add to playlist, artist, album…).

## 3. Player page

Same functions as the iOS player page except the sleep timer (decided 2026-12-02).

### Layouts

- Four layouts, in this order (decided 2026-12-02): **专辑外歌词** (cover left, lyrics right),
  **仅专辑封面**, **播放列表** (cover left, queue right), **专辑块** (album mosaic from play history,
  most-played larger). 封面内歌词 is removed.
- One layout button ("four in one"), single click steps to the next layout; its glyph morphs from one
  layout's icon to the next. No picker. Tab does the same.
- Clicking the cover also steps to the next layout (decided 2026-12-02).
- No lyrics: 专辑外歌词 shows as 仅专辑封面; the button then skips the lyrics layout.
- Narrow window: the phone's portrait arrangement (small cover + title row on top, content below,
  transport at the bottom). Wide: the phone's landscape arrangement.

### Controls (from iOS `PlayerPage.swift`)

- Top: close (Esc), roam style picker while roaming, translation toggle, layout button, 更多 menu.
- 更多: like / unlike, add to playlist, lyric and cover sources, cast and output, lyric font, background
  (纯色 / 灵动, 随副歌变色 for 纯色), light / dark, private DJ and its voice (while roaming).
- Bottom glass card: seek bar (drag to seek, thickens while dragged, dot where the sea changes colour),
  elapsed / remaining time, quality badge (actual quality and source; menu picks quality or Bili
  track), previous / play-pause / next.
- Artist name opens the artist page. Motion cover video plays when the source has one.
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
| Next layout | Tab | Tab |
| Search | ⌘F | Ctrl+F |
| Tabs | ⌘1–⌘4 | Ctrl+1–Ctrl+4 |
| Back / close player | Esc | Esc |

Media keys control playback on both.

## 5. Island and status-bar state

- Both platforms have an island state and a status-bar state (decided 2026-12-02).
- Windows: the existing placement modes stay — Free, Top, 沉浸栏 (Finder Bar / Tasker Bar) — as
  described in `README.md` § Placement Modes; tray icon.
- macOS: island 待定 (position, e.g. under the notch / top centre; collapsed and expanded contents);
  status-bar state 待定 (menu-bar item showing what, e.g. cover + sung line, and what its menu holds).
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
| Status-bar state | menu-bar item (待定) | tray / taskbar (existing) |
| Haptics | trackpad haptics | none |
| Outputs | AirPlay + CoreAudio | WASAPI + HomePod sender |
