# Windows: sync suggestions for 6.54 (from the Mac, 2026-12-09)

This is for the Claude session on the Windows machine. The Mac side only writes this document and does not change Windows code (see `win-docs-only`).

Read `docs/plan-6.54.md` (what 6.54 is) and `docs/custom-source-provider-6.54.md` (the provider design, with the Windows file names) first. Port only the items that have a matching surface in the Windows app (`work/win-motion-r1`: `GluSpot.Windows`, `GluSpot.Core`). Write down each item you skip, with the reason.

Reference implementations:

| Item | Apple (`apple-mac`) | Android (PreGluspot `work/android-652`) |
| --- | --- | --- |
| 播放顺序 | `bc572c4` | `50500a1` (`playback/PlayOrder.kt`) |
| 无 background style | `c8a7fd8` | `05a633e` |
| MiSans lyrics | `26fc9c9` (`packaging/fonts/fetch_misans.py`) | `1c416c7` (`ui/LyricFont.kt`, `fetchMiSans` in `app/build.gradle.kts`) |
| 网页登录 | `16170f6` (`UI/WebLogin.swift`) | `412bde2` (`ui/WebLogin.kt`) |
| 自定义音源, Bilibili removed | `037fab6` | `54404ed` (`providers/`, `ui/ProvidersPage.kt`, `cpp/provider_jni.c`) |

Not for Windows (phone layouts): the whole-step bar fold, the play-bar-to-player zoom, 底栏排布 and 固定底栏.

Version: 6.54, file version 6.540.0.0. Keep `local/branding.py`, `GluSpot.spec`, `packaging/windows/version_info.txt` and `README.md` aligned if those still drive the Windows build; otherwise the C# project's own version files.

## 1. 自定义音源 (highest priority)

Replaces the built-in Bilibili fallback. Same script API, same limits, same words as Apple and Android, so one provider script behaves the same everywhere.

### Engine

- Build `third_party/quickjs-ng/{quickjs,dtoa,libregexp,libunicode}.c` and `third_party/gluspot-engine/gs_engine.c` into one DLL (`gluspot_engine.dll`, x64). Defines: `_GNU_SOURCE`, `NDEBUG`. Flags: unsigned `char` (`/J` on MSVC, `-funsigned-char` on clang). QuickJS-ng builds with MSVC 2022 or clang-cl; if MSVC trips on it, use clang-cl.
- The only public header is `third_party/gluspot-engine/include/gs_engine.h`. P/Invoke its eight functions. Strings cross as UTF-8 (`byte[]` / `IntPtr` + `Marshal.PtrToStringUTF8`); every string the engine returns is freed with `gs_free`.
- The host callback (`GsHostCall`) runs on the engine's thread and must not wait. Keep the delegate alive for the engine's lifetime (a field, not a local), or the GC collects it and the DLL calls freed memory.
- One engine per script, on one dedicated thread (stack ≥ 1 MB; the engine caps script stack at 256 KB). Calls run one at a time. A call: set the deadline, `gs_engine_call`, then loop `gs_engine_poll` → if waiting, wait for a settle signal or the deadline without blocking that thread for anything else. Fetch answers arrive on network threads: marshal them onto the engine thread before `gs_engine_settle`. Android's `ProviderEngine.kt` is the closest model (single-thread dispatcher plus a conflated channel).
- Limits: 32 MB heap; search 8 s, resolve 10 s, login 15 s; script source ≤ 1 MB; storage ≤ 64 KB per provider; responses ≤ 8 MB. An "interrupted" failure reads 「超时（N 秒）」.

### Host calls (answer exactly as `ProviderHost.swift` / `ProviderHost.kt`)

