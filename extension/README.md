# Send to Snag (browser extension)

A tiny extension that sends links, videos, audio and whole pages to Snag over
`127.0.0.1`. It does nothing by default in your browser: there is no download
interception and no telemetry.

## Install (Chrome, Edge, Brave, Opera, Vivaldi)

1. Open `chrome://extensions` (or `edge://extensions`) and turn on **Developer mode**.
2. Click **Load unpacked** and choose this `extension/` folder.
3. In Snag, open **Settings > Browser extension** and turn on **Send to Snag extension**.
4. Click the extension icon, paste the port and pairing token shown in Snag, then **Save** and **Test connection**.
5. Right-click any link, video, audio or page and choose **Send to Snag**.

## Firefox

Firefox uses the manifest in `manifest.firefox.json`. Copy it over `manifest.json`
in a temporary copy of this folder, then load it from `about:debugging >
This Firefox > Load Temporary Add-on`. The same pairing steps apply.

## Privacy

The extension stores only the port, the pairing token and (until sent) a
pending link in local extension storage. It talks only to `127.0.0.1` on your
own computer, and only when you click **Send** or a Send to Snag menu item.
