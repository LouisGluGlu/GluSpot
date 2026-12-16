import assert from "node:assert/strict";
import test from "node:test";
import {
  MIRROR_BASE, MIRROR_MANIFEST_URL, RELEASES_API, RELEASES_FALLBACK, RELEASE_FALLBACK, REPO,
  RECORDS_VERSION, allPlatformsAt, iosRequirement, loadLatestReleases, parseMirrorManifest, pickNewestRelease, selectLatestRelease, selectLatestReleases,
} from "../src/releases.js";

const file = (name, size = 100) => ({ name, state: "uploaded", size, browser_download_url: `${REPO}/releases/download/x/${name}` });
const WINDOWS = version => [file(`GluSpot-${version}-test-Setup-x64.exe`), file(`GluSpot-${version}-test-windows-x64.zip`, 200)];
const WINDOWS_COMMIT_SUFFIX = (version, sha = "4ef061a") => [
  file(`GluSpot-${version}-Setup-x64-${sha}.exe`, 93436074),
  file(`GluSpot-${version}-windows-x64-${sha}.zip`, 112610189),
];
const APPLE_ANDROID = version => [file(`GluSpot-${version}-macos-arm64-ad73d3e.dmg`), file(`GluSpot-${version}-ios-unsigned-ad73d3e.ipa`),
  file(`GluSpot-${version}-ios-unsigned-ad73d3e.ipa.sha256`), file(`GluSpot-${version}-android-arm64.apk`)];

function release(version, overrides = {}) {
  return {
    tag_name: `v${version}`, draft: false, prerelease: true,
    published_at: "2026-10-23T13:24:29Z",
    assets: WINDOWS(version), ...overrides,
  };
}

