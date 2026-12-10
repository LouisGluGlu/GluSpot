# Windows: suggestions for the 6.53 motion update (from the Mac, 2026-12-09)

This is for the Claude session on the Windows machine. The Mac side writes only this document and changes no Windows code (see `win-docs-only`).

Reference implementation:

- iOS: branch `apple-mac`, commit `0775e98`.
- Android: `LouisGluGlu/PreGluspot` `work/android-652`, commit `0cf07dd`.

The Windows files named below are on `origin/work/win-motion-r1`, as read on 2026-12-09.

## What changed on the phones

1. **Bars fold in whole steps.**
   - The tab bar and play bar no longer follow the finger.
   - A scroll only decides: after 36 pt/dp one way they fold or open completely, on a spring, and never rest half way.
   - At the page's top or end they open.
2. **The player page grows out of the play bar and shrinks back into it.**
   - On iOS this is the system zoom transition from the play bar. Android already did this with `sharedBounds("island")`.
   - Swiping down to close shrinks the page from where the finger left it.
3. **The library's own motion holds still under the player page.**
   - It stops from the moment the page starts to open, and starts again 600 ms after the page has closed.
   - On iOS, the simulator measurement while playing went from about 24–30 dropped frames to 0 when opening, and from about 51–59 to 0 during the close transition itself.
   - The motion that pauses:
     - iOS: the bar's water ripple, the turning record, the feature cards' light, the background blobs.
     - Android: the dynamic library background.

## What to port on Windows

### A. Hold the home page's motion still under the player (recommended)

- `FeatureCard` (`HomeParts.cs`) runs a 15 fps `CompositionTarget.Rendering` loop from `Loaded` until `Unloaded`. While `PlayerPage` covers the library, it is still Loaded.
- `MainWindow.OpenPlayer` / `ClosePlayer` (`MainWindow.xaml.cs`) already tell the play bar through `_bar.Covered(bool)`. Add the same signal for the library:
  - on open, stop `FeatureCard.Run` at once;
  - on close, start it again 600 ms later. That is after the 560 ms hide timer, so the slide away is not competing with it.
- Check any other library surface that runs per frame while the player is up:
  - `CoverStack` glides only while moving, so it needs nothing.
  - Cats and DjFace only matter if they are on the library page.
- The phase must continue from where it stopped, with no jump. Keep the elapsed time and add to it, as `BlobBackground.kt` now does with `from + elapsed`.

### B. Player page from the play bar (only in the `_phone` layout, optional)

- In the narrow `_phone` layout the page rises from the bottom by `Translation`.
- To match the phones, it could start from the play bar's rect instead: scale and translate from the bar's bounds to full size with `Motion.Sheet`, and back on close.
- The wide layout drops from the top and has no play bar to grow from. Leave it as it is.
- Skip this if `Translation` + scale on `Player` costs frames on real hardware. A smooth slide beats a stuttering zoom.

### C. Whole-step fold (skip unless a folding bar exists)

- No Windows surface folds a tab bar with the scroll; `fold` in the Windows app refers to the island only.
- If the `_phone` layout gains one later, use the same rule: decide on 36 px of travel one way, then spring whole.
- The rule is in `FoldTracker.kt` and `Bars.swift`; their tests are `Round653Test.barsFoldWholeSteps` and `CoreTests.testBarsFold`.

## Checks on real Windows

- With music playing and 推荐 showing, open and close the player ten times. Watch for hitches during the slide, with and without step A.
- After closing, the feature cards' light continues from where it was, with no jump, about 0.6 s later.
- If B is done: in the narrow layout the page grows out of the play bar and shrinks back into it, including when closed with Esc or the close key.
- Write down each item you skip, with the reason.
