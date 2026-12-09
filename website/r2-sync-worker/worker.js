/**
 * GluSpot R2 Release Mirror & Manifest Sync Worker (`gluspot-r2-sync`).
 *
 * - Streams official GitHub Release assets directly into the `gluspot-releases` R2 bucket
 *   (served publicly at https://dl.gluspot.top) without buffering large binaries in Worker memory.
 * - Uses 50 MiB HTTP Range multipart uploads for large packages (such as Windows installers/zips).
 * - Publishes `latest.json` with verified file sizes, SHA-256 digests, R2 mirror URLs, and
 *   official GitHub Release fallback URLs.
 * - Automatically prunes older mirrored versions to stay comfortably within the 10 GB R2 free tier.
 */

const GITHUB_REPO = "LouisGluGlu/GluSpot";
const REPO_URL = `https://github.com/${GITHUB_REPO}`;
const RELEASES_API = `https://api.github.com/repos/${GITHUB_REPO}/releases?per_page=30`;
const MIRROR_BASE = "https://dl.gluspot.top";

// Keep active latest release per platform + 1 rollback version up to 6.5 GiB (well below 10 GB free cap).
const MAX_EXTRA_VERSIONS = 1;
const MAX_BUCKET_BYTES = 6.5 * 1024 * 1024 * 1024;
const SINGLE_PUT_LIMIT = 80 * 1024 * 1024; // 80 MiB
const MULTIPART_CHUNK = 50 * 1024 * 1024; // 50 MiB (>= 5 MiB R2 minimum)
const MAX_FETCH_BUDGET = 38; // Stay safely below Workers Free 50-subrequest limit per invocation

const PLATFORM_FILES = {
  windows: [/^GluSpot-.*-Setup-x64(?:-[\w-]+)?\.exe$/i, /^GluSpot-.*-windows-x64(?:-[\w-]+)?\.zip$/i],
  macos: [/^GluSpot-.*-macos-[\w-]+\.dmg$/i],
  ios: [/^GluSpot-.*-ios-[\w-]+\.ipa$/i],
  android: [/^GluSpot-.*-android-[\w-]+\.apk$/i],
};

const MIRROR_ASSET_RE = /^GluSpot-.*\.(exe|zip|dmg|ipa|apk)(\.sha256)?$/i;
const SKIP_ASSET_RE = /-source\.zip(\.sha256)?$/i;

function versionParts(version) {
  const [major, minor = "0", ...rest] = version.split(".");
  return [Number(major), Number(minor.padEnd(3, "0")), ...rest.map(Number)];
}

function compareVersions(left, right) {
  const a = versionParts(left);
  const b = versionParts(right);
  for (let i = 0; i < Math.max(a.length, b.length); i += 1) {
    const diff = (a[i] ?? 0) - (b[i] ?? 0);
    if (diff) return diff;
  }
  return 0;
}

function contentTypeFor(name) {
  const lower = name.toLowerCase();
  if (lower.endsWith(".sha256")) return "text/plain; charset=utf-8";
  if (lower.endsWith(".dmg")) return "application/x-apple-diskimage";
  if (lower.endsWith(".apk")) return "application/vnd.android.package-archive";
  if (lower.endsWith(".exe")) return "application/vnd.microsoft.portable-executable";
  if (lower.endsWith(".zip")) return "application/zip";
  if (lower.endsWith(".ipa")) return "application/octet-stream";
  return "application/octet-stream";
}

function extractSha256(asset) {
  if (typeof asset?.digest === "string" && asset.digest.startsWith("sha256:")) {
    return asset.digest.slice("sha256:".length).toLowerCase();
  }
  return "";
}

const GITHUB_OIDC_ISSUER = "https://token.actions.githubusercontent.com";
const GITHUB_OIDC_JWKS = "https://token.actions.githubusercontent.com/.well-known/jwks";
const EXPECTED_AUDIENCE = "https://sync-dl.gluspot.top";

function base64UrlToBytes(b64url) {
  const padded = b64url.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((b64url.length + 3) % 4);
  const bin = atob(padded);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i += 1) out[i] = bin.charCodeAt(i);
  return out;
}

