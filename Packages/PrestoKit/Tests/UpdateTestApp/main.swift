import Foundation
import Updates

#if PRESTO_PUBLICA
// The published app cannot ask a server on this Mac, and that is what this one does.
exit(2)
#else

// Updates itself with the same calls, in the same order, as Presto. Instead of a window it has a log, one line per step.
//
// Arguments: <port> <folder> <until>. `until` is where to stop: `check`, `stage` (killed with the new app ready), `swap`
// (killed just after the exchange), `wait` (does nothing, until it is closed), `quit` (installs and ends) or `reopen` (installs and opens itself again).

let bundle = Bundle.main, folder = URL(filePath: bundle.object(forInfoDictionaryKey: "TestFolder") as! String)

func log(_ text: String) {
    let handle = FileHandle(forWritingAtPath: folder.appending(path: "log.txt").path)!
    handle.seekToEndOfFile()
    handle.write(Data((text + "\n").utf8))
    try? handle.close()
}

guard let app = InstalledApp(running: bundle) else { fatalError("not an app") }
log("open \(app.version)")
// Opened by the version before it, without arguments: it has nothing left to do.
guard CommandLine.arguments.count == 4, let port = UInt16(CommandLine.arguments[1]) else { exit(0) }
if CommandLine.arguments[3] == "wait" {
    log("waiting")
    while true { sleep(1000) }
}
let until = CommandLine.arguments[3], installer = UpdateInstaller(app: app), source = UpdateSource.local(port: port)
do {
    guard let update = try await UpdateClient(app: app, source: source).check() else {
        log("up to date")
        exit(0)
    }
    log("found \(update.version)")
    if until == "check" { exit(0) }
    try installer.checkPlace()
    let zip = try await UpdateClient(app: app, source: source).download(update, to: folder.appending(path: "Updates"))
    log("downloaded")
    let staged = try await installer.stage(zip, update)
    log("staged")
    if until == "stage" { kill(getpid(), SIGKILL) }
    try installer.swap(staged)
    if until == "swap" { kill(getpid(), SIGKILL) }
    installer.discard(staged)
    log("installed")
    if until == "reopen" { try installer.reopenAfterExit() }
    exit(0)
} catch {
    log("error \(error)")
    exit(1)
}
#endif
