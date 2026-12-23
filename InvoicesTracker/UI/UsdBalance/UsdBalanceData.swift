import SwiftUI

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

/// Every text and figure of "Zůstatek v USD".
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

    /// The chart of the development of the rate, or nil when there is no day to draw.
    var chart: UsdTrendChartData?
}

// MARK: - The chart

/// What the chart "Vývoj kurzu" shows.
nonisolated enum UsdTrendMode: Sendable, Hashable, CaseIterable {
    /// How many crowns more or less the dollars held on a day would give than when they came.
    case difference

    /// The ČNB rate of a day against the average rate the dollars held on it came at.
    case rate
}

/// A point of the plot in unit coordinates: `x` runs from 0 at the first day to 1 at today, and `y` from 0 at the top
/// of the scale to 1 at its bottom.
nonisolated struct UsdTrendPoint: Sendable, Hashable {
    var x: Double
    var y: Double
}

/// The lines or the areas of one layer of the plot: its runs of points and the path through them in unit coordinates.
/// The path is made once, so that drawing only scales it to the plot.
nonisolated struct UsdTrendShape: Sendable, Hashable {
    let runs: [[UsdTrendPoint]]

    /// Whether each run is the outline of an area rather than a line.
    let isArea: Bool

    /// The path through the runs of at least two points.
    let path: Path

    init(runs: [[UsdTrendPoint]], isArea: Bool = false) {
        self.runs = runs
        self.isArea = isArea
        var path = Path()
        for run in runs where run.count > 1 {
            path.addLines(run.map { CGPoint(x: $0.x, y: $0.y) })
            if isArea {
                path.closeSubpath()
            }
        }
        self.path = path
    }

    /// The points that stand alone, which no line joins to another.
    var lonePoints: [UsdTrendPoint] {
        runs.filter { $0.count == 1 }.flatMap(\.self)
    }

    static func == (lhs: UsdTrendShape, rhs: UsdTrendShape) -> Bool {
        lhs.isArea == rhs.isArea && lhs.runs == rhs.runs
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(isArea)
        hasher.combine(runs)
    }
}

/// A line of the scale with its label.
nonisolated struct UsdTrendAxisValue: Sendable, Hashable {
    var y: Double
    var label: String

    /// Whether it is the line of no difference, which is drawn stronger.
    var isZero: Bool
}

/// A label under the plot.
nonisolated struct UsdTrendMonthLabel: Sendable, Hashable {
    enum Kind: Sendable, Hashable {
        /// The first day, which starts at its place.
        case first

        /// The first day of a month, centred on its place.
        case month

        /// Today, which ends at its place.
        case today

        /// The share of the width of a label that stands before its place.
        var anchor: CGFloat {
            switch self {
            case .first: 0
            case .month: 0.5
            case .today: 1
            }
        }
    }

    var x: Double
    var text: String
    var kind: Kind

    /// The least space between two labels, in points.
    private static let gap: CGFloat = 8

    /// Where the label of `width` points starts and ends in a row `room` points wide.
    private func span(width: CGFloat, room: CGFloat) -> ClosedRange<CGFloat> {
        let start = x * room - kind.anchor * width
        return start...(start + width)
    }

    /// The labels of `labels` that a row `room` points wide has room for, `width` telling how wide a text is: the first
    /// day and today, and each month that stays clear of the label before it and of today's.
    static func fitting(
        _ labels: [UsdTrendMonthLabel], in room: CGFloat, width: (String) -> CGFloat
    ) -> [UsdTrendMonthLabel] {
        let today = labels.last { $0.kind == .today }.map { $0.span(width: width($0.text), room: room) }
        var end = -CGFloat.infinity
        return labels.filter { label in
            let span = label.span(width: width(label.text), room: room)
            if label.kind == .month {
                guard span.lowerBound >= end + gap else { return false }
                if let today, span.upperBound > today.lowerBound - gap {
                    return false
                }
            }
            end = span.upperBound
            return true
        }
    }
}

/// The mark of a day with a payment or a conversion.
nonisolated struct UsdTrendMarker: Sendable, Hashable {
    /// The day, as an index into the days of the chart.
    var day: Int
    var point: UsdTrendPoint

    /// Whether dollars were converted that day. Otherwise a payment came.
    var isConversion: Bool
}

/// A key of the legend.
nonisolated struct UsdTrendLegendItem: Sendable, Hashable {
    enum Symbol: Sendable, Hashable {
        case line, reference, above, below, payment, conversion
    }

    var symbol: Symbol
    var text: String
}

/// The chart in one of its modes.
nonisolated struct UsdTrendSeries: Sendable, Hashable {
    /// The sentence under the title.
    var heading: String

    /// What VoiceOver reads for the whole chart.
    var description: String
    var line: UsdTrendShape

    /// What the line is compared with: the average rate of the dollars held. Empty for the difference, which is
    /// compared with the line of zero.
    var reference: UsdTrendShape

    /// The area where the rate is higher than the one the dollars came at.
    var above: UsdTrendShape

    /// The area where it is lower.
    var below: UsdTrendShape
    var axis: [UsdTrendAxisValue]
    var markers: [UsdTrendMarker]
    var legend: [UsdTrendLegendItem]
}

/// A payment or a conversion of one day.
nonisolated struct UsdTrendEvent: Sendable, Hashable {
    var isConversion: Bool
    var text: String
    var amount: String
}

/// The figures of one day of the chart, from which its box and what VoiceOver reads of it are written when the day is
/// selected.
nonisolated struct UsdTrendDayValues: Sendable, Hashable {
    var day: CivilDate

    /// The ČNB rate of the day in crowns for one dollar.
    var rate: Decimal
    var isStandIn: Bool
    var heldMinor: Int64

    /// The average rate the dollars held came at, or nil when none are held or a baseline is not known.
    var average: Decimal?

    /// Whether the average is one uniform rate, which is written with two decimals.
    var isAverageUniform: Bool

    /// Whether the average rests on a stand-in or preliminary rate.
    var isAverageApproximate: Bool

    /// The difference in whole crowns, nil when the average is.
    var differenceKc: Int64?

    /// Where the line of each mode is on the day, nil where it has a gap.
    var differencePoint: UsdTrendPoint?
    var ratePoint: UsdTrendPoint
    var events: [UsdTrendEvent]
}

/// The box of the selected day.
nonisolated struct UsdTrendBubble: Sendable, Hashable {
    /// A figure of the day, `tone` being set for the difference alone.
    struct Row: Sendable, Hashable {
        var label: String
        var value: String
        var tone: UsdRateTone?
    }

    var title: String
    var rows: [Row]

    /// What the box says of a day without dollars, otherwise nil.
    var nothing: String?
    var events: [UsdTrendEvent]
}

/// Everything the chart "Vývoj kurzu" is drawn from and says.
nonisolated struct UsdTrendChartData: Sendable, Hashable {
    var difference: UsdTrendSeries
    var rate: UsdTrendSeries
    var months: [UsdTrendMonthLabel]

    /// One for each day of the chart, oldest first. Never empty.
    var days: [UsdTrendDayValues]

    /// The words for what the rates are compared with.
    var words: UsdBaselineWords

    /// Says from which day the chart starts when rates are missing before it, otherwise nil.
    var missingRatesLine: String?

    /// The chart in `mode`.
    func series(_ mode: UsdTrendMode) -> UsdTrendSeries {
        switch mode {
        case .difference: difference
        case .rate: rate
        }
    }
}
