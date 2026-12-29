music.volume = 0.15; music.bitrate = 256;
const ch = await music.api.music('/v1/catalog/' + music.storefrontId + '/charts', {types: 'songs', limit: 4});
const ids = ch.data.results.songs[0].data.map(s => s.id);
const paso = async (nombre, fn, expect, tl) => { const t0 = performance.now(); const r = await T(fn, expect, 14000); log('--- ' + nombre + ': llamada ' + r.llamadaMs + ' ms, AUDIO ' + r.audioMs + ' ms, estado ' + r.estado + (r.err ? ' ERR ' + r.err : '')); if (tl) log('\n' + timeline(t0, 34)); return r; };
await paso('canción 1 (en frío)', () => music.setQueue({song: ids[0], startPlaying: true}), ids[0], true); await sleep(4000);
await paso('canción 2 (cambio directo)', () => music.setQueue({song: ids[1], startPlaying: true}), ids[1], true); await sleep(4000);
await paso('canción 3 (cambio directo)', () => music.setQueue({song: ids[2], startPlaying: true}), ids[2], false); await sleep(4000);
await paso('canción 1 otra vez (ya reproducida antes)', () => music.setQueue({song: ids[0], startPlaying: true}), ids[0], true); await sleep(3000);
const t0 = performance.now(); log('--- radio en directo sin parar la canción');
await music.setQueue({station: 'ra.978194965', startPlaying: true}).catch(e => log('   err ' + e));
let w = 0; while (w < 8000 && !media().some(m => !m.paused && m.src.startsWith('blob:'))) { await sleep(50); w += 50; }
log('   suena: ' + media().some(m => !m.paused && m.src.startsWith('blob:')) + ' en ' + Math.round(performance.now() - t0) + ' ms, estado ' + music.playbackState);
await sleep(2000); await mem('tras la secuencia');
return 'fin';
