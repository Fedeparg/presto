music.volume = 0.15; music.bitrate = 256;
const names = {}; for (const [k, v] of Object.entries(MusicKit.PlaybackStates || {})) if (typeof v === 'number') names[v] = k;
const sf = music.storefrontId;
const ch = await music.api.music('/v1/catalog/' + sf + '/charts', {types: 'songs,albums', limit: 4});
const ids = ch.data.results.songs[0].data.map(s => s.id); const album = ch.data.results.albums[0].data[0].id;
const full = (await music.api.music('/v1/catalog/' + sf + '/songs/' + ids[3])).data.data[0];
const tracks = (await music.api.music('/v1/catalog/' + sf + '/albums/' + album)).data.data[0].relationships.tracks.data.map(t => t.id);
const res = {};
const paso = async (k, nombre, fn, expect, tl) => { const t0 = performance.now(); const r = await T(fn, expect, 14000, 3); res[k] = r.audioMs || null; log('--- ' + nombre + ': llamada ' + r.llamadaMs + ' ms, AUDIO ' + r.audioMs + ' ms, estado ' + (names[r.estado] || r.estado) + (r.err ? ' ERR ' + r.err : '') + ' · ' + JSON.stringify(media().filter(m => !m.paused).map(m => m.src.slice(0, 28)))); if (tl) log('\n' + timeline(t0, 30)); return r; };
await paso('frio', 'canción 1 (en frío)', () => music.setQueue({song: ids[0], startPlaying: true}), ids[0], true); await sleep(3500);
await paso('cambio', 'canción 2 (cambio directo)', () => music.setQueue({song: ids[1], startPlaying: true}), ids[1], true); await sleep(3500);
await paso('cambio2', 'canción 3 (cambio directo)', () => music.setQueue({song: ids[2], startPlaying: true}), ids[2], false); await sleep(3500);
await paso('items', 'canción 4 pasando los datos completos (items)', () => music.setQueue({items: [full], startPlaying: true}), ids[3], true); await sleep(3500);
await paso('album', 'álbum, pista 1', () => music.setQueue({album, startPlaying: true}), tracks[0], false); await sleep(2500);
await music.seekToTime(Math.round(music.currentPlaybackDuration * 0.4)); await sleep(7000);
await paso('siguiente', 'siguiente pista (tras pasar el 30 % de la actual)', () => music.skipToNextItem(), tracks[1], true); await sleep(3000);
// transición natural: saltar a 6 s del final y medir el hueco
{ const d = music.currentPlaybackDuration; await music.seekToTime(d - 6); const t0 = performance.now(); let last = performance.now(), gap = 0, changed = null, lastPos = -1;
  while (performance.now() - t0 < 14000) { const a = [...document.querySelectorAll('audio,video')].find(x => !x.paused); const pos = a ? a.currentTime : -1; const now = performance.now();
    if (pos !== lastPos) { if (now - last > gap && lastPos !== -1) gap = now - last; last = now; lastPos = pos; }
    if (music.nowPlayingItem && music.nowPlayingItem.id === tracks[2] && pos > 0.3 && pos < 5) { changed = Math.round(now - t0); break; } await sleep(10); }
  res.huecoNatural = Math.round(gap); log('--- fin natural de pista → siguiente: cambió a los ' + changed + ' ms, mayor parón del audio ' + Math.round(gap) + ' ms'); }
await sleep(2000);
// radio en directo con la canción sonando, y reintento si falla
{ const R = 'ra.978194965'; const suena = () => media().some(m => !m.paused && m.src.startsWith('blob:') ) && music.nowPlayingItem && music.nowPlayingItem.id === R;
  const espera = async (ms) => { const t = performance.now(); while (performance.now() - t < ms && !(suena() && music.playbackState === 2)) await sleep(40); return suena() && music.playbackState === 2; };
  let t0 = performance.now(); await music.setQueue({station: R, startPlaying: true}).catch(e => log('   err ' + e)); let ok = await espera(3000);
  res.radio1 = ok ? Math.round(performance.now() - t0) : null; log('--- radio en directo, 1er intento: ' + (ok ? 'suena en ' + res.radio1 + ' ms' : 'NO suena; estado ' + (names[music.playbackState] || music.playbackState)));
  if (!ok) { log('\n' + timeline(t0, 30)); const t1 = performance.now(); await music.setQueue({station: R, startPlaying: true}).catch(e => log('   err ' + e)); ok = await espera(6000); res.radio2 = ok ? Math.round(performance.now() - t1) : null; log('--- radio en directo, 2º intento: ' + (ok ? 'suena en ' + res.radio2 + ' ms' : 'NO suena')); }
  await sleep(2500); }
await paso('trasRadio', 'canción tras la radio', () => music.setQueue({song: ids[0], startPlaying: true}), ids[0], false); await sleep(2500);
await mem('reproduciendo');
return JSON.stringify(res);
