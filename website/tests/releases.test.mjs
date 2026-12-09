import assert from "node:assert/strict";
import test from "node:test";
import {
  RELEASES_FALLBACK, RELEASE_FALLBACK, REPO, loadLatestReleases, selectLatestRelease, selectLatestReleases,
} from "../src/releases.js";

const file = (name, size = 100) => ({ name, state: "uploaded", size, browser_download_url: `${REPO}/releases/download/x/${name}` });
const WINDOWS = version => [file(`GluSpot-${version}-test-Setup-x64.exe`), file(`GluSpot-${version}-test-windows-x64.zip`, 200)];
const APPLE_ANDROID = version => [file(`GluSpot-${version}-macos-arm64-ad73d3e.dmg`), file(`GluSpot-${version}-ios-unsigned-ad73d3e.ipa`),
  file(`GluSpot-${version}-ios-unsigned-ad73d3e.ipa.sha256`), file(`GluSpot-${version}-android-arm64.apk`)];

function release(version, overrides = {}) {
  return {
    tag_name: `v${version}`, draft: false, prerelease: true,
    published_at: "2026-10-23T13:24:29Z",
    assets: WINDOWS(version), ...overrides,
  };
}

test("selects the highest published Windows version, including prereleases", () => {
  const selected = selectLatestRelease([
    release("6.417", { published_at: "2026-12-01T00:00:00Z", prerelease: false }),
    release("6.419"), release("6.418"), release("6.09"),
  ]);
  assert.equal(selected.version, "6.419");
  assert.equal(selected.url, `${REPO}/releases/tag/v6.419`);
  assert.deepEqual(selected.file, { name: "GluSpot-6.419-test-Setup-x64.exe", size: 100, url: `${REPO}/releases/download/x/GluSpot-6.419-test-Setup-x64.exe` });
});

test("reads a short minor as thousandths, like the Windows file version", () => {
  // 6.50 is file version 6.500, so it follows 6.418; a later 6.51 follows it.
  assert.equal(selectLatestRelease([release("6.418"), release("6.50")]).version, "6.50");
  assert.equal(selectLatestRelease([release("6.50"), release("6.418.1")]).version, "6.50");
  assert.equal(selectLatestRelease([release("6.50"), release("6.51")]).version, "6.51");
});

test("ignores drafts, source-only releases and incomplete Windows uploads", () => {
  assert.equal(selectLatestRelease([
    release("6.420", { draft: true }),
    release("6.421", { published_at: null }),
    release("6.422", { assets: [] }),
    release("6.423", { assets: release("6.423").assets.slice(0, 1) }),
    release("6.424", { assets: release("6.424").assets.map(a => ({ ...a, state: "new" })) }),
    release("6.425", { assets: release("6.425").assets.map(a => ({ ...a, size: 0 })) }),
    release("6.418"),
  ]).version, "6.418");
});

test("supports subsequent patch versions and ignores malformed responses", () => {
  assert.equal(selectLatestRelease([release("6.418"), release("6.418.1")]).version, "6.418.1");
  for (const data of [null, {}, [], [null, {}, release("../../elsewhere")]]) {
    assert.deepEqual(selectLatestRelease(data), RELEASE_FALLBACK);
  }
});

test("each platform follows its own newest release", () => {
  // As published: 6.52 carried Windows and Android, 6.53 only macOS, iOS and Android,
  // and the iOS beta tag is not a numeric version.
  const releases = [
    release("6.53", { assets: APPLE_ANDROID("6.53") }),
    release("6.52-ios-beta.1", { assets: APPLE_ANDROID("6.52") }),
    release("6.52", { assets: [...WINDOWS("6.52"), file("GluSpot-6.52-android-arm64.apk"), file("GluSpot-6.52-source.zip")] }),
    release("6.51"),
  ];
  const selected = selectLatestReleases(releases);
  assert.deepEqual(Object.fromEntries(Object.entries(selected).map(([k, v]) => [k, v.version])),
    { windows: "6.52", macos: "6.53", ios: "6.53", android: "6.53" });
  assert.equal(selected.macos.file.name, "GluSpot-6.53-macos-arm64-ad73d3e.dmg");
  assert.equal(selected.ios.file.name, "GluSpot-6.53-ios-unsigned-ad73d3e.ipa");
  assert.equal(selected.android.url, `${REPO}/releases/tag/v6.53`);
});

test("direct links stay on this repository's release downloads", () => {
  const foreign = release("6.60", { assets: WINDOWS("6.60").map(a => ({ ...a, browser_download_url: "https://example.test/evil.exe" })) });
  const selected = selectLatestRelease([foreign]);
  assert.equal(selected.file.url, `${REPO}/releases/tag/v6.60`);
  assert.equal(selectLatestRelease([release("6.53")], "unknown"), RELEASE_FALLBACK);
});

test("loads public releases without using the stable-only latest endpoint", async () => {
  const controller = new AbortController();
  const selected = await loadLatestReleases({
    signal: controller.signal,
    fetchImpl: async (url, options) => {
      assert.match(url, /\/releases\?per_page=100$/);
      assert.equal(options.signal, controller.signal);
      assert.equal(options.cache, "no-cache");
      return { ok: true, json: async () => [release("6.418")] };
    },
  });
  assert.equal(selected.windows.url, `${REPO}/releases/tag/v6.418`);
  assert.deepEqual(selected.android, RELEASE_FALLBACK);
});

test("API errors keep downloads on the release list instead of an old pinned build", async () => {
  for (const fetchImpl of [
    async () => { throw new Error("offline"); },
    async () => ({ ok: false, status: 403 }),
    async () => ({ ok: true, json: async () => { throw new Error("invalid JSON"); } }),
  ]) {
    assert.deepEqual(await loadLatestReleases({ fetchImpl }), RELEASES_FALLBACK);
  }
});

test("Windows files may carry the commit last, as 6.53's do", () => {
  const assets = [file("GluSpot-6.53-Setup-x64-4ef061a.exe"), file("GluSpot-6.53-Setup-x64-4ef061a.exe.sha256", 101),
    file("GluSpot-6.53-windows-x64-4ef061a.zip", 200), ...APPLE_ANDROID("6.53")];
  const selected = selectLatestRelease([release("6.52"), release("6.53", { prerelease: false, assets })]);
  assert.equal(selected.version, "6.53");
  assert.equal(selected.file.name, "GluSpot-6.53-Setup-x64-4ef061a.exe");
});
