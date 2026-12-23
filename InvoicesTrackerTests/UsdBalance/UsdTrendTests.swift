import Testing
@testable import InvoicesTracker

/// The daily series of the dollars held, on invented payments and rates: which dollars count on which day, what they
/// were worth when they came and how the rate of each day differs from that.
struct UsdTrendTests {
    private static func holding(
        _ id: Int64, paidOn: String, received: Int64, rate: String = "20.500", kept: Bool = true,
        parts: [(date: String, amount: Int64)] = [], isProvisional: Bool = false
    ) -> UsdHolding {
        let dayRate = ExchangeRate(currency: .usd, amount: 1, rate: decimal(rate))
        return UsdHolding(
            invoiceID: id, number: "\(id)", numberDigits: "\(id)", clientName: "Alfa Systems",
            issueDate: civilDate(paidOn), paidOn: civilDate(paidOn), receivedMinor: received, conversion: .cnbDaily,
            rate: StoredRate(rate: dayRate, declaredOn: civilDate(paidOn)), isProvisional: isProvisional,
            isKept: kept,
            parts: parts.enumerated().map { index, part in
                UsdConversionPart(
                    conversionID: Int64(index + 1), date: civilDate(part.date), amountMinor: part.amount)
            })
    }

    /// The worked example: A is converted whole and B partly on 11 May.
    private static let example = [
        holding(1, paidOn: "2026-03-02", received: 1_000_000, kept: false, parts: [("2026-05-11", 1_000_000)]),
        holding(2, paidOn: "2026-04-01", received: 500_000, rate: "21.000", parts: [("2026-05-11", 200_000)]),
    ]

    private static let rates = UsdRates(
        rows: dollarRows(
            from: "2026-02-02", through: "2026-05-15", rate: "21.000", overrides: ["2026-05-15": "21.300"]))

    private static func days(
        _ holdings: [UsdHolding], through today: String, rates: UsdRates = rates
    ) -> [String: UsdTrendDay] {
        let days = UsdTrend.days(of: holdings, rates: rates, through: civilDate(today))
        return Dictionary(uniqueKeysWithValues: days.map { ($0.day.iso, $0) })
    }

    @Test func dollarsAreHeldFromThePaymentUntilTheLastOfThemIsGone() throws {
        let span = { (holding: UsdHolding) in UsdTrend.heldDays(of: holding) }

        // What is left stays held.
        let kept = try #require(span(Self.holding(1, paidOn: "2026-03-02", received: 100_000)))
        #expect(kept == UsdHeldDays(first: civilDate("2026-03-02"), end: nil))
        #expect(!kept.contains(civilDate("2026-03-01")))
        #expect(kept.contains(civilDate("2026-03-02")))

        // Converted whole in two parts: gone on the day of the last one.
        let converted = try #require(
            span(
                Self.holding(
                    2, paidOn: "2026-03-02", received: 100_000, kept: false,
                    parts: [("2026-05-11", 60_000), ("2026-04-01", 40_000)])))
        #expect(converted == UsdHeldDays(first: civilDate("2026-03-02"), end: civilDate("2026-05-11")))
        #expect(converted.contains(civilDate("2026-05-10")))
        #expect(!converted.contains(civilDate("2026-05-11")))