async function verifyGitHubOidc(authHeader) {
  if (typeof authHeader !== "string" || !authHeader.startsWith("Bearer ")) return false;
  const token = authHeader.slice("Bearer ".length).trim();
  const parts = token.split(".");
  if (parts.length !== 3) return false;

  let header;
  let payload;
  try {
    header = JSON.parse(new TextDecoder().decode(base64UrlToBytes(parts[0])));
    payload = JSON.parse(new TextDecoder().decode(base64UrlToBytes(parts[1])));
  } catch {
    return false;
  }

  if (header.alg !== "RS256" || !header.kid) return false;
  const now = Math.floor(Date.now() / 1000);
  if (payload.iss !== GITHUB_OIDC_ISSUER) return false;
  if (payload.repository !== GITHUB_REPO) return false;
  const audOk = Array.isArray(payload.aud)
    ? payload.aud.includes(EXPECTED_AUDIENCE)
    : payload.aud === EXPECTED_AUDIENCE;
  if (!audOk) return false;
  if (typeof payload.exp !== "number" || payload.exp < now - 30) return false;
  if (typeof payload.nbf === "number" && payload.nbf > now + 60) return false;

  const jwksRes = await fetch(GITHUB_OIDC_JWKS, { cf: { cacheTtl: 3600, cacheEverything: true } });
  if (!jwksRes.ok) return false;
  const { keys } = await jwksRes.json();
  const jwk = Array.isArray(keys) ? keys.find(k => k.kid === header.kid && k.kty === "RSA") : null;
  if (!jwk) return false;

  const key = await crypto.subtle.importKey(
    "jwk",
    jwk,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["verify"],
  );
  const signedData = new TextEncoder().encode(`${parts[0]}.${parts[1]}`);
  const signature = base64UrlToBytes(parts[2]);
  return crypto.subtle.verify("RSASSA-PKCS1-v1_5", key, signature, signedData);
}

async function resolveDownloadUrl(url) {
  const probe = await fetch(url, {
    headers: {
      Range: "bytes=0-0",
      "User-Agent": "GluSpot-R2-Mirror/1.0",
    },
    redirect: "follow",
  });
  // Cancel probe body immediately so no bytes are buffered.
  await probe.body?.cancel();
  if (!probe.ok && probe.status !== 206) {
    throw new Error(`Probe failed for ${url}: HTTP ${probe.status}`);
  }
  return probe.url || url;
}

