// Fase 0: prueba de riesgo. Motor MusicKit JS ligero en un WKWebView 1x1,
// inicio de sesión, reproducción completa, radio, API nativa, letras y memoria.
import Cocoa
import WebKit
import Darwin

let UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.0 Safari/605.1.15"
let ORIGIN = "https://music.apple.com"
let API = "https://amp-api.music.apple.com"
let logPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory() + "phase0.log"

func footprintMB(_ pid: pid_t) -> Double {
  var info = rusage_info_v4()
  let r = withUnsafeMutablePointer(to: &info) {
    $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
  }
  return r == 0 ? Double(info.ri_phys_footprint) / 1_048_576 : -1
}
func procName(_ pid: pid_t) -> String {
  var buf = [CChar](repeating: 0, count: 256)
  proc_name(pid, &buf, 256)
  return String(cString: buf)
}
func webkitPids() -> Set<pid_t> {
  let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep"); p.arguments = ["-f", "com.apple.WebKit"]
  let pipe = Pipe(); p.standardOutput = pipe
  try? p.run(); p.waitUntilExit()
  let s = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
  return Set(s.split(separator: "\n").compactMap { pid_t($0) })
}

final class Spike: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
  var window: NSWindow!
  var textView: NSTextView!
  var engine: WKWebView!
  var popups: [WKWebView: NSWindow] = [:]
  let t0 = Date()
  var devToken = ""
  var userToken = ""
  var ready: [String: Any]?
  var before = Set<pid_t>()
  var mine = Set<pid_t>()

  func log(_ s: String) {
    let line = String(format: "[%6.2fs] ", Date().timeIntervalSince(t0)) + s
    textView.textStorage?.append(NSAttributedString(string: line + "\n", attributes: [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular), .foregroundColor: NSColor.labelColor]))
    textView.scrollToEndOfDocument(nil)
    if let h = FileHandle(forWritingAtPath: logPath) { h.seekToEndOfFile(); h.write((line + "\n").data(using: .utf8)!); h.closeFile() }
  }

  func applicationDidFinishLaunching(_ n: Notification) {
    FileManager.default.createFile(atPath: logPath, contents: nil)
    let mainMenu = NSMenu()
    let appItem = NSMenuItem(); mainMenu.addItem(appItem)
    let appMenu = NSMenu(); appItem.submenu = appMenu
    appMenu.addItem(withTitle: "Salir de Presto", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    let editItem = NSMenuItem(); mainMenu.addItem(editItem)
    let edit = NSMenu(title: "Edición"); editItem.submenu = edit
    edit.addItem(withTitle: "Deshacer", action: Selector(("undo:")), keyEquivalent: "z")
    edit.addItem(withTitle: "Rehacer", action: Selector(("redo:")), keyEquivalent: "Z")
    edit.addItem(.separator())
    edit.addItem(withTitle: "Cortar", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: "Copiar", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "Pegar", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: "Seleccionar todo", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    NSApp.mainMenu = mainMenu
    window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 520), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.title = "Presto · prueba fase 0"
    let scroll = NSTextView.scrollableTextView()
    scroll.frame = window.contentView!.bounds; scroll.autoresizingMask = [.width, .height]
    textView = scroll.documentView as? NSTextView; textView.isEditable = false
    window.contentView!.addSubview(scroll)
    window.center(); window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    Task { @MainActor in await self.main() }
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

  // MARK: red nativa
  func get(_ url: String, headers: [String: String] = [:]) async -> (Int, Data, Double) {
    var r = URLRequest(url: URL(string: url)!)
    r.setValue(UA, forHTTPHeaderField: "User-Agent")
    for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
    let t = Date()
    do { let (d, resp) = try await URLSession.shared.data(for: r); return ((resp as? HTTPURLResponse)?.statusCode ?? 0, d, Date().timeIntervalSince(t) * 1000) }
    catch { return (-1, Data("\(error)".utf8), Date().timeIntervalSince(t) * 1000) }
  }
  func api(_ path: String) async -> (Int, Data, Double) {
    var h = ["Authorization": "Bearer \(devToken)", "Origin": ORIGIN, "Referer": ORIGIN + "/"]
    if !userToken.isEmpty { h["media-user-token"] = userToken; h["Music-User-Token"] = userToken }
    return await get(API + path, headers: h)
  }
  func fetchToken() async -> String? {
    let (_, html, _) = await get(ORIGIN + "/us/new")
    let h = String(decoding: html, as: UTF8.self)
    guard let r = h.range(of: #"/assets/index[^"]*\.js"#, options: .regularExpression) else { return nil }
    let (_, js, _) = await get(ORIGIN + String(h[r]))
    let j = String(decoding: js, as: UTF8.self)
    guard let t = j.range(of: #"eyJ[A-Za-z0-9_-]{20,}\.eyJ[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}"#, options: .regularExpression) else { return nil }
    return String(j[t])
  }
  func tokenExpiry(_ t: String) -> String {
    let parts = t.split(separator: "."); guard parts.count == 3 else { return "?" }
    var b = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while b.count % 4 != 0 { b += "=" }
    guard let d = Data(base64Encoded: b), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let exp = o["exp"] as? Double else { return "?" }
    return String(format: "caduca en %.0f días", (exp - Date().timeIntervalSince1970) / 86400)
  }

  // MARK: motor
  func js(_ s: String) async -> Any? {
    do { return try await engine.callAsyncJavaScript(s, contentWorld: .page) } catch { return "ERR \((error as NSError).userInfo["WKJavaScriptExceptionMessage"] ?? error)" }
  }
  func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
    guard let d = m.body as? [String: Any], let ev = d["ev"] as? String else { return }
    if ev == "ready" { ready = d } else { log("  [motor] \(d)") }
  }
  func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
    let w = WKWebView(frame: NSRect(x: 0, y: 0, width: 640, height: 760), configuration: configuration)
    w.customUserAgent = UA; w.uiDelegate = self
    let win = NSWindow(contentRect: w.frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    win.title = "Iniciar sesión en Apple"; win.contentView = w; win.isReleasedWhenClosed = false
    win.center(); win.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    popups[w] = win
    log("  ventana de Apple abierta: \(navigationAction.request.url?.host ?? "?")")
    return w
  }
  func webViewDidClose(_ webView: WKWebView) { popups[webView]?.close(); popups[webView] = nil }
  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { log("!! proceso web terminado") }

  func mem(_ label: String) {
    mine.formUnion(webkitPids().subtracting(before))
    var total = footprintMB(getpid()); var parts = [String(format: "app %.0f", total)]
    for p in mine.sorted() { let m = footprintMB(p); if m >= 0 { total += m; parts.append(String(format: "%@ %.0f", procName(p).replacingOccurrences(of: "com.apple.WebKit.", with: ""), m)) } }
    log(String(format: "MEMORIA %@: TOTAL %.0f MB (%@)", label, total, parts.joined(separator: ", ")))
  }

  let page = """
  <!doctype html><html><head><meta charset="utf-8"><script>
  const post = (o) => webkit.messageHandlers.presto.postMessage(o);
  window.onerror = (m) => post({ev:'jserror', msg:String(m)});
  const sleep = (ms) => new Promise(r => setTimeout(r, ms));
  for (const k of ['error','warn']) { const o = console[k]; console[k] = (...x) => { try { post({ev:'console.'+k, msg: x.map(String).join(' ').slice(0,300)}); } catch(e) {} o.apply(console, x); }; }
  window.T = async (start, expectId, timeoutMs) => {
    const r = {}; const t = performance.now(); let done = false;
    const call = start().then(() => { r.llamadaMs = Math.round(performance.now() - t); }, (e) => { r.err = String(e && (e.message || e)); }).finally(() => { done = true; });
    let base = null;
    while (performance.now() - t < (timeoutMs || 20000) && !r.err) {
      const a = document.querySelector('audio'); const item = music.nowPlayingItem;
      const match = !expectId || (item && item.id === expectId);
      if (match && music.playbackState === 2 && r.estadoPlayingMs === undefined) r.estadoPlayingMs = Math.round(performance.now() - t);
      if (a && match && !a.paused) {
        if (base === null || a.currentTime < base) base = a.currentTime;
        else if (a.currentTime > base + 0.03) { r.audioMs = Math.round(performance.now() - t); break; }
      } else base = null;
      await sleep(8);
    }
    if (!done) await Promise.race([call, sleep(1500)]);
    const a = document.querySelector('audio');
    r.audioEl = !!a; r.pos = a ? +a.currentTime.toFixed(1) : null; r.dur = Math.round(music.currentPlaybackDuration); r.kbps = music.bitrate;
    r.item = music.nowPlayingItem && music.nowPlayingItem.attributes && music.nowPlayingItem.attributes.name; r.estado = music.playbackState;
    return JSON.stringify(r);
  };
  document.addEventListener('musickitloaded', async () => {
    try {
      const music = await MusicKit.configure({ developerToken: '__TOKEN__', app: { name: 'Presto', build: '0.0.1' } });
      window.music = music;
      music.addEventListener('mediaPlaybackError', (e) => post({ev:'playbackError', msg:String(e && (e.message || e.name || JSON.stringify(e)))}));
      post({ev:'ready', v: MusicKit.version, auth: music.isAuthorized, sf: music.storefrontId || ''});
    } catch (e) { post({ev:'configureError', msg:String(e)}); }
  });
  </script><script src="https://js-cdn.music.apple.com/musickit/v3/musickit.js" async></script></head><body></body></html>
  """

  let waitPlaying = """
  let w=0; while(!(music.isPlaying && music.currentPlaybackTime>0.1) && w<20000){ await new Promise(r=>setTimeout(r,20)); w+=20 }
  return JSON.stringify({ms: Math.round(performance.now()-t), playing: music.isPlaying, state: music.playbackState, pos: +music.currentPlaybackTime.toFixed(1), dur: Math.round(music.currentPlaybackDuration), previewOnly: music.previewOnly, bitrate: music.bitrate, item: music.nowPlayingItem && music.nowPlayingItem.attributes && music.nowPlayingItem.attributes.name});
  """

  @MainActor func main() async {
    before = webkitPids()
    mem("app recién abierta")
    log("1. Token público de la web de Apple…")
    let tt = Date()
    guard let tok = await fetchToken() else { log("FALLO: no se encontró el token"); log("DONE FAIL"); return }
    devToken = tok
    log(String(format: "   ok en %.0f ms (%d caracteres, %@)", Date().timeIntervalSince(tt) * 1000, tok.count, tokenExpiry(tok)))

    log("2. Motor ligero (solo MusicKit JS, origen music.apple.com)…")
    let c = WKWebViewConfiguration()
    c.mediaTypesRequiringUserActionForPlayback = []
    c.preferences.javaScriptCanOpenWindowsAutomatically = true
    c.userContentController.add(self, name: "presto")
    engine = WKWebView(frame: NSRect(x: 0, y: 0, width: 1, height: 1), configuration: c)
    engine.customUserAgent = UA; engine.navigationDelegate = self; engine.uiDelegate = self
    window.contentView!.addSubview(engine)
    let te = Date()
    engine.loadHTMLString(page.replacingOccurrences(of: "__TOKEN__", with: tok), baseURL: URL(string: ORIGIN + "/")!)
    for _ in 0..<400 where ready == nil { try? await Task.sleep(for: .milliseconds(50)) }
    guard let rd = ready else { log("FALLO: el motor no arrancó en 20 s"); log("DONE FAIL"); return }
    log(String(format: "   listo en %.0f ms · %@ · sesión iniciada: %@", Date().timeIntervalSince(te) * 1000, "\(rd["v"] ?? "?")", "\(rd["auth"] ?? "?")"))
    try? await Task.sleep(for: .seconds(2))
    mem("motor en reposo")

    if (rd["auth"] as? Bool) != true {
      log("3. >>> INICIA SESIÓN en la ventana de Apple que se abre ahora <<<")
      let r = await js("try { await music.authorize(); return 'ok' } catch(e) { return 'ERR ' + e }")
      log("   authorize: \(r ?? "nil")")
    } else { log("3. Sesión ya iniciada de antes") }
    guard (await js("return music.isAuthorized") as? Bool) == true else { log("FALLO: sin sesión"); log("DONE FAIL"); return }
    userToken = (await js("return music.musicUserToken || ''") as? String) ?? ""
    let sf = (await js("return music.storefrontId || music.storefrontCountryCode || 'us'") as? String) ?? "us"
    log("   token de usuario: \(userToken.isEmpty ? "NO" : "sí (\(userToken.count) caracteres)") · tienda: \(sf)")

    log("4. API con URLSession nativo (sin pasar por el WebView)")
    var songIDs: [String] = []
    for p in ["/v1/me/account?meta=subscription", "/v1/me/library/songs?limit=25", "/v1/me/library/albums?limit=25", "/v1/me/library/playlists?limit=25", "/v1/me/recommendations", "/v1/me/recent/played?limit=10", "/v1/catalog/\(sf)/charts?types=songs&limit=3"] {
      let (st, d, ms) = await api(p)
      var extra = ""
      if let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
        if let m = (o["meta"] as? [String: Any])?["subscription"] as? [String: Any] { extra = " suscripción activa: \(m["active"] ?? "?")" }
        if let arr = o["data"] as? [Any] { extra += " \(arr.count) elementos" }
        if let total = (o["meta"] as? [String: Any])?["total"] { extra += " (total \(total))" }
        if let songs = ((o["results"] as? [String: Any])?["songs"] as? [[String: Any]])?.first?["data"] as? [[String: Any]] { songIDs = songs.compactMap { $0["id"] as? String } }
      }
      log(String(format: "   %d  %4.0f ms  %7d B  %@%@", st, ms, d.count, p, extra))
    }
    guard songIDs.count >= 2 else { log("FALLO: sin canciones de prueba"); log("DONE FAIL"); return }

    log("5. Reproducción (volumen al 15 %, 256 kbps)")
    let (_, ad, _) = await api("/v1/catalog/\(sf)/charts?types=albums&limit=1")
    let albumID = ((((try? JSONSerialization.jsonObject(with: ad) as? [String: Any])?["results"] as? [String: Any])?["albums"] as? [[String: Any]])?.first?["data"] as? [[String: Any]])?.first?["id"] as? String ?? ""
    log("   bitrate: \(await js("music.volume = 0.15; const antes = music.bitrate; music.bitrate = MusicKit.PlaybackBitrate.HIGH; return 'antes ' + antes + ', ahora ' + music.bitrate") ?? "nil")")
    log("   A) 1ª canción en frío: \(await js("return await T(() => music.setQueue({song:'\(songIDs[0])', startPlaying:true}), '\(songIDs[0])')") ?? "nil")")
    try? await Task.sleep(for: .seconds(10))
    mem("reproduciendo, 10 s")
    log("   B) otra canción directa: \(await js("return await T(() => music.setQueue({song:'\(songIDs[1])', startPlaying:true}), '\(songIDs[1])')") ?? "nil")")
    try? await Task.sleep(for: .seconds(4))
    log("   C) preparar sin reproducir: \(await js("const t=performance.now(); await music.setQueue({song:'\(songIDs[2])', startPlaying:false}); return Math.round(performance.now()-t) + ' ms'") ?? "nil")")
    try? await Task.sleep(for: .seconds(2))
    log("   C) play de canción ya preparada: \(await js("return await T(() => music.play(), '\(songIDs[2])')") ?? "nil")")
    try? await Task.sleep(for: .seconds(3))
    log("   D) salto a 2:00: \(await js("const t=performance.now(); await music.seekToTime(120); const c=Math.round(performance.now()-t); const a=document.querySelector('audio'); let w=0; while(!(a && !a.paused && a.currentTime>120.03) && w<10000){ await sleep(8); w+=8 } return JSON.stringify({llamadaMs:c, audioMs: Math.round(performance.now()-t), pos: a && +a.currentTime.toFixed(1)})") ?? "nil")")
    try? await Task.sleep(for: .seconds(2))
    if !albumID.isEmpty {
      log("   E) álbum entero: \(await js("return await T(() => music.setQueue({album:'\(albumID)', startPlaying:true}), null)") ?? "nil")")
      try? await Task.sleep(for: .seconds(12))
      log("   E) siguiente pista del álbum: \(await js("const n = music.queue.items[music.queue.position + 1]; return await T(() => music.skipToNextItem(), n && n.id)") ?? "nil")")
      try? await Task.sleep(for: .seconds(4))
    }
    mem("reproduciendo, tras 5 canciones")
    log("   pausa / reanudar: \(await js("const t=performance.now(); await music.pause(); const a=Math.round(performance.now()-t); const t2=performance.now(); await music.play(); return JSON.stringify({pausaMs:a, reanudarMs: Math.round(performance.now()-t2)})") ?? "nil")")
    try? await Task.sleep(for: .seconds(1))
    _ = await js("try { await Promise.race([music.stop(), sleep(3000)]) } catch(e) {} return 1")
    try? await Task.sleep(for: .seconds(6))
    mem("parado 6 s")

    log("6. Radio")
    let (st1, sd, _) = await api("/v1/catalog/\(sf)/stations/ra.978194965")
    if let o = try? JSONSerialization.jsonObject(with: sd) as? [String: Any], let at = ((o["data"] as? [[String: Any]])?.first?["attributes"] as? [String: Any]) {
      log("   Apple Music 1: \(st1) isLive=\(at["isLive"] ?? "?") mediaKind=\(at["mediaKind"] ?? "?") nombre=\(at["name"] ?? "?")")
    } else { log("   Apple Music 1: \(st1) \(String(decoding: sd.prefix(200), as: UTF8.self))") }
    log("   en directo: \(await js("return await T(() => Promise.race([music.setQueue({station:'ra.978194965', startPlaying:true}), sleep(15000).then(() => { throw new Error('sin respuesta en 15 s') })]), null, 16000)") ?? "nil")")
    try? await Task.sleep(for: .seconds(4))
    mem("radio en directo")
    _ = await js("try { await Promise.race([music.stop(), sleep(3000)]) } catch(e) {} return 1")
    let (_, pd, _) = await api("/v1/catalog/\(sf)/stations?filter[identity]=personal")
    let personal = (((try? JSONSerialization.jsonObject(with: pd) as? [String: Any])?["data"] as? [[String: Any]])?.first?["id"] as? String) ?? ""
    if !personal.isEmpty {
      log("   emisora personal: \(await js("return await T(() => Promise.race([music.setQueue({station:'\(personal)', startPlaying:true}), sleep(15000).then(() => { throw new Error('sin respuesta en 15 s') })]), null, 16000)") ?? "nil")")
      try? await Task.sleep(for: .seconds(3))
      _ = await js("try { await Promise.race([music.stop(), sleep(3000)]) } catch(e) {} return 1")
    } else { log("   emisora personal: no encontrada") }

    log("7. Letras")
    for kind in ["lyrics", "syllable-lyrics"] {
      let (st, d, ms) = await api("/v1/catalog/\(sf)/songs/\(songIDs[0])/\(kind)")
      let s = String(decoding: d, as: UTF8.self)
      log(String(format: "   %d  %4.0f ms  %6d B  %@  con tiempos: %@  por palabra: %@", st, ms, d.count, kind, s.contains("begin=") ? "sí" : "no", s.contains("<span begin=") || s.contains("span begin") ? "sí" : "no"))
    }
    try? await Task.sleep(for: .seconds(3))
    mem("final, en pausa")
    log("DONE OK")
  }
}

let app = NSApplication.shared
let delegate = Spike()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
