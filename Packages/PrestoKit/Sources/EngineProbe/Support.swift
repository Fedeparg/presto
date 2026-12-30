import Foundation

@MainActor
final class ProbeLog {
    private let handle: FileHandle?
    private let formatter = DateFormatter()
    let started = Date()

    init(path: String) {
        FileManager.default.createFile(atPath: path, contents: nil)
        handle = FileHandle(forWritingAtPath: path)
        formatter.dateFormat = "HH:mm:ss.SSS"
    }

    func callAsFunction(_ text: String) {
        handle?.write(Data("\(formatter.string(from: Date())) \(text)\n".utf8))
    }

    func finish() -> Never {
        self("DONE")
        exit(0)
    }
}

enum Shell {
    static func run(_ path: String, _ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var isMacMuted: Bool {
        run("/usr/bin/osascript", ["-e", "output muted of (get volume settings)"]) == "true"
    }
}

/// Mide cuánto se atasca el hilo principal: es lo que se notaría como un tirón en la interfaz.
final class MainThreadWatch: @unchecked Sendable {
    private let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInteractive))
    private let lock = NSLock()
    private var worst = 0.0

    init() {
        timer.schedule(deadline: .now(), repeating: .milliseconds(5), leeway: .nanoseconds(0))
        timer.setEventHandler { [weak self] in
            let sent = DispatchTime.now().uptimeNanoseconds
            DispatchQueue.main.async {
                self?.add(Double(DispatchTime.now().uptimeNanoseconds - sent) / 1e6)
            }
        }
        timer.resume()
    }

    private func add(_ milliseconds: Double) { lock.withLock { worst = max(worst, milliseconds) } }

    /// Peor atasco desde la última vez que se preguntó.
    func take() -> Double {
        lock.withLock {
            defer { worst = 0 }
            return worst
        }
    }
}

/// Lo que dice el proceso que reproduce el audio. Es la referencia: el reloj de MusicKit se
/// adelanta cuando la pista todavía no está cargada.
struct AudioServiceLog {
    struct Event {
        let date: Date
        let text: String
    }

    private(set) var firstFrames: [Event] = []
    private(set) var seeks: [Event] = []
    private(set) var volumes: [Event] = []

    init(since start: Date) {
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let parser = DateFormatter()
        parser.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        let output = Shell.run("/usr/bin/log", [
            "show", "--start", day.string(from: start), "--info", "--debug", "--predicate",
            #"processImagePath CONTAINS "RemotePlayerService" AND (eventMessage CONTAINS "Received player event: firstFrameWillRender" OR eventMessage CONTAINS "Received player event: seekToTimeCompleted" OR eventMessage CONTAINS "relativeVolumeDidChange:" OR eventMessage CONTAINS "propertyName = SoftwareVolume1")"#,
        ])
        for line in output.split(separator: "\n") {
            guard let date = parser.date(from: String(line.prefix(23))), date >= start else { continue }
            if line.contains("firstFrameWillRender") {
                firstFrames.append(Event(date: date, text: String(line)))
            } else if line.contains("seekToTimeCompleted") {
                seeks.append(Event(date: date, text: String(line)))
            } else if let range = line.range(of: "relativeVolumeDidChange:"), line.contains("Received player event") {
                volumes.append(Event(date: date, text: "relativeVolumeDidChange:" + line[range.upperBound...].prefix(6)))
            } else if let range = line.range(of: "targetVolume = ") {
                volumes.append(Event(date: date, text: "SoftwareVolume1, targetVolume = " + line[range.upperBound...].prefix(4)))
            }
        }
    }

    /// Milisegundos desde `date` hasta el primer fotograma de audio posterior, o hasta que acaba el salto.
    func milliseconds(after date: Date, seek: Bool = false, within limit: TimeInterval = 5) -> Double? {
        (seek ? seeks : firstFrames).first { $0.date >= date && $0.date.timeIntervalSince(date) < limit }
            .map { $0.date.timeIntervalSince(date) * 1000 }
    }
}
