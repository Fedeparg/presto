// ¿Funciona MusicKit nativo (ApplicationMusicPlayer) sin la cuenta de pago,
// dándole el token público de la web y canciones decodificadas de la API?
import AppKit
import MusicKit
import Darwin

let logPath = CommandLine.arguments[1], tokenCache = CommandLine.arguments[2]
let t0 = Date()
func log(_ s: String) {
  let line = String(format: "[%6.2fs] ", Date().timeIntervalSince(t0)) + s + "\n"
  if let h = FileHandle(forWritingAtPath: logPath) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); h.closeFile() }
}
func footprintMB() -> Double {
  var info = rusage_info_v4()
  let r = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }
  return r == 0 ? Double(info.ri_phys_footprint) / 1_048_576 : -1
}
struct Timeout: Error {}
func limit<T: Sendable>(_ s: Double, _ op: @escaping @Sendable () async throws -> T) async throws -> T {
  try await withThrowingTaskGroup(of: T.self) { g in
    g.addTask { try await op() }
    g.addTask { try await Task.sleep(for: .seconds(s)); throw Timeout() }
    let r = try await g.next()!; g.cancelAll(); return r
  }
}
func brief(_ e: Error) -> String { e is Timeout ? "sin respuesta (tiempo agotado)" : String("\(e)".prefix(260)) }

final class WebProvider: MusicUserTokenProvider, MusicDeveloperTokenProvider, @unchecked Sendable {
  let t: String
  init(_ t: String) { self.t = t; super.init() }
  func developerToken(options: MusicTokenRequestOptions) async throws -> String { t }
}

func apiGet(_ path: String, _ token: String) async throws -> Data {
  var r = URLRequest(url: URL(string: "https://amp-api.music.apple.com" + path)!)
  r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization"); r.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
  return try await URLSession.shared.data(for: r).0
}

