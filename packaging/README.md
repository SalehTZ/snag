# Packaging and store manifests

These files prepare Snag's release assets for package managers and stores.
Nothing here is uploaded automatically except the Windows installer built by
`.github/workflows/release.yml`.

## Windows installer

`windows/packaging/snag.iss` builds `dist/snag-windows-x64-setup.exe` with
Inno Setup 6 after `flutter build windows --release` (per-user install, no
admin required). The release workflow builds it automatically and keeps the
portable zip as well.

## Generating package manager manifests

After a release has assets in `dist/` (or downloaded from GitHub Releases into
`dist/`), render all manifests with the real version and SHA-256 hashes:

```bash
python3 tool/build_manifests.py --dist dist --out dist/manifests
```

That writes ready-to-submit trees for:

- `winget/` — Winget multi-file manifest (`SalehTZ.Snag`), pointing at the Inno installer
- `scoop/snag.json` — Scoop manifest for `snag-windows-x64.zip`
- `homebrew/snag.rb` — Homebrew cask for `snag-macos.dmg`
- `aur/PKGBUILD` — AUR `snag-bin` package for `snag-linux-x64.tar.gz`
- `flatpak/ir.salehtz.snag.yml` — Flatpak manifest starting point for Flathub

Expected release assets: `snag-windows-x64-setup.exe`, `snag-windows-x64.zip`,
`snag-macos.dmg`, `snag-linux-x64.tar.gz`.

## Submission notes

- Serve/upload each generated folder to its package manager (Winget PR,
  Scoop bucket, Homebrew cask PR, AUR, Flathub).
- Keep Snag honest about unsigned builds: macOS users may need to right-click
  Open or run `xattr -cr /Applications/Snag.app`; Windows users may see
  SmartScreen until a certificate is funded.
- Android store metadata lives in `fastlane/`.
