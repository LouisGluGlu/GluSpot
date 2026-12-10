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

## MiSans (the lyrics' typeface)

- Release builds bundle `MiSansVF.ttf`, unmodified, with Xiaomi's agreement next to it
  (`MiSans-License-Agreement.pdf`). The app names the font, and opens the agreement, under 我的 → 关于
  (macOS: Settings → 关于).
- Not in this repository: `packaging/fonts/fetch_misans.py` downloads it from https://hyperos.mi.com/font/
  at build time and checks pinned SHA-256 values. Without it the apps use the system font.
- Copyright Xiaomi Inc. Licensed under the MiSans Font Intellectual Property License Agreement
  (MiSans字体知识产权许可协议): free to use, including commercially, on condition that the software states
  it uses MiSans, the font is not modified, the font files are not redistributed on their own, and every copy
  keeps the copyright notice and the agreement.

## QuickJS-ng (the 自定义音源 script engine)

- Compiled into both apps through `third_party/Package.swift`: the library sources in `third_party/quickjs-ng/`,
  release v0.18.0, unmodified (provenance and file hashes in `GLUSPOT-PROVENANCE.md`).
- Source: https://github.com/quickjs-ng/quickjs
- Copyright (c) 2017-2026 Fabrice Bellard, (c) 2017-2024 Charlie Gordon, (c) 2023-2026 Ben Noordhuis and other
  contributors.
- License: MIT, full text in `third_party/quickjs-ng/LICENSE`.
