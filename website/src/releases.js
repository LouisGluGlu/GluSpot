export const REPO = "https://github.com/LouisGluGlu/GluSpot";
export const RELEASES_API = "https://api.github.com/repos/LouisGluGlu/GluSpot/releases?per_page=100";
export const MIRROR_BASE = "https://dl.gluspot.top";
export const MIRROR_MANIFEST_URL = `${MIRROR_BASE}/latest.json`;
export const EVERGREEN_URLS = {
  windows: `${MIRROR_BASE}/latest/windows`,
  windowsZip: `${MIRROR_BASE}/latest/windows-zip`,
  macos: `${MIRROR_BASE}/latest/macos`,
  ios: `${MIRROR_BASE}/latest/ios`,
  android: `${MIRROR_BASE}/latest/android`,
};

// If both the R2 manifest and GitHub API are unavailable, keep release notes on the release list
// instead of pinning an outdated version string in code.
export const RELEASE_FALLBACK = { version: null, url: `${REPO}/releases`, file: null };

// Every platform ships under numeric tags; a release counts for a platform only once
// all of that platform's files are uploaded. The first pattern is the primary installer
// the download button fetches directly.
export const PLATFORM_FILES = {
  windows: [/^GluSpot-.*-Setup-x64(?:-[\w-]+)?\.exe$/i, /^GluSpot-.*-windows-x64(?:-[\w-]+)?\.zip$/i],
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

export function compareVersions(left, right) {
  const a = versionParts(left), b = versionParts(right);
  for (let i = 0; i < Math.max(a.length, b.length); i += 1) {
    const difference = (a[i] ?? 0) - (b[i] ?? 0);
    if (difference) return difference;
  }
  return 0;
}

function toGitHubFile(asset, fallbackUrl) {
  const direct = asset.browser_download_url;
  const url = typeof direct === "string" && direct.startsWith(`${REPO}/releases/download/`) ? direct : fallbackUrl;
  const sha256 = typeof asset.digest === "string" && /^sha256:[a-f0-9]{64}$/i.test(asset.digest)
    ? asset.digest.slice(7).toLowerCase()
    : undefined;
  return sha256 ? { name: asset.name, size: asset.size, url, sha256 } : { name: asset.name, size: asset.size, url };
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
      const files = found.map(asset => toGitHubFile(asset, url));
      latest = files.length > 1 ? { version, url, file: files[0], files } : { version, url, file: files[0] };
    }
  }
  return latest;
}

/** One selection per platform, from a single GitHub API response. */
export function selectLatestReleases(releases) {
  return Object.fromEntries(PLATFORMS.map(platform => [platform, selectLatestRelease(releases, platform)]));
}

export const RELEASES_FALLBACK = selectLatestReleases(null);

/** Highest resolved release across all four platforms, for the hero version badge. */
export function pickNewestRelease(releases) {
  let best = RELEASE_FALLBACK;
  if (!releases || typeof releases !== "object") return best;
  for (const platform of PLATFORMS) {
    const candidate = releases[platform];
    if (candidate?.version && (!best.version || compareVersions(candidate.version, best.version) > 0)) {
      best = candidate;
    }
  }
  return best;
}

function isTrustedAssetUrl(url) {
  return typeof url === "string" && (
    url.startsWith(`${MIRROR_BASE}/releases/`) ||
    url.startsWith(`${REPO}/releases/download/`)
  );
}

function sanitizeManifestFile(raw, fallbackUrl) {
  if (!raw || typeof raw.name !== "string" || !raw.name || typeof raw.size !== "number" || raw.size <= 0) {
    return null;
  }
  const githubUrl = typeof raw.githubUrl === "string" && raw.githubUrl.startsWith(`${REPO}/releases/download/`)
    ? raw.githubUrl
    : undefined;
  const url = isTrustedAssetUrl(raw.url) ? raw.url : (githubUrl ?? fallbackUrl);
  const sha256 = typeof raw.sha256 === "string" && /^[a-f0-9]{64}$/i.test(raw.sha256)
    ? raw.sha256.toLowerCase()
    : undefined;
  return {
    name: raw.name,
    size: raw.size,
    url,
    ...(githubUrl ? { githubUrl } : {}),
    ...(sha256 ? { sha256 } : {}),
  };
}

/** Validates and normalizes `https://dl.gluspot.top/latest.json` into per-platform release entries. */
export function parseMirrorManifest(manifest) {
  if (!manifest || typeof manifest !== "object" || typeof manifest.platforms !== "object" || !manifest.platforms) {
    return null;
  }
  const out = {};
  let validCount = 0;
  for (const platform of PLATFORMS) {
    const entry = manifest.platforms[platform];
    if (entry?.draft) {
      out[platform] = RELEASE_FALLBACK;
      continue;
    }
    const version = typeof entry?.version === "string" && /^\d+(?:\.\d+){1,3}$/.test(entry.version)
      ? entry.version
      : null;
    if (!version) {
      out[platform] = RELEASE_FALLBACK;
      continue;
    }
    const tag = typeof entry.tag === "string" && /^v\d+(?:\.\d+){1,3}$/.test(entry.tag)
      ? entry.tag
      : `v${version}`;
    const url = `${REPO}/releases/tag/${tag}`;
    const rawFiles = Array.isArray(entry.files) && entry.files.length ? entry.files : entry?.file ? [entry.file] : [];
    // Keep Setup and portable ZIP distinct even if the feed lists them in reverse order.
    const candidates = rawFiles.map(file => sanitizeManifestFile(file, url)).filter(Boolean);
    const files = PLATFORM_FILES[platform].map(pattern => candidates.find(file => pattern.test(file.name)));
    if (files.some(file => !file)) {
      out[platform] = RELEASE_FALLBACK;
      continue;
    }
    out[platform] = files.length > 1 ? { version, url, file: files[0], files } : { version, url, file: files[0] };
    validCount += 1;
  }
  return validCount > 0 ? out : null;
}

export async function loadLatestReleases({ signal, fetchImpl = fetch } = {}) {
  // 1. Primary: Cloudflare R2 mirror manifest (fast in mainland China, avoids api.github.com timeouts).
  try {
    const mirrorRes = await fetchImpl(MIRROR_MANIFEST_URL, {
      headers: { Accept: "application/json" },
      cache: "no-cache",
      signal,
    });
    if (mirrorRes?.ok) {
      const parsed = parseMirrorManifest(await mirrorRes.json());
      if (parsed) return parsed;
    }
  } catch {
    if (signal?.aborted) return RELEASES_FALLBACK;
  }

  // 2. Fallback: public GitHub Releases API -> release list fallback.
  try {
    const response = await fetchImpl(RELEASES_API, {
      headers: { Accept: "application/vnd.github+json" },
      cache: "no-cache",
      signal,
    });
    if (!response?.ok) return RELEASES_FALLBACK;
    return selectLatestReleases(await response.json());
  } catch {
    return RELEASES_FALLBACK;
  }
}

// The feature tour describes this release. Downloads always use the live platform feeds.
export const RECORDS_VERSION = "6.54.0";

export function allPlatformsAt(releases, version) {
  return PLATFORMS.every(id => releases[id]?.version && compareVersions(releases[id].version, version) >= 0);
}

// The same unsigned IPA serves iPhone and iPad. 6.53 required a newer OS.
export function iosRequirement(version) {
  if (!version) return "系统要求见发行说明";
  return compareVersions(version, "6.54.0") >= 0 ? "iOS / iPadOS 17.0 及以上" : "iOS 26+ / iPadOS 26+";
}
