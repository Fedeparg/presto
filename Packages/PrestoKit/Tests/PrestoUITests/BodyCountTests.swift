import Testing
@testable import PrestoUI

#if !PRESTO_PUBLICA
@Suite("Contador de repintados")
struct BodyCountTests {
    @Test("En Release cuenta en el autotest y cuando se pide, y un cero lo apaga")
    func countsInTheSelfTestAndOnRequest() {
        #expect(BodyCount.countsInRelease([:]) == false)
        #expect(BodyCount.countsInRelease(["PRESTO_SELFTEST": "1"]))
        #expect(BodyCount.countsInRelease(["PRESTO_SELFTEST": ""]) == false)
        #expect(BodyCount.countsInRelease(["PRESTO_BODY_COUNT": "1"]))
        #expect(BodyCount.countsInRelease(["PRESTO_SELFTEST": "1", "PRESTO_BODY_COUNT": "0"]) == false)
    }
}
#endif
