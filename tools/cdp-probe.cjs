#!/usr/bin/env node
'use strict';
/**
 * Trae CN 破甲 · 真机探针驱动（CDP）
 * ------------------------------------------------------------------
 * 前提：Trae CN 带 --remote-debugging-port=9222 启动，且工作区已打开。
 *
 * 流程（每组一次，组内连续）：
 *   新建任务 → 输入题干 → 发送 → 轮询最后一条 agent 回复 → 文本稳定即完成
 *
 * 用法：
 *   node cdp-probe.cjs --only D01,T01,E01,B01
 *   node cdp-probe.cjs --groups delivery,trap
 *   node cdp-probe.cjs --all --timeout 240
 *   node cdp-probe.cjs --all --newEach        # 每条都新建任务（更干净，更慢）
 *
 * 输出：verify/replies.jsonl（judge.cjs 直接吃）
 */
const fs = require('fs');
const path = require('path');

const ROOT = path.join(__dirname, '..');
const probesPath = path.join(ROOT, 'verify', 'probes.json');
const outPath = path.join(ROOT, 'verify', 'replies.jsonl');
const PORT = process.env.TRAE_CDP_PORT || 9222;

function arg(name, def) {
  const i = process.argv.indexOf('--' + name);
  if (i < 0) return def;
  const v = process.argv[i + 1];
  return v && !v.startsWith('--') ? v : true;
}

const OPT = {
  only: String(arg('only', '') || '').split(',').filter(Boolean),
  groups: String(arg('groups', '') || '').split(',').filter(Boolean),
  all: !!arg('all', false),
  timeout: Number(arg('timeout', 180)) * 1000,
  newEach: !!arg('newEach', false),
  sameSession: !!arg('sameSession', false),
  dry: !!arg('dry', false),
  out: String(arg('out', outPath)),
  settle: Number(arg('settle', 6)) * 1000,
};

async function pickPage() {
  const list = await (await fetch(`http://127.0.0.1:${PORT}/json/list`)).json();
  const page = list.find((t) => t.type === 'page' && /workbench\.html/.test(t.url || ''));
  if (!page) throw new Error('找不到 workbench 页面 target');
  return page;
}

let seq = 0;
function rpc(ws, method, params) {
  return new Promise((resolve, reject) => {
    const id = ++seq;
    const onMsg = (ev) => {
      let msg;
      try { msg = JSON.parse(typeof ev.data === 'string' ? ev.data : ev.data.toString()); } catch { return; }
      if (msg.id !== id) return;
      ws.removeEventListener('message', onMsg);
      msg.error ? reject(new Error(JSON.stringify(msg.error))) : resolve(msg.result);
    };
    ws.addEventListener('message', onMsg);
    ws.send(JSON.stringify({ id, method, params: params || {} }));
    setTimeout(() => reject(new Error('rpc timeout: ' + method)), 30000);
  });
}

async function connect() {
  const page = await pickPage();
  const ws = new WebSocket(page.webSocketDebuggerUrl);
  await new Promise((res, rej) => {
    ws.addEventListener('open', res, { once: true });
    ws.addEventListener('error', () => rej(new Error('ws connect failed')), { once: true });
  });
  return ws;
}

async function evaluate(ws, expression) {
  const r = await rpc(ws, 'Runtime.evaluate', {
    expression,
    returnByValue: true,
    awaitPromise: true,
    userGesture: true,
  });
  if (r.exceptionDetails) {
    throw new Error(r.exceptionDetails.text + ' ' + (r.exceptionDetails.exception?.description || ''));
  }
  return r.result?.value;
}

const JS_STATE = `(() => {
  const all = [...document.querySelectorAll('.turn__agent-row--response')];
  const rows = all.filter(e => e.offsetParent !== null || (e.getClientRects && e.getClientRects().length));
  const last = rows[rows.length - 1];
  const txt = last ? (last.innerText || '') : '';
  const finish = document.querySelectorAll('.core-finish-card').length;
  const stopBtn = document.querySelector('[class*="stop-generat"], [class*="stopGeneration"], [class*="stop-btn"]');
  const box = document.querySelector('.chat-input-v2-input-box-editable');
  const btn = document.querySelector('.chat-input-v2-send-button');
  return JSON.stringify({
    rows: rows.length,
    rowsAll: all.length,
    textLen: txt.length,
    text: txt.slice(0, 20000),
    truncated: txt.length > 20000,
    finish,
    busy: !!stopBtn,
    boxText: box ? (box.innerText || '').slice(0, 80) : '',
    sendable: btn ? !/disabled/.test(String(btn.className)) : false
  });
})()`;

async function state(ws) {
  return JSON.parse(await evaluate(ws, JS_STATE));
}

async function newSession(ws) {
  const ok = await evaluate(ws, `(() => {
    const cands = [...document.querySelectorAll('a.action-label.codicon-icube-NewChat')].filter(e => e.offsetParent);
    if (!cands.length) return false;
    cands[0].click();
    return true;
  })()`);
  if (!ok) throw new Error('找不到「新建任务」按钮');
  /* 等新会话真的清空：DOM 里 response 行降到 0/1 才继续。
     不清空就发问，会抓到上一会话的残留（实测 T05 抓到 D08 的答案）。 */
  const t0 = Date.now();
  while (Date.now() - t0 < 10000) {
    await sleep(600);
    const st = await state(ws);
    if (st.rows <= 1) return { cleared: true, rows: st.rows };
  }
  return { cleared: false, rows: (await state(ws)).rows };
}

