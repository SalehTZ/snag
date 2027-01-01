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
    firefox = "--firefox" in sys.argv[1:]
    positional = [a for a in sys.argv[1:] if a != "--firefox"]
    default_name = (
        "snag-browser-extension-firefox.zip"
        if firefox
        else "snag-browser-extension.zip"
    )
    out = Path(positional[0]) if positional else ROOT / "dist" / default_name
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
            arcname = rel.as_posix()
            if firefox and arcname == "manifest.json":
                zf.write(SRC / "manifest.firefox.json", arcname)
            else:
                zf.write(path, arcname)
            count += 1
    print(f"Wrote {out} ({count} files)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
