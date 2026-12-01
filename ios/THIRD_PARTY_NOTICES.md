# Third-party notices (GluSpot iOS)

## AndroidX Palette

- Adapted in Swift: `GluSpot/Sea/CoverPalette.swift`, from `ColorCutQuantizer.java` and the default filter in `Palette.java`.
- Source: https://github.com/androidx/androidx (`palette/palette`)
- Copyright The Android Open Source Project.
- License: Apache License 2.0, https://www.apache.org/licenses/LICENSE-2.0
- Changes: rewritten in Swift, only the swatch pool is kept (no targets, text colours or regions), drawn with Core Graphics.

## spotDL

- The shape of the score in `GluSpot/Net/Match.swift` (`TrackMatch`) follows spotDL's matcher; no code is included.
- Source: https://github.com/spotDL/spotify-downloader
- License: MIT.

## @yakult-green-tea/qq-music-api (QQ Music sign-in protocol)

- Ported, not bundled: `GluSpot/Net/QqMusic.swift` re-implements in Swift the QR sign-in channel and the authenticated
  playlist and play-URL calls of version 3.1.4, by way of GluSpot Android's `QqMusic.kt`.
- License: MIT.

## bloub (the 私人 DJ face)

- `GluSpot/UI/DjFace.swift` follows the face measurements of Jérémy Perret's bloub, by way of GluSpot Android's
  `BroadcastIndicator.kt`. No code is bundled.
- License: MIT.
