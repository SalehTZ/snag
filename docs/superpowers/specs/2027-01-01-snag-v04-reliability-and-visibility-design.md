# Snag v0.4: Reliability, Everyday IDM Basics & Visibility Design

**Date:** 2027-01-01  
**Status:** Draft (pending builder check & owner approval)  
**Target release:** `0.4.0` (with Phase 2 noted for future browser extension)  
**Collaboration:** Co-designed with OpenCode (`deepseek-v4.1-flash`, session `"Snag IDM parity & growth review"`).

---

## Intent & Why

Snag already has a clean Flutter/Riverpod architecture, thoughtful Material 3 Expressive UI, full English + Persian RTL support, and a differentiated pitch: one box, one button, covering 1,000+ media sites (`yt-dlp`), direct multi-connection files (`aria2`), and torrents/magnets across Android, Linux, Windows, and macOS.

Two things hold it back today:
1. **Trust & durability gaps in real-world use.** The queue disappears on quit or crash, pause/resume breaks concurrency limits, cancellation has race windows, the bolt quick-download button fails on files/magnets, multi-file torrents break Library size/delete/filtering, and downloaded desktop helper binaries aren't cryptographically verified.
2. **Low discoverability and desktop trust friction.** Few users have seen Snag yet (no animated demo, not yet in Flathub/Winget/Scoop/Homebrew/IzzyOnDroid, unsigned Windows zip & macOS DMG, no comparison/SEO landing pages).

The goal of `0.4.0` is to make Snag **rock-solid as a daily download manager** and **easy to discover and trust**, without sacrificing its "one box, one button" simplicity on Home.

---

## Goals

- Eliminate all verified bugs and race conditions in queue lifecycle, cancellation, quick-download, multi-file torrent handling, base32 magnet metadata reuse, nightly first-install, `.part` cleanup, and Library filtering.
- Make the download queue durable across restarts/crashes and restore interrupted tasks safely as **Paused** with a one-tap **Resume all** banner (supporting partial resume for both `aria2` files/torrents and `yt-dlp` `-c`).
- Add desktop close protection (confirm when active or seeding) and an opt-in **Keep running in tray** setting (default off).
- Add focused, low-chrome IDM basics: Pause all / Resume all, multi-link paste via a lightweight batch sheet, **Update engine & retry** on media failures, auto-generated subtitle fallback (`--write-auto-subs`), and proper **Files / Torrents** filtering in Library.
- Verify downloaded desktop helper binaries dynamically against official SHA-256 checksums/digests, failing closed when missing or mismatched.
- Ship zero-cost distribution and visibility improvements: hero demo GIF/video, OS-detecting site download button, Windows installer + Winget/Scoop manifests, Homebrew cask, Flathub submission, AUR/IzzyOnDroid prep, `SECURITY.md`, comparison/SEO pages, and English-first launch messaging (keeping Persian as a first-class strength).
- Keep the architecture clean for Phase 2's lightweight **Send to Snag** browser extension (context menu posting URLs to localhost with an auth token).

## Non-Goals

- No browser extension, native messaging host, or download interception in `0.4.0` (deferred to Phase 2).
- No paid Apple Developer notarization or paid Windows EV/OV code-signing certificates yet (revisit when donations cover them; SignPath Foundation OSS is a zero-cost lead to evaluate separately).
- No start-at-login daemon, scheduler, per-task folder/rename UI, per-task speed limits, duplicate-in-Library warning, or user-supplied file SHA-256 checker in `0.4.0`.
- No SOCKS proxy rewrite for `file_probe.dart`/`aria2` or live `aria2` cookie-file hot-reload in `0.4.0` (keep existing documented `shortcut:` comments unless trivially needed).

## Anti-Goals

- Do not clutter the Home screen — Home stays one URL box, one primary button, and the bolt quick-download button. New power actions live in the sheet, batch sheet, Queue, or Settings.
- Do not add accounts, cloud sync, telemetry, ads, paywalls, or Google Play packaging.
- Do not build a site ripper/mirror, FTP/ed2k client, built-in browser/media player/converter, torrent search/streaming, or DRM bypass.
- Do not silently burn bandwidth on launch by auto-resuming interrupted downloads without user action.
- Do not download or install helper binaries if SHA-256 verification fails or official checksum metadata cannot be retrieved.
- Do not silently abandon Android or Linux to chase Windows-only features.

