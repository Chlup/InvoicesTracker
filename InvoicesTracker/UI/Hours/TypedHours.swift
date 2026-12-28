import Foundation

/// What was typed as the deviation of a day or as the further hours of a month, as far as it can be stored.
nonisolated struct TypedHours: Equatable {
    /// Why the typed number does not count as it is.
    nonisolated enum Problem: Equatable {
        /// Above the range: a day would have more than 24 hours, or a month more than 999 further hours.
        case tooMany

        /// Below the range: a day would have less than 0 hours, or a month less than 0 further hours.
        case tooFew

        /// Only the whole hours count.
        case fraction
    }

    /// The whole hours that count, within the range.
    var hours: Int

    var problem: Problem?
}

/// The part of the builder that reads typed hours.
nonisolated extension HoursBuilder {
    /// Reads `text` as hours of `range`: a number with an optional sign, "+" or a minus. A number out of the range
    /// counts as its end, and a fraction as its whole part. Nil when `text` is not a number.
    static func typedHours(from text: String, in range: ClosedRange<Int>) -> TypedHours? {
        var number = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if number.hasPrefix("+") {
            number.removeFirst()
            if let first = number.first, "+-\u{2212}".contains(first) {
                return nil
            }
        }
        // Any number of decimals is a fraction to drop, not a text to refuse.
        guard let value = AmountParser.decimal(number, maxFractionDigits: number.count) else { return nil }

        if value > Decimal(range.upperBound) {
            return TypedHours(hours: range.upperBound, problem: .tooMany)
        }
        if value < Decimal(range.lowerBound) {
            return TypedHours(hours: range.lowerBound, problem: .tooFew)
        }
        let whole = DecimalMath.rounded(value, scale: 0, value < 0 ? .up : .down)
        return TypedHours(hours: Int(DecimalMath.halfUp(whole)), problem: whole == value ? nil : .fraction)
    }
}
