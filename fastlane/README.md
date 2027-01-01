# Store metadata (Android)

F-Droid and IzzyOnDroid read the text in `metadata/android/en-US/`.
`changelogs/<versionCode>.txt` is the changelog shown for that Android
version code (the number after `+` in `pubspec.yaml` — currently `4`).

Before submitting, add a few current phone screenshots under
`metadata/android/en-US/images/phoneScreenshots/`. The project's generated
screenshots live in `docs/screenshots/`; re-run the screenshot harness after
UI changes so the store images match the app.
