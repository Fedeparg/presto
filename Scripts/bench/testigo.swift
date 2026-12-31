// App testigo: hace cosas de duración y tamaño conocidos para comprobar que el banco mide bien.
// Se gobierna con variables de entorno, así que de paso prueba que el banco las pasa.
//   TESTIGO_RETRASO_MS   lo que tarda en enseñar la ventana
//   TESTIGO_TRABAJO_MS   procesador a tope justo después de enseñarla
//   TESTIGO_MB           memoria que reserva y toca
//   TESTIGO_CPU          % de un núcleo que gasta sin parar
//   TESTIGO_HIJO=1       lanza un proceso hijo, que muere con ella
//   TESTIGO_RESPUESTA_MS, TESTIGO_DURACION_MS   al recibir SIGUSR1: lo que tarda en empezar a
//                        cambiar la ventana y lo que dura el cambio
import AppKit

let env = ProcessInfo.processInfo.environment
func n(_ k: String, _ d: Double = 0) -> Double { env["TESTIGO_" + k].flatMap(Double.init) ?? d }
func gasta(_ s: Double) {
    let fin = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + UInt64(s * 1e9)
    while clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < fin {}
}

final class Vista: NSView {
    var avance = 0.0 { didSet { needsDisplay = true } }
    override func draw(_ r: NSRect) {
        NSColor(white: 0.2, alpha: 1).setFill()
        bounds.fill()
        NSColor(white: 0.9, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: bounds.width * avance, height: bounds.height).fill()
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let ventana = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 640, height: 420), styleMask: [.titled, .closable], backing: .buffered, defer: false)
let vista = Vista()
ventana.contentView = vista
ventana.title = "Testigo del banco"

let bloque = UnsafeMutableRawPointer.allocate(byteCount: max(1, Int(n("MB") * 1_048_576)), alignment: 16384)
arc4random_buf(bloque, Int(n("MB") * 1_048_576))  // al azar para que el sistema no la comprima

var hijo: Process?
let tubo = Pipe()
if env["TESTIGO_HIJO"] == "1" {
    hijo = Process()
    hijo!.executableURL = URL(fileURLWithPath: "/bin/cat")  // acaba solo cuando se cierra la tubería
    hijo!.standardInput = tubo
    try? hijo!.run()
}

DispatchQueue.main.asyncAfter(deadline: .now() + n("RETRASO_MS") / 1000) {
    ventana.orderBack(nil)
    DispatchQueue.global().async {
        gasta(n("TRABAJO_MS") / 1000)
        // Va por procesador consumido, no por reloj, para gastar lo pedido aunque el Mac esté cargado.
        let parte = n("CPU") / 100, inicio = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        while parte > 0 {
            let debe = UInt64(Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - inicio) * parte)
            while clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) < debe {}
            usleep(20_000)
        }
    }
}

signal(SIGUSR1, SIG_IGN)
let aviso = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
aviso.setEventHandler {
    let t0 = CACurrentMediaTime() + n("RESPUESTA_MS", 100) / 1000, dura = n("DURACION_MS", 300) / 1000
    let hasta: Double = vista.avance < 0.5 ? 1 : 0, desde = vista.avance
    Timer.scheduledTimer(withTimeInterval: 1 / 120, repeats: true) { reloj in
        let x = (CACurrentMediaTime() - t0) / dura
        guard x >= 0 else { return }
        // Sale ya con un escalón visible, para que el inicio sea nítido.
        vista.avance = desde + (hasta - desde) * min(1, 0.1 + 0.9 * x)
        if x >= 1 { reloj.invalidate() }
    }
}
aviso.resume()
app.run()
