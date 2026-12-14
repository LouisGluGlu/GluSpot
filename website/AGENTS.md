# Website Instructions

## 2026-12-14 · 6.54.0 album and record player

- Check the native interfaces before selecting features for the site. Select a few actions, use brief, direct Chinese copy, and take inspiration from Apple and Flyme in the spacing, hierarchy and movement. Keep GluSpot’s own cover-derived palette.
- Use the three existing demo songs only. Keep all personal accounts, playlists, history, settings, screenshots of real desktops, logs and test data outside the site and release packages.
- The opening visual is the interactive sleeve in FirstRecord.jsx. The records demo in Records.jsx and records.css includes black and coloured vinyl, CD, the cover row and optional cover lyrics. AlbumPreview.jsx links search to records. The four-device preview now lives in the overview. At 860 px the hero stacks. At 960 px the header navigation becomes a menu.
- Choose the iPhone and iPad system requirement from the actual iOS build. 6.54.0 uses one unsigned IPA for iOS and iPadOS 17.0 or later. The earlier 6.53 download requires 26 or later.

## 2026-12-03 rebuild: new interface, shared icon

User requests: "更新一下官网的图标，每个发行版都共用一个图标（小猫与 gluspot）……做好新版界面演示与说明", then "橘猫元素过多，少了对 gluspot 本身的讲解与功能展示，以及交互页面做的比较潦草". This section supersedes every older note; the 6.41x Qt chapters (island story, vessel pill, alpha-video lyrics, DJ rings, listening room) were replaced entirely and their files deleted.

- Brand: the only cat on the page is the shared app icon (`public/assets/icon.png`, favicon, apple-touch-icon; see `brand-provenance.json`), plus the canvas `CatLoader` (port of `CatArt.swift`) shown only while the download cards look up releases. Do not add mascot decorations, cat sections or orange-cat copy; spend the space on explaining GluSpot and on demos.
- Structure: intro icon → hero → `#records` → `#what` overview (源 / 海 / 库 / 岛 / 声) → `#tour` sticky phone walkthrough (home, folding tab bar, player, lyrics, backgrounds) → `#sources` search + playback-order demo → `#player` landscape player with the app's lyric settings → `#home` editable home cards → `#mac` Mac island → `#more` (sleep timer demo + six feature cards) → `#download` four platform cards → footer credits.
- Files: `App.jsx` (shell, intro, header, footer), `Sections.jsx` (all sections), `Phone.jsx` (Fit scaler, phone chrome, Backdrop, Lyrics, Home/Player screens), `Demos.jsx` (SourcesDemo, PlayerDemo, SleepDemo), `HomeGrid.jsx`, `MacIsland.jsx`, `Cat.jsx` (AppIcon, CatLoader), `data.js`, `lib/motion.js`, `releases.js`. CSS: `base.css` (tokens, header, intro, hero), `site.css` (everything else). `storyTimeline.js` stays only because `motion.js` and its tests use it.
- Redraws are built from the SwiftUI source (RootView, HomePage, PlayerPage, LyricView, the Mac island) and are labelled 网页示意 wherever they appear. The search demo's per-catalogue hits are illustrative data and say so. The sleep slider uses the app's curve (1 + 400·p² minutes, max 6 h 41 min).
- Fixed-size designs are drawn at app sizes (phone 390 × 844, landscape 1180 × 600, Mac 1180 × 460 / 560 × 340 narrow) and scaled with `Fit`. Clocks (`useClock`) run only while the demo is on screen, the page is visible and motion is allowed.
- Global class names `.head`, `.card`, `.bars`, `.meta` already carry layout; give demo internals their own names (`.island-head`, `.island-card`, `.eq`) to avoid clashes.
- Downloads: four cards (Windows / macOS / iOS / Android), each following its own newest public release including prereleases, matched by asset name in `releases.js`; skip drafts and incomplete uploads; link the asset only when it lives under the repository's release downloads; fall back to the release list, never a pinned version.
- Truthfulness: Airport Bar shows no lyrics. Public copy says 在线音乐 with no platform names or logos. Lyric excerpts and translations are the user-supplied rows in `data.js`; the page plays no audio.
- Breakpoints checked 2026-12-03: 375 × 812, ~600 and 800 wide panes, 1440 × 900. Below 640 px the grids go to one column and the home demo starts at 2 columns.
- No new npm dependencies.

## Durable product rules (still in force)

- Showcase Chace — The Rain Song, Alicks — Ibuprofen, and goodboy noah — Airport Bar (original upload, not the later remix). Covers stay upright, square, uncropped, without rotation, skew or perspective.
- This is a silent interaction demo, not music streaming. Keep the simulated desktop a generated illustration, never a user's desktop.
- `prefers-reduced-motion`: no intro, no reveal or loop animation, demo clocks stop.
- Deployment: https://gluspot.top/ is served by Cloudflare Pages project `gluspot-website` (https://gluspot-website.pages.dev). The GitHub integration builds `main` with root `website`, command `npm run build`, output `dist/client`; pushes to `main` deploy automatically. Keep the Workers/Sites alternative configuration intact. Record each verified deployment in `DEPLOYMENT.md`.

Run the local server yourself and open the preview in the browser available to this environment. Do not give the user server-start instructions when you can run it. When the user gives durable design feedback, record it here.

Keep `.openai/hosting.json`, `worker/index.js`, `scripts/prepare-sites-build.mjs`, and `tests/sites-worker.test.mjs` intact so the same build can be handed to Sites. Before a handoff, run `npm run build` and `npm run test:sites`; the build must leave `dist/client/index.html`, `dist/server/index.js`, and `dist/.openai/hosting.json`.
