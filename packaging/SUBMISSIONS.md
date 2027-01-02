# Snag 0.4.0 store submissions and launch checklist

Status: `v0.4.0` is published on GitHub Releases with all assets, including
`snag-manifests.tar.gz` rendered with the real version and SHA-256 hashes.

## Done (free channels)

- **Homebrew tap** — created https://github.com/SalehTZ/homebrew-snag with
  `Casks/snag.rb` (`brew tap SalehTZ/snag && brew install --cask snag`).
- **Scoop bucket** — created https://github.com/SalehTZ/scoop-snag with
  `bucket/snag.json` (`scoop bucket add snag https://github.com/SalehTZ/scoop-snag`
  then `scoop install snag`).
- **Winget PR** — https://github.com/microsoft/winget-pkgs/pull/524993
  (`SalehTZ.Snag` 0.4.0, Inno x64 manifest rendered from release hash).
- **Scoop Extras PR** — https://github.com/ScoopInstaller/Extras/pull/20068
  closed pending notability (Scoop requires a package-request issue approved first
  and 100+ stars / 50+ forks; Snag is at 9 stars). The manifest now includes the
  `vcredist2022` suggestion; reopen after a package request is approved.
- **F-Droid and IzzyOnDroid** excluded: F-Droid is not targeted (bundled yt-dlp/Android bridge); IzzyOnDroid declined under its no-LLM-code policy.

## Needs your account/credentials

- **IzzyOnDroid** — declined on 2027-01-02 (issue #1315, labels `llm/substantial` + `status/declined`): their App Inclusion Policy rejects apps with LLM-generated code. Android distribution remains GitHub Releases, Obtainium and direct APK downloads.
- **AUR** — run `makepkg --printsrcinfo > .SRCINFO` on the rendered PKGBUILD
  (now also templated as `.SRCINFO.in`) and push to `ssh://aur@aur.archlinux.org/snag-bin.git`
  with your AUR SSH key. No AUR credentials exist on this machine.
- **Flathub** — not submitted yet: our draft downloads a prebuilt release
  bundle, and Flathub policy requires building from source plus app-ID
  verification (`ir.salehtz.snag` vs an `io.github.SalehTZ.snag` ID and a
  source-built Flutter manifest). `flatpak-builder` is not installed here.
- **Firefox Add-ons / Edge Add-ons** — free but need store account/API keys.
  Build the Firefox zip with `python3 tool/package_extension.py --firefox`
  (`snag-browser-extension-firefox.zip`), then upload from the developer
  account. Chrome Web Store needs a paid developer account, skipped.
- **Code signing** — SignPath Foundation application + Apple Developer
  notarization need your identity/budget decisions.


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

## Follow-up once accounts are available

1. **Winget** — PR #524993 is open; watch validation feedback and fix if requested.
2. **Scoop** — self-hosted bucket is live; revisit Extras after reaching 100 stars/50 forks and getting a package request approved.
3. **Homebrew** — own tap is live; upstream `homebrew/homebrew-cask` requires
   notability thresholds Snag may not meet yet; revisit when stars/downloads grow.
4. **AUR** — push `snag-bin` with your key (templates include `.SRCINFO`).
5. **Flathub** — replace the prebuilt-archive draft with a source-built Flutter
   manifest using `io.github.SalehTZ.snag` if needed for app-ID verification,
   test with `flatpak-builder`, then open the new-app PR.
7. **Extension stores** — upload Chromium zip and Firefox zip; privacy answers:
   no data collection, localhost calls only after user action, no interception.
8. **Code signing** — apply to SignPath Foundation; Apple Developer notarization
   if budget allows. Keep unsigned-build caveats until signed builds exist.
9. **Launch posts** — draft in `docs/launch/v0.4.0.md`; add release link and
   current screenshots/goldens first.

## Notes

- F-Droid main is intentionally excluded; IzzyOnDroid is the Android listing.
- aria2's `--max-connection-per-server` is hard-capped at 16 by aria2 itself;
  Snag's 1–16 slider is accurate. Torrents use aria2 peer connections and can
  exceed 32 peers separately. True 32-connection HTTP splitting would require a
  different download engine, not a settings change.
