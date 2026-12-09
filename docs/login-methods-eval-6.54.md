# 6.54 登录方式评估：手机号 + 验证码 / 账号 + 密码

日期：2026-12-09。只读评估，没有改代码，也没有登录任何账号。凡是"未验证"的地方都明确标出，不当作结论。

## 结论

1. **不建议在 GluSpot 里自己实现"账号 + 密码"登录。** 网易云这条接口现在会被行为验证码拦截（错误码 8821），上游维护者在 2026-02-28 的回复是"密码登陆目前还是不可用的状态"；酷狗的密码接口依赖写死的不透明令牌；QQ 的固定版本依赖只支持扫码。
2. **"手机号 + 短信验证码"在技术上改动不大，但稳定性没有证据。** 发验证码和验证码登录的接口上游都有，GluSpot 的加密层也已经有 weapi。但我没找到它现在能稳定使用的证据，也不能真实测试，所以不能承诺。
3. **推荐做法：在 QR 之外加一个"官方网页登录"入口。** 打开网易云官方登录页，用户在页面里用手机号、验证码、密码、邮箱任意方式登录，GluSpot 只读登录后的 `MUSIC_U` Cookie。GluSpot 全程不接触手机号和密码，行为验证码由真实浏览器引擎处理。这也是上游维护者自己给出的绕过办法。
4. **先做 iOS / macOS（同一个 `apple/` 工程，用 WKWebView），再做 Android，桌面版最后。** 手机上扫码本来就别扭：iOS 的 `LoginPage` 注释写的是"一部手机：先存二维码，再从相册里用网易云 App 扫"，这正是用户最想要别的登录方式的地方。桌面版有手机可扫，需要的话再做。

## 现有实现（已读代码）

| 平台 | 实现 | 登录 | 会话存储 |
| --- | --- | --- | --- |
| 桌面（Python） | `api/online_music_bridge.py` 启动 Node 子进程，运行 `native/online_music/bridge.cjs`。网易云用固定版本 `@neteasecloudmusicapienhanced/api` 4.41.1（`package.json` 与 `available()` 里都写死）。 | 只有二维码：`begin_login`（取 unikey 与二维码）→ `poll_login`（800/801/802/803）。`LoginSnapshot.login_kind` 有 `qr` 和 `window` 两种，`window` 目前给 Apple Music 用。 | `ProtectedCredentialStore`（`api/online_music_credentials.py`）：Windows 用 DPAPI，macOS 用钥匙串，只存 Cookie 字典，不存明文密码。 |
| iOS / macOS（`apple-mac` 分支 `apple/GluSpot/Net/`） | `NcmClient.swift` 自己实现 weapi / eapi，`NcmCrypto.swift` 做 AES / RSA，`NeteaseApi.swift` 有 `qrKey` / `qrCheck`。 | 只有二维码（`/api/login/qrcode/unikey`、`/api/login/qrcode/client/login`）。 | `SecureStore.swift`：钥匙串，`AfterFirstUnlockThisDeviceOnly`。 |
| Android（`.claude/worktrees/ios/reference/android`，`net/NcmClient.kt`、`NeteaseApi.kt`） | 与 Apple 同一套移植，Apple 代码注释写明是照 Android 的 `NcmClient.kt`。 | 只有二维码（`AppViewModel.startLogin` 轮询 `qrCheck`）。 | **`SharedPreferences`（`MODE_PRIVATE`），没有加密。** 代码里没有找到 Keystore / EncryptedSharedPreferences。 |

QQ 音乐：桌面走 `@yakult-green-tea/qq-music-api` 3.1.4（扫码，MQTT 监听确认）；Apple / Android 自己写了 `QqMusic` 客户端，同样只有扫码。酷狗：桌面走固定提交的 `kugoumusicapi`，扫码；移动端没有酷狗登录。

桌面版 `ncmCall` 有一份方法白名单（`bridge.cjs` 的 `allowed`），里面没有手机登录和发验证码的模块。

## 1. 技术可行性

### 网易云

上游 `NeteaseCloudMusicApiEnhanced/api-enhanced` 的源码（2026-12-09 读取 `main` 分支）里有：

- `module/captcha_sent.js`：`/api/sms/captcha/sent`，weapi，参数 `ctcode`、`cellphone`，固定 `secrete: 'music_middleuser_pclogin'`。
- `module/captcha_verify.js`：`/api/sms/captcha/verify`。
- `module/login_cellphone.js`：`/api/w/login/cellphone`，weapi，参数 `phone`、`countrycode`，要么带 `captcha`，要么带密码的 MD5（不加盐）。另有 `secureCaptcha`（接口参数 `sca`）字段，说明服务端在某些情况下要求一个安全验证令牌。成功时响应体里带 `cookie`。
- `module/login.js`：邮箱 + 密码，`/api/w/login`，eapi。

