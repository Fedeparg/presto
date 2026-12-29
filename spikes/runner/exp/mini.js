// Prueba de concepto: reproductor propio mínimo (sin el reproductor de MusicKit) que pide
// permiso y licencia por adelantado en un <audio> en pausa, y mide lo que tarda al pulsar.
music.volume = 0.15; music.bitrate = 256;
const sf = music.storefrontId;
const ch = await music.api.music('/v1/catalog/' + sf + '/charts', {types: 'songs', limit: 10});
const s = ch.data.results.songs[0].data;
let wpInit = null, licInit = null, ksName = null, mime = null;
const pf = window.fetch; window.fetch = function(input, init) { const u = typeof input === 'string' ? input : (input && input.url) || ''; if (/webPlayback$/.test(u) && !wpInit) wpInit = {u, init}; if (/acquireWebPlaybackLicense/.test(u) && !licInit) licInit = {u, init}; return pf.apply(this, arguments); };
const OWK = window.WebKitMediaKeys; window.WebKitMediaKeys = new Proxy(OWK, {construct(t, args) { ksName = args[0]; return new t(...args); }});
const ocs = OWK.prototype.createSession; OWK.prototype.createSession = function(m, d) { if (!mime) mime = m; return ocs.apply(this, arguments); };
// 1) referencia con MusicKit, para capturar cómo lo hace
const ref = await T(() => music.setQueue({items: [s[0]], startPlaying: true}), s[0].id, 14000, 3); await sleep(2500);
const src0 = (document.querySelector('audio').currentSrc || '').split('?')[0];
const licBody = JSON.parse(licInit.init.body);
log('referencia MusicKit: AUDIO ' + ref.audioMs + ' ms · keySystem=' + ksName + ' mime=' + mime + ' · licencia: key-system=' + licBody['key-system'] + ' isLibrary=' + licBody.isLibrary + ' user-initiated=' + licBody['user-initiated'] + ' uri=' + String(licBody.uri).slice(0, 22) + '…');
const wp = async (id) => { const r = await pf(wpInit.u, {...wpInit.init, body: JSON.stringify({salableAdamId: id})}); return (await r.json()).songList[0]; };
const j0 = await wp(s[0].id);
const flav = j0.assets.map(a => a.flavor); const pick = j0.assets.find(a => (a.URL || '').split('?')[0] === src0);
log('calidades que ofrece Apple: ' + JSON.stringify(flav) + ' · la que usa MusicKit a 256: ' + (pick && pick.flavor));
const flavor = (pick && pick.flavor) || flav[0];
const b64 = (u8) => { let x = ''; for (let i = 0; i < u8.length; i++) x += String.fromCharCode(u8[i]); return btoa(x); };
const unb64 = (str) => Uint8Array.from(atob(str), c => c.charCodeAt(0));
const N = (str) => { const v = new Uint16Array(new ArrayBuffer(2 * str.length)); for (let i = 0; i < str.length; i++) v[i] = str.charCodeAt(i); return v; };
const concat = (e, n, c) => { n = N(n); c = new Uint8Array(c); let d = 0; const p = new ArrayBuffer(e.byteLength + 4 + n.byteLength + 4 + c.byteLength), h = new DataView(p); new Uint8Array(p, d, e.byteLength).set(e); d += e.byteLength; h.setUint32(d, n.byteLength, true); d += 4; const y = new Uint8Array(p, d, n.byteLength); y.set(n); d += y.byteLength; h.setUint32(d, c.byteLength, true); d += 4; new Uint8Array(p, d, c.byteLength).set(c); return new Uint8Array(p, 0, p.byteLength); };
let certBuf = null; const cert = async (u) => certBuf || (certBuf = await (await pf(u)).arrayBuffer());
const preparar = async (song) => {
  const t0 = performance.now(); const tm = {}; const at = () => Math.round(performance.now() - t0);
  const sg = await wp(song.id); tm.permiso = at();
  const asset = sg.assets.find(a => a.flavor === flavor) || sg.assets[0];
  const a = new Audio(); a.preload = 'auto'; a.volume = 0.15; document.body.appendChild(a);
  const keyed = new Promise((res, rej) => {
    a.addEventListener('webkitneedkey', async (ev) => { try {
      tm.pideClave = at(); const init = ev.initData; let uri = String.fromCharCode.apply(null, new Uint16Array(init.buffer || init)); const m = uri.match(/^(?:.*)(skd:\/\/.+)$/i); if (m) uri = m[1];
      if (!a.webkitKeys) a.webkitSetMediaKeys(new OWK(ksName));
      const c = await cert(sg['hls-key-cert-url']);
      const ses = a.webkitKeys.createSession(mime, concat(init, uri, c));
      ses.addEventListener('webkitkeymessage', async (e) => { try { tm.desafio = at(); const body = {...licBody, challenge: b64(new Uint8Array(e.message.buffer || e.message)), uri, adamId: song.id}; const r = await pf(licInit.u, {...licInit.init, body: JSON.stringify(body)}); const j = await r.json(); tm.licencia = at(); if (!j.license) return rej(new Error('sin licencia: ' + JSON.stringify(j).slice(0, 160))); ses.update(unb64(j.license)); } catch (x) { rej(x); } });
      ses.addEventListener('webkitkeyadded', () => { tm.claveLista = at(); res(); });
      ses.addEventListener('webkitkeyerror', () => rej(new Error('keyerror ' + (ses.error && ses.error.code))));
    } catch (x) { rej(x); } });
    a.addEventListener('error', () => rej(new Error('error de medio ' + (a.error && a.error.code))));
  });
  a.src = asset.URL; a.load();
  await Promise.race([keyed, sleep(9000).then(() => { throw new Error('sin clave en 9 s (readyState ' + a.readyState + ')'); })]);
  if (a.readyState < 3) await Promise.race([new Promise(r => a.addEventListener('canplay', r, {once: true})), sleep(3000)]);
  tm.listo = at(); tm.readyState = a.readyState; return {a, tm, name: song.attributes.name};
};
const pulsar = async (p, parar) => { const t0 = performance.now(); parar(); p.a.play().catch(e => log('   play err ' + e)); let base = null, tPlaying = null; p.a.addEventListener('playing', () => { tPlaying = Math.round(performance.now() - t0); }, {once: true}); while (performance.now() - t0 < 6000) { if (!p.a.paused) { if (base === null) base = p.a.currentTime; else if (p.a.currentTime > base + 0.03) break; } await sleep(4); } const ms = Math.round(performance.now() - t0); const c0 = p.a.currentTime, w0 = performance.now(); await sleep(2500); return {audioMs: ms, eventoPlayingMs: tPlaying, velocidad: +((p.a.currentTime - c0) / ((performance.now() - w0) / 1000)).toFixed(2), pos: +p.a.currentTime.toFixed(1), dur: Math.round(p.a.duration)}; };
try {
  const p1 = await preparar(s[1]); log('PREPARADA «' + p1.name + '» mientras suena otra: ' + JSON.stringify(p1.tm));
  await sleep(1500);
  const r1 = await pulsar(p1, () => music.pause()); log('PULSAR → suena: ' + JSON.stringify(r1));
  const p2 = await preparar(s[2]); log('PREPARADA «' + p2.name + '»: ' + JSON.stringify(p2.tm)); await sleep(1000);
  const r2 = await pulsar(p2, () => p1.a.pause()); log('PULSAR → suena: ' + JSON.stringify(r2));
  const p3 = await preparar(s[3]); await sleep(800); const r3 = await pulsar(p3, () => p2.a.pause()); log('PULSAR → suena: ' + JSON.stringify(r3));
  // sin preparar: todo desde el clic
  const t0 = performance.now(); const p4 = await preparar(s[4]); const r4 = await pulsar(p4, () => p3.a.pause()); log('SIN PREPARAR (todo desde el clic): preparación ' + JSON.stringify(p4.tm) + ' + arranque ' + r4.audioMs + ' ms = ' + (p4.tm.listo + r4.audioMs) + ' ms; velocidad ' + r4.velocidad + '×');
  // salto dentro de la canción
  { const t = performance.now(); p4.a.currentTime = 120; while (performance.now() - t < 5000 && !(p4.a.currentTime > 120.05 && !p4.a.seeking)) await sleep(4); log('salto a 2:00: ' + Math.round(performance.now() - t) + ' ms'); await sleep(1500); }
  await mem('reproductor propio, 4 elementos creados');
  for (const p of [p1, p2, p3, p4]) { p.a.pause(); p.a.removeAttribute('src'); p.a.load(); p.a.remove(); }
  await sleep(1500); await mem('tras liberar los elementos');
} catch (e) { log('FALLO: ' + String(e && (e.message || e))); }
return 'fin';