        // Converted on the day of the payment, or unchecked by hand: never held.
        #expect(
            span(
                Self.holding(
                    3, paidOn: "2026-03-02", received: 100_000, kept: false, parts: [("2026-03-02", 100_000)])) == nil)
        #expect(span(Self.holding(4, paidOn: "2026-03-02", received: 100_000, kept: false)) == nil)
    }

    @Test func theDayOfAPaymentCounts() throws {
        let days = UsdTrend.days(of: Self.example, rates: Self.rates, through: civilDate("2026-05-15"))

        #expect(days.first?.day == civilDate("2026-03-02"))
        #expect(days.last?.day == civilDate("2026-05-15"))
        #expect(days.count == 75)
        let first = try #require(days.first)
        #expect(first.heldMinor == 1_000_000)
        #expect(first.baseHalere == 20_500_000)
        #expect(first.differenceHalere == 500_000)
    }

    @Test func theConvertedDollarsNoLongerCountOnTheDayOfTheirConversion() throws {
        let days = Self.days(Self.example, through: "2026-05-15")

        let before = try #require(days["2026-05-10"])
        #expect(before.heldMinor == 1_500_000)
        #expect(before.baseHalere == 31_000_000)

        let conversion = try #require(days["2026-05-11"])
        #expect(conversion.heldMinor == 300_000)
        #expect(conversion.baseHalere == 6_300_000)
        #expect(conversion.differenceHalere == 0)

        let last = try #require(days["2026-05-15"])
        #expect(last.rate.declaredOn == civilDate("2026-05-15"))
        #expect(last.differenceHalere == 90_000)
    }

    @Test func dollarsUncheckedByHandNeverCount() throws {
        let unchecked = Self.holding(
            3, paidOn: "2026-03-10", received: 700_000, kept: false, parts: [("2026-04-10", 100_000)])
        let days = Self.days([unchecked], through: "2026-05-15")

        #expect(days["2026-03-10"]?.heldMinor == 100_000)
        #expect(days["2026-04-10"]?.heldMinor == 0)
    }

    @Test func holdingsThatNeverHeldDollarsStartNoSeries() {
        let unchecked = Self.holding(1, paidOn: "2026-03-10", received: 700_000, kept: false)
        let convertedAtOnce = Self.holding(
            2, paidOn: "2026-03-10", received: 700_000, kept: false, parts: [("2026-03-10", 700_000)])
        let held = Self.holding(3, paidOn: "2026-04-01", received: 100_000)

        #expect(
            UsdTrend.days(of: [unchecked, convertedAtOnce], rates: Self.rates, through: civilDate("2026-05-15"))
                .isEmpty)
        let days = UsdTrend.days(
            of: [unchecked, convertedAtOnce, held], rates: Self.rates, through: civilDate("2026-05-15"))
        #expect(days.first?.day == civilDate("2026-04-01"))
        #expect(UsdTrend.days(of: [], rates: Self.rates, through: civilDate("2026-05-15")).isEmpty)
    }

    @Test func aDayWithoutDollarsHasNoValues() throws {
        let converted = Self.holding(
            1, paidOn: "2026-03-02", received: 1_000, kept: false, parts: [("2026-03-05", 1_000)])
        let later = Self.holding(2, paidOn: "2026-03-09", received: 1_000)
        let days = Self.days([converted, later], through: "2026-03-10")

        let gap = try #require(days["2026-03-06"])
        #expect(gap.heldMinor == 0)
        #expect(gap.baseHalere == nil)
        #expect(gap.differenceHalere == nil)
        #expect(days["2026-03-09"]?.heldMinor == 1_000)
        #expect(days["2026-03-09"]?.baseHalere == 20_500)
    }

    @Test func aHeldInvoiceWithAnUnknownBaselineLeavesTheDaysWithoutValues() throws {
        // The rates start on 2 February, so the day of the first payment has none for its baseline.
        let unknown = Self.holding(
            1, paidOn: "2026-01-12", received: 1_000, kept: false, parts: [("2026-03-05", 1_000)],
            isProvisional: true)
        let known = Self.holding(2, paidOn: "2026-02-02", received: 1_000)
        let days = Self.days([unknown, known], through: "2026-03-05")

        let before = try #require(days["2026-03-04"])
        #expect(before.heldMinor == 2_000)
        #expect(before.baseHalere == nil)
        #expect(before.differenceHalere == nil)
        #expect(days["2026-03-05"]?.baseHalere == 20_500)
    }

    @Test func theSeriesStartsOnTheDayFromWhichTheRatesAreComplete() throws {
        let held = Self.holding(1, paidOn: "2026-01-12", received: 1_000)
        let days = UsdTrend.days(of: [held], rates: Self.rates, through: civilDate("2026-03-05"))

        #expect(days.first?.day == civilDate("2026-02-02"))
        #expect(days.first?.heldMinor == 1_000)
    }

    @Test func theBaseIsRoundedOncePerInvoiceAndTheDifferenceFromTheWholeAmount() throws {
        // Each of the two cents is worth 20.5 haléře when it came and 21 today.
        let holdings = [
            Self.holding(1, paidOn: "2026-03-02", received: 1),
            Self.holding(2, paidOn: "2026-03-02", received: 1),
        ]
        let day = try #require(Self.days(holdings, through: "2026-03-02")["2026-03-02"])

        #expect(day.baseHalere == 42)
        #expect(day.differenceHalere == 0)
    }

    @Test func threeYearsOverALeapDayAreOneValuePerDayAndQuickToBuild() {
        let rates = UsdRates(rows: dollarRows(from: "2024-02-01", through: "2027-02-28", rate: "21.000"))
        let start = civilDate("2024-02-28")
        // Three hundred payments spread over the whole stretch, a third of them converted, so that looking at every
        // one of them for every day would show in the time.
        let holdings = (0..<300).map { index in
            let paidOn = start.adding(days: index * 3)
            let parts = index.isMultiple(of: 3) ? [(date: paidOn.adding(days: 40).iso, amount: Int64(400))] : []
            return Self.holding(Int64(index + 1), paidOn: paidOn.iso, received: 1_000, parts: parts)
        }

        let clock = ContinuousClock()
        var days: [UsdTrendDay] = []
        let elapsed = clock.measure {
            days = UsdTrend.days(of: holdings, rates: rates, through: civilDate("2027-02-28"))
        }

        #expect(days.count == 1_097)
        #expect(days.contains { $0.day == civilDate("2024-02-29") })
        let stillHeld: Int64 = 300 * 1_000 - 100 * 400
        #expect(days.last?.heldMinor == stillHeld)
        #expect(elapsed < .milliseconds(200), "\(elapsed)")
    }
}
