# 自定义音源（Provider）API v1

GluSpot 不提供任何音源。自定义音源是用户自己添加的一个 JavaScript 文件，GluSpot 在沙盒里运行它。网易云和 QQ 音乐都放不了一首歌（或只有试听）时，如果用户打开了「音源智能匹配」，GluSpot 会用它找同一首歌。

请只为你有权使用的内容编写和添加音源，例如你自己的 NAS，或你自己购买、订阅的服务。

本目录内容：

- `subsonic.js`：官方示例，连接你自己的 Subsonic / Navidrome 服务器。
- `conformance/`：四端单元测试都会运行的一致性脚本。

设计和取舍见 `../custom-source-provider-6.54.md`。

## 文件格式

一个 `.js` 文件（ES module）。文件开头必须是 JSON 清单，JSON 里可以写 `//` 注释：

```js
/* @gluspot-provider
{
  "apiVersion": 1,
  "id": "my-nas",
  "name": "我的 NAS",
  "version": "1.0.0",
  "author": "me",
  "description": "……",
  "hosts": ["nas.local:4533", "api.example.com"],
  "capabilities": ["search", "resolve", "login", "account"],
  "login": "form",
  "loginFields": [{ "key": "username", "label": "用户名" }, { "key": "password", "label": "密码", "secret": true }],
  "qualities": ["lossless", "exhigh", "standard"],
  "claims": []
}
*/
```

| 字段 | 说明 |
| --- | --- |
| `apiVersion` | 必须是 `1` |
| `id` | 必填。小写字母、数字和 `-`，最长 40 个字符。同一个 id 再次添加会替换旧版本，旧版本的登录和存储保留 |
| `name` | 必填，显示名称 |
| `hosts` | 必填。脚本只能访问这里列出的主机（写了端口就只能访问那个端口）。默认只允许 https；局域网地址（10/8、172.16/12、192.168/16、127/8、`localhost`、`*.local`）允许 http |
| `capabilities` | 导出了哪些函数；不写时视为 `["search", "resolve"]` |
| `login` | `none`、`form` 或 `qr`。宿主不给脚本提供网页视图 |
| `loginFields` | `form` 登录时表单里的字段；不写时是「账号」和「密码」 |
| `qualities` | 能提供的音质，取值 `hires`、`lossless`、`exhigh`、`standard` |
| `claims` | 要接管的已导入曲目 id 前缀，例如 `"kg:bv"`（6.53 以前从 B 站导入的歌）。这类曲目把原 id 整体作为 `track.id` 传给 `resolve` |

用户添加或修改脚本时，GluSpot 会显示清单、要访问的主机和脚本的 SHA-256，用户确认后才保存。主机有变化时会标出「新增」。

## 函数

每个函数都接收两个参数：`(input, ctx)`。可以是普通函数，也可以是 `async` 函数。返回值必须能转成 JSON。

| 函数 | 时限 | input | 返回 |
| --- | --- | --- | --- |
| `search` | 8 秒 | `{ title, artist, album, durationMs, keyword }` | 候选数组，最多取前 30 条：`{ id, title, artist, album?, durationMs?, qualities?, signals?: { plays?, category?, official? } }` |
| `resolve` | 10 秒 | `{ id, quality }` | `{ url, quality, format?, bitrate?, headers? }` |
| `login` | 每步 15 秒 | `form`：`{ fields: { key: value } }`；`qr`：`{ step: "start" }`，之后每 2 秒一次 `{ step: "poll", key }` | `{ state: "done" \| "waiting" \| "qr" \| "failed", qrText?, key?, message? }` |
| `account` | 8 秒 | `null` | `{ name }` 或 `null` |

- 匹配分由 GluSpot 计算，脚本不能自己给分。`signals` 只是参考：`plays` 是播放量，`category` 是分类，`official` 表示官方发布。
- 播放地址必须是 https；只有清单里声明的局域网地址可以用 http。`headers` 会随播放请求一起发送。
- 一次调用超时，或者抛出错误，都算失败。同一个音源连续失败 5 次，本次运行期间暂停使用。

## `ctx`

| 能力 | 说明 |
| --- | --- |
| `await ctx.http.fetch({ url, method?, headers?, body?, responseType? })` | `responseType` 可以是 `json`（默认）、`text` 或 `bytes`（返回 base64）。返回 `{ status, url, headers, body }`。只能访问 `hosts` 里的主机；不会跟随重定向去未声明的主机（这时你会拿到 3xx 响应）；响应最大 8MB；不带任何 Cookie |
| `ctx.storage.get(key)` / `set(key, value)` / `remove(key)` | 这个音源自己的存储，存在系统钥匙串里，总共最多 64KB。删除音源时一起删除 |
| `ctx.crypto` | `md5(data, enc?)`、`sha1`、`sha256`、`hmac(alg, key, data, enc?)`、`aes({ mode: "cbc" \| "ecb" \| "gcm", key, iv?, data, decrypt?, keyEncoding?, ivEncoding?, dataEncoding?, outputEncoding? })`、`rsa({ publicKey, data, padding?: "pkcs1" \| "none", outputEncoding? })`、`base64Encode`、`base64Decode`、`randomHex(bytes)`。编码可以是 `hex`、`base64`、`utf8` |
| `ctx.log(...parts)` | 写进「自定义音源」页面的调试日志。网址的查询参数会被去掉；最多保留 200 行 |
| `ctx.cancelled` | 用户已经切到别的歌时为 `true` |

## 沙盒

脚本运行在 QuickJS-ng 里，每个音源一个独立的运行时，内存上限 32MB。

脚本拿不到以下能力：`eval`、`Function` 构造器、`import` / `import()`、定时器、文件、进程、剪贴板，以及网易云、QQ 音乐等原生平台的账号和 Cookie。`ctx` 是冻结的，不能修改。

## 测试你的脚本

在「我的 → 账号 → 自定义音源」里点开一个音源，在「测试」里输入歌名，就能看到它返回的候选和每条的匹配分。70 分以上的候选才会被自动选用。