async function mirrorAssetToR2(bucket, tag, asset, sha256) {
  const key = `releases/${tag}/${asset.name}`;
  const existing = await bucket.head(key);
  if (
    existing &&
    existing.size === asset.size &&
    (!sha256 || !existing.customMetadata?.sha256 || existing.customMetadata.sha256 === sha256)
  ) {
    return { key, action: "skipped", size: existing.size, sha256: existing.customMetadata?.sha256 || sha256 };
  }

  const httpMetadata = {
    contentType: contentTypeFor(asset.name),
    cacheControl: "public, max-age=31536000, immutable",
    contentDisposition: `attachment; filename="${asset.name}"`,
  };
  const customMetadata = {
    tag,
    sha256: sha256 || "",
    githubUrl: asset.browser_download_url,
  };

  if (asset.size <= SINGLE_PUT_LIMIT) {
    const res = await fetch(asset.browser_download_url, {
      headers: { "User-Agent": "GluSpot-R2-Mirror/1.0" },
      redirect: "follow",
    });
    if (!res.ok || !res.body) {
      await res.body?.cancel();
      throw new Error(`Download failed for ${asset.name}: HTTP ${res.status}`);
    }
    const putObj = await bucket.put(key, res.body, { httpMetadata, customMetadata });
    if (!putObj || putObj.size !== asset.size) {
      await bucket.delete(key);
      throw new Error(`Size mismatch after single PUT for ${key}: expected ${asset.size}, got ${putObj?.size}`);
    }
    return { key, action: "uploaded-single", size: putObj.size, sha256 };
  }

  // Large binary (> 80 MiB): stream 50 MiB HTTP Range chunks into R2 multipart upload.
  const directUrl = await resolveDownloadUrl(asset.browser_download_url);
  const mpu = await bucket.createMultipartUpload(key, { httpMetadata, customMetadata });
  const uploadedParts = [];
  try {
    let partNumber = 1;
    for (let start = 0; start < asset.size; start += MULTIPART_CHUNK) {
      const end = Math.min(asset.size - 1, start + MULTIPART_CHUNK - 1);
      const expectedPartSize = end - start + 1;
      const partRes = await fetch(directUrl, {
        headers: {
          Range: `bytes=${start}-${end}`,
          "User-Agent": "GluSpot-R2-Mirror/1.0",
        },
      });
      if (partRes.status !== 206 || !partRes.body) {
        await partRes.body?.cancel();
        throw new Error(`Range ${start}-${end} for ${asset.name} returned HTTP ${partRes.status}`);
      }
      // FixedLengthStream guarantees known stream length to R2 uploadPart without heap buffering.
      const { readable, writable } = new FixedLengthStream(expectedPartSize);
      const pipePromise = partRes.body.pipeTo(writable);
      const [part] = await Promise.all([mpu.uploadPart(partNumber, readable), pipePromise]);
      uploadedParts.push(part);
      partNumber += 1;
    }
    const completed = await mpu.complete(uploadedParts);
    if (!completed || completed.size !== asset.size) {
      await bucket.delete(key);
      throw new Error(`Size mismatch after multipart PUT for ${key}: expected ${asset.size}, got ${completed?.size}`);
    }
    return { key, action: `uploaded-multipart-${uploadedParts.length}`, size: completed.size, sha256 };
  } catch (err) {
    await mpu.abort().catch(() => {});
    throw err;
  }
}

const ALLOWED_DOWNLOAD_PREFIX = `${REPO_URL}/releases/download/`;

async function probeAssetSize(url) {
  const probe = await fetch(url, {
    headers: {
      Range: "bytes=0-0",
      "User-Agent": "GluSpot-R2-Mirror/1.0",
    },
    redirect: "follow",
  });
  await probe.body?.cancel();
  const cr = probe.headers.get("Content-Range") || "";
  const match = /\/(\d+)$/.exec(cr);
  if (match) return Number(match[1]);
  const cl = Number(probe.headers.get("Content-Length") || 0);
  if (probe.status === 200 && cl > 0) return cl;
  throw new Error(`Unable to determine size for ${url} (HTTP ${probe.status})`);
}

/**
 * Rate-limit-free fallback when unauthenticated `api.github.com` returns 403/429 on shared Worker egress IPs.
 * Reads GitHub's public `releases.atom` + `releases/expanded_assets/<tag>` HTML and resolves exact byte sizes
 * from R2 metadata (when SHA-256 already matches) or a 1-byte HTTP Range probe.
 */
