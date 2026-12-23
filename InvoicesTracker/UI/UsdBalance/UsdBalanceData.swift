import Foundation

// MARK: - Input

/// Everything "Zůstatek v USD" is made from, already loaded.
nonisolated struct UsdBalanceInput: Sendable {
    /// Every invoice that can hold dollars, with its conversions.
    var ledger: UsdLedger

    /// The ČNB rates of the dollar.
    var rates: UsdRates

    /// How each year converts its income, which tells whether a uniform rate is preliminary.
    var fxStates: [YearFXState]

    /// The year whose payments the screen shows, or nil for all years.
    var year: Int?

    /// Today. A payment dated after it has not come yet, so it is not shown.
    var today: CivilDate
}

// MARK: - Output

/// How a rate compares with the one of the day the money came, which the view shows as a colour. It follows the
/// difference in whole crowns as it is shown.
nonisolated enum UsdRateTone: Sendable, Hashable {
    /// The dollars are worth more: green.
    case better

    /// They are worth less: orange, since it is no error.
    case worse

    /// The same, or not known.
    case same

    /// The tone of a difference in whole crowns, as it is shown. An unknown one has none.
    init(differenceKc: Int64?) {
        guard let differenceKc, differenceKc != 0 else {
            self = .same
            return
        }
        self = differenceKc > 0 ? .better : .worse
    }

    /// Green for a better rate, the orange of attention for a worse one and grey for the same.
    var pillTone: PillTone {
        switch self {
        case .better: .paid
        case .worse: .review
        case .same: .neutral
        }
    }
}

/// Every text and figure of "Zůstatek v USD" apart from its chart.
nonisolated struct UsdBalanceData: Sendable, Hashable {
    /// Whether there is anything to show.
    enum State: Sendable, Hashable {
        /// The selection holds no dollars and has no conversion: a card that says where to mark them.
        case empty(title: String, text: String)
        case content
    }

    /// One line of the calculation of the comparison.
    struct Line: Sendable, Hashable {
        /// The sign before the line, "" for none.
        var sign: String
        var label: String

        /// The rate the value is worked out with.
        var note: String
        var value: String
    }

    /// Today's value of the dollars held against their value when they came.
    struct Comparison: Sendable, Hashable {
        var heading: String
        var pill: String
        var pillTone: PillTone

        /// Today's value and the value when the money came, the one to be taken from the other.
        var rows: [Line]
        var differenceLabel: String
        var difference: String

        /// The difference as a share of the value when the money came, "" when that value is nothing.
        var percent: String

        /// The difference in crowns for each dollar.
        var note: String
        var tone: UsdRateTone
    }

    /// An invoice whose payment is still partly or wholly in dollars.
    struct InvoiceRow: Sendable, Hashable, Identifiable {
        /// The id of the invoice.
        var id: Int64

        /// The year the invoice was issued, in which Faktury shows it.
        var issueYear: Int
        var number: String
        var clientName: String
        var paidOn: String

        /// "z 5 000,00 ·" before the dollars left when some of the payment was converted, otherwise nil.
        var partOf: String?
        var left: String
        var rate: String
        var base: String
        var today: String
        var difference: String
        var tone: UsdRateTone
        var accessibilityLabel: String
    }

    /// A recorded conversion, as far as the selection goes: with a year selected only what it took from the payments
    /// of that year.
    struct ConversionRow: Sendable, Hashable, Identifiable {
        /// The id of the conversion.
        var id: Int64
        var date: String

        /// "z 12 000,00 ·" before the amount when the row shows only a part of the conversion, otherwise nil.
        var partOf: String?
        var amount: String
        var rate: String

        /// The value in crowns on the day of the conversion.
        var value: String
        var base: String
        var difference: String
        var tone: UsdRateTone

        /// The numbers of the invoices the dollars came from.
        var from: String
        var removeAccessibilityLabel: String
    }

    var state: State
    var figureLabel: String
    var figure: String
    var sentence: String

    /// Whether there are dollars to convert, in any year.
    var canConvert: Bool

    /// The words for what the rates are compared with.
    var words: UsdBaselineWords

    /// Nil when no dollars are held, or when a rate it needs is missing.
    var comparison: Comparison?

    /// What the card says in place of the comparison when a rate it needs is missing.
    var comparisonUnavailable: String?
    var invoicesTitle: String
    var invoiceColumns: [String]
    var invoices: [InvoiceRow]
    var conversionsTitle: String
    var conversionColumns: [String]
    var conversions: [ConversionRow]

    /// The dollars of the conversions as they are listed.
    var conversionTotal: String
    var conversionDifference: String
    var conversionDifferenceTone: UsdRateTone
    var note: String
}
