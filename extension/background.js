const api = globalThis.browser || globalThis.chrome;
const DEFAULT_PORT = 47653;

api.runtime.onInstalled.addListener(() => {
  const items = [
    { id: 'send-link', title: 'Send link to Snag', contexts: ['link'] },
    { id: 'send-video', title: 'Send video to Snag', contexts: ['video', 'audio'] },
    { id: 'send-page', title: 'Send page to Snag', contexts: ['page'] },
  ];
  for (const item of items) {
    try {
      api.contextMenus.remove(item.id);
    } catch (_) {}
    try {
      api.contextMenus.create(item);
    } catch (_) {}
  }
});

async function getConfig() {
  const stored = await api.storage.local.get({
    snagPort: DEFAULT_PORT,
    snagToken: '',
  });
  return {
    port: Number(stored.snagPort) || DEFAULT_PORT,
    token: String(stored.snagToken || ''),
  };
}

async function setBadge(text) {
  try {
    await api.action.setBadgeText({ text });
    if (text) await api.action.setBadgeBackgroundColor({ color: '#B3261E' });
  } catch (_) {}
}

async function sendUrls(urls) {
  const config = await getConfig();
  if (!config.token) {
    await api.storage.local.set({ snagPending: urls });
    await setBadge('!');
    return {
      ok: false,
      error: 'Pair the extension with the token from Snag Settings > Browser extension.',
    };
  }
  let res;
  try {
    res = await fetch(`http://127.0.0.1:${config.port}/add`, {
      method: 'POST',
      headers: {
        'content-type': 'application/json',
        'x-snag-token': config.token,
      },
      body: JSON.stringify({ urls }),
    });
  } catch (e) {
    await setBadge('!');
    return {
      ok: false,
      error: `Snag is not reachable on port ${config.port}. Is Snag open?`,
    };
  }
  if (!res.ok) {
    const message =
      res.status === 401
        ? 'The pairing token does not match Snag.'
        : `Snag answered ${res.status}.`;
    await setBadge('!');
    return { ok: false, error: message };
  }
  const data = await res.json().catch(() => ({}));
  await setBadge('');
  return { ok: true, count: data.accepted || urls.length };
}

api.contextMenus.onClicked.addListener((info, tab) => {
  const url = info.linkUrl || info.srcUrl || info.pageUrl || (tab && tab.url);
  if (!url) return;
  sendUrls([url]).catch(() => setBadge('!'));
});

api.runtime.onMessage.addListener((message, _sender, sendResponse) => {
  (async () => {
    if (message && message.type === 'send') {
      const urls = Array.isArray(message.urls)
        ? message.urls
        : [message.url].filter(Boolean);
      sendResponse(await sendUrls(urls));
    } else if (message && message.type === 'ping') {
      try {
        const config = await getConfig();
        const res = await fetch(`http://127.0.0.1:${config.port}/ping`);
        const data = await res.json();
        sendResponse({ ok: res.ok, app: data.app, version: data.version });
      } catch (e) {
        sendResponse({ ok: false, error: String(e.message || e) });
      }
    }
  })();
  return true;
});
