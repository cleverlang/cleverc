// The host side of the direct backends' harness (emit_wasm_direct.clvr, emit_js.clvr): argument
// parsing and value rendering as `clever run` does, over an instance's memory. The CleverLang of
// src/wir_harness.clvr is generated from this file by scripts/gen_harness.py.
const TRAPS = ['overflow', 'division by zero', 'index out of bounds', 'shift amount out of range', 'unwrapped an empty value', 'unreachable', 'precondition failed', 'out of memory', 'loop measure did not decrease', 'recursion measure did not decrease', 'invalid value at a boundary'];
class CleverTrap extends Error { constructor(code) { super('trap: ' + (TRAPS[code] || 'trap ' + code)); this.code = code; } }
function esz(d) { const t = DESC[d]; if (t.k === 'b' || ((t.k === 'u' || t.k === 'i') && t.w === 8)) return 1; if ((t.k === 'u' || t.k === 'i') && t.w === 16) return 2; if ((t.k === 'u' || t.k === 'i') && t.w === 64) return 8; return 4; }
function ld(mem, a, d, slot) { const v = new DataView(mem.buffer); const t = DESC[d];
  if ((t.k === 'u' || t.k === 'i') && t.w === 64) return v.getBigInt64(a, true);
  if ((t.k === 'u' || t.k === 'i') && t.w === 128) return v.getInt32(a, true);
  if (slot) return v.getInt32(a, true);
  const n = esz(d); if (n === 1) return t.k === 'i' ? v.getInt8(a) : v.getUint8(a); if (n === 2) return t.k === 'i' ? v.getInt16(a, true) : v.getUint16(a, true); return v.getInt32(a, true); }
function u32(mem, a) { return new DataView(mem.buffer).getUint32(a, true); }
function bytesOf(mem, p) { const n = u32(mem, p), d = u32(mem, p + 8); return new Uint8Array(mem.buffer.slice(d, d + n)); }
function show(mem, d, v) { const t = DESC[d];
  switch (t.k) {
  case 'b': return v ? 'true' : 'false';
  case 'unit': return '()';
  case 'u': if (t.w === 128) { const dv = new DataView(mem.buffer); return ((BigInt.asUintN(64, dv.getBigInt64(v + 8, true)) << 64n) | BigInt.asUintN(64, dv.getBigInt64(v, true))).toString(); } return t.w === 64 ? BigInt.asUintN(64, BigInt(v)).toString() : String(t.w === 32 ? Number(v) >>> 0 : Number(v) & ((1 << t.w) - 1)) ;
  case 'i': if (t.w === 128) { const dv = new DataView(mem.buffer); return BigInt.asIntN(128, (BigInt.asUintN(64, dv.getBigInt64(v + 8, true)) << 64n) | BigInt.asUintN(64, dv.getBigInt64(v, true))).toString(); } return t.w === 64 ? BigInt.asIntN(64, BigInt(v)).toString() : String(Number(v) | 0);
  case 'bytes': { const b = bytesOf(mem, v); let s = 'x"'; for (const c of b) s += c.toString(16).padStart(2, '0'); return s + '"'; }
  case 'str': { const b = bytesOf(mem, v); let s = '"'; for (const c of b) { if (c === 34) s += '\\"'; else if (c === 92) s += '\\\\'; else if (c === 10) s += '\\n'; else if (c === 13) s += '\\r'; else if (c === 9) s += '\\t'; else if (c === 8) s += '\\b'; else if (c === 12) s += '\\f'; else if (c < 32) s += '\\u00' + c.toString(16).padStart(2, '0'); else s += String.fromCharCode(c); } return s + '"'; }
  case 'buf': case 'arr': { const n = u32(mem, v), dp = u32(mem, v + 8), w = esz(t.e); const xs = []; for (let i = 0; i < n; i++) xs.push(show(mem, t.e, ld(mem, dp + i * w, t.e, false))); return (t.k === 'buf' ? 'Buf[' : '[') + xs.join(', ') + ']'; }
  case 'opt': return v === 0 ? 'None' : 'Some(' + show(mem, t.e, ld(mem, v, t.e, true)) + ')';
  case 'res': { const tag = u32(mem, v); return tag === 0 ? 'Ok(' + show(mem, t.o, ld(mem, v + 8, t.o, true)) + ')' : 'Err(' + show(mem, t.r, ld(mem, v + 8, t.r, true)) + ')'; }
  case 'tup': return '(' + t.f.map((f, i) => show(mem, f, ld(mem, v + 8 * i, f, true))).join(', ') + ')';
  case 'rec': return t.n + '(' + t.f.map((f, i) => show(mem, f, ld(mem, v + 8 * i, f, true))).join(', ') + ')';
  case 'enum': { const tag = t.boxed ? u32(mem, v) : v; const vr = t.v[tag]; if (!vr) return t.n + '.?'; if (vr[1].length === 0) return t.n + '.' + vr[0]; return t.n + '.' + vr[0] + '(' + vr[1].map((f, i) => show(mem, f, ld(mem, v + 8 * (i + 1), f, true))).join(', ') + ')'; }
  }
  return '?'; }
