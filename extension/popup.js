const api = globalThis.browser || globalThis.chrome;
const DEFAULT_PORT = 47653;

const $ = (id) => document.getElementById(id);
const statusEl = $('status');
const connDot = $('connDot');
const portBadge = $('portBadge');
const connectionDetails = $('connection');

function hasExtensionStorage() {
  return Boolean(api && api.storage && api.storage.local);
}

function setStatus(text, kind) {
  statusEl.textContent = text || '';
  statusEl.className = kind || '';
  if (connDot) {
    if (kind === 'ok') connDot.className = 'conn-dot ok';
    else if (kind === 'error') connDot.className = 'conn-dot error';
  }
}

function syncPortBadge() {
  if (!portBadge) return;
  const port = Number($('port').value) || DEFAULT_PORT;
  portBadge.textContent = `:${port}`;
}

function config() {
  return {
    port: Number($('port').value) || DEFAULT_PORT,
    token: $('token').value.trim(),
  };
}

async function saveConfig() {
  const cfg = config();
  syncPortBadge();
  if (hasExtensionStorage()) {
    await api.storage.local.set({ snagPort: cfg.port, snagToken: cfg.token });
  }
  return cfg;
}

async function ping() {
  const cfg = config();
  try {
    const res = await fetch(`http://127.0.0.1:${cfg.port}/ping`);
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const data = await res.json();
    setStatus(`Connected to ${data.app || 'Snag'} ${data.version || ''}`.trim(), 'ok');
  } catch (_) {
    setStatus(`Snag is not reachable on port ${cfg.port}. Open Snag and turn on Browser extension.`, 'error');
  }
}

async function send(urls) {
  const clean = (urls || []).map((u) => String(u).trim()).filter(Boolean);
  if (clean.length === 0) {
    setStatus('Nothing to send.', 'error');
    return;
  }
  const cfg = await saveConfig();
  if (!cfg.token) {
    if (connectionDetails) connectionDetails.open = true;
    setStatus('Paste the pairing token from Snag first.', 'error');
    return;
  }
  if (!api || !api.runtime || !api.runtime.sendMessage) {
    setStatus('Open this popup from your browser toolbar.', 'error');
    return;
  }
  setStatus('Sending...');
  const response = await api.runtime.sendMessage({ type: 'send', urls: clean });
  if (response && response.ok) {
    const count = response.count || clean.length;
    setStatus(count === 1 ? 'Sent to Snag.' : `Sent ${count} links to Snag.`, 'ok');
    try { await api.action.setBadgeText({ text: '' }); } catch (_) {}
  } else {
    setStatus((response && response.error) || 'Could not send to Snag.', 'error');
  }
}

document.addEventListener('DOMContentLoaded', async () => {
  syncPortBadge();
  if (!hasExtensionStorage()) return;
  const stored = await api.storage.local.get({
    snagPort: DEFAULT_PORT,
    snagToken: '',
    snagPending: null,
  });
  $('port').value = stored.snagPort || DEFAULT_PORT;
  $('token').value = stored.snagToken || '';
  syncPortBadge();
  const hasPending = Array.isArray(stored.snagPending) && stored.snagPending.length > 0;
  if (connectionDetails) {
    connectionDetails.open = !stored.snagToken || hasPending;
  }
  if (hasPending) {
    $('url').value = stored.snagPending.join('\n');
    await api.storage.local.remove('snagPending');
    setStatus('Pair the token below, then send the waiting link.', 'error');
  }
});

$('port').addEventListener('input', syncPortBadge);

$('save').addEventListener('click', async () => {
  const cfg = await saveConfig();
  if (connectionDetails && cfg.token) connectionDetails.open = false;
  setStatus('Saved.', 'ok');
});

$('ping').addEventListener('click', ping);

$('sendUrl').addEventListener('click', async () => {
  const urls = $('url').value.split(/\s+/).filter((s) => s.trim());
  await send(urls);
});

$('sendTab').addEventListener('click', async () => {
  try {
    if (!api || !api.tabs || !api.tabs.query) {
      return setStatus('Open this popup from your browser toolbar.', 'error');
    }
    const tabs = await api.tabs.query({ active: true, currentWindow: true });
    const url = tabs[0] && tabs[0].url;
    if (!url) return setStatus('No current tab URL.', 'error');
    $('url').value = url;
    await send([url]);
  } catch (e) {
    setStatus(String(e.message || e), 'error');
  }
});