---

## Constraints

- **Stack & conventions:** Flutter 3.47+, Riverpod, pure unit-tested helpers (`ArgsBuilder`, `output_parser.dart`, `format.dart`, `file_probe.dart`), immutable state updates, existing `JsonListStore` atomic JSON persistence (`temp + rename`, coalesced saves).
- **Localization parity:** Every new user-facing string goes in both `lib/l10n/app_en.arb` and `lib/l10n/app_fa.arb` so `test/translations_test.dart` stays green; URLs/flags/hashes stay LTR.
- **Platforms:** Shared core logic runs on Android, Linux, Windows, and macOS. Desktop-only features (tray, close-to-tray, `BinaryManager` verification) must be cleanly gated with `isDesktop` and keep Android builds green.
- **Test coverage:** Maintain existing 77+ tests and add unit/widget tests covering every bugfix, persistence/restore migration, checksum verifier, batch URL parser, and Library filter. `flutter analyze` and `flutter test` must pass.
- **Zero-cost trust posture:** Windows and macOS binaries remain unsigned for `0.4.0`; documentation must stay honest about SmartScreen/Gatekeeper while package managers and checksums lower friction.

---

## Approaches Considered

| Approach | Summary | Trade-offs | Decision |
|---|---|---|---|
| **1. Reliability + visibility first (`0.4.0`)** | Fix verified bugs, persist/resume queue, close protection + opt-in tray, focused everyday IDM basics, dynamic SHA-256 verification, and zero-cost distribution/visibility before building a browser extension. | Delays browser handoff to Phase 2, but eliminates trust/data-loss bugs first and puts Snag in front of real users sooner. | **Picked** |
| **2. Browser integration first** | Build a "Send to Snag" extension + localhost bridge immediately alongside critical bugfixes. | High maintenance surface (Chrome/Firefox manifests, localhost auth, tray dependency) before the underlying queue even survives restarts. | Rejected |
| **3. Growth push only (`0.3.1` minimal)** | Ship only docs, demo GIF, and package manifests while holding queue persistence and bugfixes. | Sending new users to an app that drops downloads on close or fails on bolt-clicking a `.zip` wastes launch momentum. | Rejected |
| **4. Full IDM-parity mega-release** | Bundle persistent queue, tray, scheduler, media pause/resume, per-task rules, and browser interception into one release. | Too large for a solo/pair release cycle; high regression risk and delays getting `0.4.0` out. | Rejected |

**Key sub-decisions (decided by owner):**
- **Platform weight:** Shared core for all 4 OSes, desktop-led IDM basics (close protection/tray & package manifests), plus Android listing on IzzyOnDroid/F-Droid.
- **Close/background behavior:** Confirm dialog on close when active or seeding, plus opt-in **Keep running in tray** setting (default off; no start-at-login yet).
- **Queue restore:** Persist active/waiting/paused/failed tasks; restore interrupted running/processing tasks as `paused` on launch with a one-tap **Resume all** banner (never auto-start on launch).
- **Binary verification:** Verify dynamically against official release SHA-256 checksums/digests, failing closed if missing or mismatched.
- **Multi-link paste:** Open a lightweight batch sheet (checkboxes + Video/Audio/Quality picker, skipping slow `yt-dlp -J` lookups per link) rather than auto-enqueueing or probing sequentially.
- **Audience:** Global English-first, keeping Persian as a first-class strength.
- **Phase 2 extension:** Lightweight "Send to Snag" context-menu extension over authenticated localhost, no default interception.
- **Workflow:** Co-design & peer review with OpenCode (builder check on this doc before approval, then split/review implementation after planning).

---

## Detailed Design

### 1. Bugfixes & Hardening

