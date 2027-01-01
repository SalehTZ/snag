# IzzyOnDroid App Inclusion Request

Submit at https://codeberg.org/IzzyOnDroid/repodata/issues/new using the
**App Inclusion Request** template (or email the same details to
team@izzyondroid.org). Preferred title: `[AppRequest] Snag`.

## Form answers

- **Guidelines**
  - [x] I am the developer of the app.
  - [x] The app complies with the App Inclusion Policy.
  - [x] The app is not already listed in the repo or issue tracker.
  - [x] The Fastlane folder is available in the app's repo.
- **Link to the source code:** https://github.com/SalehTZ/snag
- **Link to app in another app store:** none (also listed in Obtainium)
- **License used:** GPL-3.0-only
- **Categories:** Internet, Multimedia
- **Summary:** Snag is a tiny, free and open-source video, audio, torrent and file downloader powered by yt-dlp and aria2.
- **Description:**
  Paste a link, drop it, or share to Snag from Android. Snag grabs video/audio
  from 1,000+ sites, direct files with multi-connection aria2, and torrents and
  magnet links in one persistent Downloads table. Persistent queue with
  pause/resume, bulk actions, status filters and verified helper binaries on
  desktop; optional browser extension, tray, schedule, CLI + MCP server on
  desktop. English and Persian (RTL). No ads, tracking, or accounts.
- **Build instructions:**
  ```bash
  git clone https://github.com/SalehTZ/snag.git
  cd snag
  flutter pub get
  flutter build apk --release --split-per-abi
  ```
  Release workflow (builds, signs with the release key and verifies the
  signature): https://github.com/SalehTZ/snag/blob/main/.github/workflows/release.yml
- **Fastlane metadata:** https://github.com/SalehTZ/snag/tree/main/fastlane/metadata/android/en-US
- **AI Tools Usage**
  - **Assistance Level:** Substantial – used throughout development
  - **AI Tool(s):** OpenCode (DeepSeek), Antigravity (Gemini)
  - **What did the tools help with:** Code implementation, architecture review,
    UI design/polish, tests, verification, documentation and localization.
    The human maintainer set product direction, reviewed the changes and runs
    the release builds.
  - **AI Accountability:** human reviewed all AI-assisted outputs; human ran
    the app/CI and verified changes before release.
- **Further Notices:** I am the developer/maintainer of Snag.
- **Release APK:** https://github.com/SalehTZ/snag/releases/download/v0.4.0/snag-android-arm64-v8a.apk
