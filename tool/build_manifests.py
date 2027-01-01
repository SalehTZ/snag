#!/usr/bin/env python3
"""Render package manager manifests with a version and release asset hashes.

Usage:
    python3 tool/build_manifests.py --dist dist --out dist/manifests
"""
from __future__ import annotations

import argparse
import hashlib
import re
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TEMPLATES = ROOT / "packaging"


def pubspec_version() -> str:
    text = (ROOT / "pubspec.yaml").read_text()
    match = re.search(r"^version:\s*([^\s+]+)", text, re.M)
    if not match:
        raise SystemExit("No version in pubspec.yaml")
    return match.group(1)


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def render(template: Path, destination: Path, version: str, dist: Path) -> None:
    text = template.read_text()
    cache: dict[str, str] = {}

    def sha(name: str) -> str:
        if name not in cache:
            asset = dist / name
            if not asset.is_file():
                raise SystemExit(f"Missing release asset for {template}: {asset}")
            cache[name] = sha256_file(asset)
        return cache[name]

    text = re.sub(r"\{\{version\}\}", version, text)
    text = re.sub(r"\{\{sha256:([^}]+)\}\}", lambda m: sha(m.group(1).strip()), text)
    if "{{" in text:
        raise SystemExit(f"Unresolved placeholder in {template}")
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_text(text)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--dist", default="dist", help="directory with release assets")
    parser.add_argument("--out", default="dist/manifests", help="where to write manifests")
    parser.add_argument("--version", default=None, help="override pubspec version")
    args = parser.parse_args()
    dist = Path(args.dist)
    if not dist.is_absolute():
        dist = ROOT / dist
    out = Path(args.out)
    if not out.is_absolute():
        out = ROOT / out
    version = args.version or pubspec_version()

    count = 0
    for folder in ["winget", "scoop", "homebrew", "aur", "flatpak"]:
        src_dir = TEMPLATES / folder
        for template in sorted(src_dir.iterdir()):
            if not template.is_file() or not template.name.endswith(".in"):
                continue
            name = template.name[:-3]
            render(template, out / folder / name, version, dist)
            count += 1
    print(f"Wrote {count} manifests for Snag {version} to {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
