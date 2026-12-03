# Windows: sync suggestions for 6.53 (from the Mac, 2026-12-02)

This is for the Claude session on the Windows machine. The Mac side only writes this document and does not change Windows code (see `win-docs-only`).

Reference implementation: branch `apple-mac`, commits `2125a09`, `7560216`, `3621fff`, `d6afaed`, `6ff3897`. The Android counterparts are in `android-home-blocks-6.53.md` and `android-undo-return-6.53.md`, and in the Android patch `android-6.53-sync.patch`.

Read `README.md` and `docs/desktop-spec.md` first. Port only the items that have a matching surface in the Windows app. Write down each item you skip, with the reason. Keep all data access behind `api/providers.py`.

## 1. Island 外观: 玻璃 / 纯色 (highest priority; the island is a Windows surface)

### Setting

- Add 外观 to settings, next to the island placement, with two choices: 玻璃 (the default) and 纯色.
- Store it as a new setting key under the GluSpot namespace.

### 纯色

- The whole island is one colour, chosen by the same rule as the library and player page:
  - 颜色一 is the cover's 纯色 colour.
  - When 随副歌变色 is on, it blends to 颜色二 as the chorus arrives (the sea plan's coverage at the current position).
  - With no cover colour, the island is solid black.
- There is no glass rim.

### Top placement, all styles

- **No flare.** Remove the outward curve where a top island meets the screen edge. Every style now has square top corners (the Mac's `flare` is 0 everywhere).
- **Colour on top.** This applies to the 纯色 theme, and also to 外观 纯色 under any theme:
  - A hairline of black runs along the screen edge (1.5 px, at most 4 % of the island's height).
  - The colour is reached at 10 % of the height.
  - The colour fills the remaining 90 %.
- **Words.** On the coloured top, words take the colour's own ink (black or white, from the sea field), not forced white. A black top island, which is glass under the 灵动 theme, keeps white words.

### Glass rim (玻璃)

- The clear-glass edge that showed on the left, right and bottom now shows **only along the bottom**.
- The left, right and top are the solid face.
- In the Mac's mask, the left, right and top insets are negative, so those sides are fully covered, and only the bottom inset fades.

### Checks on real Windows

- Top, Free and 沉浸栏 placements, under both the 纯色 and 灵动 themes, each with 玻璃 and with 纯色.
- A song with no cover.
- A song with a chorus while 随副歌变色 is on: the island blends from 颜色一 to 颜色二.
- Ink contrast on both light and dark colours.

## 2. Home blocks (only if the Windows library has the editable home grid)

- **Sizes follow the column count.** Every width from 1 to `cols`, at heights 1 to 4. A single column stays at most 2 tall. Unit tests:
  - `nearest(1, 3, cols 4, current 1x2)` returns 2x3.
  - `nearest(5, 6, cols 6, current 4x2)` returns 5x4.
- **Reflow (补位).** Blocks glide into freed places whenever the block list or the column count changes, using the compose spring (ratio 0.82, stiffness 420). The cases are add, pin, remove, resize, and a window width change.
- **Feature cards.**
  - Low blocks over 520 px wide pile 5 covers.
  - A wide block more than 2.4× its height fans 5 covers.
  - Big blocks scale their type: over 260 px tall, title 30 and subtitle 15; over 300 px tall, title 22 and mark 24.
  - Tall blocks show `clamp((h - w) / 26, 3, 6)` subtitle lines.
- **Pinned playlist.**
  - A long block (w > 1.6h): the cover on the left, the name beside it.
  - A tall block (h > 1.35w): the cover on top.
  - Both over the cover blurred (radius 28, scaled 1.3, with a 32 % black wash).

## 3. 撤回 (only if the Windows library has the playlist bin and the undo log)

- **The panel needs a real size.** On the Mac it collapsed to a sliver; it is now 480×560, with a 完成 button.
- **The flight back from the bin.** After 撤回 restores a deleted list:
  1. Its tile keeps its slot at once, invisible and marked by a dashed outline (radius 16, 2 px, dash 7/6).
  2. The bin comes up.
  3. After 480 ms, the covers fly out of the bin along the delete arcs, played in reverse.
  4. The first cover to land reveals the tile; the rest settle onto it.
  5. The bin goes away.
- **The restored ids** are the live list ids after the revert minus the ids before it. This covers 删除 and 合并并删除. Clear them after 5 s if no page handled them.
- **Setting.** 撤回动画, on by default, shown in the 撤回 panel. When it is off, the list just appears.

## 4. Report back

List what was ported, what was skipped and why, and the test results compared with the Windows baseline (`REFACTOR.md`).
