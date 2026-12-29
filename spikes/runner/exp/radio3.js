music.volume = 0.15; music.bitrate = 256;
const names = {}; for (const [k, v] of Object.entries(MusicKit.PlaybackStates || {})) if (typeof v === 'number') names[v] = k;
const st = () => names[music.playbackState] || music.playbackState;
const sf = music.storefrontId;
const ch = await music.api.music('/v1/catalog/' + sf + '/charts', {types: 'songs,albums', limit: 3});
const ids = ch.data.results.songs[0].data.map(s => s.id); const album = ch.data.results.albums[0].data[0].id;
const R = 'ra.978194965';
const radioSuena = () => media().some(m => !m.paused && m.src.startsWith('blob:'));
const esperaRadio = async (ms) => { const t = performance.now(); while (performance.now() - t < ms && !radioSuena()) await sleep(40); return radioSuena() ? Math.round(performance.now() - t) : null; };
const cancion = async (id) => { const r = await T(() => music.setQueue({song: id, startPlaying: true}), id, 12000); await sleep(2500); return r.audioMs; };
const res = {};
// 1) parar antes
log('1) canción → stop() → radio'); await cancion(ids[0]);
let t = performance.now(); await stop(); const tStop = Math.round(performance.now() - t);
music.setQueue({station: R, startPlaying: true}).catch(e => log('   err ' + e)); res.stopAntes = await esperaRadio(8000); log('   stop ' + tStop + ' ms; radio suena en ' + res.stopAntes + ' ms; estado ' + st()); await sleep(2000);
// 2) radio → canción → radio directa con reintento por play()
log('2) radio → canción → radio directa; si no arranca, play()'); await cancion(ids[1]);
t = performance.now(); await music.setQueue({station: R, startPlaying: true}).catch(e => log('   err ' + e));
let a = await esperaRadio(2500); log('   directa: ' + a + ' ms; estado ' + st() + '; cola ' + JSON.stringify((music.queue.items || []).map(i => i.id)) + ' nowPlaying ' + (music.nowPlayingItem && music.nowPlayingItem.id));
if (a === null) { const t2 = performance.now(); await Promise.race([music.play().catch(e => log('   play err ' + String(e && (e.message || e)))), sleep(6000)]); a = await esperaRadio(6000); log('   tras play(): ' + a + ' ms (total ' + Math.round(performance.now() - t) + ' ms); estado ' + st()); }
res.reintentoPlay = a; await sleep(2000);
// 3) escenario de la fase 0: álbum, siguiente, stop, 6 s, radio
log('3) álbum → siguiente → stop() → 6 s → radio'); await music.setQueue({album, startPlaying: true}); await sleep(5000); await music.skipToNextItem(); await sleep(3000); await stop(); await sleep(6000);
music.setQueue({station: R, startPlaying: true}).catch(e => log('   err ' + e)); res.trasAlbum = await esperaRadio(8000); log('   radio suena en ' + res.trasAlbum + ' ms; estado ' + st());
if (res.trasAlbum === null) { await Promise.race([music.play().catch(e => log('   play err ' + String(e && (e.message || e)))), sleep(6000)]); res.trasAlbumPlay = await esperaRadio(6000); log('   tras play(): ' + res.trasAlbumPlay + '; estado ' + st() + ' elementos ' + JSON.stringify(media())); }
await sleep(1500);
// 4) radio → canción (¿vuelve bien?)
log('4) radio → canción'); res.cancionTrasRadio = await cancion(ids[2]); log('   canción suena en ' + res.cancionTrasRadio + ' ms');
return JSON.stringify(res);
