// Graba una sola ventana con ScreenCaptureKit y anota cuándo fue el clic, con el mismo reloj.
// Comprueba los permisos sin pedirlos: si falta alguno, se niega y lo dice.
import AppKit
import ScreenCaptureKit

enum Permisos {
    static var captura: Bool { CGPreflightScreenCaptureAccess() }
    static var accesibilidad: Bool { AXIsProcessTrusted() }

    /// El permiso no se le da a esta herramienta sino a la app desde la que se lanza.
    static var titular: String {
        Procesos.responsable(getpid()).flatMap(Procesos.ruta) ?? "desconocido"
    }
}

/// Qué marca el instante cero.
enum Disparo {
    /// Lo da otro (una persona u otra herramienta): se detecta por el tiempo desde el último clic o tecla.
    case externo(CGEventType)
    /// Lo da el banco, en un punto de la ventana en tantos por uno. Necesita accesibilidad.
    case clic(CGPoint)
    /// Señal a la app testigo, para comprobar el método entero sin tocar el ratón.
    case senal
}

final class Grabadora: NSObject, SCStreamOutput, SCStreamDelegate {
    private let cola = DispatchQueue(label: "banco.grabadora", qos: .userInteractive)
    private var fotogramas: [Grabacion.Fotograma] = []
    private var ancho = 0, alto = 0
    private var error: Error?

    func stream(_ stream: SCStream, didStopWithError error: Error) { cola.async { self.error = error } }

    func stream(_ stream: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of tipo: SCStreamOutputType) {
        guard tipo == .screen,
              let adj = (CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let estado = (adj[.status] as? Int).flatMap(SCFrameStatus.init(rawValue:)), estado == .complete,
              let momento = adj[.displayTime] as? UInt64, let img = CMSampleBufferGetImageBuffer(b) else { return }
        CVPixelBufferLockBaseAddress(img, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(img, .readOnly) }
        // Plano de luminancia, reducido a la mitad: basta para ver qué cambia y ocupa cuatro veces menos.
        guard let base = CVPixelBufferGetBaseAddressOfPlane(img, 0) else { return }
        let paso = CVPixelBufferGetBytesPerRowOfPlane(img, 0)
        let w = CVPixelBufferGetWidthOfPlane(img, 0) / 2, h = CVPixelBufferGetHeightOfPlane(img, 0) / 2
        let y = base.assumingMemoryBound(to: UInt8.self)
        var px = [UInt8](repeating: 0, count: w * h)
        px.withUnsafeMutableBufferPointer { p in
            for j in 0..<h {
                let a = y + 2 * j * paso, b = a + paso
                for i in 0..<w {
                    p[j * w + i] = UInt8((Int(a[2 * i]) + Int(a[2 * i + 1]) + Int(b[2 * i]) + Int(b[2 * i + 1])) / 4)
                }
            }
        }
        ancho = w
        alto = h
        // El sistema puede mandar fotogramas idénticos: no aportan nada y no dejarían ver que ya está quieta.
        guard fotogramas.last?.px != px else { return }
        fotogramas.append(.init(t: Reloj.segundos(momento), px: px))
    }

    /// Graba hasta `maximo` segundos tras el disparo, o hasta que lleve `quieto` segundos sin cambiar.
    func graba(pid: pid_t, disparo: Disparo, maximo: Double, espera: Double, criterio: Criterio) async throws -> Grabacion {
        guard Permisos.captura else {
            throw Fallo(texto: "Falta el permiso de grabación de pantalla para \(Permisos.titular).", codigo: 6)
        }
        if case .clic = disparo, !Permisos.accesibilidad {
            throw Fallo(texto: "Falta el permiso de accesibilidad para \(Permisos.titular).", codigo: 6)
        }
        _ = CGMainDisplayID()
        guard let ventana = Ventanas.principal(de: pid, minimo: CGSize(width: 200, height: 200)) else {
            throw Fallo(texto: "La app no tiene ventana en pantalla.", codigo: 4)
        }
        let contenido = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let w = contenido.windows.first(where: { $0.windowID == ventana.id }) else {
            throw Fallo(texto: "La captura no ve la ventana.", codigo: 4)
        }
        let c = SCStreamConfiguration()
        c.width = Int(ventana.marco.width)
        c.height = Int(ventana.marco.height)
        c.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        c.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        c.showsCursor = false
        c.queueDepth = 8
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: w), configuration: c, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: cola)
        try await stream.startCapture()

        // Medio segundo largo de ventana quieta antes del clic, para saber de dónde se parte.
        Reloj.espera(1)
        let t0: Double
        switch disparo {
        case .senal:
            t0 = Reloj.ahora
            kill(pid, SIGUSR1)
        case .clic(let p):
            let q = CGPoint(x: ventana.marco.minX + p.x * ventana.marco.width, y: ventana.marco.minY + p.y * ventana.marco.height)
            // Solo se pulsa si lo que hay justo ahí es la ventana de la app que se mide.
            guard Ventanas.enPantalla().first(where: { $0.marco.contains(q) })?.id == ventana.id else {
                try await stream.stopCapture()
                throw Fallo(texto: "Hay otra ventana encima del punto donde había que pulsar: no se pulsa.", codigo: 7)
            }
            let manda = { (t: CGEventType) in
                CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: q, mouseButton: .left)?.post(tap: .cghidEventTap)
            }
            manda(.mouseMoved)
            Reloj.espera(0.3)  // que el efecto de pasar por encima quede antes del clic
            t0 = Reloj.ahora
            manda(.leftMouseDown)
            Reloj.espera(0.03)
            manda(.leftMouseUp)
        case .externo(let tipo):
            print("LISTO: haz ahora la acción (hay \(Int(espera)) s).")
            fflush(stdout)
            let desde = Reloj.ahora
            var visto: Double?
            while visto == nil, Reloj.ahora - desde < espera {
                let hace = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: tipo)
                if Reloj.ahora - hace > desde { visto = Reloj.ahora - hace }
                Reloj.espera(0.001)
            }
            guard let visto else {
                try await stream.stopCapture()
                throw Fallo(texto: "Nadie ha hecho la acción en \(Int(espera)) s.", codigo: 7)
            }
            t0 = visto
        }
        while Reloj.ahora - t0 < maximo {
            Reloj.espera(0.05)
            let ultimo = cola.sync { fotogramas.last?.t ?? 0 }
            if Reloj.ahora - max(ultimo, t0) > criterio.quieto + 0.5 { break }
        }
        let fin = Reloj.ahora
        try? await stream.stopCapture()
        return try cola.sync {
            if let error { throw error }
            return Grabacion(ancho: ancho, alto: alto, t0: t0, fotogramas: fotogramas, fin: fin)
        }
    }
}

struct MedidaLatencia: Codable {
    var clase = "latencia"
    var app: String
    var accion: String
    var fecha: String
    var ventana: [Double]
    var criterio: Criterio
    var resultado: Latencia
    var fotogramas: Int
    var entorno: Entorno
}