async function fetchReleasesFromGitHubWeb(env, trackFetch) {
  trackFetch(1);
  const atomRes = await fetch(`${REPO_URL}/releases.atom`, {
    headers: { "User-Agent": "GluSpot-R2-Mirror/1.0" },
  });
  if (!atomRes.ok) {
    await atomRes.body?.cancel();
    throw new Error(`GitHub releases.atom returned HTTP ${atomRes.status}`);
  }
  const atomXml = await atomRes.text();
  const entries = [...atomXml.matchAll(/<entry>([\s\S]*?)<\/entry>/g)];
  const candidates = [];
  for (const [, entryXml] of entries) {
    const tag = /\/releases\/tag\/(v\d+(?:\.\d+){1,3})["<]/.exec(entryXml)?.[1];
    if (!tag) continue;
    const updated = /<updated>([^<]+)<\/updated>/.exec(entryXml)?.[1] || new Date().toISOString();
    candidates.push({ tag, updated });
    if (candidates.length >= 6) break;
  }

  const synthesized = [];
  for (const { tag, updated } of candidates) {
    trackFetch(1);
    const expRes = await fetch(`${REPO_URL}/releases/expanded_assets/${tag}`, {
      headers: { "User-Agent": "GluSpot-R2-Mirror/1.0" },
    });
    if (!expRes.ok) {
      await expRes.body?.cancel();
      continue;
    }
    const html = await expRes.text();
    const rows = html.split(/<li\b/i).slice(1);
    const assets = [];
    for (const row of rows) {
      const hrefMatch = new RegExp(`/LouisGluGlu/GluSpot/releases/download/${tag.replace(/\./g, "\\.")}/([^"'?#<>\\s]+)`).exec(row);
      if (!hrefMatch) continue;
      const name = decodeURIComponent(hrefMatch[1]);
      if (!MIRROR_ASSET_RE.test(name) || SKIP_ASSET_RE.test(name)) continue;
      const shaMatch = /sha256:([a-f0-9]{64})/i.exec(row);
      const digest = shaMatch ? `sha256:${shaMatch[1].toLowerCase()}` : "";
      const sha256 = shaMatch ? shaMatch[1].toLowerCase() : "";
      const downloadUrl = `${REPO_URL}/releases/download/${tag}/${name}`;
      const key = `releases/${tag}/${name}`;
      const existing = await env.RELEASES.head(key);
      let size = 0;
      if (existing && existing.size > 0 && sha256 && existing.customMetadata?.sha256 === sha256) {
        size = existing.size;
      } else {
        trackFetch(1);
        size = await probeAssetSize(downloadUrl);
      }
      assets.push({
        name,
        state: "uploaded",
        size,
        digest,
        browser_download_url: downloadUrl,
      });
    }
    synthesized.push({
      tag_name: tag,
      draft: false,
      prerelease: false,
      published_at: updated,
      assets,
    });
  }
  return synthesized;
}

export async function syncReleases(env, options = {}) {
  const startedAt = Date.now();
  let releases = options.releasesPayload;
  let fetchBudgetUsed = 0;
  const trackFetch = n => { fetchBudgetUsed += n; };

  if (!Array.isArray(releases)) {
    const headers = {
      Accept: "application/vnd.github+json",
      "User-Agent": "GluSpot-R2-Mirror/1.0",
    };
    if (env.GITHUB_TOKEN) {
      headers.Authorization = `Bearer ${env.GITHUB_TOKEN}`;
    }
    trackFetch(1);
    const ghRes = await fetch(RELEASES_API, { headers });
    if (ghRes.ok) {
      releases = await ghRes.json();
    } else {
      await ghRes.body?.cancel();
      if (ghRes.status === 403 || ghRes.status === 429) {
        releases = await fetchReleasesFromGitHubWeb(env, trackFetch);
      } else {
        throw new Error(`GitHub Releases API returned HTTP ${ghRes.status}`);
      }
    }
  }
  if (!Array.isArray(releases)) {
    throw new Error("Unexpected GitHub Releases response");
  }

  // Parse valid numeric releases sorted newest -> oldest, strictly pinning asset URLs to this repo.
  const validReleases = [];
  for (const rel of releases) {
    const version = /^v(\d+(?:\.\d+){1,3})$/.exec(rel?.tag_name)?.[1];
    if (!version || rel.draft || !rel.published_at || !Array.isArray(rel.assets)) continue;
    const uploaded = rel.assets.filter(
      a =>
        a?.state === "uploaded" &&
        typeof a.size === "number" &&
        a.size > 0 &&
        typeof a.name === "string" &&
        !/[/\\]/.test(a.name) &&
        typeof a.browser_download_url === "string" &&
        a.browser_download_url.startsWith(`${ALLOWED_DOWNLOAD_PREFIX}${rel.tag_name}/`),
    );
    validReleases.push({
      tag: rel.tag_name,
      version,
      publishedAt: rel.published_at,
      prerelease: Boolean(rel.prerelease),
      assets: uploaded,
    });
  }
  validReleases.sort((a, b) => compareVersions(b.version, a.version));

  // 1. Identify the latest complete release for each platform.
  const platformSelections = {};
  const requiredTags = new Set();
  for (const [platform, patterns] of Object.entries(PLATFORM_FILES)) {
    for (const rel of validReleases) {
      const matched = patterns.map(pattern => rel.assets.find(a => pattern.test(a.name)));
      if (matched.every(Boolean)) {
        platformSelections[platform] = { rel, matched };
        requiredTags.add(rel.tag);
        break;
      }
    }
  }

  // 2. Choose tags to retain in R2 within MAX_BUCKET_BYTES budget.
  const keptReleases = [];
  let projectedBytes = 0;
  const mirrorableAssets = rel =>
    rel.assets.filter(a => MIRROR_ASSET_RE.test(a.name) && !SKIP_ASSET_RE.test(a.name));

  // Always retain the active latest release for every platform first.
  for (const rel of validReleases) {
    if (!requiredTags.has(rel.tag)) continue;
    const assets = mirrorableAssets(rel);
    const bytes = assets.reduce((sum, a) => sum + a.size, 0);
    keptReleases.push({ rel, assets });
    projectedBytes += bytes;
  }

  // Add up to MAX_EXTRA_VERSIONS recent releases if comfortably within budget.
  let extraCount = 0;
  for (const rel of validReleases) {
    if (requiredTags.has(rel.tag)) continue;
    if (extraCount >= MAX_EXTRA_VERSIONS) break;
    const assets = mirrorableAssets(rel);
    if (!assets.length) continue;
    const bytes = assets.reduce((sum, a) => sum + a.size, 0);
    if (projectedBytes + bytes > MAX_BUCKET_BYTES) break;
    keptReleases.push({ rel, assets });
    projectedBytes += bytes;
    extraCount += 1;
  }

  const targetTagFilter = options.onlyTag || null;
  const actions = [];
  const keptKeySet = new Set(["latest.json"]);
  let budgetDeferred = false;

  // 3. Mirror assets for kept releases (active platform releases are ordered first).
  for (const { rel, assets } of keptReleases) {
    for (const asset of assets) {
      const key = `releases/${rel.tag}/${asset.name}`;
      keptKeySet.add(key);
      if (targetTagFilter && rel.tag !== targetTagFilter) continue;
      const existing = await env.RELEASES.head(key);
      const digestSha = extractSha256(asset);
      if (
        existing &&
        existing.size === asset.size &&
        (!digestSha || !existing.customMetadata?.sha256 || existing.customMetadata.sha256 === digestSha)
      ) {
        actions.push({ key, action: "skipped", size: existing.size, sha256: existing.customMetadata?.sha256 || digestSha });
        continue;
      }
      const estimatedFetches =
        asset.size <= SINGLE_PUT_LIMIT ? 2 : 2 + Math.ceil(asset.size / MULTIPART_CHUNK);
      if (fetchBudgetUsed + estimatedFetches > MAX_FETCH_BUDGET) {
        budgetDeferred = true;
        actions.push({ key, action: "deferred-next-run", size: asset.size });
        continue;
      }
      let sha256 = digestSha;
      if (!sha256 && !asset.name.endsWith(".sha256")) {
        const companion = rel.assets.find(a => a.name === `${asset.name}.sha256`);
        if (companion) {
          fetchBudgetUsed += 1;
          const txtRes = await fetch(companion.browser_download_url, {
            headers: { "User-Agent": "GluSpot-R2-Mirror/1.0" },
            redirect: "follow",
          });
          if (txtRes.ok) {
            const txt = await txtRes.text();
            const m = /^([a-f0-9]{64})\b/i.exec(txt.trim());
            if (m) sha256 = m[1].toLowerCase();
          } else {
            await txtRes.body?.cancel();
          }
        }
      }
      fetchBudgetUsed += asset.size <= SINGLE_PUT_LIMIT ? 1 : 1 + Math.ceil(asset.size / MULTIPART_CHUNK);
      const result = await mirrorAssetToR2(env.RELEASES, rel.tag, asset, sha256);
      actions.push(result);
    }
  }

  // 4. Build and publish `latest.json` only after verifying every primary asset exists in R2.
  const platformsManifest = {};
  for (const [platform, entry] of Object.entries(platformSelections)) {
    const { rel, matched } = entry;
    const files = [];
    for (const asset of matched) {
      const key = `releases/${rel.tag}/${asset.name}`;
      const head = await env.RELEASES.head(key);
      const readyInR2 = Boolean(head && head.size === asset.size);
      const sha256 = head?.customMetadata?.sha256 || extractSha256(asset) || null;
      const mirrorUrl = `${MIRROR_BASE}/${key}`;
      const githubUrl = asset.browser_download_url;
      files.push({
        name: asset.name,
        size: asset.size,
        sha256,
        url: readyInR2 ? mirrorUrl : githubUrl,
        mirrorUrl: readyInR2 ? mirrorUrl : null,
        githubUrl,
      });
    }
    platformsManifest[platform] = {
      version: rel.version,
      tag: rel.tag,
      prerelease: rel.prerelease,
      publishedAt: rel.publishedAt,
      url: `${REPO_URL}/releases/tag/${rel.tag}`,
      file: files[0],
      files,
    };
  }

  const manifest = {
    schemaVersion: 1,
    updatedAt: new Date().toISOString(),
    mirrorBase: MIRROR_BASE,
    repo: REPO_URL,
    evergreen: {
      windows: `${MIRROR_BASE}/latest/windows`,
      windowsZip: `${MIRROR_BASE}/latest/windows-zip`,
      macos: `${MIRROR_BASE}/latest/macos`,
      ios: `${MIRROR_BASE}/latest/ios`,
      android: `${MIRROR_BASE}/latest/android`,
    },
    platforms: platformsManifest,
  };

  if (!options.skipManifest) {
    await env.RELEASES.put("latest.json", JSON.stringify(manifest, null, 2), {
      httpMetadata: {
        contentType: "application/json; charset=utf-8",
        cacheControl: "public, max-age=60, s-maxage=60",
      },
    });
  }

  // 5. Prune stale objects under `releases/` that no longer belong to any kept release.
  const pruned = [];
  if (!targetTagFilter) {
    let cursor;
    do {
      const listed = await env.RELEASES.list({ prefix: "releases/", cursor });
      const toDelete = [];
      for (const obj of listed.objects) {
        if (!keptKeySet.has(obj.key)) {
          toDelete.push(obj.key);
        }
      }
      if (toDelete.length) {
        await env.RELEASES.delete(toDelete);
        pruned.push(...toDelete);
      }
      cursor = listed.truncated ? listed.cursor : undefined;
    } while (cursor);
  }

  const summary = {
    ok: true,
    budgetDeferred,
    durationMs: Date.now() - startedAt,
    keptTags: keptReleases.map(k => k.rel.tag),
    projectedMiB: Math.round(projectedBytes / 1048576),
    syncedCount: actions.filter(a => a.action !== "skipped").length,
    skippedCount: actions.filter(a => a.action === "skipped").length,
    prunedCount: pruned.length,
    actions,
    pruned,
    platforms: Object.fromEntries(
      Object.entries(platformsManifest).map(([k, v]) => [k, { version: v.version, file: v.file.name, url: v.file.url }]),
    ),
  };
  console.log(JSON.stringify({ event: "r2_release_sync", ...summary }));
  return summary;
}

async function parseOptionalReleasesBody(request) {
  const ct = request.headers.get("Content-Type") || "";
  if (!ct.includes("application/json")) return undefined;
  try {
    const body = await request.json();
    if (Array.isArray(body)) return body;
    if (Array.isArray(body?.releases)) return body.releases;
  } catch {
    // Fall back to direct GitHub fetch if no JSON body was sent.
  }
  return undefined;
}

const LATEST_REDIRECT_TARGETS = {
  windows: { platform: "windows", index: 0 },
  "windows.exe": { platform: "windows", index: 0 },
  "windows-setup": { platform: "windows", index: 0 },
  "windows-zip": { platform: "windows", index: 1 },
  "windows.zip": { platform: "windows", index: 1 },
  macos: { platform: "macos", index: 0 },
  "macos.dmg": { platform: "macos", index: 0 },
  ios: { platform: "ios", index: 0 },
  "ios.ipa": { platform: "ios", index: 0 },
  android: { platform: "android", index: 0 },
  "android.apk": { platform: "android", index: 0 },
};

async function handleLatestRedirect(request, env, slug) {
  const spec = LATEST_REDIRECT_TARGETS[slug.toLowerCase()];
  if (!spec) {
    return Response.json({ ok: false, error: "Unknown platform; use windows, windows-zip, macos, ios, or android" }, { status: 404 });
  }
  let targetUrl = `${REPO_URL}/releases/latest`;
  const obj = await env.RELEASES.get("latest.json");
  if (obj) {
    try {
      const manifest = await obj.json();
      const entry = manifest?.platforms?.[spec.platform];
      const file = entry?.files?.[spec.index] || entry?.file;
      if (typeof file?.url === "string" && (file.url.startsWith(`${MIRROR_BASE}/releases/`) || file.url.startsWith(ALLOWED_DOWNLOAD_PREFIX))) {
        targetUrl = file.url;
      }
    } catch {
      // Fall back to GitHub latest release page if manifest is unreadable.
    }
  }
  return new Response(null, {
    status: 302,
    headers: {
      Location: targetUrl,
      "Cache-Control": "public, max-age=60, s-maxage=60",
      "Access-Control-Allow-Origin": "*",
    },
  });
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    if ((request.method === "GET" || request.method === "HEAD") && url.pathname.startsWith("/latest/")) {
      const slug = url.pathname.slice("/latest/".length).replace(/\/+$/, "");
      return handleLatestRedirect(request, env, slug);
    }
    if (request.method === "GET" && url.pathname === "/health") {
      return Response.json({ ok: true, service: "gluspot-r2-sync" });
    }
    if (request.method === "POST" && url.pathname === "/bootstrap") {
      const alreadyInitialized = await env.RELEASES.head("latest.json");
      if (alreadyInitialized) {
        return Response.json({ ok: false, error: "Already bootstrapped; use OIDC /sync or Cron" }, { status: 403 });
      }
      const onlyTag = url.searchParams.get("tag") || null;
      const skipManifest = url.searchParams.get("skipManifest") === "1";
      try {
        const releasesPayload = await parseOptionalReleasesBody(request);
        const result = await syncReleases(env, { onlyTag, skipManifest, releasesPayload });
        return Response.json(result);
      } catch (err) {
        console.error(JSON.stringify({ event: "r2_bootstrap_error", message: String(err?.message || err) }));
        return Response.json({ ok: false, error: String(err?.message || err) }, { status: 500 });
      }
    }
    if (request.method === "POST" && url.pathname === "/sync") {
      const authorized = await verifyGitHubOidc(request.headers.get("Authorization"));
      if (!authorized) {
        return Response.json({ ok: false, error: "Unauthorized: valid GitHub Actions OIDC token required" }, { status: 401 });
      }
      const onlyTag = url.searchParams.get("tag") || null;
      const skipManifest = url.searchParams.get("skipManifest") === "1";
      try {
        const releasesPayload = await parseOptionalReleasesBody(request);
        const result = await syncReleases(env, { onlyTag, skipManifest, releasesPayload });
        return Response.json(result);
      } catch (err) {
        console.error(JSON.stringify({ event: "r2_release_sync_error", message: String(err?.message || err) }));
        return Response.json({ ok: false, error: String(err?.message || err) }, { status: 500 });
      }
    }
    return Response.json({ ok: false, error: "Not Found" }, { status: 404 });
  },

  async scheduled(controller, env, ctx) {
    ctx.waitUntil(
      syncReleases(env).catch(err => {
        console.error(JSON.stringify({ event: "r2_scheduled_sync_error", cron: controller.cron, message: String(err?.message || err) }));
      }),
    );
  },
};
