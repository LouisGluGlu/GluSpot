# GluSpot 6.54.2 · 手机端更新

[Android 下载](https://dl.gluspot.top/releases/v6.54.2/GluSpot-6.54.2-android-arm64.apk) · [iPhone 和 iPad 下载](https://dl.gluspot.top/releases/v6.54.2/GluSpot-6.54.2-ios-unsigned.ipa) · [Windows 和 macOS 继续使用 6.54.1](https://github.com/LouisGluGlu/GluSpot/releases/tag/v6.54.1)

## 竖屏 CD 封面恢复正向

在 Android、iPhone 和 iPad 的沉浸播放列表里，选择 CD 的「左右摊开」并开启竖屏转向。盒盖向上翻开后，封面上的人像和文字保持正向。向左翻开时仍保留盒盖背面的左右镜像。Android 收起播放控件时，按钮不再滑入状态栏。

## 在 Android 桌面上直接调歌词

在「我的 → Android 专属」打开桌面歌词，允许在其他应用上层显示。播放音乐后回到桌面，拖动歌词调整位置，点「样式」选择字色、粗细和背景透明度。长句换行时，各行围绕同一条中线居中。

点「固定」后，工具收起，触摸会穿过歌词。需要重新调整时，在「我的 → Android 专属」关闭「固定桌面歌词」。

## 让游戏和音乐同播，视频开始时暂停

在 Android「我的 → 播放与启动 → 指定应用播放规则」按名称或包名搜索应用。为游戏选择「混合」，两边可以一起响。为视频或音乐应用选择「打断」，对方播放时 GluSpot 暂停。能否自动续播取决于「外部打断后自动恢复播放」。选「默认」移除该应用的规则。

单独规则需要可选的「使用情况访问权限」。GluSpot 在出现竞争音频时按前台应用匹配，仅在本机判断，不上传使用记录。未授权时沿用原有规则。后台音频、分屏或同时有多个应用发声时可能识别不准。通话优先。

## 安装与校验

- Android 8.0 或更高版本，64 位 ARM。版本代码 665，沿用原签名，可覆盖安装。
- iOS / iPadOS 17.0 或更高版本，build 10。IPA 未签名，需自行签名安装。

| 文件 | SHA-256 |
| --- | --- |
| `GluSpot-6.54.2-android-arm64.apk` | `b187d7577bd36e15ea2084c19c94bc825f7e32483351edaa77f6c8331be891a5` |
| `GluSpot-6.54.2-ios-unsigned.ipa` | `81dfde2edc84b34d31e23a1458ab7052c3e7bc6e016a24ca30c5e5df5bff9309` |

GitHub 自动生成的源码归档对应官网与发行说明提交，不含本版完整的移动客户端源码。
