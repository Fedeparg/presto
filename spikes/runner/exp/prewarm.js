music.volume = 0.15; music.bitrate = 256;
const sf = music.storefrontId;
const ch = await music.api.music('/v1/catalog/' + sf + '/charts', {types: 'songs', limit: 10});
const s = ch.data.results.songs[0].data;
// capturar cabeceras que usa el motor para webPlayback
let wpInit = null; const pf = window.fetch; window.fetch = function(input, init) { const u = typeof input === 'string' ? input : (input && input.url) || ''; if (/webPlayback$/.test(u) && !wpInit) wpInit = {u, init}; return pf.apply(this, arguments); };
const au = () => [...document.querySelectorAll('audio')].find(x => !x.paused);
const paso = async (nombre, fn, expect) => { const t0 = performance.now(); const r = await T(fn, expect, 14000, 3); log('--- ' + nombre + ': llamada ' + r.llamadaMs + ' ms, AUDIO ' + r.audioMs + ' ms' + (r.err ? ' ERR ' + r.err : '') + '\n' + timeline(t0, 30).split('\n').filter(l => !/MEDIA (emptied|waiting|encrypted|stalled)|universal/.test(l)).join('\n')); return r; };
await paso('0) canción normal (referencia, en frío)', () => music.setQueue({items: [s[0]], startPlaying: true}), s[0].id); await sleep(3000);
await paso('1) canción normal (referencia, en caliente)', () => music.setQueue({items: [s[1]], startPlaying: true}), s[1].id); await sleep(3000);
// A) preparar un elemento suelto mientras suena otra canción (lo que haríamos al pasar el ratón)
{ const it = new MusicKit.MediaItem(s[2]); const c0 = au().currentTime, w0 = performance.now(); const t = performance.now(); let err = null;
  try { await music._mediaItemPlayback.prepareToPlay(it); } catch (e) { err = String(e && (e.message || e)); }
  const ms = Math.round(performance.now() - t); await sleep(1200);
  log('A) preparar suelto: ' + ms + ' ms' + (err ? ' ERR ' + err : '') + ' · preparado=' + it.isPreparedToPlay + ' estado=' + it.state + ' assets=' + (it.assets && it.assets.length) + ' · la canción actual avanzó a ' + ((au().currentTime - c0) / ((performance.now() - w0) / 1000)).toFixed(2) + '×');
  await paso('A) reproducir el elemento ya preparado', () => music.setQueue({items: [it], startPlaying: true}), s[2].id); await sleep(3000); }
// B) preparar dentro de la cola: cola con 2, preparar la segunda, saltar
{ await music.setQueue({items: [s[3], s[4]], startPlaying: true}); await sleep(3500); const nx = music.queue.items[1]; const t = performance.now(); let err = null;
  try { await music._mediaItemPlayback.prepareToPlay(nx); } catch (e) { err = String(e && (e.message || e)); }
  log('B) preparar la siguiente de la cola: ' + Math.round(performance.now() - t) + ' ms' + (err ? ' ERR ' + err : '') + ' · preparado=' + nx.isPreparedToPlay); await sleep(1000);
  await paso('B) siguiente con la pista ya preparada', () => music.skipToNextItem(), s[4].id); await sleep(2500); }
// C) ¿cuánto tarda webPlayback pedido por nosotros, con la conexión ya abierta?
if (wpInit) { const call = async (id) => { const t = performance.now(); const r = await pf(wpInit.u, {...wpInit.init, body: JSON.stringify({salableAdamId: id})}); const j = await r.json(); return {ms: Math.round(performance.now() - t), ok: !!(j.songList && j.songList[0] && j.songList[0].assets)}; };
  const seq = []; for (const x of s.slice(5, 10)) seq.push(await call(x.id));
  const t = performance.now(); const par = await Promise.all(s.slice(5, 10).map(x => call(x.id)));
  log('C) webPlayback pedido directamente, uno tras otro: ' + JSON.stringify(seq.map(x => x.ms)) + ' ms (ok ' + seq.every(x => x.ok) + ') · cinco a la vez: ' + JSON.stringify(par.map(x => x.ms)) + ' ms, total ' + Math.round(performance.now() - t) + ' ms');
  log('   cabeceras que usa el motor: ' + JSON.stringify(Object.keys((wpInit.init && wpInit.init.headers) || {}))); }
await mem('fin');
return 'fin';