- `fetch`: `HttpClient` with no cookie container, no cache, 10 s timeout, `AllowAutoRedirect = false`. Follow redirects yourself (≤ 5) only when the target passes `manifest.allows`; otherwise hand the 3xx back to the script and log 「重定向被拦下：…」. `allows`: a declared host (and the declared port, if any) over https, or over http only when the host is on the local network (10/8, 172.16/12, 192.168/16, 127/8, `localhost`, `*.local`). `responseType` json (default; a non-JSON body fails with 「响应不是 JSON（HTTP n）」), text, or bytes (base64). Answer `{status, url, headers (lower-case names), body}`.
- `storage.get` / `storage.set`: one JSON object per provider id. Store it with DPAPI (`ProtectedData`, CurrentUser) under the GluSpot settings folder, not in plain settings.
- `crypto`: md5/sha1/sha256 digests, HMAC (an empty key equals one zero byte), AES cbc/ecb/gcm (GCM output is ciphertext + 16-byte tag), RSA public-key encryption with `pkcs1` or `none` padding from an SPKI or PKCS#1 PEM, base64, randomHex. Defaults for encodings are in `ProviderCrypto.kt`.
- `log`: strip query strings from addresses before logging (`ProviderHost.clean`); keep at most 200 lines.
- `cancelled`: true once the song the call was for is no longer wanted.

### Store and matching

- Keep scripts as `<id>.js` plus `providers.json` (manifest, SHA-256, enabled, origin, addedAt) under the GluSpot data folder. Refuse to run a script whose SHA-256 no longer matches 「脚本文件和保存时不一致，请重新添加」.
- Five failures in a row pause a provider until the next start.
- `SourceMatch` replaces `BiliMatch`: copy the scoring from Android `net/SourceMatch.kt` (the Apple `Match.swift` is the same). Accept at 70. Rank offers by: reaches the chosen quality first, then match score, then the user's provider order (`SourceMatch.prefer`). Provider qualities are `standard / exhigh / lossless / hires`; map the eight menu levels with `providerQuality`.
- In `PlaybackService.ResolveAsync()`: a song id `ext:<provider>:<track>` (or one a provider `claims`, such as old `kg:bv…` imports) always plays from that provider. Otherwise, when the platforms refuse or give only a trial clip and 音源智能匹配 is on and consented, use `ProviderStore.match`. Cache candidates per song for 90 minutes; a candidate picked in the player's quality menu wins while it is still found (keep up to 500 picks).
- Provider headers go through `StreamProxy` as Bilibili's did, only to the address's host.
- Import: the Bilibili pass becomes 「正在从自定义音源找」, only when a provider is enabled; options use platform `ext` and ids `ext:<provider>:<track>`; the state label is 自定义音源 (read the stored old value as the same state).

### Settings page 自定义音源

Same words as Apple/Android (`ProvidersPage.swift`, `ProvidersPage.kt`):

