#!/usr/bin/env python3
"""Fetch MiSans for a release build: the font is never kept in Git.

The MiSans Fonts Intellectual Property License Agreement lets an app embed the font, on four conditions
GluSpot keeps: the app says it uses MiSans (About, THIRD_PARTY_NOTICES.md), the font is not adapted (no
subsetting: the file ships exactly as Xiaomi publishes it), the font file is not redistributed on its own
(so it stays out of the repository and out of release assets), and every copy keeps the agreement (the PDF
goes next to the font in the app).

The archive and the agreement come from Xiaomi's own site and must match the SHA-256 below. When Xiaomi
publishes a new archive the check fails on purpose: read the new agreement, then update the pins.

Usage: fetch_misans.py --dest DIR [--cache DIR]
Writes DIR/MiSansVF.ttf and DIR/MiSans-License-Agreement.pdf. Without them the apps fall back to the system
font, so a plain clone still builds.
"""
from __future__ import annotations

import argparse
import hashlib
import os
import shutil
import sys
import tempfile
import urllib.request
import zipfile
from pathlib import Path

ARCHIVE_URL = "https://hyperos.mi.com/font-download/MiSans.zip"
ARCHIVE_SHA256 = "b6aa1fc827035922612df8edf36e5609bca1c5441e25cd57572204569b7b81d9"  # Last-Modified 2025-07-14
FONT_MEMBER = "MiSansVF.ttf"  # in the archive's variable-font folder (its name is Chinese)
FONT_SHA256 = "0ddef90648998900175cfdca9a6f087a2544c182f130b0ad4f7e94a03a115e79"
AGREEMENT_URL = "https://hyperos.mi.com/font-download/MiSans%E5%AD%97%E4%BD%93%E7%9F%A5%E8%AF%86%E4%BA%A7%E6%9D%83%E8%AE%B8%E5%8F%AF%E5%8D%8F%E8%AE%AE.pdf"
AGREEMENT_SHA256 = "4a93a27cd2bd81b3b5ecfd0a853144a876fa26938a93a68443c67d74172fcb86"
AGREEMENT_NAME = "MiSans-License-Agreement.pdf"

ROOT = Path(__file__).resolve().parents[2]


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def fetch(url: str, to: Path, want: str) -> Path:
    """Downloads once into the cache; a cached file is used only while it still matches."""
    if to.exists() and sha256(to) == want:
        return to
    to.parent.mkdir(parents=True, exist_ok=True)
    print(f"downloading {url}", file=sys.stderr)
    request = urllib.request.Request(url, headers={"User-Agent": "GluSpot-build"})
    with urllib.request.urlopen(request, timeout=60) as r, tempfile.NamedTemporaryFile(dir=to.parent, delete=False) as part:
        shutil.copyfileobj(r, part, 1 << 20)
    got = sha256(Path(part.name))
    if got != want:
        os.unlink(part.name)
        sys.exit(f"{url}: SHA-256 {got}, expected {want}. Xiaomi may have published a new version: "
                 "read its agreement, then update the pins in this script.")
    os.replace(part.name, to)
    return to


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--dest", required=True, type=Path)
    parser.add_argument("--cache", type=Path, default=ROOT / "build" / "cache" / "misans")
    a = parser.parse_args()

    archive = fetch(ARCHIVE_URL, a.cache / "MiSans.zip", ARCHIVE_SHA256)
    agreement = fetch(AGREEMENT_URL, a.cache / AGREEMENT_NAME, AGREEMENT_SHA256)

    a.dest.mkdir(parents=True, exist_ok=True)
    font = a.dest / FONT_MEMBER
    if not (font.exists() and sha256(font) == FONT_SHA256):
        with zipfile.ZipFile(archive) as z:
            members = [n for n in z.namelist() if n.endswith("/" + FONT_MEMBER)]
            if len(members) != 1:
                sys.exit(f"{FONT_MEMBER}: found {members} in the archive")
            with z.open(members[0]) as src, font.open("wb") as out:
                shutil.copyfileobj(src, out, 1 << 20)
        if sha256(font) != FONT_SHA256:
            font.unlink()
            sys.exit(f"{FONT_MEMBER}: unexpected SHA-256")
    shutil.copyfile(agreement, a.dest / AGREEMENT_NAME)
    print(f"MiSans ready in {a.dest}")


if __name__ == "__main__":
    main()
