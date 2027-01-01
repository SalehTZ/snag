# Security

## Reporting a vulnerability

Please don't open a public issue for a security problem. Use GitHub's private
[Security Advisories](https://github.com/SalehTZ/snag/security/advisories/new)
or email the maintainer at the address on the GitHub profile. Include what you
found, how to reproduce it, and the version of Snag you used.

## How Snag handles downloaded tools

Snag is a front-end for `yt-dlp`, `ffmpeg`, `aria2c` and `Deno`. On desktop it
downloads those helper binaries into its own app-support folder and never
installs anything system-wide.

- Every helper binary Snag downloads is checked against the official SHA-256
  published by its upstream project before it is moved into place and made
  executable. If the checksum metadata is missing, unreadable, or does not
  match, the download is deleted and the install fails.
- `yt-dlp` checksums come from the matching release's `SHA2-256SUMS` file.
  Deno, FFmpeg builds and the Linux aria2 build use the `digest` field returned
  by GitHub's release API for the exact asset being downloaded.
- The official Windows aria2 1.37.0 archive predates GitHub's asset digest
  field; its immutable release checksum is pinned in
  `lib/engine/binary_manager.dart`.
- macOS FFmpeg builds come from a GitHub release that publishes per-asset
  SHA-256 digests.
- Archives are unpacked in a background isolate. Only the expected executable
  names are written to the bin folder, and entries containing path traversal or
  absolute paths are rejected.
- `yt-dlp` updates through its own `--update-to` command, which verifies its
  update internally.

## Android APKs

Official Android releases are signed with the Snag release key. Verify the
signer with `apksigner verify --print-certs snag-android-*.apk`; the SHA-256
digest is listed in the README. An APK signed with any other key cannot update
an existing Snag install.

## Browser extension bridge

The optional Send to Snag browser extension talks to a loopback-only HTTP
listener (`127.0.0.1`) that is off by default. `/add` requires the random
pairing token shown in Snag's settings; `/ping` only reports the app name and
version. The listener refuses tokens shorter than 16 characters and accepts
only `http`, `https` and `magnet` links, capped at 50 per request. The extension
stores only the port, token and any pending link locally and talks to no other
server.

## Automation API (CLI and MCP)

The optional automation API is a separate loopback-only (`127.0.0.1`)
listener, off by default and turned on in Settings > Automation (CLI & MCP).
Every `/api/*` request needs the random bearer/x-snag-token value; `/ping` only
reports the app name and version. Tokens shorter than 16 characters are
refused, request bodies are capped, only `http`, `https` and `magnet` links
are accepted, and the listener closes when Snag exits. The bundled
`automation/snag_cli.py` and `automation/snag_mcp.py` use only the Python
standard library and talk to this local API.

## User files and privacy

Snag has no accounts, ads, telemetry or tracking. Links and downloaded files
stay between your device and the sites you ask Snag to download from.
