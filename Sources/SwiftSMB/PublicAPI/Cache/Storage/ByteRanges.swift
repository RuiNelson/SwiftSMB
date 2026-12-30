/// Operations on sorted lists of byte ranges that neither overlap nor touch.
enum ByteRanges {
    /// `ranges` with `range` added, sorted and merged.
    static func union(_ ranges: [Range<FileOffset>], _ range: Range<FileOffset>) -> [Range<FileOffset>] {
        guard !range.isEmpty else {
            return ranges
        }

        var lower = range.lowerBound
        var upper = range.upperBound
        var result: [Range<FileOffset>] = []
        var inserted = false
        for existing in ranges {
            if existing.upperBound < lower {
                result.append(existing)
            }
            else if existing.lowerBound > upper {
                if !inserted {
                    result.append(lower ..< upper)
                    inserted = true
                }
                result.append(existing)
            }
            else {
                lower = min(lower, existing.lowerBound)
                upper = max(upper, existing.upperBound)
            }
        }
        if !inserted {
            result.append(lower ..< upper)
        }
        return result
    }

    /// `ranges` without `range`.
    static func subtracting(_ range: Range<FileOffset>, from ranges: [Range<FileOffset>]) -> [Range<FileOffset>] {
        var result: [Range<FileOffset>] = []
        for existing in ranges {
            guard existing.overlaps(range) else {
                result.append(existing)
                continue
            }
            if existing.lowerBound < range.lowerBound {
                result.append(existing.lowerBound ..< range.lowerBound)
            }
            if existing.upperBound > range.upperBound {
                result.append(range.upperBound ..< existing.upperBound)
            }
        }
        return result
    }

    /// The parts of `ranges` inside `range`.
    static func clamping(_ ranges: [Range<FileOffset>], to range: Range<FileOffset>) -> [Range<FileOffset>] {
        ranges.compactMap { existing in
            existing.overlaps(range) ? existing.clamped(to: range) : nil
        }
    }
}
