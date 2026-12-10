# 6.54 自定义音源（Provider）技术方案

日期：2026-12-09。状态：**方案稿，待确认，未改代码。**
依据：用户 2026-12-09 的要求：官方不再内置 Bilibili 这类第三方音源；用户可以自己编写、粘贴或导入 Provider 脚本，接入 Bilibili、其他平台或个人 NAS；保留原生平台的登录、会员、高音质能力；保留 B 站补全的匹配思路；四个平台都要兼容，自定义脚本要安全。

> 本文不是法律意见。涉及版权、平台协议的部分写的是工程上的风险判断，正式发布前建议请律师看一眼「免责与同意」这一节。

## 1. 现状（已读代码）

四个平台的取流顺序是同一套结构，B 站补全在最后一档：

| 平台 | 取流入口 | B 站相关 |
| --- | --- | --- |
| iOS / macOS | `apple/GluSpot/Lyrics/LyricService.swift` 的 `Streams.stream()`：先取歌曲自己的平台，再取已登录平台上的同一首（`neteaseTwin`、`QqMusic.twin`），最后在 `biliFallback` 打开时用 `Bilibili.match()` | `Net/Bilibili.swift`（WBI 签名、扫码登录、DASH 取音轨）、`Net/Match.swift` 的 `BiliMatch`（打分）、导入页的 `kg:bv…` 曲目、播放页的音轨选择 |
| Android | `playback/PlaybackService.kt` 的 `orBilibili()` 包在平台取流外面 | `net/Bilibili.kt`、`net/BiliMatch.kt`，设置项 `bili_fallback`，`AppViewModel` 里的 B 站登录 |
| Windows（`work/win-motion-r1`） | `GluSpot.Windows/PlaybackService.cs` 的 `ResolveAsync()`，`BiliFallback` 为真时调用 `Bilibili.MatchAsync()`；B 站要的请求头由 `StreamProxy` 本地代理补上 | `GluSpot.Core/Net/Bilibili.cs`、`GluSpot.Core/Library/BiliMatch.cs` |
| 旧桌面版（Python） | 6.53 起不再发布，本方案不涉及 | — |

`BiliMatch` 的打分思路，三端相同：
- 标题：核心标题包含得 40 分；否则按字符重合率，重合低于 60% 直接淘汰。
- 歌手：歌手名必须出现在视频标题或 UP 主名里，否则淘汰，避免同名同长度的翻唱混进来。
- 时长：相差 8 秒内 +25 分；明显不对的扣 35 分。
- 版本：带「翻唱、伴奏、Live、DJ、加速……」而原曲没有的，每个词扣 25 分。
- 加分：音乐分区、「官方、无损」等词、播放量。
- 合格线 70 分。最多取前三个候选，按音质择优。

这套思路本身不绑定 B 站，可以抽出来给所有音源共用。

## 2. 目标与边界

**要做：**
1. 删除四端内置的 B 站补全、B 站登录和 B 站搜索。GluSpot 安装包里不再带任何第三方音源的访问代码。
2. 新增「自定义音源」：用户粘贴、导入文件或输入地址添加 Provider 脚本，可以启用、停用、排序、编辑、删除。
3. 新增总开关「音源智能匹配」。打开后，原生平台放不了（或只有试听）的歌，由已启用的 Provider 搜索候选，经过统一的加权匹配，**先按用户选择的音质**择优播放。
4. 同一份 Provider 脚本在 Windows、macOS、iOS、Android 上表现一致。

**不做：**
- 不内置、不推荐、不链接任何第三方音源脚本；官网、README 和 App 里都不放「音源下载」入口。
- 不做脚本市场，也不做自动订阅更新。
- 原生平台（网易云、QQ 音乐、Apple Music、酷狗）的登录、会员和高音质流程不动，Provider 只排在它们后面。

## 3. 总体结构

```
播放一首歌
 ├─ 1. 原生平台：歌曲自己的平台 → 已登录平台上的同一首（现有逻辑，不变）
 ├─ 2. 音源智能匹配（开关打开，且第 1 步没有拿到完整音源）
 │     ├─ 每个已启用的 Provider：search(歌曲信息) → 候选
 │     ├─ 宿主统一打分（SourceMatch，由 BiliMatch 推广而来）→ 合格的候选
 │     ├─ 取前几名 resolve(候选, 想要的音质) → 实际音源
 │     └─ 择优：音质档位 > 匹配分 > 用户给 Provider 排的顺序
 └─ 3. 只有试听 → 播试听，并提示用户
```

