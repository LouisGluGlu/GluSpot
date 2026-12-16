# 部署记录

- [GluSpot 6.54.2](../docs/release-6.54.2.md) 仅更新 Android 和 iOS / iPadOS。Windows 两种安装文件和 macOS DMG 沿用 6.54.1。下载页按平台取最新可用版本。新增混合版本回归用例，覆盖两种移动安装包、三种桌面安装文件及独立的 SHA-256 文件。

- [GluSpot 6.54.1 正式版](https://github.com/LouisGluGlu/GluSpot/releases/tag/v6.54.1) 与[官网](https://gluspot.top/)同步上线。新增本地音乐、进度记忆、手机歌词和 Android 游戏同播说明。[官网与发行说明提交 f590de7](https://github.com/LouisGluGlu/GluSpot/commit/f590de7854acf494681ce91c845ebd0179fcf51d) 通过 [Cloudflare Pages 检查](https://github.com/LouisGluGlu/GluSpot/runs/152755997438)。线上 `index-BOjdaq8K.js` 和 `index-D5J2Q7vQ.css` 与本地构建逐字节一致。34 项网站测试与 Wrangler 试构建通过。Chrome 复测 375、800 和 1440 像素布局、唱片切换、搜索、歌词、下载及校验值复制。首次标签同步返回 HTTP 500，随后[发行版同步](https://github.com/LouisGluGlu/GluSpot/actions/runs/49604676889)成功，[标签任务重跑](https://github.com/LouisGluGlu/GluSpot/actions/runs/49604673151)通过。GitHub 最新版与四端镜像清单均为 6.54.1。五个固定入口均跳转到新版，重新下载的五个安装文件及五个校验文件与[本版记录](../docs/release-6.54.1.md)对应的发布文件一致。
- 2026-12-14 · [GluSpot 6.54.0 正式版](https://github.com/LouisGluGlu/GluSpot/releases/tag/v6.54.0) 与[专辑和唱片官网](https://gluspot.top/)上线。[官网与发行说明提交 1d63b6c](https://github.com/LouisGluGlu/GluSpot/commit/1d63b6ced756c0aef76a6cbfcdfa5aa4ed31e189) 通过 [Cloudflare Pages 部署检查](https://github.com/LouisGluGlu/GluSpot/runs/151835895650)。线上 `index-5sJOtgQC.js` 和 `index-CXG34Wt5.css` 与本地正式构建逐字节一致。33 项测试通过。Chrome 线上复核 375、800 和 1440 像素布局，在手机和桌面宽度复测唱片、搜索到专辑、歌词、下载及校验值复制。[镜像同步](https://github.com/LouisGluGlu/GluSpot/actions/runs/49341159082) 成功。公开 GitHub 最新版、R2 四端清单与五个固定下载入口已切换。重新下载的 5 个安装文件与 5 个校验文件均与[本版记录](../docs/release-6.54.0.md)对应的发布文件一致。
- 2026-12-13 · [6.54.0 唱片预览](https://gluspot.top/#records) 已上线。官网源码 [518cc7a](https://github.com/LouisGluGlu/GluSpot/commit/518cc7a57ab46f753023afeae3f2889773147518) 通过 [Cloudflare Pages 部署检查](https://github.com/LouisGluGlu/GluSpot/runs/151340618203)。线上 `index-yzpNXPXD.js` 和 `index-JGDfaOjA.css` 与本地正式构建逐字节一致。31 项测试和 Wrangler dry-run 通过。本地 Chrome 检查了 320、375、600、800、1024、1440 像素六种宽度，线上复测了手机及桌面宽度的切歌、滑动、唱片样式和减少动态效果。验收草稿未公开，四张下载卡仍显示 6.53，R2 清单保留五个公开安装文件。
- 产品与镜像策略（2026-12-09）：Windows、macOS、iOS、Android 四端均已进入原生新版（当时最高公开发行版 6.53，后续任意新版本自动接管，不在代码或文档链接中写死固定版本）。官网与仓库下载入口统一优先读取 Cloudflare R2 镜像清单 `https://dl.gluspot.top/latest.json`，并提供永久指向最新版的跳转入口 `https://dl.gluspot.top/latest/{windows,windows-zip,macos,ios,android}`。
- R2 零成本加速镜像（2026-12-09）：R2 存储桶绑定自定义域 `dl.gluspot.top`，由同步 Worker（源码 `website/r2-sync-worker/worker.js`，挂载 `sync-dl.gluspot.top` 与 `dl.gluspot.top/latest/*` 路由及 15 分钟 Cron）流式拉取官方 GitHub Release 安装包与 `.sha256`，自动校验字节数与哈希、发布 `latest.json` 并按 6.5 GiB 上限淘汰旧版，严格保持在 Cloudflare 免费额度内。GitHub Actions 工作流 `.github/workflows/sync-r2-releases.yml` 通过 GitHub OIDC 无密钥触发同步。
- 下载规则：前端优先查询 `https://dl.gluspot.top/latest.json`（避开国内访问 `api.github.com` 超时与匿名限流），不可用时自动回退至公开 GitHub Releases API 与发行列表；卡片同时提供镜像主下载、Windows 便携版 ZIP、GitHub 原源备用链接与 SHA-256 校验复制，严格校验所有下载地址仅归属 `dl.gluspot.top/releases/` 或本仓库 `releases/download/`。
- Windows 6.53 上架（2026-12-09）：v6.53 的 Windows 附件名把提交号放在最后（`GluSpot-6.53-Setup-x64-<提交>.exe`、`GluSpot-6.53-windows-x64-<提交>.zip`），`releases.js` 的匹配改为允许可选的提交号；网站测试与正式构建通过。
- 新版界面部署（2026-12-03）：源码 `9a7d3b6ec9cdee65dc3e5e87ee19cf8432a33fc7` 快进推送到 `main`；[Cloudflare Pages 部署检查](https://github.com/LouisGluGlu/GluSpot/runs/144179083842) 成功。线上 `https://gluspot.top/` 加载 `index-DQzrt14T.js` 与 `index-CG3daovA.css`，与本地正式构建一致；`/assets/icon.png`、`favicon.png` 返回 200；浏览器中下载区解析为 Windows 6.52、macOS / iOS / Android 6.53。正式构建、29 项网站测试（8 项发行选择、17 项时间线、4 项路由／打包）及 Wrangler dry-run 通过。
- 本轮下载修复验证（2026-10-23）：正式构建、23 项网站测试（5 项发行选择、14 项时间线、4 项路由／打包）及 Wrangler dry-run 通过。公开 API 实测选出 `v6.418`；本地正式构建在浏览器中确认两个下载入口均为 `v6.418`，版本文字同步显示 `6.418`。未改动桌面程序及既有发行附件。
- 下载修复源码：`d80ade6a32e3df4f00814ceba1be848f85b4911c`；[Cloudflare Pages 部署检查](https://github.com/LouisGluGlu/GluSpot/runs/120444690682) 于 2026-10-23 13:38:02 UTC 成功。部署后刷新 `https://gluspot.top/#download`，线上加载 `index-BgeHY898.js`，两个入口均解析为 `https://github.com/LouisGluGlu/GluSpot/releases/tag/v6.418`，版本文字为 `6.418 · 未签名测试版`；已检查并本地保存下载区截图。
- 目标仓库：LouisGluGlu/GluSpot，`main`，目录 `website/`。
- 当前托管：Cloudflare Pages，项目 `gluspot-website`，通过现有 GitHub 集成自动构建与部署。
- 构建配置：生产分支 `main`；根目录 `website`；构建命令 `npm run build`；输出目录 `dist/client`。
- 官网地址：[gluspot.top](https://gluspot.top/)；Pages 项目地址：[gluspot-website.pages.dev](https://gluspot-website.pages.dev)。
- 此前分镜部署的源码提交：`e6402ea1f09f5bc3a7e95b08600ff7eb6ea27815`；当时 Cloudflare 生产部署来源与该提交一致，桌面程序与发行版本为 6.417。
- 发布状态：2026-10-23，Cloudflare Pages 部署成功，官网通过 HTTPS 正常加载开场动画与新分镜页面；线上 JS/CSS 文件名与该版本本地构建一致。后续推送到 `main` 会触发新的 Pages 构建与部署。
- 自定义域名：Cloudflare 显示 `gluspot.top` 为活动状态、SSL 已启用；根域 CNAME 指向 `gluspot-website.pages.dev`，域名注册保留在阿里云。
- 备选部署：保留 `wrangler.jsonc` 与 `npm run deploy` 的 Cloudflare Workers Static Assets 方案；当前 Pages 自动部署使用上述构建配置。

此文件不记录账户邮箱、账户 ID、Token、OAuth 链接或个人电脑路径。