所以接口层面"有"。但风控层面有证据显示它们现在经常不可用：

- 上游 issue #4（2025-08-26 创建，已关闭）：2026-02-28 有用户贴出手机号密码登录的返回 `status: 400, code: 8821, hitType: 60001, message: '需要行为验证码验证'`，并提到二维码登录正常。维护者回复："密码登陆目前还是不可用的状态"。2026-12-08 又有用户反馈退出后一直是"登录环境异常"。
- 同一 issue 里维护者给的办法是：用官方网页登录，再从浏览器读取 Cookie（参考 SPlayer 的登录窗口）。SPlayer 的做法是开一个登录窗口，轮询 `MUSIC_U` Cookie（`electron/main/windows/login-window.ts`）。
- 8821 的 `redirectUrl` 指向网易的安全验证页，说明这是要求在浏览器里完成的行为验证（滑块一类），非官方客户端没有办法自己完成。

**短信验证码这一条没有直接证据。** issue #4 标题是"扫码以及验证码无法登录"，但 8821 的具体报告都发生在密码登录上。短信发送是否同样会被拦、拦截频率如何，我没有找到资料，也不能真的发送短信来测试。**不确定。**

要改什么（如果做原生短信登录）：

- 桌面：在 `bridge.cjs` 的 `allowed` 里加入 `captcha_sent`、`login_cellphone`，加两个新操作（发码、验证码登录），Python 侧的登录快照要从"只有二维码"扩展成带表单的状态。
- Apple / Android：现有 weapi 通道已经能加密，只需要给 `NeteaseApi` 加两个函数，对应上面两个接口，登录成功后沿用现有的 `merge`（Set-Cookie 加响应体 `cookie`）写入会话。
- 都要新增 UI：手机号输入、发送、倒计时、验证码输入，以及 8821 时的提示。

### 酷狗（顺带）

桌面固定的 `kugoumusicapi` 提交里有 `login_cellphone`（手机号 + 验证码）、`captcha_sent`（`login.user.kugou.com/v7/send_mobile_code`）和 `login`（密码，`/v9/login_by_pwd`）。密码接口里带着写死的 `t1`、`t2`、`t3` 令牌，来源不明、会不会过期未知。**这些没有在真实环境运行过，是否可用未验证。** 移动端目前没有酷狗登录，要加就是整套新增。

### QQ 音乐（顺带）

固定版本的 `@yakult-green-tea/qq-music-api` 3.1.4 在 npm 上的描述只写"支持扫码登录"。我没有找到它或 GluSpot 自己的 `QqMusic` 客户端有手机或密码登录。其他项目有没有，我没有查到可靠文档，**不确定**，不建议投入。

## 2. 安全与合规

**密码经过 GluSpot 进程：**

- 桌面版：密码会从 Qt 进程经标准输入的 JSON 传到 Node 子进程，再由上游模块加密发出。要确保：不进日志（`online_music_diagnostics` 的登录追踪必须明确不记录参数）、不进诊断导出、不进异常消息，不落盘。Node 里的字符串无法可靠清零。
- 能存什么：只存会话 Cookie，沿用现有 DPAPI / 钥匙串存储，不存手机号、密码、验证码。Android 要先解决明文 `SharedPreferences`，否则用 Cookie 的风险和扫码一样，但用户会因为输过密码而更敏感。
- 网易云的密码接口要求先做 MD5，MD5 不加盐，所以泄露的哈希等同于密码。

**对开源项目的风险：**

- 用户在一个开源的非官方客户端里输入音乐账号密码，信任成本高，这个项目的 `SECURITY.md` 也要求用户不要贴出 Cookie 和账号信息。任何日志疏漏都会变成账号泄露事故。
- 密码登录失败后常见的情况是触发网易的"登录环境异常"，用户的账号被风控锁定，这类反馈会直接指向 GluSpot。
- 官方网页登录方式下，GluSpot 拿不到密码，这类风险最低。

**用户协议：**

- 我没有找到《网易云音乐服务条款》的原文，**不能判断条款里有没有明文禁止第三方客户端**。能确认的是 2025-03 网易云依据服务条款治理了一批"外挂刷歌"账号（IT之家 https://www.ithome.com/0/838/372.htm），说明会打击自动化行为。
- GluSpot 现在已经用非官方接口和扫码，登录方式的增加不改变这个性质，但密码登录会更像脚本行为，触发风控的概率也更高。
- QQ 音乐、酷狗的条款我没有查，需要在落实前人工确认。

