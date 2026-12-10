/* @gluspot-provider
{
  "apiVersion": 1,
  "id": "test-src",           // a comment
  "name": "一致性：存储与加密",
  "hosts": ["api.example.com", "192.168.1.20:4533"],
  "capabilities": ["search", "resolve"],
  "qualities": ["lossless", "standard", "dolby"]
}
*/

export function search(q, ctx) {
  ctx.storage.set("session", { user: "me" });
  const back = ctx.storage.get("session");
  ctx.storage.remove("session");
  let big = false;
  try { ctx.storage.set("big", "x".repeat(70000)); } catch (err) { big = true; }
  const key = "0123456789abcdef";
  const sealed = ctx.crypto.aes({ mode: "cbc", key, iv: key, data: "你好" });
  const opened = ctx.crypto.aes({ mode: "cbc", key, iv: key, data: sealed, decrypt: true });
  return [back.user, ctx.storage.get("session"), big, opened, ctx.crypto.sha256("abc").slice(0, 8),
          ctx.crypto.hmac("sha256", "k", "m", "hex").length, ctx.crypto.base64Decode(ctx.crypto.base64Encode("hé")), ctx.crypto.randomHex(4).length];
}
export function resolve() { return null; }