导入歌单里来自某个 Provider 的曲目，id 记为 `ext:<providerId>:<trackId>`，直接交给那个 Provider 播放，和现在 `kg:bv…` 的处理方式相同。

## 4. Provider 脚本格式

**单个 JavaScript 文件**，头部是 JSON 清单。用户可以整段粘贴，也可以作为 `.js` 文件导入。

```js
/* @gluspot-provider
{
  "apiVersion": 1,
  "id": "my-nas",                  // 小写字母、数字、连字符，安装后不可改
  "name": "我的 NAS",
  "version": "1.0.0",
  "author": "someone",
  "description": "Navidrome 上的个人曲库",
  "hosts": ["music.example.lan", "192.168.1.20:4533"],   // 只能访问这些主机
  "capabilities": ["search", "resolve", "login"],
  "login": "form",                  // none | form | qr | web
  "qualities": ["lossless", "exhigh", "standard"]
}
*/

export async function search(query, ctx) { ... }   // 返回候选数组
export async function resolve(track, ctx) { ... }  // 返回播放地址
export async function login(input, ctx) { ... }    // 可选
export async function account(_, ctx) { ... }      // 可选；第一个参数总是 null
```

### 4.1 Provider 必须或可以实现的函数（API v1）

| 函数 | 必需 | 输入 | 输出 |
| --- | --- | --- | --- |
| `search(query, ctx)` | 是 | `{ title, artist, album, durationMs, keyword }`。智能匹配时宿主传入歌曲信息，搜索页传入关键字 | `[{ id, title, artist, album?, durationMs?, cover?, qualities?, signals? }]`，最多 30 条 |
| `resolve(track, ctx)` | 是 | `{ id, quality }`，`quality` 取值 `hires / lossless / exhigh / standard` | `{ url, headers?, format?, bitrate?, quality, expiresAt?, alternatives?: [同结构] }` |
| `login(input, ctx)` | 否 | `form` 方式是 `{ fields }`；`qr` 方式是 `{ step: "start" }` 和 `{ step: "poll", key }` | `{ state: "done" \| "waiting" \| "qr", qrText?, message? }` |
| `account(_, ctx)` | 否 | `null`（所有函数都是「输入, ctx」两个参数） | `{ name, avatar?, vip? }` 或 `null` |
| `lyrics(track, ctx)` | 否（以后再说） | — | v1 不接，歌词仍走现有的歌词服务 |

- `signals` 是 Provider 给宿主的额外打分依据，例如 `{ plays, official, category }`，宿主决定怎么用，Provider 不能自己给分。
- `qr` 登录时，二维码由宿主绘制，Provider 只返回二维码内容。宿主不提供网页视图给 Provider，避免脚本借网页拿到别的站点的 Cookie。

### 4.2 宿主提供给脚本的能力（`ctx`）

| 能力 | 说明 | 限制 |
| --- | --- | --- |
| `ctx.http.fetch(req)` | `{ url, method, headers, body, responseType: "json" \| "text" \| "bytes" }` | 只能访问清单 `hosts` 里的主机；默认只允许 https。局域网地址（10/8、172.16/12、192.168/16、`.local`）在清单里声明后允许 http。不能跟随重定向到未声明的主机；响应最大 8MB。不带任何原生平台的 Cookie |
| `ctx.storage` | 这个 Provider 自己的键值存储，用于会话和设置 | 每个 Provider 最多 64KB；放在钥匙串、DPAPI、EncryptedSharedPreferences 里；读不到别的 Provider 的数据 |
| `ctx.crypto` | md5、sha1、sha256、hmac、aes-cbc/gcm、rsa 公钥加密、base64、随机数 | 纯计算，供签名类接口（例如 WBI）用 |
| `ctx.log(msg)` | 写进「自定义音源」页面的调试日志 | 宿主会去掉网址里的查询参数；日志最多保留 200 行 |
| `ctx.cancelled` | 用户切歌时变为 true | — |

**没有的能力**：文件系统、进程、剪贴板、定时器以外的系统接口、加载其他代码（`eval`、`Function`、`import()` 都关掉）、访问原生平台的账号。

## 5. 脚本引擎：四端统一用 QuickJS-ng（推荐）