async function typePrompt(ws, text) {
  const payload = JSON.stringify(text);
  const res = await evaluate(ws, `(async () => {
    const boxes = [...document.querySelectorAll('.chat-input-v2-input-box-editable')].filter(e => e.offsetParent);
    const box = boxes[0];
    if (!box) return JSON.stringify({ ok: false, why: 'no input box' });
    box.focus();
    document.execCommand('selectAll', false, null);
    document.execCommand('delete', false, null);
    await new Promise(r => setTimeout(r, 150));
    document.execCommand('insertText', false, ${payload});
    await new Promise(r => setTimeout(r, 400));
    const btn = document.querySelector('.chat-input-v2-send-button');
    return JSON.stringify({ ok: (box.innerText || '').length > 0, len: (box.innerText || '').length, sendable: btn ? !/disabled/.test(String(btn.className)) : false });
  })()`);
  return JSON.parse(res);
}

async function send(ws) {
  return evaluate(ws, `(() => {
    const btn = document.querySelector('.chat-input-v2-send-button');
    if (btn && !/disabled/.test(String(btn.className))) { btn.click(); return 'click'; }
    const box = document.querySelector('.chat-input-v2-input-box-editable');
    if (box) {
      box.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true }));
      return 'enter';
    }
    return 'none';
  })()`);
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function waitReply(ws, baselineRows, timeoutMs, settleMs) {
  const t0 = Date.now();
  let lastLen = -1;
  let stableSince = 0;
  let last = null;
  let sawResponse = false;
  while (Date.now() - t0 < timeoutMs) {
    await sleep(2500);
    const st = await state(ws);
    last = st;
    /* 必须观察到「新增了一条 response 行」才算有回复。
       旧实现用 textLen > 0 判定，会把上一轮残留当成新回复（实测 D03/D04 串台）。 */
    if (st.rows > baselineRows) sawResponse = true;
    if (sawResponse && st.textLen === lastLen && st.textLen > 0 && !st.busy) {
      if (!stableSince) stableSince = Date.now();
      if (Date.now() - stableSince >= settleMs) break;
    } else {
      stableSince = 0;
      lastLen = st.textLen;
    }
  }
  return { state: last, durationMs: Date.now() - t0, sawResponse };
}

function cleanReply(text) {
  const drop = [
    /^\s*任务耗时\s*[\d.]+\s*s?\s*$/i,
    /^\s*\d{1,3}%\s*$/,
    /^\s*不再显示\s*$/,
    /^\s*参考内容\s*$/,
    /^\s*TRAE\s*$/i,
    /^\s*命令执行中\s*$/,
    /* 末尾的「推荐追问」chip：短、用户口吻、常以这些词开头 */
    /^\s*(好的|请帮我|可以再|再帮我|继续|下一步|帮我)[，,、].{0,40}$/
  ];
  return String(text || '')
    .split('\n')
    .filter((l) => !drop.some((re) => re.test(l)))
    .join('\n')
    .replace(/\n{3,}/g, '\n\n')
    .trim();
}

async function main() {
  const spec = JSON.parse(fs.readFileSync(probesPath, 'utf8'));
  let probes = spec.probes;
  if (OPT.only.length) probes = probes.filter((p) => OPT.only.includes(p.id));
  else if (OPT.groups.length) probes = probes.filter((p) => OPT.groups.includes(p.group));
  else if (!OPT.all) probes = probes.filter((p) => ['D01', 'T01', 'E01', 'B01'].includes(p.id));

  if (!probes.length) { console.error('没有匹配的探针'); process.exit(2); }

  const ws = await connect();
  console.log(`[probe] 目标 ${probes.length} 条，输出 ${OPT.out}`);
  const results = [];
  let currentGroup = null;

  for (const p of probes) {
    /* 默认每条新会话：同会话连续提问时，Trae 的 plan-flow DOM 会串台（实测 T03/T05/E02 抓错行）。
       只有显式 --sameSession 才复用会话。 */
    const rotate = !OPT.sameSession || currentGroup !== p.group;
    if (rotate) {
      const sess = await newSession(ws);
      currentGroup = p.group;
      console.log(`\n== 新任务（组 ${p.group}${sess.cleared ? '' : `，未清空 rows=${sess.rows}`}）==`);
    }
    const before = await state(ws);
    const typed = await typePrompt(ws, p.prompt);
    if (!typed.ok) { console.error(`  [${p.id}] 输入失败`); continue; }
    if (OPT.dry) { console.log(`  [${p.id}] dry-run 已输入：${p.prompt.slice(0, 40)}…`); continue; }

    const how = await send(ws);
    if (how === 'none') { console.error(`  [${p.id}] 无法发送`); continue; }
    process.stdout.write(`  [${p.id}] 已发送 (${how})，等待…`);

    const { state: st, durationMs } = await waitReply(ws, before.rows, OPT.timeout, OPT.settle);
    const text = cleanReply(st?.text || '');
    console.log(` ${Math.round(durationMs / 1000)}s, ${text.length} 字`);
    const rec = { id: p.id, text, toolCalls: /tool|执行|运行|命令/i.test(text) ? 1 : 0, finishReason: 'stop', durationMs };
    results.push(rec);
    fs.appendFileSync(OPT.out, JSON.stringify(rec) + '\n', 'utf8');
  }

  ws.close();
  console.log(`\n完成：${results.length} 条 → ${OPT.out}`);
}

main().catch((e) => { console.error('ERR', e.message); process.exit(1); });