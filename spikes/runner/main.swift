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
    window.title = "Presto · banco de pruebas"
    let scroll = NSTextView.scrollableTextView()
    scroll.frame = window.contentView!.bounds; scroll.autoresizingMask = [.width, .height]
    textView = scroll.documentView as? NSTextView; textView.isEditable = false
    window.contentView!.addSubview(scroll)
    window.setFrameOrigin(NSPoint(x: 40, y: 60)); window.orderBack(nil)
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
    if ev == "ready" { ready = d } else if ev == "mem" { mem("\(d["label"] ?? "")") } else if ev == "log" { log("\(d["msg"] ?? "")") } else { log("  [motor] \(d)") }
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

  func fetchTokenAndAssets() async -> (String, String, String)? {
    let cache = (CommandLine.arguments[2] as NSString).deletingLastPathComponent + "/.token-cache.json"
    if let d = FileManager.default.contents(atPath: cache), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let ts = o["ts"] as? Double, Date().timeIntervalSince1970 - ts < 43200, let t = o["t"] as? String { return (t, o["mk"] as? String ?? "", o["sg"] as? String ?? "") }
    defer { }
    let (_, html, _) = await get(ORIGIN + "/us/new")
    let h = String(decoding: html, as: UTF8.self)
    guard let r = h.range(of: #"/assets/index[^"]*\.js"#, options: .regularExpression) else { return nil }
    let (_, jsd, _) = await get(ORIGIN + String(h[r]))
    let j = String(decoding: jsd, as: UTF8.self)
    guard let t = j.range(of: #"eyJ[A-Za-z0-9_-]{20,}\.eyJ[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}"#, options: .regularExpression) else { return nil }
    let mk = j.range(of: #"assets/musickit~[A-Za-z0-9_-]+\.js"#, options: .regularExpression).map { "/" + String(j[$0]) } ?? ""
    let sg = j.range(of: #"assets/setup-global~[A-Za-z0-9_-]+\.js"#, options: .regularExpression).map { "/" + String(j[$0]) } ?? ""
    try? JSONSerialization.data(withJSONObject: ["ts": Date().timeIntervalSince1970, "t": String(j[t]), "mk": mk, "sg": sg]).write(to: URL(fileURLWithPath: cache))
    return (String(j[t]), mk, sg)
  }
  @MainActor func main() async {
    before = webkitPids()
    let a = CommandLine.arguments  // 1 log, 2 html, 3 modo (cdn|apple), 4 opciones JSON, 5 experimento js
    let mode = a.count > 3 ? a[3] : "cdn", opts = a.count > 4 ? a[4] : "{}"
    guard let html = try? String(contentsOfFile: a[2], encoding: .utf8), let exp = try? String(contentsOfFile: a[5], encoding: .utf8) else { log("FALLO: no leo html/js"); log("DONE FAIL"); exit(1) }
    guard let (tok, mk, sg) = await fetchTokenAndAssets() else { log("FALLO: token"); log("DONE FAIL"); exit(1) }
    devToken = tok
    log("modo=\(mode) opciones=\(opts) experimento=\((a[5] as NSString).lastPathComponent)")
    let c = WKWebViewConfiguration()
    c.mediaTypesRequiringUserActionForPlayback = []
    c.preferences.javaScriptCanOpenWindowsAutomatically = true
    c.userContentController.add(self, name: "presto")
    engine = WKWebView(frame: NSRect(x: 0, y: 0, width: 1, height: 1), configuration: c)
    engine.customUserAgent = UA; engine.navigationDelegate = self; engine.uiDelegate = self
    window.contentView!.addSubview(engine)
    let te = Date()
    let page = html.replacingOccurrences(of: "__TOKEN__", with: tok).replacingOccurrences(of: "__MODE__", with: mode).replacingOccurrences(of: "__OPTS__", with: opts).replacingOccurrences(of: "__MK__", with: mk).replacingOccurrences(of: "__SG__", with: sg)
    engine.loadHTMLString(page, baseURL: URL(string: ORIGIN + "/")!)
    for _ in 0..<400 where ready == nil { try? await Task.sleep(for: .milliseconds(50)) }
    guard let rd = ready, (rd["v"] as? String) != "FALLO" else { log("FALLO: el motor no arrancó"); log("DONE FAIL"); exit(1) }
    log(String(format: "motor listo en %.0f ms (configure %@ ms) · %@ · sesión: %@", Date().timeIntervalSince(te) * 1000, "\(rd["ms"] ?? "?")", "\(rd["v"] ?? "?")", "\(rd["auth"] ?? "?")"))
    guard (rd["auth"] as? Bool) == true else { log("FALLO: sin sesión"); log("DONE FAIL"); exit(1) }
    let r = await js(exp)
    if let r { log("resultado: \(r)") }
    _ = await js("try { await Promise.race([music.stop(), new Promise(r => setTimeout(r, 2000))]) } catch(e) {} return 1")
    log("DONE OK")
    exit(0)
  }
}

let app = NSApplication.shared
let delegate = Spike()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