| 方案 | 做法 | 优点 | 缺点 |
| --- | --- | --- | --- |
| **A. QuickJS-ng 嵌入四端（推荐）** | 把 quickjs-ng（MIT，一个 C 库）放进 `third_party/quickjs-ng`。Apple 直接编进工程；Android 用已有的 NDK 构建（项目已经用 NDK 编 AirPlay）；Windows 编成 DLL，P/Invoke 调用 | 四端是同一个引擎、同一种 JS 语义；有内存上限（`JS_SetMemoryLimit`）和中断回调（`JS_SetInterruptHandler`）做超时；能在创建上下文时不加 `eval` | 要写三份很薄的桥接（Swift、JNI、C#），并多维护一个原生库 |
| B. 各平台自带引擎 | Apple 用 JavaScriptCore，Android 用 quickjs-kt，Windows 用 Jint | Apple 不用加依赖 | 三个引擎语义有差别，同一脚本的结果可能不同；JavaScriptCore 的公开接口没有内存上限和执行时限 |

选 A。理由：用户要求跨四端兼容；安全限制（内存、超时、禁止 eval）在 A 里四端写法相同，可以共用一套一致性测试。

**运行方式**：
- 每个 Provider 一个独立的 runtime。每次调用设内存上限 32MB；`search` 超时 8 秒，`resolve` 超时 10 秒，`login` 每步超时 15 秒。超时就中断，这次调用算失败。
- 引擎跑在后台线程或队列上，不占主线程，不影响动画帧。
- `ctx.http.fetch` 由宿主用各平台现有的网络库发出：Apple 用 URLSession，Android 用 OkHttp，Windows 用 HttpClient。JS 只拿到结果。
- 同一个 Provider 连续失败 5 次，这次运行期间暂停使用，在管理页显示原因。

## 6. 统一匹配：SourceMatch（由 BiliMatch 推广）

`BiliMatch` 抽成平台无关的 `SourceMatch`，四端各一份实现，用同一组测试数据：

1. 标题、歌手、时长、版本扣分、合格线 70 分，规则和 `BiliMatch` 完全一致（「保留原有匹配思路」）。
2. 版本判断复用 6.53 刚统一的 `TrackMatch.sameVersion`、`MoreSearch.tags`，同时去掉只对 B 站有意义的条件：分区加分改为 `signals.category`，播放量改为 `signals.plays`。
3. Provider 返回的结构化字段（`artist`、`durationMs`）比视频标题可靠，有这些字段时按结构化方式比较，没有时退回到标题文本匹配（B 站一类）。
4. **择优顺序**：
   1. 能达到用户在「音质」里选的档位的候选优先；都达不到时，选能拿到的最高档。
   2. 同档位里匹配分高的优先。
   3. 分数相同，按用户在管理页给 Provider 排的顺序。
5. 结果缓存 90 分钟（和现在的 B 站缓存一致），拖进度或重试不会再搜。播放页的音轨菜单列出这首歌的其他候选，用户手动选过的会记住。

## 7. 管理界面（四端一致）

位置：替换现在「补全音源」开关所在的那一行（iOS `UI/MePage.swift` 账号区，Mac `GluSpotMac/MacPages.swift` 设置页，Android `ui/LibraryScreens.kt` 两处 `SwitchRow`，Windows 在建议文档里指明），点进去是「自定义音源」管理页。

- **音源智能匹配** 总开关，默认关。第一次打开时弹出同意说明，内容见第 9 节。
- Provider 列表：名称、版本、作者、可访问的主机、登录状态、最近一次错误。每行有启用开关，可以拖动排序。
- **添加**：粘贴脚本、从文件导入、输入网址（只下载一次，不会自动更新）。添加前显示清单内容、需要访问的主机和脚本的 SHA-256，用户确认后才保存。
- **编辑**：内置一个简单的文本编辑框，保存时重新检查清单。如果主机列表变了，要用户再确认一次。
- **测试**：输入一个歌名，显示这个 Provider 返回的候选、匹配分和能拿到的音质。
- **删除**：同时删掉这个 Provider 的存储和会话；已导入的 `ext:<id>:…` 曲目显示为「音源已移除」。
- **导出**：把脚本另存为文件，方便在其他设备上导入。v1 不做跨设备同步。

## 8. 迁移

- 四端删除 `Bilibili`、`BiliMatch`（打分部分移到 `SourceMatch`）、B 站登录页、`biliFallback` / `bili_fallback` 设置项和播放页里的 B 站音轨菜单。原有的「补全音源」开关迁移为「音源智能匹配」，**默认关**，因为升级后用户还没有任何 Provider。
- 已导入的 `kg:bv<BV号>` 曲目：保留在歌单里。如果用户装了一个在清单里声明 `"claims": ["kg:bv"]` 的 Provider，就交给它播放；否则显示「需要添加对应的自定义音源」。
- 钥匙串、DPAPI 和 SharedPreferences 里旧的 `bilibili` 会话在升级时删除，不迁移进任何 Provider。
- 歌单导入页「B 站匹配」那一档改为「自定义音源匹配」，只在用户有已启用的 Provider 时出现。