## 3. 各端改动量粗估

| 方案 | 桌面 | iOS / macOS | Android | 可复用 |
| --- | --- | --- | --- | --- |
| A. 原生短信验证码 | 中：桥接新增 2 个操作与白名单、登录状态机和 Qt 表单、测试 | 小到中：2 个接口函数 + SwiftUI 表单 | 小到中：同上 + 会话加密 | 加密层、Cookie 合并、会话存储 |
| B. 原生账号密码 | 中：同 A，另需密码不进日志的防护与测试 | 同 A | 同 A | 同 A；但 8821 无解 |
| C. 官方网页登录（推荐） | 中到大：需要一个能读 Cookie 的 WebView 宿主；Windows 可参照 Apple Music 伴随程序的 WebView2 思路（`login_kind="window"` 已存在），macOS 的 Qt 路径要另看 | 小到中：WKWebView + `WKHTTPCookieStore` 读取 `MUSIC_U`，一次覆盖 iOS 和 macOS | 小到中：WebView + `CookieManager` | 现有会话存储、`MUSIC_U` 判定、`account` 核验 |

估算只按代码结构得出，没有写原型验证，难度以实际为准。

方案 C 要先验证的未知项（都没有真实测试过）：

1. 网易云网页登录页在应用内 WebView 里是否会被拒绝或再次触发 8821。
2. 从网页拿到的 `MUSIC_U` 用于 GluSpot 的 eapi / weapi 请求（设备标识与网页不同）是否会立刻失效，或触发新设备验证。SPlayer 这类项目在用，但我没有在 GluSpot 上验证过。
3. `MUSIC_U` 是 HttpOnly，必须从 WebView 的 Cookie 存储里读，各平台 API 都支持，但需要实测。

## 4. 建议

1. **6.54 不做原生账号密码。**
2. **先做一个小原型验证方案 C**：iOS / macOS 的 WKWebView，打开网易云官方登录页，读到 `MUSIC_U` 后走现有 `restore` 流程。由用户用自己的账号手动测试，这个会话不会登录任何账号。验证通过再扩到 Android。
3. **原生短信验证码作为可选项**，只有在方案 C 因为技术原因不通时再考虑；做之前先由用户确认愿意用小号测试 8821 的出现频率。
4. 无论哪种，Android 的会话存储应改成加密存储（单独一项，和登录方式无关）。
5. QQ 音乐、酷狗不增加手机或密码登录，继续扫码。

## 资料来源（均在 2026-12-09 读取）

- 上游模块源码：[login_cellphone.js](https://github.com/NeteaseCloudMusicApiEnhanced/api-enhanced/blob/main/module/login_cellphone.js)、[captcha_sent.js](https://github.com/NeteaseCloudMusicApiEnhanced/api-enhanced/blob/main/module/captcha_sent.js)、[captcha_verify.js](https://github.com/NeteaseCloudMusicApiEnhanced/api-enhanced/blob/main/module/captcha_verify.js)、[login.js](https://github.com/NeteaseCloudMusicApiEnhanced/api-enhanced/blob/main/module/login.js)
- 8821 的报告与维护者回复：[api-enhanced issue #4](https://github.com/NeteaseCloudMusicApiEnhanced/api-enhanced/issues/4)（评论日期 2026-02-28、2026-12-08）
- 网页登录读取 Cookie 的参考做法：[SPlayer login-window.ts](https://github.com/imsyy/SPlayer/blob/dev/electron/main/windows/login-window.ts)
- 酷狗：[KuGouMusicApi 固定提交的 login_cellphone.js、captcha_sent.js、login.js](https://github.com/MakcRe/KuGouMusicApi/tree/fe1838ae58ea69f84941ffa8758a34a9121bb2ea/module)
- npm 元数据（版本日期）：[@neteasecloudmusicapienhanced/api](https://registry.npmjs.org/@neteasecloudmusicapienhanced/api)（4.41.1 发布于 2026-10-05，当前最新 4.42.0）、[@yakult-green-tea/qq-music-api](https://registry.npmjs.org/@yakult-green-tea/qq-music-api)
- 平台治理外挂：[IT之家，2025-03](https://www.ithome.com/0/838/372.htm)（只说明会依据条款处置外挂账号，不是条款原文）

## 没有查清的事

- 网易云短信验证码当前的实际成功率与风控规则。
- 网易云、QQ 音乐、酷狗的用户协议原文。
- 酷狗密码接口里 `t1`、`t2` 令牌的来源与有效期。
- QQ 音乐是否存在可用的手机验证码登录接口。
- 方案 C 里网页 Cookie 在 GluSpot 客户端指纹下的长期有效性。
