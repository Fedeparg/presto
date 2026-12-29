import Cocoa
import WebKit
class D: NSObject, NSApplicationDelegate, WKNavigationDelegate {
  var w: WKWebView!; var win: NSWindow!; let t0 = Date()
  func log(_ s: String){ print(String(format:"[%.2fs] ", Date().timeIntervalSince(t0)) + s); fflush(stdout) }
  func applicationDidFinishLaunching(_ n: Notification) {
    let c = WKWebViewConfiguration()
    c.mediaTypesRequiringUserActionForPlayback = []
    w = WKWebView(frame: NSRect(x:0,y:0,width:900,height:600), configuration: c)
    w.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.0 Safari/605.1.15"
    w.navigationDelegate = self
    win = NSWindow(contentRect: w.frame, styleMask: [.titled], backing: .buffered, defer: false)
    win.contentView = w; win.orderBack(nil)
    log("launched")
    w.load(URLRequest(url: URL(string:"https://music.apple.com/es/new")!))
    Task { await run() }
  }
  func webView(_ v: WKWebView, didFinish n: WKNavigation!) { log("didFinish \(v.url?.absoluteString ?? "")") }
  func webView(_ v: WKWebView, didFail n: WKNavigation!, withError e: Error) { log("didFail \(e)") }
  func webView(_ v: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { log("didFailProv \(e)") }
  func webViewWebContentProcessDidTerminate(_ v: WKWebView) { log("webcontent terminated") }
  func js(_ s: String) async -> Any? {
    do { return try await w.callAsyncJavaScript(s, contentWorld: .page) } catch { return "ERR \((error as NSError).userInfo)" }
  }
  func run() async {
    for _ in 0..<100 {
      try? await Task.sleep(for: .milliseconds(200))
      if let ok = await js("return !!(window.MusicKit && (()=>{try{return MusicKit.getInstance()}catch(e){}})())") as? Bool, ok { break }
    }
    log("polling done")
    log("instance: \(await js("const m=MusicKit.getInstance(); return JSON.stringify({v:MusicKit.version, sf:m.storefrontId, auth:m.isAuthorized, api: typeof m.api?.music, methods:Object.getOwnPropertyNames(Object.getPrototypeOf(m)).slice(0,150)})") ?? "nil")")
    log("EME: \(await js("const r={}; for (const k of ['com.apple.fps','com.apple.fps.1_0','com.apple.fps.2_0','com.apple.fps.3_0']){ try{ await navigator.requestMediaKeySystemAccess(k,[{initDataTypes:['skd','sinf','cenc'],audioCapabilities:[{contentType:'audio/mp4; codecs=\"mp4a.40.2\"'}]}]); r[k]='ok'}catch(e){r[k]=String(e)} } r.webkitKeys=typeof WebKitMediaKeys; r.mse=typeof MediaSource; r.mms=typeof ManagedMediaSource; return JSON.stringify(r)") ?? "nil")")
    for p in ["/v1/catalog/es/search?term=rosalia&types=albums&limit=2","/v1/editorial/es/groupings?platform=web&name=music","/v1/editorial/es/groupings?platform=web&name=radio","/v1/catalog/es/charts?types=songs&limit=1"] {
      log(p + " => \(await js("const t=performance.now(); try{const m=MusicKit.getInstance(); const r=await m.api.music('\(p)'); const s=JSON.stringify(r.data); return Math.round(performance.now()-t)+'ms '+s.length+' '+s.slice(0,500)}catch(e){return 'ERR '+e+' '+JSON.stringify(e).slice(0,300)}") ?? "nil")")
    }
    exit(0)
  }
}
let a = NSApplication.shared; let d = D(); a.delegate = d; a.setActivationPolicy(.accessory); a.run()
