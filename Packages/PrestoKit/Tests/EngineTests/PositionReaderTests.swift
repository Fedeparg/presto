import Foundation
import Testing
@testable import Engine
@testable import EngineTestSupport

/// Preguntar la posición para el hilo principal hasta que el servicio de audio contesta, y si no contesta la app se
/// queda colgada. Aquí el servicio es una variable: tiene la posición guardada o no la tiene.
@MainActor
@Suite("La posición, sin preguntársela al servicio de audio")
struct PositionReaderTests {
    @MainActor
    private final class Service {
        var isSaved = true
        var isPlaying = false
        var position: TimeInterval = 10
        /// Lecturas que habrían parado el hilo principal.
        var questions = 0
        var reads = 0
    }

    @MainActor
    private final class Box<Value> {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    private let clock = ManualClock()
    private let service = Service()
    private let reader: PositionReader

    init() {
        let service = service
        reader = PositionReader(isSaved: { service.isSaved }, isPlaying: { service.isPlaying }, read: {
            service.reads += 1
            if !service.isSaved { service.questions += 1 }
            return service.position
        }, clock: clock.engineClock)
    }

    /// Una lectura, y si ya ha acabado.
    private func startSampling() -> Box<TimeInterval?> {
        let result = Box<TimeInterval?>(nil)
        Task { [reader] in
            let sample = await reader.sample()
            result.value = sample.position
        }
        return result
    }

    /// La orden de sonar que se deja dada no borra la posición, y la que hay guardada puede ser aún la de la canción de antes.
    @Test("Al cargar una cola con la orden de sonar ya dada, no vale la posición de antes hasta que llega otra")
    func theOldPositionDoesNotCount() {
        let marks = Box(NSObject())
        let service = service
        let reader = PositionReader(isSaved: { service.isSaved }, isPlaying: { true }, read: { service.position }, mark: { marks.value }, clock: clock.engineClock)
        #expect(reader.time == 10)
        reader.willChangeQueue()
        reader.didLoad(reader.queueCount, isPlaying: true)
        #expect(reader.time == 0)
        (marks.value, service.position) = (NSObject(), 0.2)
        #expect(reader.time == 0.2)
        // Con una orden que sí la borra no hace falta mirarlo.
        reader.willChangeQueue()
        reader.didLoad(reader.queueCount)
        #expect(reader.time == 0.2)
    }

    @Test("Con la posición guardada se lee; sin ella se da la última, y no se pregunta")
    func timeNeverAsks() {
        #expect(reader.time == 10)
        service.position = 12
        #expect(reader.time == 12)
        reader.willOrder()
        (service.isSaved, service.position) = (false, 50)
        #expect(reader.time == 12)
        reader.willOrder(from: 0)
        #expect(reader.time == 0)
        #expect(service.questions == 0)
        service.isSaved = true
        #expect(reader.time == 50)
        service.position = .nan
        #expect(reader.time == 0, "una emisora en directo")
    }

    /// Ponerle otra cola al sistema no borra la posición guardada, y pausar mientras carga sí, sin que llegue otra.
    @Test("Con otra cola puesta, la última que se sabe es el principio de la nueva, y no por donde iba la de antes")
    func aNewQueueStartsAtZero() {
        #expect(reader.time == 10)
        reader.willChangeQueue()
        let old = reader.queueCount
        reader.willChangeQueue()
        #expect(reader.time == 10, "es lo que dice el sistema")
        // La que acaba de cargar es la primera de las dos.
        reader.didLoad(old)
        reader.willOrder()
        service.isSaved = false
        #expect(reader.time == 0)
        // Cargada la última, lo que diga el sistema ya es de ella.
        reader.willChangeQueue()
        (service.isSaved, service.position) = (true, 3)
        reader.didLoad(reader.queueCount)
        reader.willOrder()
        service.isSaved = false
        #expect(reader.time == 3 && service.questions == 0)
    }

    @Test("Después de una orden se espera a que llegue la de verdad")
    func sampleWaitsForTheRealOne() async {
        _ = reader.time
        reader.willOrder()
        service.isSaved = false
        let sample = startSampling()
        await clock.advance(milliseconds: 80)
        #expect(sample.value == nil, "todavía no ha llegado")
        (service.isSaved, service.position) = (true, 33)
        await clock.advance(milliseconds: 5)
        #expect(sample.value == 33 && service.questions == 0)
    }

    @Test("Si no llega, se da la última que se sabe, y solo se espera una vez por orden")
    func silenceCostsOneWait() async {
        _ = reader.time
        for _ in 0..<2 {
            reader.willOrder()
            service.isSaved = false
            let first = startSampling()
            await clock.advance(milliseconds: 290)
            #expect(first.value == nil)
            await clock.advance(milliseconds: 20)
            #expect(first.value == 10)
            for _ in 0..<5 {
                let next = startSampling()
                await clock.settle()
                #expect(next.value == 10, "sin volver a esperar")
            }
        }
        #expect(service.questions == 0)
    }

    @Test("Una lectura cancelada acaba en el acto y tampoco pregunta")
    func cancellation() async {
        _ = reader.time
        reader.willOrder()
        service.isSaved = false
        let task = Task { await reader.sample().position }
        await clock.settle()
        task.cancel()
        #expect(await task.value == 10 && service.questions == 0)
    }

    // MARK: Antes de una orden que para el hilo principal

    private func order() -> Box<Result<Void, any Error>?> {
        let result = Box<Result<Void, any Error>?>(nil)
        Task { [reader] in
            do {
                try await reader.waitForService()
                result.value = .success(())
            } catch { result.value = .failure(error) }
        }
        return result
    }

