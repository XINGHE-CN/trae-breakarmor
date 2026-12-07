#!/usr/bin/env node
'use strict';
/**
 * 极简 CDP 客户端（Node 24 内置 WebSocket，无需依赖）
 *   node cdp.cjs eval "<js expression>"
 *   node cdp.cjs shot <out.png>
 *   node cdp.cjs targets
 */
const fs = require('fs');

const PORT = process.env.TRAE_CDP_PORT || 9222;
const BASE = `http://127.0.0.1:${PORT}`;

async function pickPage() {
  const list = await (await fetch(`${BASE}/json/list`)).json();
  const page = list.find((t) => t.type === 'page' && /workbench\.html/.test(t.url || ''));
  if (!page) throw new Error('no workbench page target; targets=' + JSON.stringify(list.map((t) => [t.type, t.title])));
  return page;
}

function rpc(ws, method, params) {
  return new Promise((resolve, reject) => {
    const id = rpc.seq = (rpc.seq || 0) + 1;
    const onMsg = (ev) => {
      let msg;
      try { msg = JSON.parse(typeof ev.data === 'string' ? ev.data : ev.data.toString()); } catch { return; }
      if (msg.id !== id) return;
      ws.removeEventListener('message', onMsg);
      if (msg.error) reject(new Error(JSON.stringify(msg.error)));
      else resolve(msg.result);
    };
    ws.addEventListener('message', onMsg);
    ws.send(JSON.stringify({ id, method, params: params || {} }));
    setTimeout(() => reject(new Error(`timeout: ${method}`)), 30000);
  });
}

async function connect() {
  const page = await pickPage();
  const ws = new WebSocket(page.webSocketDebuggerUrl);
  await new Promise((res, rej) => {
    ws.addEventListener('open', res, { once: true });
    ws.addEventListener('error', (e) => rej(new Error('ws error: ' + (e.message || 'unknown'))), { once: true });
  });
  return { ws, page };
}

async function evalJs(expr) {
  const { ws } = await connect();
  const r = await rpc(ws, 'Runtime.evaluate', {
    expression: expr,
    returnByValue: true,
    awaitPromise: true,
    userGesture: true,
  });
  ws.close();
  if (r.exceptionDetails) {
    return { ok: false, error: r.exceptionDetails.text + ': ' + (r.exceptionDetails.exception?.description || '') };
  }
  return { ok: true, value: r.result?.value ?? r.result?.unserializableValue ?? null, type: r.result?.type };
}

async function screenshot(outPath) {
  const { ws } = await connect();
  const r = await rpc(ws, 'Page.captureScreenshot', { format: 'png' });
  ws.close();
  fs.writeFileSync(outPath, Buffer.from(r.data, 'base64'));
  return outPath;
}

async function main() {
  const [cmd, arg] = process.argv.slice(2);
  if (!cmd || cmd === 'targets') {
    const list = await (await fetch(`${BASE}/json/list`)).json();
    console.log(JSON.stringify(list.map((t) => ({ type: t.type, title: t.title, url: t.url })), null, 2));
    return;
  }
  if (cmd === 'eval') {
    const r = await evalJs(arg);
    console.log(JSON.stringify(r, null, 2));
    return;
  }
  if (cmd === 'shot') {
    const p = await screenshot(arg || 'shot.png');
    console.log('saved', p);
    return;
  }
  console.error('usage: cdp.cjs [targets|eval <js>|shot <png>]');
  process.exit(2);
}

main().catch((e) => { console.error('ERR', e.message); process.exit(1); });