import AppKit
import Testing
@testable import InvoicesTracker

/// The chart "Vývoj kurzu" of Zůstatek v USD, on invented payments, conversions and rates. Today is 29. 5. 2026.
struct UsdTrendChartBuilderTests {
    private static let today = civilDate("2026-05-29")

    private static func holding(
        _ id: Int64, number: String, paidOn: String, received: Int64, rate: String? = "21.000",
        conversion: PaymentConversion = .cnbDaily, kept: Bool = true,
        parts: [(id: Int64, date: String, amount: Int64)] = [], isProvisional: Bool = false
    ) -> UsdHolding {
        UsdHolding(
            invoiceID: id, number: number, numberDigits: "\(id)", clientName: "Alfa Systems",
            issueDate: civilDate(paidOn), paidOn: civilDate(paidOn), receivedMinor: received, conversion: conversion,
            rate: rate.map {
                StoredRate(
                    rate: ExchangeRate(currency: .usd, amount: 1, rate: decimal($0)), declaredOn: civilDate(paidOn))
            },
            isProvisional: isProvisional, isKept: kept,
            parts: parts.map {
                UsdConversionPart(conversionID: $0.id, date: civilDate($0.date), amountMinor: $0.amount)
            })
    }

    private static func rates(
        from first: String = "2025-11-03", through last: String = "2026-05-29", rate: String = "21.000",
        overrides: [String: String] = [:]
    ) -> UsdRates {
        UsdRates(rows: dollarRows(from: first, through: last, rate: rate, overrides: overrides))
    }

    private static func chart(
        _ holdings: [UsdHolding], rates: UsdRates = rates(), fxStates: [YearFXState] = [], year: Int? = nil
    ) throws -> UsdTrendChartData {
        let data = UsdBalanceBuilder.build(
            UsdBalanceInput(
                ledger: UsdLedger(holdings: holdings), rates: rates, fxStates: fxStates, year: year, today: today))
        return try #require(data.chart)
    }

    private static func nbsp(_ text: String) -> String {
        text.replacingOccurrences(of: "_", with: "\u{00A0}")
    }

    /// The index of the day `iso` in `chart`.
    private static func index(_ iso: String, in chart: UsdTrendChartData) throws -> Int {
        try #require(chart.days.firstIndex { $0.day == civilDate(iso) })
    }

    /// A holds dollars from 2 March until it is converted whole on 1 April, B from 4 May.
    private static let withAStretchWithoutDollars = [
        holding(
            1, number: "A", paidOn: "2026-03-02", received: 1_000_000, rate: "20.500", kept: false,
            parts: [(7, "2026-04-01", 1_000_000)]),
        holding(2, number: "B", paidOn: "2026-05-04", received: 500_000),
    ]

    // MARK: Lines and areas

    @Test func aStretchWithoutDollarsSplitsTheDifferenceLineWhileTheRateLineStaysWhole() throws {
        let chart = try Self.chart(Self.withAStretchWithoutDollars)

        #expect(chart.days.count == civilDate("2026-05-29").days(since: civilDate("2026-03-02")) + 1)
        #expect(chart.difference.line.runs.map(\.count) == [30, 26])
        #expect(chart.difference.above.runs.count == 2)
        #expect(chart.difference.reference.runs.isEmpty)
        #expect(chart.rate.line.runs.map(\.count) == [chart.days.count])
        #expect(chart.rate.reference.runs.map(\.count) == [30, 26])
        #expect(chart.difference.line.runs.first?.first?.x == 0)
        #expect(chart.difference.line.runs.last?.last?.x == 1)
    }

    @Test func theAreasAreCutWhereTheLineCrossesWhatItIsComparedWith() throws {
        // The dollars came at 21,000. The rate is below it on 26 May and above it on the 27th.
        let chart = try Self.chart(
            [Self.holding(1, number: "A", paidOn: "2026-05-26", received: 1_000_000)],
            rates: Self.rates(overrides: ["2026-05-26": "20.000", "2026-05-27": "23.000"]))

        for series in [chart.difference, chart.rate] {
            let line = try #require(series.line.runs.first).suffix(4)
            let before = try #require(line.first)
            let after = try #require(line.dropFirst().first)
            let zeroLine = series.axis.first(where: \.isZero)
            let zero = try #require(series.reference.runs.first?.first?.y ?? zeroLine?.y)
            // A third of the way from the 26th to the 27th.
            let crossing = before.x + (after.x - before.x) / 3
            for (area, isAbove) in [(series.above, true), (series.below, false)] {
                let outline = try #require(area.runs.last)
                #expect(outline.contains { abs($0.x - crossing) < 0.000_1 && abs($0.y - zero) < 0.000_1 })
                // Larger `y` is lower, so nothing of the upper area is under the line it is compared with.
                #expect(outline.allSatisfy { isAbove ? $0.y <= zero + 0.000_1 : $0.y >= zero - 0.000_1 })
            }
        }
    }

