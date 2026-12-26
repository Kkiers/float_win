// Tiny Chrome DevTools Protocol helper for local debugging.
// Usage:
//   node scripts/cdp.mjs main "expression"
//   node scripts/cdp.mjs main --file path/to/expression.js
//   node scripts/cdp.mjs main --shot docs/screens/main.png
// Set CDP_PORT to use a different debug port (default 9333).
import fs from 'node:fs';
import path from 'node:path';

const port = process.env.CDP_PORT || '9333';
const targetKind = process.argv[2];
const arg = process.argv[3];
const outPath = process.argv[4];

const targets = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
const target = targets.find((t) =>
  targetKind === 'overlay' ? t.url.includes('overlay=1') : t.url === 'app://float/index.html',
);
if (!target) {
  console.error('target not found. Available:', targets.map((t) => t.url));
  process.exit(1);
}

const ws = new WebSocket(target.webSocketDebuggerUrl);
await new Promise((resolve, reject) => {
  ws.addEventListener('open', resolve);
  ws.addEventListener('error', reject);
});
let nextId = 0;
const pending = new Map();
ws.addEventListener('message', (ev) => {
  const msg = JSON.parse(ev.data);
  if (msg.id && pending.has(msg.id)) {
    pending.get(msg.id)(msg);
    pending.delete(msg.id);
  }
});
function send(method, params = {}) {
  return new Promise((resolve) => {
    const id = ++nextId;
    pending.set(id, resolve);
    ws.send(JSON.stringify({ id, method, params }));
  });
}

if (arg === '--shot') {
  // handled below
  const res = await send('Page.captureScreenshot', { format: 'png' });
  if (!res.result || !res.result.data) {
    console.error(JSON.stringify(res));
    process.exit(1);
  }
  fs.mkdirSync(path.dirname(outPath), { recursive: true });
  fs.writeFileSync(outPath, Buffer.from(res.result.data, 'base64'));
  console.log('saved', outPath);
} else {
  const expression =
    arg === '--file' ? fs.readFileSync(process.argv[4], 'utf8') : arg;
  const res = await send('Runtime.evaluate', {
    expression,
    awaitPromise: true,
    returnByValue: true,
  });
  console.log(JSON.stringify(res.result, null, 2));
}
ws.close();
