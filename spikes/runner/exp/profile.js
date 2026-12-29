music.volume = 0.15; music.bitrate = 256;
const sf = music.storefrontId;
const ch = await music.api.music('/v1/catalog/' + sf + '/charts', {types: 'songs', limit: 5});
const s = ch.data.results.songs[0].data;
// --- forma de la respuesta de webPlayback (solo claves, sin valores sensibles)
const shape = (v, d) => { if (v === null) return 'null'; if (Array.isArray(v)) return '[' + v.length + '× ' + (v.length ? shape(v[0], d + 1) : '') + ']'; if (typeof v === 'object') { if (d > 3) return '{…}'; return '{' + Object.keys(v).map(k => k + ':' + shape(v[k], d + 1)).join(', ') + '}'; } if (typeof v === 'string') return /^https?:/.test(v) ? 'url(' + v.split('/')[2] + ')' : 'str' + v.length; return typeof v; };
const pf = window.fetch; window.fetch = async function(input, init) { const u = typeof input === 'string' ? input : (input && input.url) || ''; const r = await pf.apply(this, arguments); if (/webPlayback$/.test(u) && !window.__wp) { window.__wp = 1; try { const j = await r.clone().json(); log('FORMA webPlayback: petición ' + (init && typeof init.body === 'string' ? shape(JSON.parse(init.body), 0) : '?') + '\n   respuesta ' + shape(j, 0).slice(0, 1500)); } catch (e) { log('webPlayback no legible: ' + e); } } if (/acquireWebPlaybackLicense$/.test(u) && !window.__lic) { window.__lic = 1; try { log('FORMA licencia: petición ' + (init && typeof init.body === 'string' ? shape(JSON.parse(init.body), 0) : typeof (init && init.body)) + ' · respuesta ' + shape(await r.clone().json(), 0).slice(0, 400)); } catch (e) { log('licencia no legible: ' + e); } } return r; };
// --- trazador de métodos
const TR = []; const seen = new Set(); let tracing = false;
const wrapObj = (obj, depth) => {
  if (!obj || typeof obj !== 'object' || seen.has(obj) || depth > 4 || obj === window || obj === document || obj === localStorage || obj === sessionStorage || obj instanceof Promise || obj instanceof Map || obj instanceof Set || obj instanceof WeakMap || ArrayBuffer.isView(obj) || obj instanceof ArrayBuffer) return; seen.add(obj);
  let pr = Object.getPrototypeOf(obj);
  while (pr && pr !== Object.prototype && pr !== Array.prototype && pr !== EventTarget.prototype) {
    if (!seen.has(pr) && !(obj instanceof Node) && !(obj instanceof EventTarget) && !(obj instanceof Event)) { seen.add(pr); const cn = (pr.constructor && pr.constructor.name) || '?';
      for (const k of Object.getOwnPropertyNames(pr)) { if (k === 'constructor') continue; const dsc = Object.getOwnPropertyDescriptor(pr, k); if (!dsc || typeof dsc.value !== 'function' || !dsc.writable) continue; const f = dsc.value; if (Function.prototype.toString.call(f).includes('[native code]')) continue;
        try { pr[k] = function(...a) { if (!tracing) return f.apply(this, a); const e = {n: cn + '.' + k, s: performance.now()}; TR.push(e); let r; try { r = f.apply(this, a); } catch (x) { e.e = performance.now(); e.x = 1; throw x; } if (r && typeof r.then === 'function') { e.a = 1; r.then(() => { e.e = performance.now(); }, () => { e.e = performance.now(); e.x = 1; }); } else e.e = performance.now(); return r; }; } catch (x) {} } }
    pr = Object.getPrototypeOf(pr); }
  if (obj instanceof Node) return;
  for (const k of Object.getOwnPropertyNames(obj)) { let v; try { v = obj[k]; } catch (x) { continue; } if (v && typeof v === 'object') { if (Array.isArray(v)) v.slice(0, 3).forEach(x => wrapObj(x, depth + 1)); else wrapObj(v, depth + 1); } }
};
// primera canción sin trazar, para que existan todos los objetos internos
await T(() => music.setQueue({items: [s[0]], startPlaying: true}), s[0].id, 14000, 3); await sleep(2500);
wrapObj(music, 0); log('métodos instrumentados en ' + seen.size + ' objetos/prototipos');
// segunda canción trazada
tracing = true; const t0 = performance.now();
const r = await T(() => music.setQueue({items: [s[1]], startPlaying: true}), s[1].id, 14000, 3);
tracing = false;
log('CANCIÓN TRAZADA: llamada ' + r.llamadaMs + ' ms, AUDIO ' + r.audioMs + ' ms');
const ev = [];
for (const e of TR) { const dur = (e.e !== undefined ? e.e : performance.now()) - e.s; if (dur >= 12 || /prepar|preload|license|key|asset|playback|play$|Play|load|seek|activity/i.test(e.n)) ev.push({s: e.s - t0, d: dur, t: (e.a ? '⟳ ' : '  ') + e.n + (e.x ? ' ✗' : '')}); }
for (const e of NET) if (e.s >= t0) ev.push({s: e.s - t0, d: (e.e !== undefined ? e.e : performance.now()) - e.s, t: '▶ ' + (e.m || '') + ' ' + e.u.split('/').slice(0, 1) + '/…/' + e.u.split('/').pop().slice(0, 30)});
ev.sort((a, b) => a.s - b.s);
const dedup = []; const cnt = {}; for (const e of ev) { cnt[e.t] = (cnt[e.t] || 0) + 1; if (cnt[e.t] <= 2 || e.d >= 12) dedup.push(e); }
log('TRAZA (inicio → fin en ms; ⟳ = asíncrono; ▶ = red/medios):\n' + dedup.slice(0, 110).map(e => '   ' + String(Math.round(e.s)).padStart(5) + ' → ' + String(Math.round(e.s + e.d)).padStart(5) + '  ' + e.t).join('\n'));
// tiempos de red detallados si el servidor los expone
const rt = performance.getEntriesByType('resource').filter(e => /webPlayback|acquireWebPlaybackLicense|mzaf|certbundle/.test(e.name)).slice(-6).map(e => ({u: e.name.split('/').pop().slice(0, 28), proto: e.nextHopProtocol, dur: Math.round(e.duration), conn: Math.round(e.connectEnd - e.connectStart), ttfb: Math.round(e.responseStart - e.requestStart), dl: Math.round(e.responseEnd - e.responseStart), size: e.transferSize}));
log('TIEMPOS DE RED: ' + JSON.stringify(rt));
// métodos candidatos para adelantar trabajo
const it = music.queue.items[0]; const names = (o) => { const out = new Set(); let p = o; while (p && p !== Object.prototype) { Object.getOwnPropertyNames(p).forEach(k => out.add(k)); p = Object.getPrototypeOf(p); } return [...out]; };
log('MediaItem: ' + names(it).filter(k => /prep|load|asset|key|state|play|ready|url|restrict/i.test(k)).join(', '));
log('music: ' + names(music).filter(k => /^_|prep|preload/i.test(k)).join(', '));
for (const k of names(music).filter(k => /^_.*(ervice|layback|ontroller|layer)/.test(k))) { try { const o = music[k]; if (o && typeof o === 'object') log('music.' + k + ': ' + names(o).filter(m => /prep|preload|license|key|asset|warm|playItem|playMedia|loadPlayback|getNew/i.test(m)).join(', ')); } catch (e) {} }
return 'fin';
