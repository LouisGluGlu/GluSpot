/* @gluspot-provider
{
  "apiVersion": 1,
  "id": "test-src",           // a comment
  "name": "一致性：沙盒",
  "hosts": ["api.example.com", "192.168.1.20:4533"],
  "capabilities": ["search", "resolve"],
  "qualities": ["lossless", "standard", "dolby"]
}
*/

export async function search(q, ctx) {
  const h = ctx.crypto.md5("abc");
  return [{ id: "1", title: q.title, artist: h, durationMs: 1000 }];
}
export function resolve(t) { return { url: "https://x.example/" + t.id, quality: t.quality }; }
export function evil() { return eval("1 + 1"); }
export function ctor() { return (function () {}).constructor("return 1")(); }
export async function dyn() { return await import("./other.js"); }
export function spin() { for (;;) {} }
export function hog() { const a = []; for (;;) a.push(new Array(1 << 16).fill(7)); }
export async function out(q, ctx) { return await ctx.http.fetch({ url: "https://evil.example.org/" }); }
export function frozen(q, ctx) { try { ctx.http.fetch = null; } catch (err) {} return typeof ctx.http.fetch; }
export function globals() { return [typeof setTimeout, typeof require, typeof process, typeof std, typeof os].join(","); }
