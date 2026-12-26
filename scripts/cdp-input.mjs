// Send synthetic input to a target page over CDP.
// Usage:
//   node scripts/cdp-input.mjs <main|overlay> click <x> <y>
//   node scripts/cdp-input.mjs <main|overlay> longpress <x> <y> [ms]
//   node scripts/cdp-input.mjs <main|overlay> drag <x> <y> <x2> <y2>
//   node scripts/cdp-input.mjs <main|overlay> release <x> <y>
//   node scripts/cdp-input.mjs <main|overlay> text <string>
//   node scripts/cdp-input.mjs <main|overlay> wheel <x> <y> <deltaY>
//   node scripts/cdp-input.mjs <main|overlay> key <key>
import process from 'node:process';

const port = process.env.CDP_PORT || '9333';
const [kind, cmd, a1, a2, a3, a4] = process.argv.slice(2);

const targets = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
const target = targets.find((t) =>
  kind === 'overlay' ? t.url.includes('overlay=1') : t.url === 'app://float/index.html',
);
if (!target) {
  console.error('target not found');
  process.exit(1);
}

const ws = new WebSocket(target.webSocketDebuggerUrl);
await new Promise((res, rej) => {
  ws.addEventListener('open', res);
  ws.addEventListener('error', rej);
});
let id = 0;
const pending = new Map();
ws.addEventListener('message', (ev) => {
  const m = JSON.parse(ev.data);
  if (m.id && pending.has(m.id)) {
    pending.get(m.id)(m);
    pending.delete(m.id);
  }
});
const send = (method, params = {}) =>
  new Promise((resolve) => {
    const i = ++id;
    pending.set(i, resolve);
    ws.send(JSON.stringify({ id: i, method, params }));
  });

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function mouse(x, y, type) {
  return send('Input.dispatchMouseEvent', {
    type,
    x: Number(x),
    y: Number(y),
    button: 'left',
    clickCount: 1,
  });
}

if (cmd === 'click') {
  await send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: Number(a1), y: Number(a2) });
  await mouse(a1, a2, 'mousePressed');
  await sleep(60);
  await mouse(a1, a2, 'mouseReleased');
} else if (cmd === 'longpress') {
  await send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: Number(a1), y: Number(a2) });
  await mouse(a1, a2, 'mousePressed');
  await sleep(Number(a3) || 800);
  await mouse(a1, a2, 'mouseReleased');
} else if (cmd === 'drag') {
  // Press, move past the pan threshold, and keep the button down.
  // Usage: drag <x> <y> <x2> <y2>
  await send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: Number(a1), y: Number(a2) });
  await send('Input.dispatchMouseEvent', {
    type: 'mousePressed',
    x: Number(a1),
    y: Number(a2),
    button: 'left',
    buttons: 1,
    clickCount: 1,
  });
  await sleep(120);
  await send('Input.dispatchMouseEvent', {
    type: 'mouseMoved',
    x: Number(a3),
    y: Number(a4),
    button: 'left',
    buttons: 1,
  });
  await sleep(200);
} else if (cmd === 'release') {
  // Usage: release <x> <y>
  await send('Input.dispatchMouseEvent', {
    type: 'mouseReleased',
    x: Number(a1),
    y: Number(a2),
    button: 'left',
    buttons: 0,
    clickCount: 1,
  });
} else if (cmd === 'wheel') {
  await send('Input.dispatchMouseEvent', {
    type: 'mouseWheel',
    x: Number(a1),
    y: Number(a2),
    deltaX: 0,
    deltaY: Number(a3) || 300,
  });
} else if (cmd === 'text') {
  await send('Input.insertText', { text: a1 });
} else if (cmd === 'key') {
  await send('Input.dispatchKeyEvent', {
    type: 'keyDown',
    key: a1,
    code: a1,
    windowsVirtualKeyCode: a1 === 'Enter' ? 13 : undefined,
    nativeVirtualKeyCode: a1 === 'Enter' ? 13 : undefined,
    text: a1 === 'Enter' ? '\r' : undefined,
  });
  await send('Input.dispatchKeyEvent', {
    type: 'keyUp',
    key: a1,
    code: a1,
    windowsVirtualKeyCode: a1 === 'Enter' ? 13 : undefined,
    nativeVirtualKeyCode: a1 === 'Enter' ? 13 : undefined,
  });
} else {
  console.error('unknown command');
}

ws.close();
console.log('ok');