    @Test func aSingleDayStillDraws() throws {
        let chart = try Self.chart([Self.holding(1, number: "A", paidOn: "2026-05-29", received: 100_000)])

        #expect(chart.days.count == 1)
        #expect(chart.difference.line.lonePoints == [try #require(chart.days[0].differencePoint)])
        #expect(chart.rate.line.lonePoints == [chart.days[0].ratePoint])
        #expect(chart.days[0].ratePoint.x == 1)
        #expect(chart.months == [UsdTrendMonthLabel(x: 1, text: "dnes", kind: .today)])
        #expect(chart.difference.markers.map(\.day) == [0])
        #expect(chart.bubble(at: 0).title == Self.nbsp("29._5._2026"))
    }

    @Test func aFlatLineStillHasAScaleOfTwoSteps() throws {
        let chart = try Self.chart([Self.holding(1, number: "A", paidOn: "2026-05-04", received: 100_000)])

        #expect(chart.difference.axis.map(\.label) == ["0", "+250", "+500"])
        #expect(chart.difference.axis.map(\.y) == [1, 0.5, 0])
        #expect(chart.difference.axis.map(\.isZero) == [true, false, false])
        #expect(chart.rate.axis.map(\.label) == ["21,000", "21,050", "21,100"])
        #expect(chart.days.allSatisfy { $0.differencePoint?.y == 1 && $0.ratePoint.y == 1 })
    }

