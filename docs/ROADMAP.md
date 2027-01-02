# Snag roadmap

## Shipped

- **0.1–0.3** — one-box video/audio downloader, direct files and torrents, templates, SponsorBlock, Persian RTL, live transfer details, Library.
- **0.4.0** — unified persistent Downloads table with bulk selection, restart-safe queue, pause/resume everywhere, tray + close protection, browser extension bridge, download schedule, quick speed limit, app update check, verified helper binaries, CLI + MCP server, Windows installer, package manifests.
- **Post-0.4 polish on main** — automatic retry with backoff for transient network failures, “Try as file download” fallback, single-instance desktop lock; Android distribution stays GitHub Releases + Obtainium (F-Droid not targeted; IzzyOnDroid declined for its no-LLM policy).

## Next

- Publish free store submissions prepared for 0.4.0: Winget, Homebrew tap, self-hosted Scoop bucket, AUR (`snag-bin`), Flathub (source-built manifest + app ID verification). IzzyOnDroid declined (no-LLM-code policy); Android stays GitHub Releases + Obtainium.
- Firefox Add-ons listing for the Send to Snag extension (Chrome Web Store needs a paid developer account).
- Code signing when budget/SignPath Foundation access allows (Windows signed installer, macOS notarization).
- More community translations through Weblate.

## Future plan — Snag engine v2 (32 connections and beyond)

aria2 hard-caps `--max-connection-per-server` at 16 per server. To match
Prism-class 32-way HTTP splitting we need our own segmented download engine,
not a settings change. Planned scope:

- Direct-to-final-file sparse/preallocated writes with dynamic segmentation:
  when a connection finishes its range, it takes half of the largest remaining
  range so all connections stay busy until the last byte.
- Server-aware connection settling and per-host connection limits.
- Crash-safe checkpoints flushed before progress is recorded, with ETag /
  Last-Modified + `If-Range` validation so a changed remote file restarts
  cleanly instead of stitching mismatched bytes.
- HTTP(S), plus mirrors/multi-source URLs; reuse the same queue, resume and UI
  contracts already in `DownloadManager`.
- Keep yt-dlp for media extraction and aria2 as fallback; migrate file
  downloads behind a feature flag first, then compare against aria2 benchmarks
  and remove the aria2 dependency only when v2 is faster and stable.
- Still keep 1–16 connections per server on aria2 builds; torrent peer
  connections remain aria2's job (already capable of 50+ peers).

This is a later major bet, after store distribution and signing. Until then
Snag's 1–16 connection slider is honest and matches aria2's real limit.
