import Foundation

/// What a share was at one moment, as the server kept it.
///
/// Windows calls snapshots previous versions, or shadow copies. The server decides when it takes one, and for how long
/// it keeps it. ``SMBClient/snapshots()`` returns the ones there are, and ``SMBClient/fork(at:)`` reads one.
///
/// The text of a snapshot is the name that servers give it, such as `@GMT-2026.01.02-03.04.05`.
public struct SMBSnapshot: LosslessStringConvertible, Hashable, Comparable, Sendable {
    /// When the snapshot was taken, to the second.
    public let date: Date

    /// The name that servers give the snapshot, such as `@GMT-2026.01.02-03.04.05`.
    public let description: String

    /// ``date`` as the server takes it.
    let fileTime: Bridge.FileTime

    /// Creates a snapshot from its name, or returns `nil` if servers don't give such names.
    public init?(_ description: String) {
        let pattern = "@GMT-####.##.##-##.##.##"
        guard description.utf8.count == pattern.utf8.count,
              zip(description.utf8, pattern.utf8).allSatisfy({ character, expected in
                  expected == UInt8(ascii: "#")
                      ? (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(character)
                      : character == expected
              }) else {
            return nil
        }
        let fields = description.dropFirst("@GMT-".count)
            .split { $0 == "." || $0 == "-" }
            .compactMap { Int($0) }
        let components = DateComponents(
            year: fields[0],
            month: fields[1],
            day: fields[2],
            hour: fields[3],
            minute: fields[4],
            second: fields[5]
        )
        var calendar = Calendar(identifier: .gregorian)
        guard let utc = TimeZone(secondsFromGMT: 0) else { return nil }
        calendar.timeZone = utc
        // A calendar takes the 30th of February for the 1st or 2nd of March.
        guard components.isValidDate(in: calendar), let date = calendar.date(from: components),
              let fileTime = Bridge.FileTime(date) else {
            return nil
        }
        self.date = date
        self.fileTime = fileTime
        self.description = description
    }

    public static func < (lhs: SMBSnapshot, rhs: SMBSnapshot) -> Bool {
        lhs.date < rhs.date
    }
}
