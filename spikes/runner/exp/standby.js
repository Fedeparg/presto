music.volume = 0.15; music.bitrate = 256;
const sf = music.storefrontId;
const ch = await music.api.music('/v1/catalog/' + sf + '/charts', {types: 'songs', limit: 5});
const s = ch.data.results.songs[0].data;
await mem('un motor, en reposo');
// --- segundo motor en un iframe del mismo origen (mismo proceso web)
const f = document.createElement('iframe'); f.style.cssText = 'width:1px;height:1px;border:0'; document.body.appendChild(f);
const w = f.contentWindow, d = f.contentDocument; guard(w);
const of2 = w.fetch; w.fetch = async function(input, init) { const e = {u: '[B] ' + short(typeof input === 'string' ? input : (input && input.url)), s: performance.now(), m: (init && init.method) || 'GET'}; NET.push(e); try { const r = await of2.apply(this, arguments); e.e = performance.now(); e.st = r.status; return r; } catch (x) { e.e = performance.now(); e.st = 'ERR'; throw x; } };
const xo2 = w.XMLHttpRequest.prototype.open, xs2 = w.XMLHttpRequest.prototype.send;
w.XMLHttpRequest.prototype.open = function(m, u) { this.__e = {u: '[B] ' + short(u), m}; return xo2.apply(this, arguments); };
w.XMLHttpRequest.prototype.send = function() { const e = this.__e || {u: '[B] ?'}; e.s = performance.now(); NET.push(e); this.addEventListener('loadend', () => { e.e = performance.now(); e.st = this.status; }); return xs2.apply(this, arguments); };
let t = performance.now();
await new Promise((res, rej) => { d.addEventListener('musickitloaded', res, {once: true}); const sc = d.createElement('script'); sc.src = 'https://js-cdn.music.apple.com/musickit/v3/musickit.js'; sc.onerror = () => rej(new Error('no carga')); d.head.appendChild(sc); });
const m2 = await w.MusicKit.configure({developerToken: music.developerToken, app: {name: 'Presto', version: '1.0', build: '0.0.1'}});
m2.bitrate = 256;
log('segundo motor listo en ' + Math.round(performance.now() - t) + ' ms; origen ' + w.location.origin + '; sesión ' + m2.isAuthorized);
await mem('dos motores, en reposo');
const A = {n: 'A', m: music, doc: document}, B = {n: 'B', m: m2, doc: d};
const au = (p) => [...p.doc.querySelectorAll('audio,video')].find(x => !x.paused) || p.doc.querySelector('audio');
const avanza = async (p, ms) => { const a = au(p); if (!a) return 0; const c0 = a.currentTime, t0 = performance.now(); await sleep(ms); return +((au(p).currentTime - c0) / ((performance.now() - t0) / 1000)).toFixed(2); };
const hastaSonar = async (p, timeout) => { const t0 = performance.now(); let base = null; while (performance.now() - t0 < timeout) { const a = [...p.doc.querySelectorAll('audio,video')].find(x => !x.paused); if (a) { if (base === null || a.currentTime < base) base = a.currentTime; else if (a.currentTime > base + 0.03) return Math.round(performance.now() - t0); } else base = null; await sleep(5); } return null; };
const preparar = async (p, item) => { const t0 = performance.now(); p.m.volume = 0; await p.m.setQueue({items: [item], startPlaying: true}); await hastaSonar(p, 10000); await p.m.pause(); try { await Promise.race([p.m.seekToTime(0), sleep(2000)]); } catch (e) {} const a = au(p); return {ms: Math.round(performance.now() - t0), pos: a && +a.currentTime.toFixed(2), paused: a && a.paused}; };
const cambiar = async (de, a) => { const t0 = performance.now(); de.m.pause(); a.m.volume = 0.15; a.m.play(); const ms = await hastaSonar(a, 8000); return ms; };
const res = {};
// 1) A suena
const r = await T(() => music.setQueue({items: [s[0]], startPlaying: true}), s[0].id, 14000, 3); log('A suena (arranque normal): ' + r.audioMs + ' ms'); await sleep(3000);
// 2) B prepara la siguiente mientras A suena
let n0 = NET.length; const pr = preparar(B, s[1]); const velA = await avanza(A, 2500); const p1 = await pr;
log('B preparado en ' + p1.ms + ' ms (pos ' + p1.pos + ', pausado ' + p1.paused + '); mientras tanto A avanzaba a ' + velA + '×');
log('   peticiones de B al preparar: ' + JSON.stringify(NET.slice(n0).filter(e => e.u.startsWith('[B]')).map(e => e.u.replace('[B] ', '').split('/').slice(0, 1) + '/…' + e.u.split('/').pop().slice(0, 28))));
await sleep(2500);
// 3) cambio instantáneo A → B
res.cambio1 = await cambiar(A, B); log('CAMBIO A → B: suena en ' + res.cambio1 + ' ms'); 
log('   B avanza a ' + await avanza(B, 2500) + '× · estado A ' + music.playbackState + ' · B ' + m2.playbackState + ' · ahora suena: ' + (m2.nowPlayingItem && m2.nowPlayingItem.attributes.name));
// 4) A prepara otra mientras B suena, y vuelta
const pr2 = preparar(A, s[2]); const velB = await avanza(B, 2500); const p2 = await pr2;
log('A preparado en ' + p2.ms + ' ms; mientras tanto B avanzaba a ' + velB + '×'); await sleep(2000);
res.cambio2 = await cambiar(B, A); log('CAMBIO B → A: suena en ' + res.cambio2 + ' ms'); log('   A avanza a ' + await avanza(A, 2500) + '×');
// 5) y otra vez
const p3 = await preparar(B, s[3]); await sleep(1500); res.cambio3 = await cambiar(A, B); log('CAMBIO A → B: suena en ' + res.cambio3 + ' ms; B avanza a ' + await avanza(B, 2500) + '×');
await mem('dos motores, uno sonando');
log('actividad enviada a Apple por los dos motores: ' + NET.filter(e => /universal-activity/.test(e.u)).length + ' avisos de reproducción en ' + 4 + ' canciones');
await Promise.race([m2.stop(), sleep(2000)]).catch(() => {});
return JSON.stringify(res);