@MainActor func run() async {
  FileManager.default.createFile(atPath: logPath, contents: nil)
  guard let d = FileManager.default.contents(atPath: tokenCache), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let web = o["t"] as? String else { log("FALLO: no hay token web en caché"); log("DONE"); exit(1) }
  log(String(format: "memoria al abrir: %.0f MB", footprintMB()))

  log("1. Permiso del sistema (Apple Music)")
  log("   estado inicial: \(MusicAuthorization.currentStatus)")
  let st = await MusicAuthorization.request()
  log("   tras pedirlo: \(st)")
  guard st == .authorized else { log("   sin permiso no se puede seguir"); log("DONE"); exit(0) }

  log("2. Vía oficial: token automático de la app")
  do { let t = try await limit(12) { try await DefaultMusicTokenProvider().developerToken(options: []) }; log("   token automático: SÍ (\(t.count) caracteres)") } catch { log("   token automático: NO · \(brief(error))") }
  do { let r = try await limit(12) { try await MusicCatalogSearchRequest(term: "rosalia", types: [Song.self]).response() }; log("   búsqueda en catálogo: SÍ (\(r.songs.count) canciones)") } catch { log("   búsqueda en catálogo: NO · \(brief(error))") }
  do { var rq = MusicLibraryRequest<Song>(); rq.limit = 3; let r = try await limit(12) { try await rq.response() }; log("   biblioteca local: SÍ (\(r.items.count) canciones leídas)") } catch { log("   biblioteca local: NO · \(brief(error))") }

  log("3. Con el token público de la web como proveedor")
  let prov = WebProvider(web); MusicDataRequest.tokenProvider = prov
  do { let u = try await limit(15) { try await prov.userToken(for: web, options: []) }; log("   token de usuario del sistema para ese token: SÍ (\(u.count) caracteres)") } catch { log("   token de usuario del sistema: NO · \(brief(error))") }
  do { let r = try await limit(12) { try await MusicCatalogSearchRequest(term: "rosalia", types: [Song.self]).response() }; log("   búsqueda en catálogo: SÍ (\(r.songs.count) canciones)") } catch { log("   búsqueda en catálogo: NO · \(brief(error))") }
  do { var rq = URLRequest(url: URL(string: "https://api.music.apple.com/v1/me/library/songs?limit=1")!); rq.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
       let r = try await limit(12) { try await MusicDataRequest(urlRequest: rq).response() }; log("   biblioteca en la nube con cabecera Origin: HTTP \(r.urlResponse.statusCode), \(r.data.count) B") } catch { log("   biblioteca en la nube con cabecera Origin: NO · \(brief(error))") }

  log("4. Canciones construidas desde la API (sin token de la app)")
  var songs: [Song] = []
  do { let data = try await apiGet("/v1/catalog/es/charts?types=songs&limit=4", web)
       let arr = (((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["results"] as? [String: Any])?["songs"] as? [[String: Any]])?.first?["data"] as? [[String: Any]] ?? []
       for a in arr { do { songs.append(try JSONDecoder().decode(Song.self, from: JSONSerialization.data(withJSONObject: a))) } catch { log("   decodificar: \(brief(error))") } }
       log("   \(songs.count) canciones decodificadas: \(songs.map { $0.title }.joined(separator: ", "))") } catch { log("   NO · \(brief(error))") }

  log("5. Reproducción nativa (ApplicationMusicPlayer)")
  let player = ApplicationMusicPlayer.shared
  func hastaSonar(_ label: String, _ start: @escaping @Sendable () async throws -> Void) async -> Bool {
    let t = Date(); let p0 = player.playbackTime
    let task = Task { do { try await start(); return "" } catch { return brief(error) } }
    var call: Double? = nil, err = ""
    while Date().timeIntervalSince(t) < 12 {
      if call == nil, task.isCancelled == false { }
      let pt = player.playbackTime
      if player.state.playbackStatus == .playing, pt > 0.03, abs(pt - p0) > 0.03, pt < 30 { log(String(format: "   %@: SUENA a los %.0f ms (posición %.2f s, estado %@)", label, Date().timeIntervalSince(t) * 1000, pt, "\(player.state.playbackStatus)")); _ = call; return true }
      try? await Task.sleep(for: .milliseconds(5))
    }
    err = await task.value
    log("   \(label): NO suena en 12 s · estado \(player.state.playbackStatus)\(err.isEmpty ? "" : " · " + err)")
    return false
  }
  var ok = false
  if songs.count >= 3 {
    ok = await hastaSonar("1ª canción (en frío)") { player.queue = [songs[0]]; try await player.play() }
    if ok {
      try? await Task.sleep(for: .seconds(3)); log(String(format: "   memoria de la app reproduciendo: %.0f MB", footprintMB()))
      _ = await hastaSonar("2ª canción (cambio directo)") { player.queue = [songs[1]]; try await player.play() }
      try? await Task.sleep(for: .seconds(3))
      player.queue = ApplicationMusicPlayer.Queue(for: [songs[2], songs[3]])
      do { let t = Date(); try await player.prepareToPlay(); log(String(format: "   preparar sin reproducir: %.0f ms", Date().timeIntervalSince(t) * 1000)) } catch { log("   preparar: \(brief(error))") }
      try? await Task.sleep(for: .seconds(1))
      _ = await hastaSonar("3ª canción (ya preparada)") { try await player.play() }
      try? await Task.sleep(for: .seconds(3))
      _ = await hastaSonar("siguiente de la cola") { try await player.skipToNextEntry() }
      try? await Task.sleep(for: .seconds(3))
      player.pause(); try? await Task.sleep(for: .seconds(1))
      let t = Date(); let p0 = player.playbackTime; try? await player.play()
      while Date().timeIntervalSince(t) < 5, player.playbackTime <= p0 + 0.03 { try? await Task.sleep(for: .milliseconds(5)) }
      log(String(format: "   pausa y reanudar: %.0f ms", Date().timeIntervalSince(t) * 1000))
      try? await Task.sleep(for: .seconds(1))
    }
  }
  if !ok { do { var rq = MusicLibraryRequest<Song>(); rq.limit = 1; let r = try await limit(10) { try await rq.response() }
                if let s = r.items.first { _ = await hastaSonar("canción de la biblioteca local") { player.queue = [s]; try await player.play() }; try? await Task.sleep(for: .seconds(3)) } } catch { log("   biblioteca local: \(brief(error))") } }
  player.stop()
  log(String(format: "memoria final de la app: %.0f MB", footprintMB()))
  log("DONE"); exit(0)
}

func pids(_ name: String) -> [pid_t] {
  let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep"); p.arguments = ["-x", name]; let pipe = Pipe(); p.standardOutput = pipe
  try? p.run(); p.waitUntilExit()
  return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").compactMap { pid_t($0) }
}
func fp(_ pid: pid_t) -> Double {
  var info = rusage_info_v4()
  let r = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) } }
  return r == 0 ? Double(info.ri_phys_footprint) / 1_048_576 : -1
}
func musicAbierta() -> String { pids("Music").isEmpty ? "NO" : "SÍ" }