- 音源智能匹配 switch, off by default. Turning it on the first time shows the consent dialog 「打开音源智能匹配」 with 「我已了解」.
- The list: name, version, author, hosts, signed-in account, last error, 「连续失败，本次运行期间已暂停」; an enable switch; drag (or arrows) to reorder.
- Add: 粘贴脚本 (≤ 1 MB), 从文件导入, 从网址导入（只下载一次, https only). Every add goes through a review: name, ID, version, author, description, origin, the hosts (new ones marked 新增, LAN ones 「局域网，可用 http」), capabilities, login kind, qualities, claims, and the SHA-256. Replacing a provider keeps its storage.
- Detail: login (the manifest's form fields, or a QR code polled every 2 s for 3 min), 测试搜索 with scores, 编辑脚本, 导出脚本, 删除音源 (deletes its storage too).
- 调试日志 with 清空日志.
- The player's quality menu lists the other candidates as 「自定义音源候选」 with their scores.

### Bilibili removal and migration

- Delete `GluSpot.Core/Net/Bilibili.cs`, the Bilibili login, account card and the 补全音源 (`BiliFallback`) switch.
- At start, delete the saved Bilibili session and the `BiliFallback` setting. Do not turn 音源智能匹配 on from it.
- Do not bundle, recommend or link any provider script. The docs' `docs/providers/subsonic.js` is an example for one's own server.

### Tests

- Run `docs/providers/conformance/sandbox.js` and `storage-crypto.js` with the expectations in Android `ProviderEngineTest.kt` (eval, `Function`, `import`, undeclared hosts all fail; an endless loop stops within the deadline; memory runs out safely; no `setTimeout`/`require`/`process`/`std`/`os`; storage and crypto answers).
- The Subsonic example end to end against a local test server (Navidrome or a small mock on 127.0.0.1:4533 with users `me` / `test-pass`), skipped when none runs.
- Ship the QuickJS-ng `LICENSE` in About (关于) and in `THIRD_PARTY_NOTICES.md`; a test checks the shipped copy equals `third_party/quickjs-ng/LICENSE`.

## 2. 播放顺序

- The player's order button cycles 列表循环 → 随机播放 → 单曲循环. The setting key stays `repeat`; values `all`, `shuffle`, `one` (old values read as before).
- 随机播放 deals one round at a time: the next song is always known, and 上一首 goes back in the order songs were heard. Deal a new round when shuffle is turned on, when the user jumps to a song (not a plain next/previous), or when the last song of the round starts. The queue page keeps showing the list in its own order.
- 单曲循环 repeats at the natural end; 下一首 still moves on.
- In 私人漫游 the button offers only 漫游 and 单曲循环.
- Tests: one round never repeats a song; back after shuffling returns to the previously heard song; switching back to 列表循环 continues from the current song.

## 3. 无 background style

- A third 背景样式 stored as `none`, next to 纯色 and 灵动: plain `#101114` (dark) / `#F7F7F5` (light) following 深浅色; no cover colour on the library, play bar, player page or the island; no chorus colour change.
- With 配色 = 跟随封面, the accent becomes neutral: `#7A7A80` on dark (prominent buttons keep readable white labels), `#1C1C1E` on light. A custom accent stays as chosen.
- The selected tab is marked by its lens alone.

## 4. 网页登录 for NetEase

- Beside the QR code: a 网页登录 button and the hint 「在网易云的官方网页上用手机号、验证码或密码登录；GluSpot 只取登录后的会话，看不到你输入的内容。」.
- Open `https://music.163.com/#/login` in WebView2 with a fresh user data folder in a temp directory (deleted afterwards), so nothing of the page's session stays on disk.
- Poll `CoreWebView2.CookieManager.GetCookiesAsync` for `music.163.com` every 0.5 s. When `MUSIC_U` appears, hand only `MUSIC_U` and `__csrf` to the NetEase client (drop `MUSIC_A`), close the window, and verify with `/api/w/nuser/account/get`. Keep the session only if it answers with an account; otherwise clear it and show 「网页登录没有成功，请再试一次，或者扫码。」.
- Do not follow links out of the page to other schemes.
- The user tests sign-in with their own account; do not sign in for them.

## 5. MiSans in the lyrics (optional on Windows)

Apple and Android now show lyrics and translations in MiSans. On Windows this is optional; do it only if the lyric renderer can load a private font.

- Never commit the font. At packaging time, download from Xiaomi and check the pins in `packaging/fonts/fetch_misans.py` (archive, `MiSansVF.ttf` inside it, and the agreement PDF). Without the font, use the system font silently.
- Use the variable font. Map the four 字重 to its named instances: 400 → 330 (Regular), 500 → 380 (Medium), 700 → 630 (Bold), 900 → 700 (Heavy).
- Ship the agreement next to the font. Credit it in 关于: 「歌词和翻译使用小米 MiSans 字体，依照《MiSans 字体知识产权许可协议》使用。」 Add a THIRD_PARTY_NOTICES section like Android's.

## Checks on real Windows

- 自定义音源: add the Subsonic example (pointed at a test server), sign in, turn on 音源智能匹配, play a song no platform has, seek, skip, and change quality; pick another candidate from the quality menu; delete the provider and check that an imported `ext:` song says 「音源已移除」.
- An old install that had Bilibili signed in: after the update, no Bilibili session or setting remains, and 音源智能匹配 is off.
- 播放顺序 across a playlist and in 私人漫游.
- 无 under light and dark, with 跟随封面 and with a custom accent.
- 网页登录 with the user's own account, by the user.

## 同步提醒（2026-12-09，来自 Mac）

- 安卓 6.53 的 12-10 安装包更新（搜索排序与 Windows 一致：多平台都靠前的原唱优先）只在 Windows 这台机器上，PreGluspot 的 `work/android-652` 和 `main` 里都还没有（`AppViewModel.mergeSearch` 仍按平台轮流排）。请先把它推到 `work/android-652`，再从那里打正式签名 APK，否则新 APK 会丢掉这次搜索修复。
- `docs/android-6.53-sync.patch` 已并入 `work/android-652`（`6e3f06d`，versionCode 656），并合并进 PreGluspot `main`（`64b5091`）。
- iOS / macOS 6.53 build 5（`938d66d`）已替换 v6.53 发布资源；Windows 与 Android 资源未动。
