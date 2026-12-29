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
  // cebar: reproducir en silencio un instante, pausar y volver al principio
  const cebar = async (p, volver) => { const t0 = performance.now(); p.a.muted = true; await p.a.play(); while (performance.now() - t0 < 4000 && !(p.a.currentTime > 0.05)) await sleep(4); p.a.pause(); const pos = p.a.currentTime; if (volver) { p.a.currentTime = 0; while (performance.now() - t0 < 6000 && (p.a.seeking || p.a.currentTime > 0.01)) await sleep(4); } p.a.muted = false; return {ms: Math.round(performance.now() - t0), pausadoEn: +pos.toFixed(2), ready: p.a.readyState}; };
  const p1 = await preparar(s[1]); log('preparada: ' + JSON.stringify(p1.tm)); await sleep(1000);
  log('A) SIN cebar → ' + JSON.stringify(await pulsar(p1, () => music.pause())));
  const p2 = await preparar(s[2]); const c2 = await cebar(p2, true); await sleep(1000);
  log('B) cebada y devuelta a 0 (' + JSON.stringify(c2) + ') → ' + JSON.stringify(await pulsar(p2, () => p1.a.pause())));
  const p3 = await preparar(s[3]); const c3 = await cebar(p3, false); await sleep(1000);
  log('C) cebada SIN volver a 0 (' + JSON.stringify(c3) + ') → ' + JSON.stringify(await pulsar(p3, () => p2.a.pause())));
  // D) pausa y reanudar en mitad de canción
  await sleep(1500); p3.a.pause(); await sleep(1200); log('D) pausa 1,2 s y reanudar → ' + JSON.stringify(await pulsar(p3, () => {})));
  // E) final de pista → siguiente con dos elementos: arrancar la siguiente al terminar
  const p4 = await preparar(s[4]); await cebar(p4, true); p3.a.currentTime = p3.a.duration - 4; await sleep(500);
  const tEnd = await new Promise(r => { const t = performance.now(); let fired = false; const go = () => { if (fired) return; fired = true; const t1 = performance.now(); p4.a.play(); let base = null; const iv = setInterval(() => { if (!p4.a.paused) { if (base === null) base = p4.a.currentTime; else if (p4.a.currentTime > base + 0.03) { clearInterval(iv); r(Math.round(performance.now() - t1)); } } }, 4); }; p3.a.addEventListener('ended', go, {once: true}); setTimeout(() => { if (!fired) { log('   (sin evento ended en 9 s)'); go(); } }, 9000); });
  log('E) fin de pista → siguiente: la siguiente avanza ' + tEnd + ' ms después de acabar la anterior');
  await sleep(1500);
  await mem('reproductor propio, sonando');
  for (const p of [p1, p2, p3, p4]) { p.a.pause(); p.a.removeAttribute('src'); p.a.load(); p.a.remove(); }
} catch (e) { log('FALLO: ' + String(e && (e.message || e))); }
return 'fin';