function rdNum(s) { s = s.replace(/_/g, ''); let neg = false; if (s[0] === '-') { neg = true; s = s.slice(1); } let v = s.startsWith('0x') || s.startsWith('0X') ? BigInt(s) : BigInt(s.match(/^[0-9]*/)[0] || '0'); return neg ? -v : v; }
function rdBytes(s) { const out = []; if (s.startsWith('x"')) { for (let i = 2; i + 1 < s.length && s[i] !== '"'; i += 2) out.push(parseInt(s.substr(i, 2), 16)); }
  else if (s.startsWith('b"')) { for (let i = 2; i < s.length && s[i] !== '"'; i++) out.push(s.charCodeAt(i) & 255); }
  else if (s.startsWith('[')) { for (const p of s.slice(1, s.indexOf(']')).split(',')) if (p.trim()) out.push(Number(rdNum(p.trim())) & 255); }
  return out; }
function rdStr(s) { const out = []; if (s[0] !== '"') { for (const c of Buffer.from(s, 'utf8')) out.push(c); return out; } for (let i = 1; i < s.length && s[i] !== '"'; i++) { let c = s[i];
    if (c === '\\') { const n = s[++i]; if (n === 'n') out.push(10); else if (n === 't') out.push(9); else if (n === 'r') out.push(13); else if (n === '0') out.push(0); else if (n === 'u') { const cp = parseInt(s.substr(i + 1, 4), 16); i += 4; for (const b of Buffer.from(String.fromCodePoint(cp), 'utf8')) out.push(b); } else if (n === 'x') { out.push(parseInt(s.substr(i + 1, 2), 16)); i += 2; } else out.push(n.charCodeAt(0)); }
    else for (const b of Buffer.from(c, 'utf8')) out.push(b); } return out; }
function mkBuf(inst, bytes, w) { const ex = inst.exports; const h = ex.rt_alloc(16); const d = ex.rt_alloc(Math.max(bytes.length, 1) * w); const v = new DataView(ex.memory.buffer); v.setUint32(h, bytes.length, true); v.setUint32(h + 4, bytes.length, true); v.setUint32(h + 8, d, true); v.setUint32(h + 12, w, true); return [h, d]; }
function splitTop(s) { const out = []; let d = 0, q = false, cur = '';
  for (let i = 0; i < s.length; i++) { const c = s[i];
    if (q) { cur += c; if (c === '\\') { cur += s[++i]; } else if (c === '"') q = false; continue; }
    if (c === '"') { q = true; cur += c; continue; }
    if (c === '(' || c === '[') d++; if (c === ')' || c === ']') d--;
    if (c === ',' && d === 0) { out.push(cur.trim()); cur = ''; } else cur += c; }
  if (cur.trim() !== '') out.push(cur.trim()); return out; }
