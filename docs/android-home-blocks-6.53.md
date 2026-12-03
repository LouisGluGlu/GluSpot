# Android: home block sizes, reflow and styles (6.53)

Date: 2026-12-02. Source: the Apple implementation on `apple-mac`, commit `2125a09`.
The Android sources are not on the Mac machine, so this note describes the behaviour to match. It does not name Kotlin symbols beyond `BlockGrid.kt`, which the Swift code cites as its origin. Check the Android names before editing.

## 1. Sizes follow the column count

Before, there was a fixed list of spans: `1x1 2x1 3x1 4x1 1x2 2x2 3x2 4x2 2x3`.

Now the spans depend on the column count:

- Every width from 1 to `cols`, at heights 1 to 4.
- A single column stays at most 2 tall, so 1x3 and 1x4 are not offered.

```
spans(cols) = [(w, h) for h in 1...4 for w in 1...cols if !(w == 1 && h > 2)]
```

Rules that do not change:

- The cost in `nearest(w, h, cols, current)` stays the same: `|w'-w|*10 + |h-h'|*10 + (same as current ? 1 : 0)`.
- Corner commit: 30 % in, 25 % back.

Expected results:

- `nearest(1, 3, cols: 4, current: 1x2)` returns 2x3, as before.
- `nearest(5, 6, cols: 6, current: 4x2)` returns 5x4.

When the corner is pulled, the live height is capped at `span(4) * 1.06`. It was `span(3)` before.

## 2. Reflow (补位) animation

Animate the grid whenever its list of blocks changes or its column count changes, using the compose spring (ratio 0.82, stiffness 420).

Changes the grid's list covers:

- A block is added.
- A block is pinned from a playlist page.
- A block is removed.
- A block is resized.

Column changes include the window or fold width changing.

The effect: neighbours slide into a freed place instead of jumping there.

In Compose, animate each block's placed offset, for example with `animateIntOffsetAsState` or `Modifier.animatePlacement`, keyed by the block id. Do not animate the block being carried or the block being pulled; those follow the finger.

## 3. Styles for the new sizes

### Feature cards (daily, roaming, both charts)

- Pass up to 5 covers instead of 3.
- **Low and long block** (height < 118): the cover pile shows 5 when width > 520, 3 when width > 300, and 1 otherwise.
- **Wide block** (width > height × 1.45):
  - The pile fans out 5 covers with a step of 0.22 × side when width > height × 2.4. Otherwise it shows 3 covers with a step of 0.16 × side.
  - When height > 260: title 30, subtitle 15 with 3 lines.
- **Tall block** (height > width × 1.3, not slim): subtitle lines = `clamp((h - w) / 26, 3, 6)`.
- **Big square** (height > 300): platform mark 24, title 22, subtitle 13.

### Pinned playlist card

- **Long** (width > height × 1.6, height ≥ 118):
  - Background: the cover blurred at radius 28, scaled 1.3, with a 32 % black wash over it.
  - Left: the square cover at side `height - 28`, radius 16, with a shadow.
  - Right: the title at size 26 when height > 220, otherwise 19, up to 3 lines. Under it, 置顶歌单 at 13 and 75 % opacity.
- **Tall** (height > width × 1.35, width ≥ 118): the same blurred background, the square cover on top, and the title (18, up to 3 lines) and 置顶歌单 at the bottom.
- Other sizes keep the existing layouts.

## Verification on Android

- Unit-check `spans` and `nearest` with the two cases in section 1.
- On a device, check each of these:
  - Remove a block, then resize one from 2x2 to 4x3.
  - Rotate or unfold the device so the column count changes. Blocks should glide, not jump.
  - Pin a playlist at 4x2 and 2x4, and confirm the long and tall layouts.
