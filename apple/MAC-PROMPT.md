# 在 Mac 上继续 GluSpot iOS 适配

在 Mac 上解压本包，用 Claude Code 打开解压后的文件夹，把横线以下全部粘贴给它。

---

继续做 GluSpot 的 iOS 原生版。所有回复、进度、总结、按钮都用中文；代码、注释、提交信息用英文。

## 背景

- GluSpot 是音乐播放器，已有 Windows、Mac（Python + Qt）和安卓（Kotlin + Compose，6.52.2 之后还有未发布改动）版本。iOS 版用 **SwiftUI 原生**重写（我已定），以安卓版为功能蓝本，不用 KMP，不用 Mac 版的 Qt 代码。
- 产物是**未签名 IPA**，给用户自签（AltStore / SideStore / Sideloadly），不上架。
- 测试机：**iPhone SE 3（iPhone14,6），iOS 27.2**：375×667，有 Home 键，没有灵动岛，60 Hz。
- 最低系统定为 iOS 26，因为要用系统液态玻璃。这是上一步按测试机定的，我没有单独确认过。

## 目录

- `apple/`：工程。`GluSpot.xcodeproj` 是手写的，用 Xcode 16+ 的同步文件夹，新增文件不用改工程。
- `reference/android/`：安卓源码和单元测试，**只读对照**。改接口前先读它，不要猜。
- `reference/海平面背景规则.md`：海平面规则。它与安卓现状不一致时以安卓 `ui/SeaBackground.kt` 为准（安卓已去掉鼓点和人声闪光，变色 2.2 秒）。
- `reference/AGENTS.md`：项目纪律。

## 现状（务必先知道）

**`apple/` 里的代码是在 Windows 上写的，从未编译、从未运行，单元测试也从未跑过。** 只做过静态核对。预计会有编译错误。

已写：
- 网易云：扫码登录（钥匙串存会话）、账号、歌单、每日推荐、推荐歌单、搜索、喜欢、三段式取流、歌词、副歌时间
- 播放：AVPlayer、队列、循环、提前取下一首地址、失败重试一次后跳过、后台播放、锁屏控制、来电打断、拔耳机暂停、系统 AirPlay 选择器
- 歌词：yrc / LRC / TTML、括号和声、译文、前奏间奏圆点、逐字填充、拖动 3 秒后回到当前行
- 海平面：取色、副歌识别、从底部扩散的变色
- 界面：推荐、歌单、搜索、我的四个标签，迷你播放条，全屏播放页，队列

已知的偏差和疑点，请逐个核实：
1. `NcmCrypto` 用 `SecKey` 的 `.rsaEncryptionRaw` 加密 1024 位公钥，要确认 iOS 27 允许；测试 `testWeapi` 会验证。
2. `HTTPCookie` 解析 Set-Cookie 与安卓手写解析不同，确认登录后 `MUSIC_U`、`__csrf` 都存下来了。
3. `CoverPalette` 是简化取色，安卓用的是 Palette，拿真实封面对比颜色。
4. LRCLIB 只有精确查询，没有安卓的模糊匹配和打分。
5. 歌单最多取前 1000 首；推荐歌单只用了通用推荐接口，没有接安卓的每日歌单接口。
6. 无损和 Hi-Res（flac）在 AVPlayer 在线播放、拖动进度是否正常。
7. `AVAudioSession` 用了 `.longFormAudio`，确认蓝牙和 AirPlay 正常。
8. 没有歌曲播放时，迷你条显示「未在播放」。

## 第一步：编译和测试

1. `xcodebuild -version`，需要支持 iOS 27.2 的 Xcode。没有就告诉我，**不要自己下载安装**。
2. 如果这里还不是 git 仓库，先问我放哪，再建分支。**不要推送，除非我明确说。**
3. 编译到模拟器，修掉错误；再跑测试：
   `xcodebuild test -project apple/GluSpot.xcodeproj -scheme GluSpot -destination 'platform=iOS Simulator,name=<可用机型>'`
4. 测试的期望值来自桌面和安卓版。**测试失败就改实现，不要改期望值。**

## 第二步：SE 3 真机

- 我会把 SE 3 接到 Mac，并在 Xcode 里登录自己的 Apple ID、打开手机的开发者模式。**账号、密码、验证码都由我输入，你不要碰。**
- 用 `xcrun devicectl list devices` 找设备，用 `-allowProvisioningUpdates` 和我给的 Team ID 编译安装。免费账号 7 天过期，不要加 App Groups、推送等权限。
- 登录的二维码由我来扫。装新版会中断播放，安装前先问我是否在用手机。
- 按这个清单逐项验证，实测过的和没测的分开写：登录后重启仍在登录；在线播放；锁屏控制和封面；熄屏连播 3 首以上；来电打断后恢复；拔耳机暂停；AirPlay 到 HomePod；逐字歌词对拍；拖歌词；变色时机；SE 屏幕不溢出、底部控件不被遮；深浅色；滚动和播放页帧率。

**先完成前两步，给我看真机效果，再往下做。** 视觉以我在真机上、用真实歌曲看到的为准，截图和合成数据不算。

## 第三步：补齐（每块做完先停下给我看）

1. QQ 音乐登录与音源、QRC 歌词；换源（网易云和 QQ 互补）
2. 聚合搜索（Apple Music 香港区、酷狗）和 B 站兜底。B 站要 Referer 和 DASH 音频，AVPlayer 可能要 `AVAssetResourceLoader` 或先下载
3. 私人漫游和 DJ、歌手页、专辑、排行榜、播放历史
4. GluSpot 自有歌单、WebDAV、歌单导入、撤销
5. 首页控制中心式编辑、主题色、灵动背景、专辑墙、分享卡片
6. 睡眠定时（没有环境光传感器和 Google 睡眠识别，只能用动作）
7. 小组件和实时活动：作为可选扩展。**主应用在扩展全被自签工具去掉后必须能正常用。**

不做：DLNA 搜索（组播权限自签拿不到）、自制 AirPlay 发送端（系统自带）、安卓的多设备同播和麦克风对齐。

## 第四步：出包

`bash apple/tools/build-ipa.sh` 生成 `apple/build/GluSpot-unsigned.ipa`。

## 规矩

- 不提交会话、证书、描述文件；日志不打印 Cookie。
- 第三方代码要看许可证并写进 `apple/THIRD_PARTY_NOTICES.md`。NeriPlayer 是 GPL，只能看，不能抄。
- 没验证的就说没验证，失败就贴出原始输出。
- 最后给我：改了什么、实测结果、没测的、需要我决定的一件事。
