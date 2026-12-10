/* @gluspot-provider
{
  "apiVersion": 1,
  "id": "subsonic",
  "name": "我的 Subsonic",
  "version": "1.0.0",
  "author": "GluSpot 示例",
  "description": "连接你自己的 Subsonic / Navidrome 服务器。使用前把 hosts 改成你的服务器地址（主机:端口）。",
  // Only the server written here can be reached. A LAN address may use http; anything else needs https.
  "hosts": ["192.168.1.20:4533"],
  "capabilities": ["search", "resolve", "login", "account"],
  "login": "form",
  "loginFields": [
    { "key": "server", "label": "服务器地址，例如 http://192.168.1.20:4533" },
    { "key": "username", "label": "用户名" },
    { "key": "password", "label": "密码", "secret": true }
  ],
  "qualities": ["lossless", "exhigh", "standard"]
}
*/

// The official example 自定义音源 (docs/providers/README.md). It talks only to the user's own
// Subsonic-compatible server, using the documented token authentication: the password itself is
// never stored, only md5(password + salt) and the salt.

const API = "1.16.1";

function session(ctx) {
  const s = ctx.storage.get("session");
  if (!s || !s.server) throw new Error("请先在「登录」里填写服务器地址和账号");
  return s;
}

function query(s, params) {
  const all = Object.assign({ u: s.username, t: s.token, s: s.salt, v: API, c: "GluSpot", f: "json" }, params);
  return Object.keys(all).map((k) => encodeURIComponent(k) + "=" + encodeURIComponent(String(all[k]))).join("&");
}

async function call(ctx, s, method, params) {
  const r = await ctx.http.fetch({ url: s.server + "/rest/" + method + ".view?" + query(s, params || {}) });
  const body = r.body && r.body["subsonic-response"];
  if (!body) throw new Error("服务器没有返回 Subsonic 响应（HTTP " + r.status + "）");
  if (body.status !== "ok") throw new Error((body.error && body.error.message) || "服务器拒绝了请求");
  return body;
}

export async function login(input, ctx) {
  const f = (input && input.fields) || {};
  const server = String(f.server || "").trim().replace(/\/+$/, "");
  if (!/^https?:\/\//.test(server)) return { state: "failed", message: "服务器地址要以 http:// 或 https:// 开头" };
  const salt = ctx.crypto.randomHex(8);
  const s = { server, username: String(f.username || ""), salt, token: ctx.crypto.md5(String(f.password || "") + salt) };
  try { await call(ctx, s, "ping"); } catch (err) { return { state: "failed", message: err.message }; }
  ctx.storage.set("session", s);
  return { state: "done", message: "已连接 " + server };
}

export async function account(_, ctx) {
  const s = ctx.storage.get("session");
  return s && s.server ? { name: s.username + " @ " + s.server.replace(/^https?:\/\//, "") } : null;
}

export async function search(q, ctx) {
  const s = session(ctx);
  const text = q.title ? (q.title + " " + (q.artist || "")).trim() : q.keyword;
  let body = await call(ctx, s, "search3", { query: text, songCount: 30, artistCount: 0, albumCount: 0 });
  let songs = (body.searchResult3 && body.searchResult3.song) || [];
  // Many servers match every word: try the title alone when title and artist together find nothing.
  if (!songs.length && q.title) {
    body = await call(ctx, s, "search3", { query: q.title, songCount: 30, artistCount: 0, albumCount: 0 });
    songs = (body.searchResult3 && body.searchResult3.song) || [];
  }
  return songs.slice(0, 30).map((x) => ({
    id: String(x.id),
    title: x.title || "",
    artist: x.artist || "",
    album: x.album || "",
    durationMs: (x.duration || 0) * 1000,
    qualities: [lossless(x.suffix) ? "lossless" : "exhigh"],
  }));
}

function lossless(suffix) {
  return ["flac", "alac", "wav", "aiff", "ape", "wv"].indexOf(String(suffix || "").toLowerCase()) >= 0;
}

export async function resolve(track, ctx) {
  const s = session(ctx);
  const song = (await call(ctx, s, "getSong", { id: track.id })).song || {};
  const suffix = String(song.suffix || "").toLowerCase();
  const original = lossless(suffix) ? "lossless" : "exhigh";
  // The file as it is for 无损 and above; otherwise ask the server to transcode down.
  if (track.quality === "lossless" || track.quality === "hires" || (original === "exhigh" && track.quality === "exhigh")) {
    return { url: s.server + "/rest/stream.view?" + query(s, { id: track.id, format: "raw" }), format: suffix, bitrate: (song.bitRate || 0) * 1000, quality: original };
  }
  const kbps = track.quality === "exhigh" ? 320 : 128;
  return {
    url: s.server + "/rest/stream.view?" + query(s, { id: track.id, format: "mp3", maxBitRate: kbps }),
    format: "mp3",
    bitrate: kbps * 1000,
    quality: kbps === 320 ? "exhigh" : "standard",
  };
}