## 9. 安全与合规

**脚本安全（技术层面）：**
- 沙盒：没有文件、进程、系统接口，网络只能访问声明过的主机；关闭 `eval`；有内存上限和超时。
- 隔离：每个 Provider 的存储和会话互相隔离；任何时候都拿不到原生平台的 `MUSIC_U` 等 Cookie。
- 完整性：保存脚本时记录 SHA-256。从网址导入的脚本不会自动更新。主机列表变化必须重新确认。
- 日志：去掉查询参数，不记录 `storage` 的内容，诊断导出里不包含脚本源码和会话。
- 播放地址：Apple 通过 `AVURLAsset` 的请求头选项带上 Provider 要求的头；Android 通过 OkHttp DataSource；Windows 沿用 `StreamProxy`。三端都只把头发给该地址所在的主机。

**免责与同意（产品层面）：**
- 第一次打开「音源智能匹配」时，说明 GluSpot 不提供任何音源，用户只应添加自己有权使用的音源（例如自己的 NAS、自己购买或订阅的服务），由此产生的责任由添加者承担。用户点「我已了解」后才能打开。
- 官网、README、发布说明里不出现任何第三方 Provider 的下载地址或推荐。
- 官方只提供一个**示例 Provider**：连接用户自己的 Subsonic / Navidrome 服务器，放在 `docs/providers/` 里作为文档。它只访问用户自己填写的地址，用来展示 API 怎么用。

**MV 的法律风险重新评估：**
- 现在的 MV（歌手主页的 MV 列表和播放、头图静音轮播、动态封面）都来自网易云自己的接口（`/api/artist/mvs`、`/api/song/enhance/play/mv/url`），内容是网易云提供的正版内容，风险性质和播放网易云歌曲一样：问题在于使用非官方客户端接口（平台协议层面），而不是内容来源侵权。B 站补全不同，它是 GluSpot 主动去 UGC 平台找可能侵权的转载，这正是这次要去掉的部分。
- 建议：MV 继续只从原生平台的官方接口取，不接入 Provider。Provider API v1 不支持视频；以后如果要支持，单独评估。
- 建议补一个小改动：MV 播放页注明来源「网易云音乐」，并且只在用户登录网易云时提供 MV。这一点要你确认。

## 10. 测试

- **一致性测试**：`docs/providers/conformance/` 放一个测试 Provider 和一组本地假的 HTTP 响应（JSON 文件）。四端的单元测试都跑同一组用例：清单解析、主机白名单（包括重定向到未声明主机被拒）、超时中断、内存超限、`eval` 被禁、`storage` 隔离、`SourceMatch` 打分和择优顺序。
- **迁移测试**：带 `biliFallback=true` 和 `kg:bv` 曲目的旧设置升级后，开关为关，曲目保留并显示提示。
- **真机**：用示例的 Subsonic Provider 连接一台本地 Navidrome（我可以在这台 Mac 上用 Docker 或二进制起一个测试服务器，放公有领域或自制的测试音频），在 iPhone 和 Android 上验证播放、拖进度、切歌、音质择优。

## 11. 分步实施

| 步骤 | 内容 | 平台 |
| --- | --- | --- |
| 1 | `third_party/quickjs-ng` 和三份桥接；一致性测试先跑通 | Apple → Android → Windows（文档） |
| 2 | 宿主 API v1：`http`、`storage`、`crypto`、`log`；超时和内存上限 | 同上 |
| 3 | `SourceMatch`（从 BiliMatch 抽出）和择优逻辑，接进 `Streams` / `orBilibili` / `ResolveAsync` 原来 B 站的位置 | 同上 |
| 4 | 管理界面与同意说明 | iOS、macOS、Android；Windows 写建议文档 |
| 5 | 删除内置 B 站和迁移 | 四端（Windows 写进建议文档） |
| 6 | 示例 Subsonic Provider 和文档 | `docs/providers/` |

Windows 按约定只写建议文档（`docs/win-sync-6.54.md`），代码在 Windows 机器上实现。

## 12. 需要你确认

1. 脚本引擎用方案 A（QuickJS-ng 四端统一）吗？
2. 局域网地址允许 http 吗（NAS 常见）？默认只允许 https。
3. 官方提供一个只连用户自己服务器的 Subsonic / Navidrome 示例 Provider，可以吗？
4. 已导入的 B 站曲目按第 8 节处理（保留并提示）可以吗？还是直接从歌单里移除？
5. MV 只在登录网易云时提供、并注明来源，要不要做？
