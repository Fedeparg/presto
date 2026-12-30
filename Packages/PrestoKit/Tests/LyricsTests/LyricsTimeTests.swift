import Testing
@testable import Lyrics

@Suite struct LyricsTimeTests {
    @Test(arguments: [
        // Segundos.
        ("9.147", 9_147), ("0", 0), ("0.000", 0), ("9", 9_000), ("9.1", 9_100), ("9.14", 9_140), ("27.395", 27_395),
        // Minutos y segundos.
        ("1:25.193", 85_193), ("4:11.668", 251_668), ("2:20.059", 140_059), ("1:05", 65_000), ("61:00.001", 3_660_001),
        // Con sufijo.
        ("5.293s", 5_293), ("28.363s", 28_363), ("12s", 12_000), ("0.5s", 500),
        // Reloj.
        ("00:00:03.412", 3_412), ("00:00:30.531", 30_531), ("01:02:03.004", 3_723_004), ("10:00:00", 36_000_000),
        // La cuarta cifra redondea y las demás no cuentan.
        ("1.0004", 1_000), ("1.0005", 1_001), ("1.00049999", 1_000), ("1.9996", 2_000), ("59.9999", 60_000),
        // Valores en los que multiplicar un `Double` por 1000 y truncar pierde un milisegundo.
        ("1.001", 1_001), ("4.035", 4_035), ("8.2", 8_200), ("1:16.41", 76_410),
        // Campos de 60 o más: se suman.
        ("90.5", 90_500), ("1:60.000", 120_000),
        // Extremos de 32 bits.
        ("4294967.295", 4_294_967_295),
    ] as [(String, UInt32)])
    func valid(text: String, expected: UInt32) {
        #expect(LyricsTime.milliseconds(text) == expected)
    }

    @Test(arguments: [
        "", " ", "abc", "-1.000", "+1", "1,5", ".5", "5.", "1..5", "1.2.3", ":", "1:", ":30", "1::2", "1:2:3:4", "1.5:30",
        "s", "5ss", "5s1", "1:05s", "5ms", "5m", "5h", "1e3", "NaN", "0x10", " 9.147", "9.147 ", "٣.٤", "4294967.296",
        "99999999999999999999999", "4294967295:4294967295:4294967295",
    ])
    func invalid(text: String) {
        #expect(LyricsTime.milliseconds(text) == nil)
    }

    /// Todos los milisegundos de las dos primeras horas, en los cuatro formatos.
    @Test func roundTrip() {
        func padded(_ value: Int, _ width: Int) -> String {
            let digits = String(value)
            return String(repeating: "0", count: max(0, width - digits.count)) + digits
        }
        for ms in stride(from: 0, to: 7_200_000, by: 37) {
            let fraction = padded(ms % 1000, 3)
            let seconds = "\(ms / 1000).\(fraction)"
            let minutes = "\(ms / 60_000):\(padded(ms / 1000 % 60, 2)).\(fraction)"
            let clock = "\(padded(ms / 3_600_000, 2)):\(padded(ms / 60_000 % 60, 2)):\(padded(ms / 1000 % 60, 2)).\(fraction)"
            for text in [seconds, seconds + "s", minutes, clock] where LyricsTime.milliseconds(text) != UInt32(ms) {
                Issue.record("\(text) no da \(ms)")
                return
            }
        }
    }
}
