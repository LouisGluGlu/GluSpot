# GluSpot 官网

React / Vite 单页官网，独立构建；四个平台的下载入口各自跟随最新公开发行版。

## 本地开发与验证

```sh
npm ci
npm run dev -- --port 4173
npm run build
npm run test:sites
npm run test:story
npm run test:releases
npm run check:deploy
```

构建后的静态文件位于 `dist/client/`。线上使用 Cloudflare Pages 的 GitHub 集成自动构建；`worker/index.js` 与现有 Sites 构建接口保持兼容，`wrangler.jsonc` 保留为 Workers 部署方案。

## 6.54.1 本地音乐与续播

首页保留唱片演示，在「更多」介绍本地导入、播放进度记忆和手机歌词。Android 下载卡说明游戏同播入口。网页不读取设备里的音频。下载区仍按平台读取公开发行版，测试覆盖 6.54.1 的五个附件和配套校验文件。

## 6.54.0 专辑与唱片预览

首页用「喜欢这一首，就听一整张」串起搜索、专辑与播放。首屏可以横滑切歌，背景取色跟随封面。`#records` 可切换黑胶、彩胶、CD 与排列封面，打开封面歌词或查看专辑。搜索结果可打开专辑，再回到对应的唱片。网页只展示三首示例曲和已有的歌词节选。离屏或进入后台时唱片暂停旋转。

iOS 和 iPadOS 17.0 及以上共用一个 6.54.0 未签名 IPA，需自行签名。下载区根据 iOS 实际发行版本展示要求，6.53 仍显示 26+。Windows 安装版和便携版分别显示大小与可用的 SHA-256 校验值。

`RECORDS_VERSION` 仅标记功能对应的版本。四个平台都具备相应公开附件后，网页自动撤下预览提示。版本比较沿用历史次版本编号规则，补丁号按整数排列。下载区继续读取各平台实时公开清单，排除草稿及缺少安装程序或 ZIP 的 Windows 发行。GitHub Release 草稿供验收使用，部署网页不会发布草稿。

## 内容与交互

- 品牌：所有发行版共用同一个应用图标（橘猫与 Gluspot 字标），网页的 favicon、页首、开场与下载区标题都使用它。下载区查询发行版时显示应用里的小猫加载动画（`CatArt.swift` 的 canvas 移植）。
- 首屏和唱片演示共用选曲，支持滑动、按钮和减少动态效果。
- 四端预览可手动切换 Windows、macOS、iOS 和 Android。下方导航包括源（聚合搜索与自定义音源）、海（封面取色、海平面、逐字歌词）、库（可编辑首页）、岛（Mac 顶部的岛）、声（投放、私人 DJ、睡眠定时）。
- 新版界面导览：滚动时手机和平板画面依次展示首页卡片、会收起的标签栏、播放页、歌词页与三种背景。
- 搜索与播放：可输入的演示搜索，四个曲库同时查询并合并结果；右侧按“已登录平台 → 自定义音源 → 最高音质”演示播放顺序，可切换“已登录”和“只有试听片段”。曲库分布是示意数据。
- 播放页：横屏布局示意，可切换歌曲、背景（随副歌变色 / 纯色 / 灵动）、字重、字号、对齐、模糊与翻译。点歌词可跳到对应的演示时间。
- 首页：可切换 4 / 3 / 2 列，编辑时可缩放、删除卡片并撤回（封面从垃圾桶飞回，可关闭）。
- Mac 岛：模拟桌面上的岛，玻璃 / 纯色外观，有无刘海，展开卡片带两颗玻璃按键与三行歌词。
- 更多：与应用相同曲线的睡眠定时滑条，以及歌手主页、排行榜、私人 DJ、投放、GluSpot 歌单、横屏两栏。
- 下载：Windows、macOS、iOS、Android 四张卡片，优先读取 Cloudflare R2 镜像清单 `https://dl.gluspot.top/latest.json`（失败时自动回退公开 GitHub Releases API 与发行列表），每张始终跟随该平台最新公开发行版（包含测试版），提供 R2 加速直链、Windows 便携版 ZIP、GitHub 原源备用直链与一键复制 SHA-256 校验值；未完成加载时亦可通过 `https://dl.gluspot.top/latest/<platform>` 固定最新版入口 302 跳转至最新安装包。

所有手机、播放页、搜索、首页卡片和 Mac 岛都是依据 SwiftUI 界面源码重绘的网页示意，不是应用截图；页面不播放音频。三首展示曲目的封面保持正向、完整正方形；Airport Bar 不展示歌词。文案只写“在线音乐”，不出现平台名称或标志。演示时钟只在演示可见、页面在前台且未开启“减少动态效果”时运行。

## Cloudflare

官网地址为 [gluspot.top](https://gluspot.top/)，Cloudflare Pages 项目地址为 [gluspot-website.pages.dev](https://gluspot-website.pages.dev)。Pages 连接 `LouisGluGlu/GluSpot` 仓库的 `main` 分支，根目录为 `website`，构建命令为 `npm run build`，输出目录为 `dist/client`；推送到 `main` 会触发自动构建与部署。

`gluspot.top` 通过 CNAME 指向 Pages 项目，域名注册保留在阿里云。已验证的源码版本与部署结果见 [部署记录](DEPLOYMENT.md)。

`wrangler.jsonc` 与 `npm run deploy` 保留为 Workers Static Assets 的备选方案；Pages 的 GitHub 自动部署不使用此命令。Wrangler 登录使用官方 OAuth 流程，凭据不属于仓库或网页构建输入。

发行包加速镜像由 Cloudflare R2 公开域名 `https://dl.gluspot.top` 提供，同步与固定最新版跳转逻辑位于 `r2-sync-worker/worker.js`，配合仓库 `.github/workflows/sync-r2-releases.yml`（GitHub Actions OIDC 无密钥鉴权）及 Worker 定时任务自动镜像最新 GitHub Release 附件、生成 `latest.json` 并裁剪历史版本（控制在 R2 免费 10 GB 额度内）。

## 素材

素材来源与授权边界见 [素材声明](ASSET_CREDITS.md)，界面验收见 [design-qa.md](design-qa.md)。