function inner(s, open) { const i = s.indexOf(open); const close = open === '(' ? ')' : ']'; return s.slice(i + 1, s.lastIndexOf(close)); }
function stSlot(ex, a, v) { const dv = new DataView(ex.memory.buffer); if (typeof v === 'bigint') dv.setBigInt64(a, v, true); else dv.setInt32(a, v, true); }
function stElem(ex, a, d, v) { const dv = new DataView(ex.memory.buffer); const w = esz(d); if (w === 8) dv.setBigInt64(a, BigInt(v), true); else if (w === 4) dv.setInt32(a, Number(v), true); else if (w === 2) dv.setInt16(a, Number(v), true); else dv.setInt8(a, Number(v)); }
function arg(inst, d, s) { const t = DESC[d]; const ex = inst.exports; s = s.trim();
  if (t.k === 'b') return s === 'true' ? 1 : 0;
  if (t.k === 'unit') return 0;
  if ((t.k === 'u' || t.k === 'i') && t.w === 128) { const v = BigInt.asUintN(128, rdNum(s)); const p = ex.rt_alloc(16); const dv = new DataView(ex.memory.buffer); dv.setBigInt64(p, BigInt.asIntN(64, v & 0xFFFFFFFFFFFFFFFFn), true); dv.setBigInt64(p + 8, BigInt.asIntN(64, v >> 64n), true); return p; }
  if (t.k === 'u' || t.k === 'i') { const v = rdNum(s); return t.w === 64 ? BigInt.asIntN(64, v) : Number(BigInt.asIntN(32, v)); }
  if (t.k === 'bytes' || t.k === 'str') { const bs = t.k === 'bytes' ? rdBytes(s) : rdStr(s); const [h, dp] = mkBuf(inst, bs, 1); new Uint8Array(ex.memory.buffer).set(bs, dp); return h; }
  if (t.k === 'buf' || t.k === 'arr') {
    const items = (s.startsWith('x"') || s.startsWith('b"')) ? rdBytes(s).map(String) : splitTop(inner(s, '['));
    const w = esz(t.e); const vals = items.map(x => arg(inst, t.e, x));
    const [h, dp] = mkBuf(inst, vals, w); vals.forEach((v, i) => stElem(ex, dp + i * w, t.e, v)); return h; }
  if (t.k === 'rec' || t.k === 'tup') { const items = splitTop(inner(s, '(')); const vals = items.map((x, i) => arg(inst, t.f[i], x)); const p = ex.rt_alloc(8 * Math.max(t.f.length, 1)); vals.forEach((v, i) => stSlot(ex, p + 8 * i, v)); return p; }
  if (t.k === 'opt') { if (s === 'None' || s === 'null') return 0; const x = s.startsWith('Some(') ? inner(s, '(') : s; const v = arg(inst, t.e, x); const p = ex.rt_alloc(8); stSlot(ex, p, v); return p; }
  if (t.k === 'enum') { const name = s.replace(/\(.*$/, '').split('.').pop(); const vi = t.v.findIndex(v => v[0] === name); if (vi < 0) throw new Error('no variant ' + s); if (!t.boxed) return vi;
    const fs = t.v[vi][1]; const items = s.includes('(') ? splitTop(inner(s, '(')) : []; const vals = items.map((x, i) => arg(inst, fs[i], x));
    let ns = 1; for (const v of t.v) ns = Math.max(ns, 1 + v[1].length); const p = ex.rt_alloc(8 * ns); new DataView(ex.memory.buffer).setInt32(p, vi, true); vals.forEach((v, i) => stSlot(ex, p + 8 * (i + 1), v)); return p; }
  throw new Error('unsupported argument type ' + t.k); }
function cellOut(inst, d, v) { const ex = inst.exports; const c = ex.rt_alloc(8); const dv = new DataView(ex.memory.buffer); if (typeof v === 'bigint') dv.setBigInt64(c, v, true); else dv.setInt32(c, v, true); return c; }
function callText(inst, name, argv) { const sig = SIGS[name]; if (!sig) return 'no function named ' + name;
  if (argv.length !== sig.p.length) return 'wrong argument count';
  const ex = inst.exports; let text;
  try { const vals = [], cells = []; sig.p.forEach(([m, d, pn], i) => { if (DESC[d].k === 'unit') return; let v = arg(inst, d, argv[i]); if (m === 3) { v = cellOut(inst, d, v); cells.push([v, d, pn]); } else if (m === 2) cells.push([v, d, pn, 1]); vals.push(v); });
    const r = ex[sig.x](...vals); const mem = ex.memory; text = show(mem, sig.r, DESC[sig.r].k === 'unit' ? 0 : r);
    for (const [c, d, pn, obj] of cells) { const t = DESC[d]; let v = obj ? c : ld(mem, c, d, true); text += '\n' + pn + ' = ' + ((t.k === 'buf' || t.k === 'bytes') && obj ? (() => { const n = u32(mem, c), dp = u32(mem, c + 8); const e = t.k === 'bytes' ? null : t.e; const xs = []; for (let i = 0; i < n; i++) xs.push(e === null ? String(new Uint8Array(mem.buffer)[dp + i]) : show(mem, e, ld(mem, dp + i * esz(e), e, false))); return '[' + xs.join(', ') + ']'; })() : show(mem, d, v)); }
  } catch (err) { if (err instanceof CleverTrap) text = err.message; else if (err instanceof RangeError && /stack/i.test(err.message)) text = 'trap: stack overflow'; else throw err; }
  return text; }
function runCall(inst, name, argv) { process.stdout.write(Buffer.from(callText(inst, name, argv) + '\n', 'latin1')); }
function runBatch(mk, file) { const lines = require_fs().readFileSync(file, 'latin1').split('\n').filter(l => l.trim()); let out = ''; for (const l of lines) { const w = l.trim().split(/\s+/); let t; try { t = callText(mk(), w[0], w.slice(1)); } catch (e) { t = 'error: ' + e.message; } out += t + '\n\u0000\n'; } process.stdout.write(Buffer.from(out, 'latin1')); }
