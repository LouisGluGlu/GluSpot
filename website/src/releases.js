export const REPO = "https://github.com/LouisGluGlu/GluSpot";
export const RELEASES_API = "https://api.github.com/repos/LouisGluGlu/GluSpot/releases?per_page=100";
// If GitHub is unavailable, show the release list instead of pinning an old build.
export const RELEASE_FALLBACK = { version: null, url: `${REPO}/releases`, file: null };

// Every platform ships under the same tags; a release counts for a platform only once
// all of that platform's files are uploaded. The first pattern is the file the
// download button fetches directly.
export const PLATFORM_FILES = {
  windows: [/^GluSpot-.*-Setup-x64(?:-[0-9a-f]{7,40})?\.exe$/i, /^GluSpot-.*-windows-x64(?:-[0-9a-f]{7,40})?\.zip$/i],
  macos: [/^GluSpot-.*-macos-[\w-]+\.dmg$/i],
  ios: [/^GluSpot-.*-ios-[\w-]+\.ipa$/i],
  android: [/^GluSpot-.*-android-[\w-]+\.apk$/i],
};
export const PLATFORMS = Object.keys(PLATFORM_FILES);

// GluSpot minors are thousandths: 6.418, then 6.50 (= 6.500, the Windows file
// version). Read the minor that way so 6.50 ranks after 6.418.
function versionParts(version) {
  const [major, minor = "0", ...rest] = version.split(".");
  return [Number(major), Number(minor.padEnd(3, "0")), ...rest.map(Number)];
}

function compareVersions(left, right) {
  const a = versionParts(left), b = versionParts(right);
  for (let i = 0; i < Math.max(a.length, b.length); i += 1) {
    const difference = (a[i] ?? 0) - (b[i] ?? 0);
    if (difference) return difference;
  }
  return 0;
}

/** The newest published release (prereleases included) that carries every file of `platform`. */
export function selectLatestRelease(releases, platform = "windows") {
  let latest = RELEASE_FALLBACK;
  const patterns = PLATFORM_FILES[platform];
  if (!Array.isArray(releases) || !patterns) return latest;
  for (const release of releases) {
    const version = /^v(\d+(?:\.\d+){1,3})$/.exec(release?.tag_name)?.[1];
    if (!version || release.draft || !release.published_at || !Array.isArray(release.assets)) continue;
    const uploaded = release.assets.filter(asset => asset?.state === "uploaded" && asset.size > 0);
    // Skip releases whose files for this platform are missing or still uploading.
    const found = patterns.map(pattern => uploaded.find(asset => pattern.test(asset.name)));
    if (found.some(asset => !asset)) continue;
    if (!latest.version || compareVersions(version, latest.version) > 0) {
      const url = `${REPO}/releases/tag/${release.tag_name}`;
      const direct = found[0].browser_download_url;
      const file = { name: found[0].name, size: found[0].size,
        url: typeof direct === "string" && direct.startsWith(`${REPO}/releases/download/`) ? direct : url };
      latest = { version, url, file };
    }
  }
  return latest;
}

/** One selection per platform, from a single response. */
export function selectLatestReleases(releases) {
  return Object.fromEntries(PLATFORMS.map(platform => [platform, selectLatestRelease(releases, platform)]));
}

export const RELEASES_FALLBACK = selectLatestReleases(null);

export async function loadLatestReleases({ signal, fetchImpl = fetch } = {}) {
  try {
    const response = await fetchImpl(RELEASES_API, {
      headers: { Accept: "application/vnd.github+json" },
      cache: "no-cache",
      signal,
    });
    if (!response.ok) return RELEASES_FALLBACK;
    return selectLatestReleases(await response.json());
  } catch {
    return RELEASES_FALLBACK;
  }
}