@MainActor func run2() async {
  FileManager.default.createFile(atPath: logPath, contents: nil)
  guard let d = FileManager.default.contents(atPath: tokenCache), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let web = o["t"] as? String else { log("FALLO: sin token"); log("DONE"); exit(1) }
  log("Music.app abierta al empezar: \(musicAbierta()) · permiso: \(MusicAuthorization.currentStatus)")
  if MusicAuthorization.currentStatus != .authorized { let st = await MusicAuthorization.request(); log("   permiso tras pedirlo: \(st)"); guard st == .authorized else { log("DONE"); exit(0) } }
  MusicDataRequest.tokenProvider = WebProvider(web)
  var songs: [Song] = []
  do { let data = try await apiGet("/v1/catalog/es/charts?types=songs&limit=5", web)
       let arr = (((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["results"] as? [String: Any])?["songs"] as? [[String: Any]])?.first?["data"] as? [[String: Any]] ?? []
       for a in arr { if let s = try? JSONDecoder().decode(Song.self, from: JSONSerialization.data(withJSONObject: a)) { songs.append(s) } } } catch { log("canciones: \(brief(error))") }
  guard songs.count >= 4 else { log("FALLO: sin canciones"); log("DONE"); exit(1) }
  let player = ApplicationMusicPlayer.shared
  func titulo() -> String { if case let .song(s)? = player.queue.currentEntry?.item { return s.title }; return player.queue.currentEntry?.title ?? "?" }
  func sonar(_ label: String, desde: Double? = nil, _ start: @escaping @Sendable () async throws -> Void) async -> Bool {
    let t = Date(); let p0 = player.playbackTime
    let task = Task { do { try await start(); return "" } catch { return brief(error) } }
    while Date().timeIntervalSince(t) < 12 {
      let pt = player.playbackTime
      let ok = desde != nil ? (pt > desde! + 0.05 && pt < desde! + 20) : (pt > 0.03 && abs(pt - p0) > 0.03 && pt < 30)
      if player.state.playbackStatus == .playing, ok { log(String(format: "   %@: SUENA a los %.0f ms (posición %.2f s) · «%@»", label, Date().timeIntervalSince(t) * 1000, pt, titulo())); return true }
      try? await Task.sleep(for: .milliseconds(5))
    }
    let err = await task.value
    log("   \(label): NO suena en 12 s · estado \(player.state.playbackStatus)\(err.isEmpty ? "" : " · " + err)"); return false
  }
  log("1. Reproducir con Music.app cerrada")
  guard await sonar("1ª canción", { player.queue = [songs[0]]; try await player.play() }) else { log("   Music.app abierta ahora: \(musicAbierta())"); log("DONE"); exit(0) }
  try? await Task.sleep(for: .seconds(2))
  log("   Music.app abierta tras empezar a sonar: \(musicAbierta())")
  log("2. ¿Canción entera? duración según Apple: \(Int(songs[0].duration ?? 0)) s")
  do { let t = Date(); player.playbackTime = 75
       while Date().timeIntervalSince(t) < 6, !(player.playbackTime > 75.05 && player.playbackTime < 90 && player.state.playbackStatus == .playing) { try? await Task.sleep(for: .milliseconds(5)) }
       let a = player.playbackTime; try? await Task.sleep(for: .seconds(2)); let b = player.playbackTime
       log(String(format: "   salto al segundo 75: %.0f ms; 2 s después va por %.1f s (avanzó %.1f s)", Date().timeIntervalSince(t) * 1000 - 2000, b, b - a)) }
  log("3. Adelantar una canción que no estaba en la cola (lo del ratón encima)")
  do { let t = Date(); try await player.queue.insert(songs[1], position: .afterCurrentEntry); log(String(format: "   insertar como siguiente: %.0f ms; la actual sigue en %@", Date().timeIntervalSince(t) * 1000, "\(player.state.playbackStatus)")) } catch { log("   insertar: \(brief(error))") }
  try? await Task.sleep(for: .seconds(2))
  _ = await sonar("saltar a la insertada", { try await player.skipToNextEntry() })
  try? await Task.sleep(for: .seconds(2))
  log("4. Fin natural de pista → siguiente")
  do { try await player.queue.insert(songs[2], position: .afterCurrentEntry) } catch { log("   insertar: \(brief(error))") }
  try? await Task.sleep(for: .seconds(1))
  do { let dur = songs[1].duration ?? 0; player.playbackTime = dur - 5; try? await Task.sleep(for: .milliseconds(800))
       let t = Date(); var last = Date(), lastPos = player.playbackTime, gap = 0.0, changed = false
       while Date().timeIntervalSince(t) < 12 { let p = player.playbackTime; let now = Date()
         if p != lastPos { let g = now.timeIntervalSince(last); if g > gap { gap = g }; last = now; if p < lastPos - 10 { changed = true }; lastPos = p }
         if changed && p > 1.0 { break }; try? await Task.sleep(for: .milliseconds(4)) }
       log(String(format: "   cambió de pista: %@ · mayor parón del reloj: %.0f ms · ahora «%@»", changed ? "sí" : "no", gap * 1000, titulo())) }
  try? await Task.sleep(for: .seconds(1))
  log("5. Radio en directo (Apple Music 1)")
  do { let data = try await apiGet("/v1/catalog/es/stations/ra.978194965", web)
       if let a = ((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["data"] as? [[String: Any]])?.first {
         let st = try JSONDecoder().decode(Station.self, from: JSONSerialization.data(withJSONObject: a))
         let t = Date(); let task = Task { do { player.queue = [st]; try await player.play(); return "" } catch { return brief(error) } }
         var ok = false; while Date().timeIntervalSince(t) < 12 { if player.state.playbackStatus == .playing, (player.queue.currentEntry?.title ?? "").count > 0, Date().timeIntervalSince(t) > 0.3 { let p1 = player.playbackTime; try? await Task.sleep(for: .milliseconds(300)); if player.playbackTime != p1 || player.state.playbackStatus == .playing { ok = true; break } }; try? await Task.sleep(for: .milliseconds(10)) }
         let err = ok ? "" : await task.value
         log(String(format: "   %@ a los %.0f ms · estado %@ · entrada «%@»%@", ok ? "SUENA" : "NO suena", Date().timeIntervalSince(t) * 1000, "\(player.state.playbackStatus)", player.queue.currentEntry?.title ?? "?", err.isEmpty ? "" : " · " + err))
         try? await Task.sleep(for: .seconds(3)) } } catch { log("   radio: \(brief(error))") }
  let rp = pids("RemotePlayerService")
  log(String(format: "6. Memoria: app %.0f MB + proceso de audio del sistema %@ MB", fp(getpid()), rp.map { String(format: "%.0f", fp($0)) }.joined(separator: "+")))
  log("   Music.app abierta al acabar: \(musicAbierta())")
  player.stop()
  log("DONE"); exit(0)
}

func sh(_ path: String, _ args: [String]) -> String {
  let p = Process(); p.executableURL = URL(fileURLWithPath: path); p.arguments = args; let pipe = Pipe(); p.standardOutput = pipe; p.standardError = Pipe()
  do { try p.run() } catch { return "?" }; p.waitUntilExit()
  return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}
func sysVol() -> String { sh("/usr/bin/osascript", ["-e", "output volume of (get volume settings)"]) }
func dumpProps(_ o: NSObject) -> String {
  var parts: [String] = []; var c: AnyClass? = type(of: o)
  while let cls = c, cls != NSObject.self {
    var n: UInt32 = 0
    if let l = class_copyPropertyList(cls, &n) { for i in 0..<Int(n) {
      let k = String(cString: property_getName(l[i])); let at = property_getAttributes(l[i]).map { String(cString: $0) } ?? ""
      if ["hash", "superclass", "description", "debugDescription"].contains(k) { continue }
      guard at.count > 1, "@qQiIdfBcslLCS".contains(at[at.index(after: at.startIndex)]), o.responds(to: Selector(k)) else { continue }
      parts.append("\(k)=\(o.value(forKey: k).map { "\($0)" } ?? "nil")") }; free(l) }
    c = class_getSuperclass(cls) }
  return parts.joined(separator: ", ")
}

@MainActor func run3() async {
  FileManager.default.createFile(atPath: logPath, contents: nil)
  guard let d = FileManager.default.contents(atPath: tokenCache), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let web = o["t"] as? String else { log("FALLO: sin token"); log("DONE"); exit(1) }
  log("Music.app abierta: \(musicAbierta()) · permiso: \(MusicAuthorization.currentStatus)")
  if MusicAuthorization.currentStatus != .authorized { let st = await MusicAuthorization.request(); log("   permiso tras pedirlo: \(st)"); guard st == .authorized else { log("DONE"); exit(0) } }
  MusicDataRequest.tokenProvider = WebProvider(web)
  let player = ApplicationMusicPlayer.shared
  let mp = (NSClassFromString("MPMusicPlayerController") as AnyObject?)?.perform(Selector(("applicationQueuePlayer")))?.takeUnretainedValue() as? NSObject
  log("reproductor interno del sistema accesible: \(mp == nil ? "NO" : "SÍ (" + NSStringFromClass(type(of: mp!)) + ")")")
  func formato() -> String { guard let f = mp?.value(forKey: "nowPlayingAudioFormat") as? NSObject else { return "sin dato" }; return dumpProps(f) + " · " + String("\(f)".prefix(160)) }
  func recientes() async -> [[String: Any]] {
    var rq = URLRequest(url: URL(string: "https://api.music.apple.com/v1/me/recent/played/tracks?limit=10")!); rq.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
    let req = MusicDataRequest(urlRequest: rq)
    guard let r = try? await limit(12, { try await req.response() }), let j = try? JSONSerialization.jsonObject(with: r.data) as? [String: Any] else { return [] }
    return j["data"] as? [[String: Any]] ?? []
  }
  func nombre(_ a: [String: Any]) -> String { (a["attributes"] as? [String: Any])?["name"] as? String ?? "?" }
  func sonar(_ label: String, _ start: @escaping @Sendable () async throws -> Void) async -> Double? {
    let t = Date(); let p0 = player.playbackTime
    let task = Task { do { try await start(); return "" } catch { return brief(error) } }
    while Date().timeIntervalSince(t) < 12 { let pt = player.playbackTime
      if player.state.playbackStatus == .playing, pt > 0.03, abs(pt - p0) > 0.03, pt < 30 { let ms = Date().timeIntervalSince(t) * 1000; log(String(format: "   %@: SUENA a los %.0f ms", label, ms)); return ms }
      try? await Task.sleep(for: .milliseconds(5)) }
    let err = await task.value; log("   \(label): NO suena en 12 s · \(player.state.playbackStatus)\(err.isEmpty ? "" : " · " + err)"); return nil
  }

  log("1. Historial antes de la prueba")
  let antes = await recientes()
  log("   \(antes.count) pistas recientes · tipos: \(Set(antes.compactMap { $0["type"] as? String }).sorted())")
  let prueba = ["RETRICA", "BbY WOW", "LA GRACIOSA", "Megan Foxxx"]
  let vistas = antes.enumerated().filter { prueba.contains(nombre($0.element)) }.map { "\(nombre($0.element)) (puesto \($0.offset + 1))" }
  log("   canciones de mis pruebas anteriores en el historial: \(vistas.isEmpty ? "ninguna" : vistas.joined(separator: ", "))")
  var target: Song? = nil, targetId = "", targetPos = -1
  for (i, a) in antes.enumerated().reversed() { if let s = try? JSONDecoder().decode(Song.self, from: JSONSerialization.data(withJSONObject: a)) { target = s; targetId = a["id"] as? String ?? ""; targetPos = i + 1; break } }
  guard let song = target else { log("   no pude construir una canción del historial"); log("DONE"); exit(0) }
  log("   canción de prueba: la del puesto \(targetPos) del historial («\(song.title)», \(Int(song.duration ?? 0)) s)")

  log("2. Reproducir 42 s · calidad y volumen")
  guard await sonar("canción de prueba", { player.queue = [song]; try await player.play() }) != nil else { log("DONE"); exit(0) }
  let tPlay = Date()
  try? await Task.sleep(for: .seconds(3))
  log("   formato de audio: \(formato())")
  log("   variantes que anuncia Apple para la canción: \(song.audioVariants.map { "\($0)" } ?? "sin dato")")
  let sys0 = sysVol(); let v0 = (mp?.value(forKey: "volume") as? NSNumber)?.floatValue ?? -1
  log("   volumen del sistema: \(sys0) · volumen que ve el reproductor: \(v0)")
  try? await Task.sleep(for: .seconds(2))
  if let mp, mp.responds(to: Selector(("setRelativeVolume:"))) {
    log("   >>> volumen propio al 10 % durante 5 s (¿se oye más bajo?)")
    mp.setValue(NSNumber(value: Float(0.1)), forKey: "relativeVolume"); try? await Task.sleep(for: .seconds(1))
    log("       volumen del sistema mientras tanto: \(sysVol()) · el reproductor ve: \((mp.value(forKey: "volume") as? NSNumber)?.floatValue ?? -1)")
    try? await Task.sleep(for: .seconds(4))
    mp.setValue(NSNumber(value: Float(1.0)), forKey: "relativeVolume"); log("   >>> volumen propio de vuelta al 100 %")
  } else { log("   setRelativeVolume: no disponible") }
  try? await Task.sleep(for: .seconds(4))
  if let mp, v0 > 0.05 {
    log("   >>> setVolume a la mitad (\(v0 / 2)) durante 3 s")
    mp.setValue(NSNumber(value: v0 / 2), forKey: "volume"); try? await Task.sleep(for: .seconds(1))
    log("       volumen del sistema mientras tanto: \(sysVol()) · el reproductor ve: \((mp.value(forKey: "volume") as? NSNumber)?.floatValue ?? -1)")
    try? await Task.sleep(for: .seconds(2))
    mp.setValue(NSNumber(value: v0), forKey: "volume"); try? await Task.sleep(for: .milliseconds(700))
    if sysVol() != sys0, let n = Int(sys0) { _ = sh("/usr/bin/osascript", ["-e", "set volume output volume \(n)"]) }
    log("   >>> restaurado · volumen del sistema ahora: \(sysVol()) (antes \(sys0))")
  }
  while Date().timeIntervalSince(tPlay) < 42 { try? await Task.sleep(for: .milliseconds(200)) }
  log(String(format: "   posición al parar: %.1f s · formato: %@", player.playbackTime, formato()))
  let rp = pids("RemotePlayerService")
  log(String(format: "   memoria: app %.0f MB + proceso de audio %@ MB", fp(getpid()), rp.map { String(format: "%.0f", fp($0)) }.joined(separator: "+")))
  player.stop()

  log("3. ¿Llega la escucha al historial?")
  var llego = false
  for n in 1...9 { try? await Task.sleep(for: .seconds(10)); let r = await recientes(); let pos = (r.firstIndex { ($0["id"] as? String) == targetId } ?? -1) + 1
    if pos == 1 || (pos > 0 && pos < targetPos) { log("   a los \(n * 10) s: la canción sube al puesto \(pos) (estaba en el \(targetPos))"); llego = true; break }
    if n % 3 == 0 { log("   a los \(n * 10) s: sigue en el puesto \(pos == 0 ? "fuera de la lista" : String(pos))") } }
  if !llego { log("   en 90 s NO subió en el historial") }

  log("4. Opción interna «priorizar arranque sobre calidad»")
  var songs: [Song] = []
  if let data = try? await apiGet("/v1/catalog/es/charts?types=songs&limit=12", web), let arr = (((try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["results"] as? [String: Any])?["songs"] as? [[String: Any]])?.first?["data"] as? [[String: Any]] {
    for a in arr.suffix(6) { if let s = try? JSONDecoder().decode(Song.self, from: JSONSerialization.data(withJSONObject: a)) { songs.append(s) } } }
  if let mp, mp.responds(to: Selector(("setPrioritizeStartupOverQuality:"))), songs.count >= 6 {
    log("   valor por defecto: \((mp.value(forKey: "prioritizeStartupOverQuality") as? NSNumber)?.boolValue ?? false)")
    for (i, s) in songs.enumerated() { let on = i % 2 == 1; mp.setValue(NSNumber(value: on), forKey: "prioritizeStartupOverQuality")
      _ = await sonar("clic sin preparar, priorizar=\(on ? "sí" : "no")", { player.queue = [s]; try await player.play() }); try? await Task.sleep(for: .milliseconds(2500))
      log("      formato: \(formato())") }
    mp.setValue(NSNumber(value: false), forKey: "prioritizeStartupOverQuality")
  } else { log("   no disponible") }
  player.stop()
  log("DONE"); exit(0)
}

final class D: NSObject, NSApplicationDelegate {
  var w: NSWindow!
  func applicationDidFinishLaunching(_ n: Notification) {
    w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 90), styleMask: [.titled], backing: .buffered, defer: false)
    w.title = "Presto (prueba nativa)"; let l = NSTextField(labelWithString: "Probando MusicKit nativo. Acepta el permiso de Apple Music si aparece."); l.frame = NSRect(x: 16, y: 34, width: 390, height: 20); w.contentView!.addSubview(l)
    w.center(); w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    Task { @MainActor in if CommandLine.arguments.count > 3 { if CommandLine.arguments[3] == "v3" { await run3() } else { await run2() } } else { await run() } }
  }
}
let app = NSApplication.shared; let d = D(); app.delegate = d; app.setActivationPolicy(.regular); app.run()
