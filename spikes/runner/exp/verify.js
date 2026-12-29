music.volume = 0.15; music.bitrate = 256;
const sf = music.storefrontId;
const ch = await music.api.music('/v1/catalog/' + sf + '/charts', {types: 'songs', limit: 4});
const s = ch.data.results.songs[0].data;
for (const ev of ['waitingforkey', 'stalled', 'waiting', 'error', 'ended']) document.addEventListener(ev, (e) => log('   evento <audio> ' + ev + ' en t=' + (+e.target.currentTime.toFixed(1))), true);
music.addEventListener('mediaPlaybackError', (e) => log('   mediaPlaybackError ' + String(e && (e.message || e.name || e.errorCode)).slice(0, 200)));
const el = () => [...document.querySelectorAll('audio,video')].find(x => !x.paused) || document.querySelector('audio');
const snap = () => { const a = el(); return a ? {t: +a.currentTime.toFixed(1), ready: a.readyState, paused: a.paused, decKB: Math.round((a.webkitAudioDecodedByteCount || 0) / 1024), buf: a.buffered.length ? +a.buffered.end(a.buffered.length - 1).toFixed(0) : 0, src: (a.currentSrc || '').slice(0, 5)} : null; };
const t0 = performance.now();
const r = await T(() => music.setQueue({items: [s[2]], startPlaying: true}), s[2].id, 14000, 3);
log('canción con datos completos: AUDIO ' + r.audioMs + ' ms' + (r.err ? ' ERR ' + r.err : ''));
log('\n' + timeline(t0, 24));
for (let i = 1; i <= 14; i++) { await sleep(1000); if (i <= 4 || i % 2 === 0) log('  +' + i + ' s ' + JSON.stringify(snap())); }
log('salto a 2:00'); await Promise.race([music.seekToTime(120), sleep(5000)]);
for (let i = 1; i <= 5; i++) { await sleep(1000); log('  +' + i + ' s ' + JSON.stringify(snap())); }
const ok = (() => { const a = el(); return !!a && !a.paused && a.currentTime > 122; })();
await mem('reproduciendo');
return 'sigue sonando tras el salto: ' + ok;
