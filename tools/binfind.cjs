#!/usr/bin/env node
'use strict';
/**
 * 二进制字符串定位器：在 DLL/EXE 里找 token，打印上下文
 *   node binfind.cjs <file> <token> [--utf16] [--max 5] [--ctx 200]
 */
const fs = require('fs');

const file = process.argv[2];
const token = process.argv[3];
const useUtf16 = process.argv.includes('--utf16');
const max = Number((process.argv.find((a) => a.startsWith('--max=')) || '--max=5').split('=')[1]);
const ctx = Number((process.argv.find((a) => a.startsWith('--ctx=')) || '--ctx=200').split('=')[1]);

if (!file || !token) { console.error('usage: binfind.cjs <file> <token> [--utf16]'); process.exit(2); }

const buf = fs.readFileSync(file);
const needle = useUtf16 ? Buffer.from(token, 'utf16le') : Buffer.from(token, 'utf8');
const enc = useUtf16 ? 'utf16le' : 'latin1';

let idx = 0;
let hits = 0;
const out = [];
while (hits < max) {
  idx = buf.indexOf(needle, idx);
  if (idx < 0) break;
  const start = Math.max(0, idx - ctx);
  const end = Math.min(buf.length, idx + token.length + ctx);
  const raw = buf.subarray(start, end).toString(enc);
  out.push({ pos: idx, text: raw.replace(/[^\x20-\x7E\u4e00-\u9fff]/g, '.') });
  hits++;
  idx += needle.length;
}

console.log(`file: ${file}`);
console.log(`size: ${(buf.length / 1024 / 1024).toFixed(2)} MB`);
console.log(`token: "${token}" (${useUtf16 ? 'utf16le' : 'utf8'})  hits: ${hits}`);
for (const h of out) {
  console.log(`\n--- @${h.pos} ---`);
  console.log('  ' + h.text);
}