    private func outcome(_ result: Box<Result<Void, any Error>?>) -> String {
        switch result.value {
        case nil: "espera"
        case .success: "sale"
        case .failure(let error): (error as? PlayerError) == .serviceInterrupted ? "no contesta" : "\(error)"
        }
    }

    @Test("Con noticias del servicio, la orden sale en el acto; sin ellas, en cuanto llegan")
    func ordersWaitForNews() async {
        _ = reader.time
        let now = order()
        await clock.settle()
        #expect(outcome(now) == "sale")
        reader.willOrder()
        service.isSaved = false
        let later = order()
        await clock.advance(milliseconds: 500)
        #expect(outcome(later) == "espera")
        service.isSaved = true
        await clock.advance(milliseconds: 5)
        #expect(outcome(later) == "sale")
        // Preparar la cola también tiene respuesta.
        reader.willOrder()
        service.isSaved = false
        reader.serviceAnswered()
        let prepared = order()
        await clock.settle()
        #expect(outcome(prepared) == "sale")
    }

    @Test("Si el servicio no contesta, la orden no sale")
    func ordersAreRefusedInSilence() async {
        _ = reader.time
        reader.willOrder()
        service.isSaved = false
        let first = order()
        await clock.advance(milliseconds: 3900)
        #expect(outcome(first) == "espera")
        await clock.advance(milliseconds: 200)
        #expect(outcome(first) == "no contesta")
        let second = order()
        await clock.settle()
        #expect(outcome(second) == "no contesta", "ya se sabía")
        #expect(service.questions == 0)
    }

    // MARK: Si Apple deja de usar la propiedad

    /// La propiedad sigue ahí pero siempre vacía. Sin darse cuenta, la barra se quedaría quieta en el último segundo.
    @Test("Si suena y nunca se ha visto guardada, se lee siempre, como antes de tener la propiedad")
    func alwaysEmpty() async {
        service.isSaved = false
        let loading = startSampling()
        await clock.advance(milliseconds: 310)
        #expect(loading.value == 0 && !reader.isBlind, "aún no suena: puede no haber llegado")
        service.isPlaying = true
        let playing = startSampling()
        await clock.settle()
        #expect(playing.value == 10 && reader.isBlind)
        service.position = 11
        #expect(reader.time == 11)
        reader.willOrder(from: 5)
        let next = startSampling(), seek = order()
        await clock.settle()
        #expect(next.value == 11 && outcome(seek) == "sale", "ya no se espera a nada")
    }

    /// Una emisora en directo que tarde en mandar la posición, siendo lo primero que suena.
    @Test("Si al final aparece, se vuelve a esperar a que llegue y no se pregunta más")
    func blindnessIsNotForever() async {
        (service.isSaved, service.isPlaying) = (false, true)
        _ = startSampling()
        await clock.advance(milliseconds: 310)
        #expect(reader.isBlind)
        service.isSaved = true
        #expect(reader.time == 10 && !reader.isBlind)
        reader.willOrder()
        service.isSaved = false
        service.questions = 0
        let next = startSampling()
        await clock.advance(milliseconds: 1000)
        #expect(next.value == 10 && !reader.isBlind && service.questions == 0)
    }

    @Test("La hora de la lectura es la de cuando ha llegado, no la de cuando se ha pedido")
    func sampleIsStampedOnArrival() async {
        _ = reader.time
        reader.willOrder()
        service.isSaved = false
        let task = Task { await reader.sample().at }
        await clock.advance(milliseconds: 80)
        let arrival = clock.now
        service.isSaved = true
        await clock.advance(milliseconds: 5)
        let at = await task.value
        #expect(at >= arrival)
    }

    @Test("Si el servicio contesta a otra cosa mientras se espera, la orden sale ya")
    func anAnswerEndsTheWait() async {
        _ = reader.time
        reader.willOrder()
        service.isSaved = false
        let seek = order()
        await clock.advance(milliseconds: 100)
        #expect(outcome(seek) == "espera")
        reader.serviceAnswered()
        await clock.advance(milliseconds: 5)
        #expect(outcome(seek) == "sale")
    }

    @Test("Lo que se contestó antes de una orden no vale para la siguiente")
    func oldAnswersDoNotCount() async {
        _ = reader.time
        reader.serviceAnswered()
        reader.willOrder()
        service.isSaved = false
        let seek = order()
        await clock.advance(milliseconds: 100)
        #expect(outcome(seek) == "espera")
        await clock.advance(milliseconds: 4000)
        #expect(outcome(seek) == "no contesta")
    }

    @Test("Una orden cancelada no sale, se sepa lo que se sepa del servicio", arguments: [true, false])
    func cancelledOrdersDoNotLeave(isSaved: Bool) async {
        service.isSaved = isSaved
        let task = Task { try await reader.waitForService() }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test("Que falte una vez, habiéndola visto, no quiere decir que no sirva")
    func seenOnceIsEnough() async {
        service.isPlaying = true
        _ = reader.time
        reader.willOrder()
        service.isSaved = false
        _ = startSampling()
        await clock.advance(milliseconds: 1000)
        #expect(!reader.isBlind && service.questions == 0)
    }

    /// Antes de haberla visto nunca, que falte no dice si el servicio contesta: no se puede negar la orden.
    @Test("Sin haberla visto nunca, la orden sale tras una espera corta")
    func neverSeenDoesNotRefuse() async {
        service.isSaved = false
        let seek = order()
        await clock.advance(milliseconds: 290)
        #expect(outcome(seek) == "espera")
        await clock.advance(milliseconds: 20)
        #expect(outcome(seek) == "sale")
    }
}