1. **Pause/Resume concurrency enforcement (`lib/features/queue/download_manager.dart`)**
   - `pause(id)`: marks task `paused`, calls engine/aria2 pause, then runs `_pump()`.
   - `resume(id)`: checks active (`running` + `processing`) count against `settings.concurrency`.
     - If a slot is free, mark `running` and resume via `aria2.resume` or re-start the `yt-dlp` task (with `-c` continuation; see §2).
     - If at the concurrency limit, transition the task to `queued` (preserving its `resuming` / aria2 gid flag or restarting cleanly with continuation) so it automatically starts when a slot frees up instead of exceeding the limit.
   - `pauseAll()` / `resumeAll()`: bulk actions in `DownloadManager` respecting concurrency.
     - `pauseAll()` pauses all `running` and `queued` tasks (leaving `processing` tasks alone or cancelling? Wait — `yt-dlp` postprocessing via ffmpeg cannot safely be paused/resumed mid-mux, so keep `processing` tasks running until done, pause `running` and mark `queued` as `paused` so `_pump()` doesn't restart them).
     - `resumeAll()` unpauses all `paused` tasks into `queued` (or starts up to `concurrency` slots via `_pump()`).

2. **Cancellation races (`lib/engine/aria2.dart`, `lib/engine/desktop_engine.dart`, `lib/engine/android_engine.dart`, `lib/engine/ytdlp_engine.dart`, `lib/features/home/home_screen.dart`)**
   - **`Aria2`**: Do **not** blindly call `_cancelled.remove(taskId)` at the start of `download()`. Check `if (_cancelled.remove(taskId)) throw const CancelledException();` **before** calling `_add(...)`, and also check again right after `_add(...)` returns a `gid` (removing the gid if cancelled during `_add`).
   - **`DesktopEngine`**: Track pre-start cancellations in `_cancelled` even when `cancel(taskId)` is called before `runLines()` enters `_inFlight`. Clear `_cancelled` on task completion/error, not on entry; check `_cancelled` before spawning `Process.start`.
   - **Home lookup cancellation**: Allow cancelling the active `fetchInfo` process (desktop `Process.start` handle or cancellable request ID wired to `YtDlpEngine.cancelFetch(requestId)` / `cancel(id)`), so tapping Home's "Looking up" cancel button kills the underlying `yt-dlp -J` process instead of letting it run in the background. On Android, best-effort cancel via the existing bridge if exposed, or ignore late result cleanly if the plugin cannot abort a blocking `run`.
   - **`Aria2._start` port race**: Retry starting `aria2c` once (up to 3 attempts) if the ephemeral port selected via bind-then-close collides before `aria2c` binds it.

3. **Quick-download (bolt button) detection (`lib/features/home/home_screen.dart`)**
   - Share link-classification logic between `_fetch()` and `_quickDownload()`.
   - When the bolt button is tapped:
     - If `isMagnet(url)` → enqueue with `DownloadKind.file`, `MediaMeta` from `magnetFile(url)`.
     - If `looksLikeFile(url)` → enqueue with `DownloadKind.file` (optionally a fast `probeFile` fallback if the URL looks ambiguous, or probe directly with cancel support; for plain extensions like `.zip`/`.apk`/`.torrent`, enqueue straight as `DownloadKind.file` so quick-download stays instant and falls back cleanly on error).
     - Otherwise → enqueue as `DownloadKind.media` with user defaults (or if `yt-dlp` later fails with `unsupportedUrl`/`noMedia`, surface a clear retry/file fallback action or leave existing probe behavior on `_fetch`).
   - Avoid duplicating URL normalization between `_fetch()` and `_quickDownload()`.

4. **Multi-file torrents & Library correctness (`lib/features/queue/download_manager.dart`, `lib/features/library/library_actions.dart`, `lib/features/library/library_screen.dart`)**
   - Add a small helper (e.g. `pathSize(String path)`) returning `File.length()` for files and recursively summing contained file lengths for directories; use it in `_complete()` so folder torrents get accurate sizes.
   - In `LibraryActions.deleteFile()`: stop sharing first, then check `FileSystemEntity.type(path)`: delete a `file` with `File(path).delete()`, delete a `directory` with `Directory(path).delete(recursive: true)`, and handle `notFound` cleanly (do not falsely show "deleted" for an existing directory!).
   - In `LibraryScreen`: add **Files** and **Torrents** filter chips alongside **All / Video / Audio**, and classify items by `spec.kind` and `isTorrent(spec.url)` **first** so direct files and torrents never appear under **Video** (even though `DownloadSpec.mode` defaults to `DownloadMode.video`).

5. **Base32 magnet hash reuse (`lib/engine/aria2.dart`)**
   - Support both 40-char hex `btih` hashes and 32-char RFC 4648 base32 `btih` hashes in `_savedMetadata(url)` by decoding base32 to 20 bytes and formatting as lowercase 40-char hex (matching aria2's `<hex>.torrent` filename). Pure helper function, unit-tested.
   - Also validate `xt` parameter carefully when a magnet carries multiple `xt` params (`queryParametersAll['xt']`).

6. **Nightly channel on first desktop install & `.part` cleanup (`lib/engine/binary_manager.dart`, `lib/features/setup/components_controller.dart`)**
   - Pass `updateChannel` (or `nightly: bool`) into `BinaryManager.install(Component.ytDlp, ...)` so choosing nightly before/during setup fetches from `yt-dlp/yt-dlp-nightly-builds` instead of stable.
   - Ensure `_download()` deletes the `.part` temp file in the error path (`catch`) before rethrowing.
   - Add a hint on macOS setup/Settings when `aria2` is missing explaining `brew install aria2` (already documented in CHANGELOG, surface it in UI before a file download fails).

7. **Auto-generated subtitles (`lib/engine/args_builder.dart`)**
   - When subtitles are enabled (`subs && !isAudio`), pass `--write-auto-subs` alongside `--write-subs` so videos with only auto-captions still get subtitles embedded. Note in `MediaInfo` if only `automatic_captions` exist (optional display improvement).

---

### 2. Persistent Queue & Resume Across Restarts

- **Storage:** Reuse `JsonListStore<PersistedTask>` writing `queue.json` in `getApplicationSupportDirectory()` (zero new packages; atomic temp+rename writes and corrupt-file preservation already built in).
- **Schema (`DownloadTask.toJson()` / `fromJson()`):**
  - Persist: `id`, `spec` (`DownloadSpec.toJson()`), `meta` (`MediaMeta.toJson()`), `createdAt`, `status`, `progress` (last known bytes/total/fraction so restored rows keep context), `filePath`, `failure` (kind + raw message), and a compact flag `interrupted: bool` (optional, or infer from saved `running`/`processing`/`paused`).
  - Persist **all** tasks that are `queued`, `running`, `paused`, `processing`, or `failed` (plus `cancelled`? Wait — either persist finished tasks too until cleared, or only unfinished + failed; persisting the visible Queue list keeps "retry failed" and queue history intact across restarts, capping logs so `queue.json` stays tiny). Exclude live logs or keep only the last ~50 lines for failed tasks.
- **Load & restore rules (`Bootstrap.load()` + `DownloadManager.build()`):**
  - Any task saved with status `running` or `processing` becomes `paused` (with `interrupted = true` if useful for UI label) — **never auto-started on launch**.
  - Tasks saved as `queued` also stay paused on launch if we want zero unexpected bandwidth on startup, OR wait: if the user had 1 active + 3 queued and restarts, holding **all** active/queued tasks until the user hits **Resume all** (or resuming an individual task) guarantees zero surprise network traffic on startup. Show a calm banner at the top of Queue when restored paused tasks exist: *"N downloads paused from last session"* with **Resume all** and **Dismiss** (dismiss leaves them paused).
  - Resuming a `yt-dlp` task: `ArgsBuilder.download()` includes `-c` (`--continue`) so yt-dlp resumes `.part` files when the server supports ranges. (Note: `yt-dlp` media tasks that are paused mid-flight cancel the running process cleanly while preserving `.part` files via `SIGKILL`/`SIGTERM`? Actually check: `SIGINT` on yt-dlp keeps `.part` files intact and aborts ffmpeg cleanly!)
  - Resuming an `aria2` file/torrent task: if the current app session still holds a live `gid`, call `aria2.unpause`; otherwise re-add the task with the same `outputDir`, `spec`, and `aria2`'s `--continue=true` picks up the existing `.aria2` control file and partial data automatically.
- **Pause/Resume for yt-dlp media tasks:**
  - Since `DownloadManager` now supports pausing/resuming restored yt-dlp tasks via cancel-keeping-`.part` + restart-with-`-c`, expose the same Pause/Resume button on running media tasks in `QueueScreen` (except during `processing` post-muxing stage). Note: pausing a live `yt-dlp` task may take 1–2s to stop the subprocess; treat late progress events from the dying process as ignored (already guarded by `status == TaskStatus.paused`).
- **Flush on close:** Call `queueStore.flush()` before exiting desktop app (on confirmed close/quit) so the last 300ms coalesced save is never lost.

---

### 3. Desktop Close Protection & Opt-In System Tray

- **Setting (`AppSettings`):** `keepInTray` (`bool`, default `false`). Desktop-only toggle in Settings → Downloads (or General/System).
- **Close interception (`window_manager`, already a dependency):**
  - On desktop, enable `windowManager.setPreventClose(true)` and listen to `onWindowClose()`.
  - Determine `busy`: any task is `running`, `processing`, or `queued`, **or** `aria2.seeding.value.isNotEmpty`.
  - If `!busy`: flush queue store, stop aria2 cleanly, destroy window.
  - If `busy && settings.keepInTray`: hide the window to the tray (and show a one-time tooltip/notification if available, or silent hide).
  - If `busy && !settings.keepInTray`: show a localized confirmation dialog naming what's active (e.g., active downloads / seeding torrents) with actions:
    - **Keep open** (default focus, safe action)
    - **Quit anyway** (flushes `queue.json` marking active tasks paused for next launch, cancels running `yt-dlp` cleanly keeping `.part`, shuts down aria2, exits)
    - Optional helper link/checkbox to enable **Keep running in tray** later (don't clutter dialog if unnecessary — keep it to 2–3 clear buttons).
- **Tray implementation:**
  - Use `tray_manager` (same author/ecosystem as `window_manager`, already used by Snag).
  - Menu: **Show Snag**, **Pause all** / **Resume all** (based on queue state), **Quit** (flushes queue and exits cleanly even when `keepInTray` is on).
  - Linux packaging caveat: `tray_manager` requires `libayatana-appindicator3-1` (or `libappindicator3-1`) on Linux; update `linux/packaging/nfpm.yaml` dependencies and test `.deb`/`.rpm`/AppImage builds in CI. If the tray plugin fails to initialize on a minimal desktop without a tray host, degrade gracefully to confirm-on-close instead of crashing.

---

### 4. Everyday IDM Basics (Zero Home Clutter)

1. **Multi-link paste & batch sheet (`lib/core/format.dart`, `lib/features/home/home_screen.dart`, new `lib/features/download_sheet/batch_sheet.dart`)**
   - Add `extractUrls(String? text)` in `format.dart` returning deduplicated `http(s)://` and `magnet:?` URLs in order (unit-tested).
   - Keep `HomeScreen`'s single URL field; make sure multiline paste is allowed cleanly (or intercept pasted text containing 2+ URLs while keeping Enter submitting).
     - Wait: `TextField` with `maxLines: 1` strips newlines on paste in Flutter! Builder must either keep `maxLines: 1` while using a custom paste handler / checking `Clipboard` on paste, OR allow `minLines: 1, maxLines: 3` with `textInputAction: TextInputAction.go` so users can paste multiple lines and immediately see them. Keep it compact (1 line tall when empty/single URL, expands gently to max 3 lines only on multiline input).
   - When 2+ URLs are detected and the user clicks **Snag** (or **bolt**), open **BatchSheet**:
     - Header: *"N links found"* + Select all / none checkboxes (all ticked by default).
     - Each row shows the classified kind (`Video/Media`, `File`, or `Torrent`) based on `isMagnet` / `looksLikeFile` (no slow `yt-dlp -J` network probe).
     - Compact mode/quality picker (Video + quality, or Audio + format) applied to media rows; file/torrent rows inherit default connections.
     - Single **Download N items** CTA enqueues all checked items in one `enqueueAll(...)` call.

2. **Pause all / Resume all (`lib/features/queue/queue_screen.dart`)**
   - Show compact **Pause all** (when any `running`/`queued` task exists) and **Resume all** (when any `paused` task exists) actions in Queue's header (icon buttons on narrow screens, text+icon on wide).
   - When tasks were restored paused from the last session, display a dismissible banner above the list with a direct **Resume all** button.

3. **Update engine & retry (`lib/features/queue/queue_screen.dart`, `lib/features/home/home_screen.dart`, `lib/widgets/common.dart`)**
   - When a media lookup or media download fails with a site-likely error (`botCheck`, `formatUnavailable`, `noMedia`, `unexpectedOutput`, `signInRequired`, or `unknown` on yt-dlp), offer a secondary action **Update yt-dlp & retry** right next to **Retry**.
   - Reuses `ComponentsController.updateYtDlp()` on desktop or `engine.update(settings)` on Android, shows inline busy progress, and automatically retries the lookup or task upon success (or reports the update error without hiding the original failure).

4. **Library Files & Torrents filter (`lib/features/library/library_screen.dart`)**
   - Expand `_Filter` to `{ all, video, audio, files, torrents }` (localized).
   - Classify each `HistoryItem`:
     - `isTorrent(h.spec.url)` → `torrents`
     - `h.spec.kind == DownloadKind.file` → `files`
     - `h.spec.mode == DownloadMode.audio` → `audio`
     - else → `video`
   - Ensure `LibraryScreen` also shows folder icon/action (**Open folder**) clearly for multi-file torrents.

---

### 5. Dynamic Engine Binary SHA-256 Verification (`lib/engine/binary_manager.dart`)

Add `crypto` as a direct dependency in `pubspec.yaml`.

**Rule:** Every binary Snag downloads must pass SHA-256 verification before replacing the target file. **Fail closed:** if official checksum metadata cannot be fetched, parsed, or does not match the downloaded file's SHA-256, delete the `.part` file and throw a clear localized error (never execute or install an unverified binary).

**Expected checksum sources per component:**
- **`yt-dlp` (stable & nightly):** Download `SHA2-256SUMS` from the same GitHub Release directory (`releases/latest/download/SHA2-256SUMS` for stable; `yt-dlp-nightly-builds/releases/latest/download/SHA2-256SUMS` for nightly) and match the exact asset filename.
- **`deno`, `ffmpeg` (Linux/Windows `yt-dlp/FFmpeg-Builds`), `aria2` (Windows official & Linux `abcfy2/aria2-static-build`):** Query the GitHub Releases API (`https://api.github.com/repos/<owner>/<repo>/releases/latest` or tag URL for `aria2` `release-1.37.0`) and read `assets[].digest` (`sha256:<hex>`) for the matching asset name — using the exact `browser_download_url` from that same release response so checksum and download cannot skew across a mid-flight release!
  - Fallback if an older release asset omits `digest` (e.g., if `aria2` 1.37.0 lacks GitHub's `digest` field): pin the exact SHA-256 for immutable tagged releases (`release-1.37.0`), or switch to a release that publishes `SHA256SUMS` / `digest`. (Builder must verify live API fields for each repo before finalizing.)
- **macOS `ffmpeg` (`ffmpeg.martin-riedl.de`):** Builder must check whether `martin-riedl.de` serves a `.sha256` sidecar or digest header. If no verifiable SHA-256 exists there, switch macOS `ffmpeg` to a verifiable GitHub release source (or document & resolve with the owner before breaking macOS installs — do not silently skip verification).
- **Archive safety:** When extracting archives in `_extractPicking`, validate entries strictly and only extract wanted basenames (never blindly `extractFileToDisk` arbitrary zip-slip paths before checking). Stream-copy matching entries out of the decoded archive into the managed `bin` directory with safe permissions.
- **Self-update note:** `yt-dlp --update-to` already performs internal verification; keep using it for Snag-managed `yt-dlp` updates, and use `BinaryManager.install()` with dynamic verification for fresh installs (respecting `updateChannel`).

---

### 6. Distribution, Visibility & Trust Track (Zero-Cost First)

These deliverables can proceed in parallel with or right after the code lands:

1. **Repo & trust basics**
   - Add `SECURITY.md` (vulnerability reporting + explicit trust chain explaining how Snag downloads and SHA-256-verifies `yt-dlp`, `ffmpeg`, `deno`, `aria2`, and how Android APKs are signed).
   - Enable GitHub Discussions (welcome thread + Q&A).
   - Add a feature-request issue template alongside the existing `.github/ISSUE_TEMPLATE/bug_report.md`.
   - Evaluate SignPath Foundation (free Windows OSS signing for GPL projects) as a future zero-cost follow-up — do not block `0.4.0` on it.

2. **README & Website (`README.md`, `README.fa.md`, `tool/site/build.py`, `docs/`)**
   - Record a crisp 15–30s English hero GIF/WebM showing the real flow: paste link → options sheet → queue with progress/pause → torrent/file + mobile share sheet. Put it at the top of `README.md` and the landing page.
   - Add an OS-detecting primary download button on `docs/index.html` (falling back to the release table).
   - Add concise comparison/SEO pages (e.g., open-source IDM alternative for Linux/macOS, Snag vs Seal vs FDM, aria2 + yt-dlp GUI) while keeping the home page minimal and honest.
   - Keep Persian documentation and screenshots strong and up to date, framed as a standout built-in strength alongside global English-first messaging.

3. **Package managers & stores**
   - **Windows installer + Winget & Scoop:** Build a simple Inno Setup (or WiX) installer in `release.yml` in addition to the portable zip, then prepare Winget & Scoop manifests referencing the `0.4.0` release assets and `SHA256SUMS.txt`.
   - **macOS Homebrew cask:** Prepare a tap or `homebrew-cask` formula for `snag-macos.dmg` (noting the unsigned Gatekeeper caveat transparently).
   - **Linux Flathub (+ AUR):** Add Flatpak manifest & runtime deps (including bundled `ffmpeg`/`aria2` or compatible permissions and `libayatana-appindicator` for tray) and submit to Flathub once `0.4.0` builds cleanly; optionally add an AUR `-bin` package.
   - **Android IzzyOnDroid / F-Droid:** Confirm reproducible build & inclusion rules for `youtubedl-android` (note: IzzyOnDroid accepts signed GitHub release APKs with fast turnaround and usually fits `yt-dlp` apps better than strict F-Droid main repo — prioritize IzzyOnDroid first, check F-Droid eligibility second).

4. **Launch cadence**
   - Tag `v0.4.0` with clear release notes generated by `tool/release_notes.py`.
   - Share short demo posts across global channels (Reddit `r/linux`, `r/AndroidApps`, `r/DataHoarder`, `r/selfhosted`, `r/FlutterDev`, Hacker News Show HN) and Persian tech communities/Telegram channels, leading with *"One tiny free app for video, direct files, and torrents on all four OSes"*.

---

### 7. Phase 2 Boundary (Design-Only, Do Not Build Yet)

To make Phase 2's **Send to Snag** browser extension easy later without premature work now:
- Keep `DownloadManager.enqueue()` and link classification (`isMagnet` / `looksLikeFile` / media) callable independently of `HomeScreen` widget state.
- Reserve no public HTTP ports in `0.4.0`. When Phase 2 begins, Snag will run an opt-in localhost-only server with a random pairing token (stored locally, never open without user opt-in) accepting single/batch URL submissions from a minimal WebExtension context menu.

---

## What's Left to the Builder

- Exact Dart file/widget decomposition (e.g., whether `PersistedTask` lives in `lib/data/records.dart` or `download_manager.dart`, exact widget layout of `BatchSheet` and the restored-queue banner).
- Exact `tray_manager` initialization details, icon assets for light/dark system trays (Linux/Windows/macOS), and graceful fallback if no tray host is present.
- Exact GitHub API response parsing and archive-entry safe extraction implementation (e.g., streaming `ZipDecoder` / `TarDecoder` or validating entry paths before writing).
- Exact wording of new ARB strings (must maintain parity between `app_en.arb` and `app_fa.arb` and match Snag's plain, human tone).
- Exact unit/widget test file organization (extend existing test files or add focused new ones like `test/queue_persistence_test.dart`, `test/binary_verify_test.dart`, `test/batch_urls_test.dart`).
- Exact Inno Setup / Flatpak / Winget / Scoop / Homebrew manifest boilerplate matching `0.4.0` asset names and hashes.

---

## Verification Plan (High-Level)

- Unit tests for: `DownloadManager` pause/resume concurrency + persistence/restore + `pauseAll`/`resumeAll`, pre-gid cancel in `Aria2` & `DesktopEngine`, `extractUrls`, base32 & multi-`xt` magnet metadata lookup, `pathSize` & directory delete logic, Library `Files`/`Torrents` classification, `ArgsBuilder` `-c` & `--write-auto-subs`, and `BinaryManager` fail-closed SHA-256 verification (matching hash, mismatched hash, missing checksum, `.part` cleanup, nightly channel URL, zip-slip entry rejection).
- Widget tests for: `BatchSheet`, Queue restored banner & Pause all / Resume all buttons, `Update yt-dlp & retry` flow, Library filter chips, and Home quick-download routing for files/magnets.
- Run `flutter analyze` and `flutter test` across the repo, plus confirm CI builds on Android, Linux, Windows, and macOS (including `libayatana-appindicator3` dependency check on Linux packaging).
- Peer-review the implementation diff with OpenCode before merging/tagging `v0.4.0`.

---

## Visual & Layout Spec Update (Unified Downloads & Phase 1 UI)

Phase 0 + Phase 1 consolidated Queue and Library into a **3-tab navigation shell** (`Home`, `Downloads`, `Settings`) and introduced `BatchSheet`, `BrowserBridgeCard`, `AppUpdateCard`, Scheduler controls, and the `extension/` popup. The visual contract for these surfaces is:

- **Home:** Unchanged — one URL box, one primary **Snag** button, and the bolt quick-download button.
- **Downloads (`lib/features/downloads/downloads_screen.dart`):**
  - *Responsive header:* Labeled `TextButton.icon` actions at `>= 960px`, tooltips below `960px`, and an overflow `PopupMenuButton` on phones (`< 600px`) so the **Downloads** title never truncates. Active speed limit shows as a tonal pill on wider widths.
  - *Toolbar:* Left-aligned `SearchBar` + filter chips on a single row at `>= 960px` (stacked below `960px`). Smoothly swaps with a rounded `surfaceContainerHigh` bulk-selection bar (`AnimatedSwitcher` + vertical divider before destructive **Delete files**).
  - *Desktop table (`>= 880px`):* Shrink-wrapping rounded `surfaceContainerLow` card with subtle row hairlines, unselected sort chevrons, end-aligned tabular **Speed** and **Time left** columns (no redundant state labels in **Time left**; **Finishing** displays its stage under the progress bar), tooltips on truncated titles, and a dismissible `368px` side pane at `>= 1180px` (`AnimatedSwitcher`, **Update yt-dlp & retry** inside `ErrorPanel.extraAction`).
  - *Compact phone list (`< 880px`):* Stacked title → untruncated status badge → full tabular metadata line → smooth progress bar, with `88px` thumbnails that omit the duration overlay when no image exists.
  - *Status badge hierarchy:* **Downloading** (`primaryContainer`), **Sharing** (`tertiaryContainer`), **Finishing/Scheduled** (`secondaryContainer`), **Failed** (`errorContainer`), **Downloaded** (quiet `surfaceContainerHigh` with `primary` check icon), **Waiting/Paused/Cancelled** (`surfaceContainerHighest`). Paused progress bars render muted.
  - *Primary row affordance:* `IconButton.filledTonal` for **Resume**, **Retry**, and **Open / Open folder**.
  - *Restored banner:* `secondaryContainer` bar with `FilledButton.tonal` **Resume all** pill and dismiss button.
- **BatchSheet (`lib/features/download_sheet/batch_sheet.dart`):** Matches `DownloadSheet` / `FileSheet` with tabular `"N of M selected"`, both **Select all** and **Select none** buttons, a rounded `surfaceContainerHigh` list with leading kind icons, friendly extracted titles for files/magnets, LTR titles anchored to the start edge in RTL, and `AnimatedSwitcher` between Video/Audio chips.
- **Settings cards:** `BrowserBridgeCard` (`AnimatedSize`, status-tinted container, inset monospace token box, harmonized Copy button), `AppUpdateCard` (`MorphingLoader` respecting reduced motion; `primaryContainer` card when an update is available), **Keep running in tray** (`Icons.picture_in_picture_alt_outlined`), and Scheduler (`AnimatedSize` + grouped `surfaceContainerHigh` start/stop clock buttons).
- **Browser extension popup (`extension/popup.*`):** Snag palette (`#5B38E6` light / `#CBB9FF` dark, WCAG AA contrast), primary **Send current tab** / **Send URL** actions above a collapsible **Connection** `<details>` drawer (auto-expanded when unpaired or pending), connection status dot grouped next to `:port`, `resize: none`, global `box-sizing: border-box`, and `prefers-reduced-motion`.

