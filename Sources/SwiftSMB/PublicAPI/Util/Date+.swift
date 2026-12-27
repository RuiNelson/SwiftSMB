import Foundation

extension Date {
    /// The whole seconds since the Unix epoch, rounded down, and the nanoseconds after them.
    var secondsAndNanoseconds: (seconds: Int64, nanoseconds: UInt64) {
        let interval = timeIntervalSince1970
        let seconds = interval.rounded(.down)
        // The subtraction is exact, so the fraction is below one; the product may still round up to a whole second.
        let nanoseconds = min(((interval - seconds) * 1_000_000_000).rounded(), 999_999_999)
        return (Int64(seconds), UInt64(nanoseconds))
    }

    init(seconds: Int64, nanoseconds: UInt64) {
        let s = Double(seconds)
        let ns = Double(nanoseconds) / 1_000_000_000.0
        self.init(timeIntervalSince1970: s + ns)
    }
}
