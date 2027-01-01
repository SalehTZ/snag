#!/usr/bin/env python3
"""Build the store-ready Chromium zip for the Send to Snag browser extension."""
from __future__ import annotations

import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "extension"
SKIP = {"README.md", "manifest.firefox.json"}


def main() -> int:
    out = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "dist" / "snag-browser-extension.zip"
    if not out.is_absolute():
        out = ROOT / out
    out.parent.mkdir(parents=True, exist_ok=True)
    if not (SRC / "manifest.json").is_file():
        raise SystemExit("extension/manifest.json is missing")
    count = 0
    with zipfile.ZipFile(out, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for path in sorted(SRC.rglob("*")):
            if not path.is_file():
                continue
            rel = path.relative_to(SRC)
            if rel.as_posix() in SKIP:
                continue
            zf.write(path, rel.as_posix())
            count += 1
    print(f"Wrote {out} ({count} files)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