test("selects the highest published Windows version, including prereleases and commit-suffixed assets", () => {
  const selected = selectLatestRelease([
    release("6.417", { published_at: "2026-12-01T00:00:00Z", prerelease: false }),
    release("6.419"), release("6.418"), release("6.09"),
  ]);
  assert.equal(selected.version, "6.419");
  assert.equal(selected.url, `${REPO}/releases/tag/v6.419`);
  assert.deepEqual(selected.file, { name: "GluSpot-6.419-test-Setup-x64.exe", size: 100, url: `${REPO}/releases/download/x/GluSpot-6.419-test-Setup-x64.exe` });
  assert.equal(selected.files.length, 2);
  assert.equal(selected.files[1].name, "GluSpot-6.419-test-windows-x64.zip");

  const winNative = selectLatestRelease([
    release("6.52"),
    release("6.53", { prerelease: false, assets: WINDOWS_COMMIT_SUFFIX("6.53", "4ef061a") }),
  ]);
  assert.equal(winNative.version, "6.53");
  assert.equal(winNative.file.name, "GluSpot-6.53-Setup-x64-4ef061a.exe");
  assert.equal(winNative.files[1].name, "GluSpot-6.53-windows-x64-4ef061a.zip");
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

test("each platform follows its own newest release and pickNewestRelease picks the highest overall", () => {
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
  assert.equal(pickNewestRelease(selected).version, "6.53");

  const winAhead = { ...selected, windows: { version: "6.54", url: `${REPO}/releases/tag/v6.54`, file: null } };
  assert.equal(pickNewestRelease(winAhead).version, "6.54");
});

test("direct links stay on trusted R2 mirror or repository release downloads", () => {
  const foreign = release("6.60", { assets: WINDOWS("6.60").map(a => ({ ...a, browser_download_url: "https://example.test/evil.exe" })) });
  const selected = selectLatestRelease([foreign]);
  assert.equal(selected.file.url, `${REPO}/releases/tag/v6.60`);
  assert.equal(selectLatestRelease([release("6.53")], "unknown"), RELEASE_FALLBACK);

  const untrustedManifest = parseMirrorManifest({
    platforms: {
      macos: {
        version: "6.53",
        tag: "v6.53",
        file: {
          name: "GluSpot-6.53-macos-arm64-f27b8a9.dmg",
          size: 7542104,
          url: "https://evil.example/GluSpot.dmg",
          githubUrl: "https://evil.example/github.dmg",
          sha256: "not-a-sha",
        },
      },
    },
  });
  assert.equal(untrustedManifest.macos.file.url, `${REPO}/releases/tag/v6.53`);
  assert.equal(untrustedManifest.macos.file.githubUrl, undefined);
  assert.equal(untrustedManifest.macos.file.sha256, undefined);
});

test("loads R2 mirror manifest first so downloads resolve without calling api.github.com", async () => {
  const calls = [];
  const sha = "a78d0a3ec820e05618626b2af064b60247398d059d5e91d9c38806d0d6272a2a";
  const selected = await loadLatestReleases({
    fetchImpl: async (url, options) => {
      calls.push(url);
      assert.equal(options.cache, "no-cache");
      return {
        ok: true,
        json: async () => ({
          schemaVersion: 1,
          platforms: {
            windows: {
              version: "6.53",
              tag: "v6.53",
              files: [
                {
                  name: "GluSpot-6.53-Setup-x64-4ef061a.exe",
                  size: 93436074,
                  sha256: sha,
                  url: `${MIRROR_BASE}/releases/v6.53/GluSpot-6.53-Setup-x64-4ef061a.exe`,
                  githubUrl: `${REPO}/releases/download/v6.53/GluSpot-6.53-Setup-x64-4ef061a.exe`,
                },
                {
                  name: "GluSpot-6.53-windows-x64-4ef061a.zip",
                  size: 112610189,
                  sha256: sha,
                  url: `${MIRROR_BASE}/releases/v6.53/GluSpot-6.53-windows-x64-4ef061a.zip`,
                  githubUrl: `${REPO}/releases/download/v6.53/GluSpot-6.53-windows-x64-4ef061a.zip`,
                },
              ],
            },
            macos: {
              version: "6.53",
              tag: "v6.53",
              file: {
                name: "GluSpot-6.53-macos-arm64-f27b8a9.dmg",
                size: 7542104,
                sha256: sha,
                url: `${MIRROR_BASE}/releases/v6.53/GluSpot-6.53-macos-arm64-f27b8a9.dmg`,
                githubUrl: `${REPO}/releases/download/v6.53/GluSpot-6.53-macos-arm64-f27b8a9.dmg`,
              },
            },
          },
        }),
      };
    },
  });
  assert.deepEqual(calls, [MIRROR_MANIFEST_URL]);
  assert.equal(selected.windows.version, "6.53");
  assert.equal(selected.windows.file.url, `${MIRROR_BASE}/releases/v6.53/GluSpot-6.53-Setup-x64-4ef061a.exe`);
  assert.equal(selected.windows.files[1].url, `${MIRROR_BASE}/releases/v6.53/GluSpot-6.53-windows-x64-4ef061a.zip`);
  assert.equal(selected.macos.file.sha256, sha);
  assert.equal(selected.macos.file.githubUrl, `${REPO}/releases/download/v6.53/GluSpot-6.53-macos-arm64-f27b8a9.dmg`);
});

test("falls back to public GitHub releases API when the R2 mirror manifest fails", async () => {
  const controller = new AbortController();
  const calls = [];
  const selected = await loadLatestReleases({
    signal: controller.signal,
    fetchImpl: async (url, options) => {
      calls.push(url);
      assert.equal(options.signal, controller.signal);
      assert.equal(options.cache, "no-cache");
      if (url === MIRROR_MANIFEST_URL) {
        return { ok: false, status: 503 };
      }
      assert.equal(url, RELEASES_API);
      return { ok: true, json: async () => [release("6.418")] };
    },
  });
  assert.deepEqual(calls, [MIRROR_MANIFEST_URL, RELEASES_API]);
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

test("the records preview never promotes draft files over public downloads", () => {
  const full = (v, overrides) => release(v, { assets: [...WINDOWS_COMMIT_SUFFIX(v), ...APPLE_ANDROID(v)], ...overrides });
  const old = full("6.53");
  const draft = full("6.54.0", { draft: true });
  const current = selectLatestReleases([draft, old]);
  assert.equal(allPlatformsAt(current, RECORDS_VERSION), false);
  assert.deepEqual(Object.values(current).map(x => x.version), Array(4).fill("6.53"));
  assert.equal(parseMirrorManifest({ platforms: { ios: { ...current.ios, draft: true } } }), null);

  const partial = selectLatestReleases([release("6.54.0", { assets: APPLE_ANDROID("6.54.0") }), old]);
  assert.equal(partial.windows.version, "6.53");
  assert.equal(allPlatformsAt(partial, RECORDS_VERSION), false);
  const shipped = selectLatestReleases([old, full("6.54.0")]);
  assert.equal(allPlatformsAt(shipped, RECORDS_VERSION), true);
  const windows = shipped.windows;
  assert.equal(parseMirrorManifest({ platforms: { windows: { ...windows, files: windows.files.slice(1) } } }), null);
  const reversed = parseMirrorManifest({ platforms: { windows: { ...windows, files: windows.files.toReversed() } } });
  assert.equal(reversed.windows.file.name, windows.file.name);
  const patched = selectLatestReleases([full("6.54.9"), full("6.54.10"), full("6.54.1")]);
  assert.deepEqual(Object.values(patched).map(x => x.version), Array(4).fill("6.54.10"));
});

test("the 17.0 minimum follows the iOS package, independent of the newest desktop release", () => {
  assert.equal(iosRequirement(null), "系统要求见发行说明");
  const mixed = selectLatestReleases([
    release("6.54.0"),
    release("6.53", { assets: APPLE_ANDROID("6.53") }),
  ]);
  assert.equal(iosRequirement(mixed.ios.version), "iOS 26+ / iPadOS 26+");
  assert.equal(iosRequirement("6.54.0"), "iOS / iPadOS 17.0 及以上");
  assert.equal(iosRequirement("6.54.1"), "iOS / iPadOS 17.0 及以上");
});

test("the four 6.54.0 packages and the portable ZIP match the reviewed filenames", () => {
  const names = ["Setup-x64-r15.exe", "windows-x64-r15.zip", "ios-unsigned-r14.ipa", "macos-arm64-r14.dmg", "android-arm64-r14.apk"];
  const versions = selectLatestReleases([release("6.54.0", { assets: names.map(suffix => file(`GluSpot-6.54.0-${suffix}`)) })]);
  assert.ok(allPlatformsAt(versions, RECORDS_VERSION));
  assert.match(versions.windows.files[1].name, /-r15\.zip$/);
  assert.equal(versions.ios.file.name, "GluSpot-6.54.0-ios-unsigned-r14.ipa");
});

test("6.54.1 selects the five installers and ignores sidecar checksums", () => {
  const names = ["Setup-x64.exe", "windows-x64.zip", "macos-arm64.dmg", "ios-unsigned.ipa", "android-arm64.apk"]
    .map(suffix => `GluSpot-6.54.1-${suffix}`);
  const assets = names.flatMap(name => [file(name + ".sha256"), file(name)]);
  const versions = selectLatestReleases([
    release("6.54.0", { assets: [...WINDOWS_COMMIT_SUFFIX("6.54.0"), ...APPLE_ANDROID("6.54.0")] }),
    release("6.54.1", { prerelease: false, assets }),
  ]);
  assert.ok(allPlatformsAt(versions, "6.54.1"));
  assert.deepEqual([...versions.windows.files, versions.macos.file, versions.ios.file, versions.android.file].map(f => f.name), names);
});

test("6.54.2 upgrades the phones and keeps both desktop releases on 6.54.1", () => {
  const desktop = ["Setup-x64.exe", "windows-x64.zip", "macos-arm64.dmg"];
  const phones = ["ios-unsigned.ipa", "android-arm64.apk"];
  const assets = (v, suffixes) => suffixes.flatMap(s => [file(`GluSpot-${v}-${s}`), file(`GluSpot-${v}-${s}.sha256`)]);
  const versions = selectLatestReleases([
    release("6.54.2", { prerelease: false, assets: assets("6.54.2", phones) }),
    release("6.54.1", { prerelease: false, assets: assets("6.54.1", [...desktop, ...phones]) }),
  ]);
  assert.equal(versions.windows.files.length, 2);
  assert.equal(versions.windows.version, "6.54.1");
  assert.equal(versions.macos.version, "6.54.1");
  assert.equal(versions.ios.file.name, "GluSpot-6.54.2-ios-unsigned.ipa");
  assert.equal(versions.android.file.name, "GluSpot-6.54.2-android-arm64.apk");
});
