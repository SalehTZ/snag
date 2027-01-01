# Snag 0.4.0 store submissions and launch checklist

Status: `v0.4.0` is published on GitHub Releases with all assets, including
`snag-manifests.tar.gz` rendered with the real version and SHA-256 hashes.

## Ready assets

- Windows installer: `snag-windows-x64-setup.exe` (portable zip also available)
- macOS: `snag-macos.dmg` (unsigned; README explains Open Anyway / xattr)
- Linux: `snag-linux-x64.AppImage`, `.deb`, `.rpm`, `.tar.gz`
- Android: `snag-android-*.apk` (signed with the release key)
- Browser extension: `snag-browser-extension.zip`
- Generated package manifests: `snag-manifests.tar.gz` containing:
  - `winget/` (`SalehTZ.Snag` version, installer, defaultLocale)
  - `scoop/snag.json`
  - `homebrew/snag.rb`
  - `aur/PKGBUILD`
  - `flatpak/ir.salehtz.snag.yml`

## Submission steps

1. **Winget** — copy `winget/` to `manifests/s/SalehTZ/Snag/0.4.0/` in a fork of
   `microsoft/winget-pkgs`, run `winget validate`, open the PR. SHA-256 and URL
   are already filled from the release assets.
2. **Scoop** — publish `scoop/snag.json` in a bucket (or submit to a community
   bucket). `autoupdate` points at GitHub Releases.
3. **Homebrew** — submit `homebrew/snag.rb` to `homebrew/homebrew-cask` (or a
   tap first). The caveat explains the unsigned build.
4. **AUR** — publish `aur/PKGBUILD` as `snag-bin`; generate `.SRCINFO` with
   `makepkg --printsrcinfo`.
5. **Flathub** — test `flatpak/ir.salehtz.snag.yml` with `flatpak-builder`, then
   open the new-app PR. Runtime/network/filesystem/notification permissions are
   already listed.
6. **IzzyOnDroid** — request inclusion for `ir.salehtz.snag` using the signed
   GitHub release APK and `fastlane/metadata/android/en-US/` metadata.
   **F-Droid main is not a target** (bundled yt-dlp + youtubedl-android bridge).
7. **Chrome Web Store / Firefox add-ons** — upload
   `snag-browser-extension.zip` (Chromium); for Firefox load
   `extension/manifest.firefox.json` as the manifest. Privacy: no data
   collection, only localhost API calls to Snag after user action.
8. **Code signing** — apply to SignPath Foundation for free OSS Windows
   signing; Apple Developer notarization only if budget is available. Until
   then keep the unsigned-build instructions in README/SECURITY.
9. **Launch posts** — start with the draft in `docs/launch/v0.4.0.md`; add the
   release link and current screenshots/goldens first.

## Notes

- F-Droid main is intentionally excluded; IzzyOnDroid is the Android listing.
- aria2's `--max-connection-per-server` is hard-capped at 16 by aria2 itself;
  Snag's 1–16 slider is accurate. Torrents use aria2 peer connections and can
  exceed 32 peers separately. True 32-connection HTTP splitting would require a
  different download engine, not a settings change.
