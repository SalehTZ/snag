# Changelog

What's new in each Snag release. When a version is tagged, the release workflow puts its section at the top of the GitHub release notes, followed by the download table and checksums. Write for people using Snag: what they can do now, in plain words, one line per paragraph or item (GitHub shows line breaks as they are).

## Unreleased

- **Automatic retry for flaky connections.** Transient network and rate-limit failures retry on their own with backoff (up to three attempts), resuming partial downloads.
- **Try as file download.** When a media link turns out to be a direct file (or yt-dlp does not support the page), the failed row offers a one-tap conversion to an aria2 file download.
- **Android distribution note:** Snag ships via GitHub Releases and Obtainium. F-Droid is not targeted because Snag bundles yt-dlp and the youtubedl-android bridge; IzzyOnDroid declined the app under its no-LLM-code policy.

## 0.4.0 - 2027-01-01

A more dependable download manager: one Downloads list that survives restarts, pause and resume everywhere, and checksum-verified engines.

### New

- **One Downloads list.** Queue and Library are now a single, persistent table with live status badges (Downloading, Waiting, Paused, Finishing, Sharing, Downloaded, Failed), search, status filters, sortable columns on desktop, a compact list on phones, and bulk actions for selecting several rows.
- **Tray and close protection.** Closing Snag while downloads are running asks first, or keeps downloading in the system tray if you turn on "Keep running in the tray" in Settings.
- **Pause and resume everywhere.** Media downloads pause and pick up where they left off, alongside files and torrents. Pause all and Resume all are in the Downloads header and the tray menu.
- **Your queue survives restarts.** Active downloads are restored as paused with a one-tap Resume all banner; nothing starts on its own. Completed and failed rows stay in the list until you clear them.
- **Multi-link paste.** Paste several links at once for a light batch picker, with video/audio options for media links.
- **Update yt-dlp & retry.** Bot checks and site breakages can be fixed with one tap from the error panel or download details.
- **Send to Snag browser extension.** A small extension for Chrome, Edge, Brave, Opera and Firefox sends links, videos, audio and pages to Snag over a token-protected local connection. Turn it on in Settings > Browser extension; off by default.
- **Download schedule.** Settings > Download schedule can limit downloads to a daily time window. Running downloads pause when the window closes and resume when it opens (while Snag is open).
- **Desktop notifications** for finished and failed downloads, plus an app update check in Settings > About that links straight to the latest GitHub release.
- **CLI and MCP server.** Settings > Automation (CLI & MCP) turns on a token-protected localhost API; `automation/snag_cli.py` and `automation/snag_mcp.py` let scripts and AI agents add, inspect, wait for, pause, resume and retry downloads. Off by default.
- **Verified helper binaries.** yt-dlp, ffmpeg, Deno and aria2 downloads are checked against official SHA-256 hashes before they are installed.
- **Safer torrents and files.** Multi-file torrents open, size and delete correctly as folders; base32 magnet hashes reuse saved metadata; automatic captions are written alongside subtitles.

### Fixed

- Pause and resume no longer bypass the "downloads at a time" limit.
- Cancelling during startup or metadata lookup no longer gets lost.
- Quick download now sends magnets and direct file links to aria2 instead of yt-dlp.
- Nightly yt-dlp is used on the first desktop install when selected.
- Failed helper downloads clean up their partial files.
- The app version shown in Settings is correct.
- Launching Snag again on desktop brings the existing window forward instead of starting a second copy.

## 0.3.0 - 2026-10-24

More control over torrents and downloads, and a closer look at what each download is doing.

### New

- **Open .torrent files.** Pick one on Home, drop it on the window on desktop, or use "Open with" or "Share" on Android.
- **Choose files inside a torrent.** Snag lists what a torrent or magnet contains before anything downloads, so you can tick only the files you want.
- **Keep sharing torrents.** Settings > Network lets finished torrents keep uploading for up to 1, 6 or 24 hours while Snag is open. Library shows a Sharing badge and a Stop sharing action, and turning the setting off stops all sharing.
- **Connections per download.** Each download can use its own number of connections; Settings stays the default.
- **Downloads at once, from the Queue.** Change how many downloads run together right from the Waiting header.
- **Live details.** Tap a file or torrent download in the Queue to see its speed, connections, a map of the pieces filling in, and for torrents the peers, share ratio and progress of each file.
- **Clear list in Library.** Empty the whole list in one step, with Undo. Your files stay where they are.

## 0.2.0 - 2026-10-24

Snag now downloads more than videos: plain files, torrents and magnet links, with pause and resume.

### New

- **Any file link.** Links to a .zip, .apk, .iso or any other file now download, instead of stopping at "unsupported". Snag uses several connections at once, and you can pause and resume.
- **Torrents and magnet links.** Paste a magnet link or a .torrent URL, or open a magnet link from your browser on Android. Snag stops sharing once the download is done.
- **Connections per download.** Choose 1 to 16 in Settings, and run up to 8 downloads at once.
- **Translate Snag on Weblate.** New languages can arrive from translators without waiting on a code change.

### Fixed

- Your half-typed link is still there when you come back to Home from another tab.
- Sharing a link to Snag on Android no longer opens a second copy inside the other app, whose queue disappeared when you went back.
- Messages at the bottom of the screen go away on their own again.

### Good to know

- On Windows and Linux, Snag installs aria2 for you (Settings > Components). On macOS, install it with `brew install aria2` and Snag finds it.
- After 5, 50 and 250 downloads, Home asks once whether you'd like to support Snag. Close it and it stays away until the next one.

## 0.1.0 - 2026-10-05

The first release of Snag: paste a link, get the file. Free and open source on Android, Windows, macOS and Linux, with no ads and no tracking.

### Highlights

- **One box, one button.** Paste a link or drop it on the window. Snag spots links you've already copied.
- **Video or audio.** Pick a quality up to 4K, or save MP3, M4A, Opus or FLAC. By default you get H.264 + AAC in MP4, so files just play.
- **Over a thousand sites.** YouTube, Instagram, TikTok, X, SoundCloud, Vimeo and everything else yt-dlp supports.
- **Whole playlists and a real queue.** Pick the items you want; follow live speed, ETA and size; cancel, retry and run several downloads at once.
- **Library.** Search everything you've downloaded, open it, show it in its folder or grab it again.
- **Power tools when you want them.** Exact format picker, command templates, cookies, proxy, speed limit, SponsorBlock, subtitles and chapters.
- **English and فارسی.** Full right-to-left layout, Persian digits and the Solar Hijri calendar.
- **Stays current.** Update yt-dlp from Settings > Components with one tap when a site changes.
