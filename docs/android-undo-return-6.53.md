# Android: 撤回 panel and the flight back from the bin (6.53)

Date: 2026-12-02. The Apple reference is on `apple-mac` (see the commit that adds this file). The Android sources are not on the Mac machine; check the Android names before editing. The flight is the reverse of Android's own `PieceFlight`.

## 1. Setting

- 撤回动画: a boolean that is on by default. It is stored under the key `undo.motion`.
- It is a toggle in the 撤回 panel, under 保留步数, with the footer: 撤回删除的歌单时，封面从垃圾桶飞回它原来的位置。

## 2. Which lists come back

When taking back n steps:

1. Note the live list ids before.
2. Revert the steps.
3. The returned lists are the ids that are live now but were not before. This covers a deleted list and a list removed by 合并并删除.

If any came back, publish a `Returning(id = new UUID, ids)`. Clear it after 5 s if nothing handled it, so the page never stays empty.

## 3. The playlists page

**While `undoMotion` is on and a returning id is in `Returning`:**

- The tile keeps its layout slot. That is the reserved place (预留位置).
- The tile is drawn at opacity 0 and scale 0.86.
- A dashed rounded outline marks the slot: radius 16, 2 px wide, dash 7/6, secondary colour at 50 %.

**When `Returning` changes:**

1. Show the bin. It is the same bin as for deleting, at the bottom right.
2. Wait 480 ms, for the 撤回 panel to close and the bin to come up.
3. If the slot or the bin has not been measured, clear `Returning`, hide the bin and stop.
4. Bump the bin once.
5. Fly a `PieceTrip(arts, from = bin, to = slot, back = true)`.

**When each piece lands:**

- Play the nudge haptic.
- On the first landing, clear `Returning` with the compose spring (ratio 0.6, stiffness 420). The tile pops back to scale 1 and opacity 1, and the other pieces settle onto it.

**When the flight ends:** hide the bin.

**When `undoMotion` is off:** clear `Returning` at once. The list just appears, as before.

## 4. The reverse flight (`back = true`)

- The timing per piece `p` is unchanged: a 45 % flight each, with starts staggered over 55 % of the time.
- Replace the eased `e` with one computed from `q = 1 - p`:
  - The scattered point is taken inside the slot (`to`) instead of the source.
  - The far end is the bin's centre (`from`).
  - So at p = 0 the piece sits at the bin, small, and at p = 1 it is at full size in the slot.
- The arc lift still uses `sin(p·π)`.
- Opacity is 1 until the last 12 % of the piece's flight, then it fades out onto the revealed tile.

## 5. The 撤回 panel

The list is unchanged. The panel gets a 完成 button in the confirmation position. On a large screen or desktop-sized window, the panel needs a real size: the Mac uses 480×560. Without one it collapsed to a sliver, cutting rows in half.

## Verification

- Delete a list into the bin, then 撤回 it:
  - The slot holds a dashed outline.
  - The covers leave the bin and the list pops in.
- Turn 撤回动画 off and repeat: the list appears at once.
- 合并并删除, then 撤回: the removed list flies back.
