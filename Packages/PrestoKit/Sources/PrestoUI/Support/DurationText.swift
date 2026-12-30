/// Duraciones como las escribe Music.app: `4:07`, `1:02:09`.
enum DurationText {
    static func format(milliseconds: Int) -> String {
        format(seconds: milliseconds / 1000)
    }

    static func format(seconds total: Int) -> String {
        let total = max(0, total)
        let (hours, minutes, seconds) = (total / 3600, total % 3600 / 60, total % 60)
        let paddedSeconds = seconds < 10 ? "0\(seconds)" : "\(seconds)"
        guard hours > 0 else { return "\(minutes):\(paddedSeconds)" }
        return "\(hours):" + (minutes < 10 ? "0\(minutes)" : "\(minutes)") + ":" + paddedSeconds
    }
}