    @Test func theScaleCoversTheDataInRoundStepsAndTheDifferenceIncludesZero() throws {
        // 10 000 dollars that came at 21,000 give 7 000 Kč less at 20,300 and 8 000 Kč more at 21,800.
        let chart = try Self.chart(
            [Self.holding(1, number: "A", paidOn: "2026-05-04", received: 1_000_000)],
            rates: Self.rates(overrides: ["2026-05-11": "20.300", "2026-05-29": "21.800"]))

        #expect(
            chart.difference.axis.map(\.label)
                == ["−10_tis.", "−5_tis.", "0", "+5_tis.", "+10_tis."].map(Self.nbsp))
        #expect(chart.rate.axis.map(\.label) == ["20,00", "20,50", "21,00", "21,50", "22,00"])
        for series in [chart.difference, chart.rate] {
            #expect(series.line.runs.joined().allSatisfy { (0...1).contains($0.y) })
            #expect(series.axis.map(\.y) == [1, 0.75, 0.5, 0.25, 0])
        }
    }

    // 10 000 dollars that came at 21,000: each thousandth of a crown is 10 Kč.
    @Test(arguments: [
        ("20.960", "21.030", ["−500", "−250", "0", "+250", "+500"]),
        ("20.920", "21.070", ["−1_000", "−500", "0", "+500", "+1_000"]),
        ("20.800", "21.150", ["−2_tis.", "−1_tis.", "0", "+1_tis.", "+2_tis."]),
    ])
    func aScaleWithStepsUnderAThousandCrownsIsLabelledInWholeCrowns(
        lowest: String, highest: String, labels: [String]
    ) throws {
        let chart = try Self.chart(
            [Self.holding(1, number: "A", paidOn: "2026-05-04", received: 1_000_000)],
            rates: Self.rates(overrides: ["2026-05-11": lowest, "2026-05-29": highest]))

        #expect(chart.difference.axis.map(\.label) == labels.map(Self.nbsp))
    }

    @Test func theWidestLabelsInWholeCrownsFitBesideThePlot() {
        // A step under 1 000 Kč keeps the scale, which holds zero, within 2 500 Kč of it.
        let font = NSFont.monospacedDigitSystemFont(
            ofSize: NSFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .regular)

        for label in ["+2_500", "−2_500"].map(Self.nbsp) {
            #expect((label as NSString).size(withAttributes: [.font: font]).width <= 54, "\(label)")
        }
    }

    // MARK: Months

    @Test func threeYearsHaveAFewMonthLabelsBetweenTheFirstDayAndToday() throws {
        let chart = try Self.chart(
            [Self.holding(1, number: "A", paidOn: "2023-06-15", received: 100_000)],
            rates: Self.rates(from: "2023-01-02"))

        #expect(chart.days.count == civilDate("2026-05-29").days(since: civilDate("2023-06-15")) + 1)
        #expect(chart.days.contains { $0.day == civilDate("2024-02-29") })
        #expect(chart.months.first == UsdTrendMonthLabel(x: 0, text: Self.nbsp("15._6._2023"), kind: .first))
        #expect(chart.months.last == UsdTrendMonthLabel(x: 1, text: "dnes", kind: .today))
        let between = chart.months.dropFirst().dropLast()
        #expect((5...10).contains(between.count))
        #expect(between.allSatisfy { $0.kind == .month && $0.x > 0.08 && $0.x < 0.95 })
        // Every fourth month from July 2023.
        #expect(between.prefix(2).map(\.text) == ["lis", "bře"])
    }

    @Test func januaryIsNamedWithItsYear() throws {
        let chart = try Self.chart([Self.holding(1, number: "A", paidOn: "2025-11-10", received: 100_000)])

        #expect(
            chart.months.map(\.text)
                == [Self.nbsp("10._11._2025"), "pro", Self.nbsp("led_2026"), "úno", "bře", "dub", "kvě", "dnes"])
    }

    @Test func aMonthNameThatWouldRunIntoItsNeighbourIsLeftOut() {
        let labels = [
            UsdTrendMonthLabel(x: 0, text: "20. 2. 2024", kind: .first),
            UsdTrendMonthLabel(x: 0.1, text: "čvn", kind: .month),
            UsdTrendMonthLabel(x: 0.5, text: "zář", kind: .month),
            UsdTrendMonthLabel(x: 0.52, text: "říj", kind: .month),
            UsdTrendMonthLabel(x: 0.93, text: "pro", kind: .month),
            UsdTrendMonthLabel(x: 1, text: "dnes", kind: .today),
        ]
        // Every letter is 7 points wide.
        let fitting = { (width: CGFloat) in
            UsdTrendMonthLabel.fitting(labels, in: width) { CGFloat($0.count) * 7 }.map(\.text)
        }

        #expect(fitting(500) == ["20. 2. 2024", "zář", "dnes"])
        #expect(fitting(2000) == labels.map(\.text))
    }

    // MARK: Markers

    @Test func paymentsAndConversionsAreMarkedOnTheirDays() throws {
        let chart = try Self.chart(Self.withAStretchWithoutDollars)

        let days = try ["2026-03-02", "2026-04-01", "2026-05-04"].map { try Self.index($0, in: chart) }
        for series in [chart.difference, chart.rate] {
            #expect(series.markers.map(\.day) == days)
            #expect(series.markers.map(\.isConversion) == [false, true, false])
        }
        #expect(chart.rate.markers.map(\.point) == days.map { chart.days[$0].ratePoint })
        // Nothing is held on the day everything is converted, so its mark is on the line of zero.
        #expect(chart.difference.markers[1].point.y == chart.difference.axis.first { $0.isZero }?.y)
    }

    // MARK: The box of a day

    @Test func theBoxOfADayTellsItsRatesDollarsAndEvents() throws {
        let chart = try Self.chart(
            Self.withAStretchWithoutDollars, rates: Self.rates(overrides: ["2026-05-04": "21.400"]))

        let bubble = chart.bubble(at: try Self.index("2026-05-04", in: chart))

        #expect(bubble.title == Self.nbsp("4._5._2026"))
        #expect(
            bubble.rows == [
                UsdTrendBubble.Row(label: "Kurz ČNB", value: "21,400"),
                UsdTrendBubble.Row(label: "Průměr při přijetí", value: "21,000"),
                UsdTrendBubble.Row(label: "V USD", value: Self.nbsp("5_000,00_USD")),
                UsdTrendBubble.Row(label: "Rozdíl", value: Self.nbsp("+2_000_Kč"), tone: .better),
            ])
        #expect(bubble.nothing == nil)
        #expect(
            bubble.events == [
                UsdTrendEvent(isConversion: false, text: "Přišla platba B", amount: Self.nbsp("5_000,00_USD"))
            ])
    }

    @Test func theBoxOfADayWithoutDollarsSaysSo() throws {
        let chart = try Self.chart(Self.withAStretchWithoutDollars)

        let bubble = chart.bubble(at: try Self.index("2026-04-01", in: chart))

        #expect(bubble.rows == [UsdTrendBubble.Row(label: "Kurz ČNB", value: "21,000")])
        #expect(bubble.nothing == "Ten den v USD nic nebylo.")
        #expect(
            bubble.events == [
                UsdTrendEvent(isConversion: true, text: "Směna na Kč", amount: Self.nbsp("10_000,00_USD"))
            ])
    }

    @Test func aStandInDayMarksItsRatesAsEstimatesButNotTheDifference() throws {
        let chart = try Self.chart(
            [Self.holding(1, number: "A", paidOn: "2026-05-29", received: 100_000, isProvisional: true)],
            rates: Self.rates(through: "2026-05-28"))

        let rows = chart.bubble(at: 0).rows

        #expect(rows[0].value == Self.nbsp("≈_21,000"))
        #expect(rows[1].value == Self.nbsp("≈_21,000"))
        #expect(rows[3].value == Self.nbsp("0_Kč"))
        #expect(chart.spokenValue(at: 0, mode: .rate) == Self.nbsp("29._5._2026, ≈_21,000_Kč"))
        #expect(chart.spokenValue(at: 0, mode: .difference) == Self.nbsp("29._5._2026, 0_Kč"))
        #expect(chart.rate.description.contains(Self.nbsp("dnes ≈_21,000")))
    }

    @Test func aPreliminaryUniformRateIsAnEstimateWithTwoDecimals() throws {
        let uniform = UniformRate(
            year: 2026, currency: .usd, amount: 1, rate: decimal("22.00"), instruction: "", origin: .computed,
            computedMonths: 4)
        let state = YearFXState(
            year: 2026, chosen: .uniform, rates: [uniform], paidCurrencies: [.usd], today: Self.today)

        let chart = try Self.chart(
            [
                Self.holding(
                    1, number: "A", paidOn: "2026-05-04", received: 100_000, rate: "22.00", conversion: .uniform)
            ],
            fxStates: [state])

        #expect(
            chart.bubble(at: 0).rows[1]
                == UsdTrendBubble.Row(label: "Jednotný kurz", value: Self.nbsp("≈_22,00")))
    }

    @Test func theAverageFollowsTheInvoicesHeldOnEachDay() throws {
        let computed = UniformRate(
            year: 2026, currency: .usd, amount: 1, rate: decimal("22.00"), instruction: "", origin: .computed,
            computedMonths: 4)
        let fxStates = [
            YearFXState(year: 2026, chosen: .uniform, rates: [computed], paidCurrencies: [.usd], today: Self.today)
        ]
        // A, at the uniform rate of 2025, is converted whole on 1 April. B, at the preliminary one of 2026, is held
        // from 2 March. The rates start only after A was paid.
        let chart = try Self.chart(
            [
                Self.holding(
                    1, number: "A", paidOn: "2025-10-01", received: 100_000, rate: "23.00", conversion: .uniform,
                    kept: false, parts: [(7, "2026-04-01", 100_000)]),
                Self.holding(
                    2, number: "B", paidOn: "2026-03-02", received: 100_000, rate: "22.00", conversion: .uniform),
            ],
            fxStates: fxStates)

        let average = { (iso: String) in chart.bubble(at: try Self.index(iso, in: chart)).rows[1].value }
        #expect(try average("2025-11-03") == "23,00")
        #expect(try average("2026-03-01") == "23,00")
        #expect(try average("2026-03-02") == Self.nbsp("≈_22,500"))
        #expect(try average("2026-03-31") == Self.nbsp("≈_22,500"))
        #expect(try average("2026-04-01") == Self.nbsp("≈_22,00"))
    }

    @Test func dollarsWithoutAKnownBaselineBreakTheDifferenceAndReadADash() throws {
        // The rates start on 3 November 2025, after the payment.
        let chart = try Self.chart([
            Self.holding(1, number: "A", paidOn: "2025-03-03", received: 100_000, isProvisional: true)
        ])

        #expect(chart.days.first?.day == civilDate("2025-11-03"))
        #expect(chart.difference.line.runs.isEmpty)
        #expect(chart.rate.reference.runs.isEmpty)
        #expect(chart.difference.markers.isEmpty)
        let bubble = chart.bubble(at: 0)
        #expect(bubble.rows.map(\.value) == ["21,000", "–", Self.nbsp("1_000,00_USD"), "–"])
        #expect(bubble.nothing == nil)
        #expect(chart.spokenValue(at: 0, mode: .difference).hasSuffix(", –"))
        #expect(
            chart.missingRatesLine
                == Self.nbsp("Za rok 2025 zatím nejsou stažené kurzy ČNB, graf začíná 3._11._2025."))
    }

    // MARK: Missing rates

    @Test(arguments: [
        ("2024-03-01", "2025-01-02", "Za rok 2024 zatím nejsou stažené kurzy ČNB, graf začíná 2._1._2025."),
        ("2023-03-01", "2025-01-02", "Za roky 2023 a 2024 zatím nejsou stažené kurzy ČNB, graf začíná 2._1._2025."),
        (
            "2022-03-01", "2025-01-02",
            "Za roky 2022, 2023 a 2024 zatím nejsou stažené kurzy ČNB, graf začíná 2._1._2025."
        ),
        // New Year's Day takes the last rate of the year before, which alone is missing.
        ("2025-01-01", "2025-01-02", "Za rok 2024 zatím nejsou stažené kurzy ČNB, graf začíná 2._1._2025."),
    ])
    func missingRatesAreNamedByTheirYears(paidOn: String, ratesFrom: String, line: String) throws {
        let chart = try Self.chart(
            [Self.holding(1, number: "A", paidOn: paidOn, received: 100_000)],
            rates: Self.rates(from: ratesFrom))

        #expect(chart.missingRatesLine == Self.nbsp(line))
        #expect(chart.days.first?.day == civilDate(ratesFrom))
    }

    @Test func nothingIsMissingWhenTheChartStartsAtTheFirstPayment() throws {
        #expect(try Self.chart(Self.withAStretchWithoutDollars).missingRatesLine == nil)
    }

    @Test func thereIsNoChartWithoutARateOrADayWithDollars() {
        let build = { (holdings: [UsdHolding], rates: UsdRates) in
            UsdBalanceBuilder.build(
                UsdBalanceInput(
                    ledger: UsdLedger(holdings: holdings), rates: rates, fxStates: [], year: nil, today: Self.today))
                .chart
        }

        #expect(build(Self.withAStretchWithoutDollars, UsdRates(rows: [])) == nil)
        #expect(build([], Self.rates()) == nil)
    }

    // MARK: Words

    @Test func theLegendTheHeadingAndTheDescriptionNameWhatIsCompared() throws {
        let chart = try Self.chart(Self.withAStretchWithoutDollars)

        #expect(
            chart.difference.heading
                == "O kolik Kč víc nebo míň by dolary, které jste ten den měli, daly proti dni přijetí")
        #expect(
            chart.rate.heading
                == "Kurz ČNB za 1 USD proti kurzu, kterým se počítá příjem z dolarů, které jste ten den měli")
        #expect(
            chart.difference.legend.map(\.text)
                == ["kurz výš než při přijetí", "kurz níž než při přijetí", "přišla platba", "směna na Kč"])
        #expect(
            chart.rate.legend.map(\.text).prefix(2) == ["Kurz ČNB", "Průměrný kurz při přijetí"])
        #expect(
            chart.difference.description
                == Self.nbsp("Rozdíl proti dni přijetí od 2._3._2026 do dneška, dnes 0_Kč"))
        #expect(
            chart.rate.description
                == Self.nbsp(
                    "Kurz ČNB za 1 USD od 2._3._2026 do dneška, dnes 21,000, průměrný kurz při přijetí 21,000"))
    }

    @Test func aYearDrawsOnlyItsPaymentsThroughToday() throws {
        let holdings = [
            Self.holding(1, number: "A", paidOn: "2025-12-01", received: 100_000),
            Self.holding(2, number: "B", paidOn: "2026-04-01", received: 100_000),
        ]

        let chart = try Self.chart(holdings, year: 2025)

        #expect(chart.days.first?.day == civilDate("2025-12-01"))
        #expect(chart.days.last?.day == Self.today)
        #expect(chart.days.last?.heldMinor == 100_000)
    }
}
