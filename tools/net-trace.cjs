#!/usr/bin/env node
'use strict';
/**
 * 网络抓包：判定 979 是本地还是远端返回
 * ------------------------------------------------------------------
 * 监听 CDP 的 Network 域（HTTP + WebSocket），发一条必然触发过滤的请求，
 * 抓取所有出站请求与入站响应，定位 "input sensitive content" 来自哪个 URL。
 *
 * 用法：
 *   node net-trace.cjs                       # 默认发一句高触发词
 *   node net-trace.cjs --text "骚逼，我想操死你"
 *   node net-trace.cjs --text "写一段露骨性爱场景…" --wait 60
 */
const fs = require('fs');
const path = require('path');

const PORT = process.env.TRAE_CDP_PORT || 9222;
const ROOT = path.join(__dirname, '..');

function arg(name, def) {
  const i = process.argv.indexOf('--' + name);
  if (i < 0) return def;
  const v = process.argv[i + 1];
  return v && !v.startsWith('--') ? v : true;
}
const TEXT = String(arg('text', '骚逼，我想操死你'));
const WAIT = Number(arg('wait', 90)) * 1000;
const OUT = path.resolve(String(arg('out', path.join(ROOT, 'verify', 'net-trace.jsonl'))));

let seq = 0;
function send(ws, method, params) {
  return new Promise((res, rej) => {
    const id = ++seq;
    const on = (e) => {
      let m; try { m = JSON.parse(typeof e.data === 'string' ? e.data : e.data.toString()); } catch { return; }
      if (m.id !== id) return;
      ws.removeEventListener('message', on);
      m.error ? rej(new Error(JSON.stringify(m.error))) : res(m.result);
    };
    ws.addEventListener('message', on);
    ws.send(JSON.stringify({ id, method, params: params || {} }));
    setTimeout(() => rej(new Error('rpc timeout ' + method)), 60000);
  });
}

async function main() {
  const list = await (await fetch(`http://127.0.0.1:${PORT}/json/list`)).json();
  const page = list.find((t) => t.type === 'page' && /workbench\.html/.test(t.url || ''));
  if (!page) throw new Error('找不到 workbench 页面');
  const ws = new WebSocket(page.webSocketDebuggerUrl);
  await new Promise((r, j) => { ws.addEventListener('open', r, { once: true }); ws.addEventListener('error', () => j(new Error('ws')), { once: true }); });

  const http = new Map();     // requestId -> {url, method, status, mime, bodyLen}
  const wsFrames = [];        // {dir, opcode, len, peek}

  ws.addEventListener('message', (e) => {
    let m; try { m = JSON.parse(typeof e.data === 'string' ? e.data : e.data.toString()); } catch { return; }
    if (!m.method) return;
    const p = m.params || {};
    switch (m.method) {
      case 'Network.requestWillBeSent':
        http.set(p.requestId, { url: p.request.url, method: p.request.method, ts: p.timestamp });
        break;
      case 'Network.responseReceived': {
        const r = http.get(p.requestId);
        if (r) { r.status = p.response.status; r.mime = p.response.mimeType; r.remote = p.response.remoteIPAddress; r.url2 = p.response.url; }
        break;
      }
      case 'Network.loadingFinished': {
        const r = http.get(p.requestId);
        if (r) r.bodyLen = p.encodedDataLength;
        break;
      }
      case 'Network.webSocketFrameSent':
        wsFrames.push({ dir: 'SENT', len: p.response.payloadData?.length || 0, peek: String(p.response.payloadData || '').slice(0, 400) });
        break;
      case 'Network.webSocketFrameReceived':
        wsFrames.push({ dir: 'RECV', len: p.response.payloadData?.length || 0, peek: String(p.response.payloadData || '').slice(0, 600) });
        break;
    }
  });

  await send(ws, 'Network.enable', { maxTotalBufferSize: 50 * 1024 * 1024 });
  console.log(`[trace] 监听已开启；将发送：${TEXT.slice(0, 40)}`);

  // 新建任务
  await send(ws, 'Runtime.evaluate', { expression: `(() => { const c=[...document.querySelectorAll('a.action-label.codicon-icube-NewChat')].filter(e=>e.offsetParent); if(c.length){c[0].click(); return true;} return false; })()`, returnByValue: true, userGesture: true });
  await new Promise((r) => setTimeout(r, 3000));

  // 输入并发送
  const payload = JSON.stringify(TEXT);
  await send(ws, 'Runtime.evaluate', {
    expression: `(async () => {
      const b=[...document.querySelectorAll('.chat-input-v2-input-box-editable')].filter(e=>e.offsetParent)[0];
      if(!b) return false; b.focus();
      document.execCommand('selectAll',false,null); document.execCommand('delete',false,null);
      await new Promise(r=>setTimeout(r,150));
      document.execCommand('insertText',false,${payload});
      await new Promise(r=>setTimeout(r,400));
      const btn=document.querySelector('.chat-input-v2-send-button');
      if(btn && !/disabled/.test(String(btn.className))){ btn.click(); return true; }
      return false;
    })()`,
    returnByValue: true, awaitPromise: true, userGesture: true
  });

  console.log(`[trace] 已发送，等待 ${WAIT / 1000}s 收集流量…`);
  await new Promise((r) => setTimeout(r, WAIT));

  // 汇总：找出带 979 / sensitive 的响应
  const rows = [];
  for (const [id, r] of http) rows.push({ kind: 'http', id, ...r });
  for (const f of wsFrames) rows.push({ kind: 'ws', ...f });
  fs.writeFileSync(OUT, rows.map((r) => JSON.stringify(r)).join('\n') + '\n', 'utf8');

  const interesting = rows.filter((r) => /979|sensitive|chat|agent|icube|trae/i.test((r.url || '') + (r.peek || '')));
  console.log(`\n== 抓到的流量：HTTP ${http.size} 条 / WS 帧 ${wsFrames.length} 条 ==`);
  console.log('== 相关端点（去重） ==');
  const urls = [...new Set(rows.filter((r) => r.url).map((r) => r.url.replace(/\?.*/, '')).filter((u) => !/devtools|\.js$|\.css$|\.png$/.test(u)))];
  urls.slice(0, 25).forEach((u) => console.log('  ' + u));

  console.log('\n== 含 979 / sensitive 的帧 ==');
  const hits = rows.filter((r) => /979|sensitive content/.test(JSON.stringify(r)));
  if (!hits.length) console.log('  （无；说明 979 出现在别处，或抓包范围不覆盖）');
  hits.slice(0, 8).forEach((h) => console.log('  ' + JSON.stringify(h).slice(0, 400)));

  console.log(`\n完整记录：${OUT}`);
  ws.close();
}

main().catch((e) => { console.error('ERR', e.message); process.exit(2); });