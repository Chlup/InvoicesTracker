import Foundation
import Testing
@testable import InvoicesTracker

/// The texts and figures of "Zůstatek v USD", on invented payments, conversions and rates. The worked example is two
/// payments of 10 000 and 5 000 dollars at 20,500 and 21,000, a conversion of 12 000 dollars at 21,400, and today's
/// rate 21,300.
struct UsdBalanceBuilderTests {
    private static let today = civilDate("2026-05-29")

    private static func holding(
        _ id: Int64, number: String, paidOn: String, issuedOn: String? = nil, received: Int64,
        rate: String? = "20.500", conversion: PaymentConversion = .cnbDaily, kept: Bool = true,
        parts: [(id: Int64, date: String, amount: Int64)] = [], isProvisional: Bool = false
    ) -> UsdHolding {
        UsdHolding(
            invoiceID: id, number: number, numberDigits: "\(id)", clientName: "Alfa Systems",
            issueDate: civilDate(issuedOn ?? paidOn), paidOn: civilDate(paidOn), receivedMinor: received,
            conversion: conversion,
            rate: rate.map {
                StoredRate(
                    rate: ExchangeRate(currency: .usd, amount: 1, rate: decimal($0)), declaredOn: civilDate(paidOn))
            },
            isProvisional: isProvisional, isKept: kept,
            parts: parts.map {
                UsdConversionPart(conversionID: $0.id, date: civilDate($0.date), amountMinor: $0.amount)
            })
    }

    /// A is converted whole and B partly on 11 May.
    private static let example = [
        holding(
            1, number: "A", paidOn: "2026-03-02", received: 1_000_000, kept: false,
            parts: [(7, "2026-05-11", 1_000_000)]),
        holding(
            2, number: "B", paidOn: "2026-04-01", received: 500_000, rate: "21.000",
            parts: [(7, "2026-05-11", 200_000)]),
    ]

    private static func rates(today: String = "21.300", through last: String = "2026-05-29") -> UsdRates {
        UsdRates(
            rows: dollarRows(
                from: "2025-11-03", through: last, rate: "21.000",
                overrides: ["2026-05-11": "21.400", last: today]))
    }

    private static func fxState(_ year: Int, computed: Bool) -> YearFXState {
        let uniform = UniformRate(
            year: year, currency: .usd, amount: 1, rate: decimal("22.00"), instruction: "",
            origin: computed ? .computed : .manual, computedMonths: computed ? 4 : nil)
        return YearFXState(
            year: year, chosen: .uniform, rates: [uniform], paidCurrencies: [.usd], today: today)
    }

    private static func build(
        _ holdings: [UsdHolding], year: Int? = nil, rates: UsdRates = rates(), fxStates: [YearFXState] = []
    ) -> UsdBalanceData {
        UsdBalanceBuilder.build(
            UsdBalanceInput(
                ledger: UsdLedger(holdings: holdings), rates: rates, fxStates: fxStates, year: year, today: today))
    }

    private static func nbsp(_ text: String) -> String {
        text.replacingOccurrences(of: "_", with: "\u{00A0}")
    }

    // MARK: The worked example

    @Test func theCardShowsTheDollarsHeldAndWhatTodayMakesOfThem() throws {
        let data = Self.build(Self.example)

        #expect(data.state == .content)
        #expect(data.figureLabel == "Zůstává v USD")
        #expect(data.figure == Self.nbsp("3_000,00_USD"))
        #expect(data.canConvert)
        #expect(data.comparisonUnavailable == nil)
        let comparison = try #require(data.comparison)
        #expect(comparison.heading == "Směna dnes proti dni přijetí")
        #expect(comparison.pill == "Kurz je výš než při přijetí")
        #expect(comparison.pillTone == .paid)
        #expect(comparison.tone == .better)
        #expect(
            comparison.rows == [
                UsdBalanceData.Line(
                    sign: "", label: "Směna dnes",
                    note: Self.nbsp("kurz ČNB z 29._5._2026: 21,300_Kč/USD"), value: Self.nbsp("63_900_Kč")),
                UsdBalanceData.Line(
                    sign: "−", label: "Hodnota při přijetí",
                    note: Self.nbsp("kurz ČNB z 1._4._2026: 21,000_Kč/USD"), value: Self.nbsp("63_000_Kč")),
            ])
        #expect(comparison.differenceLabel == "Rozdíl")
        #expect(comparison.difference == Self.nbsp("+900_Kč"))
        #expect(comparison.percent == Self.nbsp("+1,4_%"))
        #expect(comparison.note == Self.nbsp("+0,300_Kč na každý dolar"))
    }

    @Test func theInvoicesWithDollarsAreListedWithWhatIsLeftOfThem() throws {
        let data = Self.build(Self.example)

        #expect(data.invoicesTitle == Self.nbsp("1_faktura s penězi v USD"))
        #expect(
            data.invoices == [
                UsdBalanceData.InvoiceRow(
                    id: 2, issueYear: 2026, number: "B", clientName: "Alfa Systems", paidOn: Self.nbsp("1._4._2026"),
                    partOf: Self.nbsp("z 5_000,00 ·"), left: Self.nbsp("3_000,00_USD"), rate: "21,000",
                    base: Self.nbsp("63_000_Kč"), today: Self.nbsp("63_900_Kč"),
                    difference: Self.nbsp("+900_Kč"), tone: .better,
                    accessibilityLabel: Self.nbsp("Otevřít fakturu B, v USD zůstává 3_000,00_USD, rozdíl +900_Kč"))
            ])
        #expect(
            data.invoiceColumns == [
                "Číslo", "Odběratel", "Zaplaceno", "Zůstává v USD", "Kurz při přijetí", "V Kč při přijetí",
                "V Kč dnes", "Rozdíl",
            ])
    }

    @Test func theConversionsAreListedWithTheRateOfTheirDay() {
        let data = Self.build(Self.example)

        #expect(data.conversionsTitle == Self.nbsp("1_směna na Kč"))
        #expect(
            data.conversions == [
                UsdBalanceData.ConversionRow(
                    id: 7, date: Self.nbsp("11._5._2026"), partOf: nil, amount: Self.nbsp("12_000,00_USD"),
                    rate: "21,400", value: Self.nbsp("256_800_Kč"), base: Self.nbsp("247_000_Kč"),
                    difference: Self.nbsp("+9_800_Kč"), tone: .better, from: "A, B",
                    removeAccessibilityLabel: Self.nbsp("Odebrat směnu z 11._5._2026"))
            ])
        #expect(data.conversionTotal == Self.nbsp("12_000,00_USD"))
        #expect(data.conversionDifference == Self.nbsp("+9_800_Kč"))
        #expect(data.conversionDifferenceTone == .better)
        #expect(
            data.conversionColumns == [
                "Datum", "Směněno", "Kurz ČNB", "V Kč ten den", "V Kč při přijetí", "Rozdíl", "Z faktur",
            ])
        #expect(
            data.note
                == "Zůstatek je součet zaplacených faktur, které mají v detailu zaškrtnuté Zůstává v USD, bez toho, "
                + "co jste směnili. Směna se odečítá od nejstarší platby; celá směněná faktura se sama odškrtne. "
                + "Porovnává se s kurzem ČNB ke dni přijetí. Banka mění svým kurzem, proto vyjde trochu jinak. "
                + "Příjem ani odvody směna nemění.")
    }

    // MARK: Rates

    @Test func aLowerRateIsOrangeWithAMinusSign() throws {
        let comparison = try #require(Self.build(Self.example, rates: Self.rates(today: "20.700")).comparison)

        #expect(comparison.pill == "Kurz je níž než při přijetí")
        #expect(comparison.pillTone == .review)
        #expect(comparison.tone == .worse)
        #expect(comparison.difference == Self.nbsp("−900_Kč"))
        #expect(comparison.percent == Self.nbsp("−1,4_%"))
        #expect(comparison.note == Self.nbsp("−0,300_Kč na každý dolar"))
    }

    @Test func theSameRateIsNeutral() throws {
        let comparison = try #require(Self.build(Self.example, rates: Self.rates(today: "21.000")).comparison)

        #expect(comparison.pill == "Kurz je stejný")
        #expect(comparison.pillTone == .neutral)
        #expect(comparison.tone == .same)
        #expect(comparison.difference == Self.nbsp("0_Kč"))
        #expect(comparison.percent == Self.nbsp("0,0_%"))
        #expect(comparison.note == Self.nbsp("0,000_Kč na každý dolar"))
    }

    @Test func aDifferenceThatRoundsToNoCrownsIsNotGreen() throws {
        // A cent held, at 0,30 Kč more per dollar, is 0,3 haléře more.
        let one = Self.holding(1, number: "A", paidOn: "2026-04-01", received: 1, rate: "21.000")
        let comparison = try #require(Self.build([one]).comparison)

        #expect(comparison.tone == .same)
        #expect(comparison.pillTone == .neutral)
    }

    @Test func aPaymentAtTheUniformRateOfOneYearNamesIt() throws {
        let one = Self.holding(
            1, number: "A", paidOn: "2026-03-02", received: 100_000, rate: "22.00", conversion: .uniform)
        let data = Self.build([one], fxStates: [Self.fxState(2026, computed: false)])

        let comparison = try #require(data.comparison)
        #expect(comparison.heading == "Směna dnes proti jednotnému kurzu")
        #expect(comparison.pill == "Kurz je níž než jednotný")
        #expect(comparison.rows[1].label == "Hodnota jednotným kurzem")
        #expect(comparison.rows[1].note == Self.nbsp("jednotný kurz 2026 = 22,00_Kč/USD"))
        #expect(comparison.rows[1].value == Self.nbsp("22_000_Kč"))
        #expect(data.invoices.first?.rate == "22,00")
        #expect(data.invoiceColumns[4...5] == ["Jednotný kurz", "V Kč jednotným"])
        #expect(data.note.contains("Porovnává se s kurzem, kterým se počítá příjem z platby"))
    }

    @Test func aPreliminaryUniformRateIsMarkedAsAnEstimate() throws {
        let one = Self.holding(
            1, number: "A", paidOn: "2026-03-02", received: 100_000, rate: "22.00", conversion: .uniform,
            parts: [(7, "2026-05-11", 50_000)])
        let data = Self.build([one], fxStates: [Self.fxState(2026, computed: true)])

        let comparison = try #require(data.comparison)
        #expect(comparison.rows[1].note == Self.nbsp("předběžný jednotný kurz 2026 ≈_22,00_Kč/USD"))
        #expect(comparison.rows[1].value == Self.nbsp("≈_11_000_Kč"))
        #expect(comparison.rows[0].value == Self.nbsp("10_650_Kč"))
        #expect(comparison.difference == Self.nbsp("−350_Kč"))
        let row = try #require(data.invoices.first)
        #expect(row.rate == Self.nbsp("≈_22,00"))
        #expect(row.base == Self.nbsp("≈_11_000_Kč"))
        let conversion = try #require(data.conversions.first)
        #expect(conversion.rate == "21,400")
        #expect(conversion.value == Self.nbsp("10_700_Kč"))
        #expect(conversion.base == Self.nbsp("≈_11_000_Kč"))
        #expect(conversion.difference == Self.nbsp("−300_Kč"))
    }

    @Test func uniformRatesOfTwoYearsAreAveraged() throws {
        let holdings = [
            Self.holding(
                1, number: "A", paidOn: "2025-12-01", received: 100_000, rate: "23.00", conversion: .uniform),
            Self.holding(
                2, number: "B", paidOn: "2026-03-02", received: 300_000, rate: "22.00", conversion: .uniform),
        ]
        let data = Self.build(holdings, fxStates: [Self.fxState(2026, computed: false)])

        #expect(
            data.comparison?.rows[1].note == Self.nbsp("jednotné kurzy let, průměrně 22,250_Kč/USD"))
    }

    @Test func dailyAndUniformPaymentsTogetherAreComparedWithTheRateOfTheIncome() throws {
        let holdings = [
            Self.holding(
                1, number: "A", paidOn: "2025-12-01", received: 100_000, rate: "23.00", conversion: .uniform,
                kept: false, parts: [(7, "2026-05-11", 100_000)]),
            Self.holding(2, number: "B", paidOn: "2026-04-01", received: 100_000, rate: "21.000"),
        ]
        let data = Self.build(holdings)

        let comparison = try #require(data.comparison)
        #expect(comparison.heading == "Směna dnes proti kurzu příjmu")
        #expect(comparison.pill == "Kurz je výš než kurz příjmu")
        #expect(comparison.rows[1].label == "Hodnota jako příjem")
        // Only the daily payment holds dollars, so its rate is the one named.
        #expect(comparison.rows[1].note == Self.nbsp("kurz ČNB z 1._4._2026: 21,000_Kč/USD"))
        #expect(data.words == UsdBaselineWords.mixed)
        #expect(data.invoiceColumns[4...5] == ["Kurz příjmu", "V Kč jako příjem"])
    }

    @Test func dailyAndUniformDollarsHeldAreAveragedByTheRateOfEachYear() {
        let holdings = [
            Self.holding(
                1, number: "A", paidOn: "2025-12-01", received: 100_000, rate: "23.00", conversion: .uniform),
            Self.holding(2, number: "B", paidOn: "2026-04-01", received: 300_000, rate: "21.000"),
        ]

        #expect(
            Self.build(holdings).comparison?.rows[1].note
                == Self.nbsp("kurzem zvoleným pro rok platby, průměrně 21,500_Kč/USD"))
    }

    @Test func severalDailyPaymentsAreAveraged() {
        let holdings = [
            Self.holding(1, number: "A", paidOn: "2026-03-02", received: 100_000, rate: "20.500"),
            Self.holding(2, number: "B", paidOn: "2026-04-01", received: 100_000, rate: "21.000"),
        ]

        #expect(
            Self.build(holdings).comparison?.rows[1].note
                == Self.nbsp("kurzy ČNB ke dni přijetí, průměrně 20,750_Kč/USD"))
    }

    @Test func aStandInRateIsMarkedAsAnEstimate() throws {
        // The ČNB has declared nothing after 29 May, so a payment of that evening waits for its rate.
        let waiting = Self.holding(
            1, number: "A", paidOn: "2026-05-29", received: 100_000, rate: "20.000",
            parts: [(7, "2026-05-29", 40_000)], isProvisional: true)
        let data = Self.build([waiting], rates: Self.rates(today: "21.000", through: "2026-05-28"))

        let comparison = try #require(data.comparison)
        #expect(comparison.rows[0].note == Self.nbsp("kurz ČNB z 28._5._2026: 21,000_Kč/USD"))
        #expect(comparison.rows[0].value == Self.nbsp("12_600_Kč"))
        #expect(comparison.rows[1].note == Self.nbsp("kurz ČNB z 28._5._2026: ≈_21,000_Kč/USD"))
        #expect(comparison.rows[1].value == Self.nbsp("≈_12_600_Kč"))
        #expect(comparison.difference == Self.nbsp("0_Kč"))
        #expect(data.invoices.first?.rate == Self.nbsp("≈_21,000"))
        let conversion = try #require(data.conversions.first)
        #expect(conversion.rate == Self.nbsp("≈_21,000"))
        #expect(conversion.value == Self.nbsp("≈_8_400_Kč"))
        #expect(conversion.base == Self.nbsp("≈_8_400_Kč"))
    }

    @Test func aMissingBaselineLeavesTheComparisonOutAndItsCellsAsDashes() throws {
        // The rates start in November 2025.
        let holdings = [
            Self.holding(
                1, number: "A", paidOn: "2025-03-03", received: 100_000, rate: "20.000",
                parts: [(7, "2026-05-11", 40_000)], isProvisional: true),
            Self.holding(2, number: "B", paidOn: "2026-04-01", received: 100_000, rate: "21.000"),
        ]
        let data = Self.build(holdings)

        #expect(data.comparison == nil)
        #expect(data.comparisonUnavailable == "Porovnání se ukáže, až se stáhnou kurzy ČNB.")
        #expect(data.figure == Self.nbsp("1_600,00_USD"))
        let first = try #require(data.invoices.first)
        #expect(first.rate == "–")
        #expect(first.base == "–")
        #expect(first.today == Self.nbsp("12_780_Kč"))
        #expect(first.difference == "–")
        #expect(first.tone == .same)
        let conversion = try #require(data.conversions.first)
        #expect(conversion.value == Self.nbsp("8_560_Kč"))
        #expect(conversion.base == "–")
        #expect(conversion.difference == "–")
        #expect(data.conversionDifference == "–")
        #expect(data.conversionDifferenceTone == .same)
    }

    @Test func withoutAnyRateTheValuesAreDashes() throws {
        let data = Self.build(Self.example, rates: UsdRates(rows: []))

        #expect(data.comparison == nil)
        #expect(data.comparisonUnavailable != nil)
        #expect(data.invoices.first?.today == "–")
        let conversion = try #require(data.conversions.first)
        #expect(conversion.rate == "–")
        #expect(conversion.value == "–")
    }

    // MARK: A year

    @Test func aYearShowsOnlyThePaymentsOfThatYear() throws {
        let holdings = [
            Self.holding(
                1, number: "C", paidOn: "2025-12-01", received: 1_200_000, rate: "20.000",
                parts: [(6, "2026-02-10", 50_000), (7, "2026-05-11", 1_000_000)]),
            Self.holding(
                2, number: "B", paidOn: "2026-04-01", issuedOn: "2025-12-20", received: 500_000, rate: "21.000",
                parts: [(7, "2026-05-11", 200_000)]),
        ]
        let data = Self.build(holdings, year: 2026)

        #expect(data.figureLabel == "Zůstává v USD z plateb roku 2026")
        #expect(data.figure == Self.nbsp("3_000,00_USD"))
        #expect(
            data.sentence
                == Self.nbsp(
                    "Z faktury B zaplacené 1._4._2026, která je zčásti směněná na Kč. "
                        + "Ze všech let dohromady máte 4_500,00_USD."))
        #expect(data.invoices.map(\.number) == ["B"])
        #expect(data.invoices.first?.issueYear == 2025)
        #expect(data.conversions.map(\.id) == [7])
        let conversion = try #require(data.conversions.first)
        #expect(conversion.amount == Self.nbsp("2_000,00_USD"))
        #expect(conversion.partOf == Self.nbsp("z 12_000,00 ·"))
        #expect(conversion.from == "B")
        #expect(conversion.base == Self.nbsp("42_000_Kč"))
        #expect(data.conversionTotal == Self.nbsp("2_000,00_USD"))
    }

    @Test func allYearsListTheConversionsNewestFirst() {
        let holdings = [
            Self.holding(
                1, number: "C", paidOn: "2025-12-01", received: 1_200_000, rate: "20.000",
                parts: [(6, "2026-02-10", 50_000), (7, "2026-05-11", 1_000_000)])
        ]
        let data = Self.build(holdings)

        #expect(data.conversions.map(\.id) == [7, 6])
        #expect(data.conversionsTitle == Self.nbsp("2_směny na Kč"))
    }

    // MARK: The sentence and the counts

    private static func held(_ count: Int) -> [UsdHolding] {
        (1...count).map {
            holding(Int64($0), number: "F\($0)", paidOn: "2026-03-0\($0 + 1)", received: 100_000)
        }
    }

    @Test(arguments: [
        (2, "2_faktury zaplacené od 2._3._2026 do 3._3._2026.", "2_faktury s penězi v USD"),
        (5, "5_faktur zaplacených od 2._3._2026 do 6._3._2026.", "5_faktur s penězi v USD"),
    ])
    func severalInvoicesAreCounted(count: Int, sentence: String, title: String) {
        let data = Self.build(Self.held(count))

        #expect(data.sentence == Self.nbsp(sentence))
        #expect(data.invoicesTitle == Self.nbsp(title))
    }

    @Test func oneWholeInvoiceIsNamed() {
        #expect(Self.build(Self.held(1)).sentence == Self.nbsp("Z faktury F1 zaplacené 2._3._2026."))
    }

    @Test func thePartlyConvertedInvoicesAreCounted() {
        let partly = { (id: Int64) in
            Self.holding(
                id, number: "P\(id)", paidOn: "2026-03-1\(id)", received: 100_000,
                parts: [(7, "2026-05-11", 10_000)])
        }

        #expect(Self.build([partly(0), Self.held(1)[0]]).sentence.hasSuffix(" Jedna z nich je zčásti směněná na Kč."))
        #expect(Self.build([partly(0), partly(1)]).sentence.hasSuffix(" Zčásti směněné na Kč jsou z nich 2."))
    }

    @Test func fivePartlyConvertedInvoicesTakeTheFormForMany() {
        let holdings = (1...5).map {
            Self.holding(
                Int64($0), number: "P\($0)", paidOn: "2026-03-0\($0 + 1)", received: 100_000,
                parts: [(7, "2026-05-11", 10_000)])
        }

        #expect(Self.build(holdings).sentence.hasSuffix(Self.nbsp(" Zčásti směněných na Kč je z nich 5.")))
        #expect(
            Self.build(Array(holdings.prefix(3))).sentence
                .hasSuffix(Self.nbsp(" Zčásti směněné na Kč jsou z nich 3.")))
    }

    @Test func fiveConversionsAreCounted() {
        let one = Self.holding(
            1, number: "A", paidOn: "2026-03-02", received: 100_000,
            parts: (1...5).map { (Int64($0), "2026-05-0\($0 + 3)", 1_000) })

        #expect(Self.build([one]).conversionsTitle == Self.nbsp("5_směn na Kč"))
    }

    // MARK: Nothing held

    private static let emptyText =
        "Když necháváte peníze z faktury v dolarech, zaškrtněte v jejím detailu Zůstává v USD. Tady pak uvidíte, "
        + "kolik jich máte a jestli je kurz lepší než v den, kdy přišly."

    @Test func nothingMarkedAndNothingConvertedSaysWhereToMarkIt() {
        let unmarked = Self.holding(1, number: "A", paidOn: "2026-03-02", received: 100_000, kept: false)
        let data = Self.build([unmarked])

        #expect(data.state == .empty(title: "V USD zatím nic není", text: Self.emptyText))
        #expect(!data.canConvert)
        #expect(data.comparison == nil)
        #expect(data.comparisonUnavailable == nil)
        #expect(data.invoices.isEmpty)
        #expect(data.conversions.isEmpty)
    }

    @Test func aYearWithNothingSaysHowMuchThereIsInAll() {
        let data = Self.build(Self.example, year: 2025)

        #expect(
            data.state
                == .empty(
                    title: "Z plateb roku 2025 v USD nic není",
                    text: Self.nbsp("Ze všech let dohromady máte 3_000,00_USD. ") + Self.emptyText))
        #expect(data.canConvert)
    }

    @Test func aPaymentDatedAfterTodayDoesNotCountYet() {
        let later = Self.holding(1, number: "A", paidOn: "2026-06-05", received: 100_000)

        #expect(Self.build([later]).state == .empty(title: "V USD zatím nic není", text: Self.emptyText))
    }

    @Test func everythingConvertedKeepsItsConversions() {
        let one = Self.holding(
            1, number: "A", paidOn: "2026-03-02", received: 100_000, kept: false,
            parts: [(7, "2026-05-11", 100_000)])
        let data = Self.build([one])

        #expect(data.state == .content)
        #expect(data.figure == Self.nbsp("0,00_USD"))
        #expect(data.sentence == "Všechno, co jste v dolarech nechali, už je směněné na Kč.")
        #expect(!data.canConvert)
        #expect(data.comparison == nil)
        #expect(data.comparisonUnavailable == nil)
        #expect(data.invoices.isEmpty)
        #expect(data.conversions.count == 1)
        #expect(
            Self.build([one], year: 2026).sentence
                == "Všechno, co jste z plateb roku 2026 v dolarech nechali, už je směněné na Kč.")
    }

    @Test func dollarsUncheckedAfterAPartialConversionAreNotCalledConverted() {
        let holdings = [
            Self.holding(
                1, number: "A", paidOn: "2026-03-02", received: 100_000, kept: false,
                parts: [(7, "2026-05-11", 100_000)]),
            Self.holding(
                2, number: "B", paidOn: "2026-04-01", received: 100_000, kept: false,
                parts: [(7, "2026-05-11", 40_000)]),
        ]
        let rest = "Co se nesměnilo na Kč, má v detailu faktury odškrtnuté Zůstává v USD."

        #expect(Self.build(holdings).sentence == "V dolarech nic nezůstává. " + rest)
        #expect(
            Self.build(holdings, year: 2026).sentence == "Z plateb roku 2026 v dolarech nic nezůstává. " + rest)
    }

    @Test func aYearWithDollarsUncheckedStillSaysHowMuchThereIsInAll() {
        let holdings = [
            Self.holding(
                1, number: "A", paidOn: "2026-03-02", received: 100_000, kept: false,
                parts: [(7, "2026-05-11", 40_000)]),
            Self.holding(2, number: "C", paidOn: "2025-12-01", received: 100_000),
        ]

        #expect(
            Self.build(holdings, year: 2026).sentence
                == Self.nbsp(
                    "Z plateb roku 2026 v dolarech nic nezůstává. Co se nesměnilo na Kč, má v detailu faktury "
                        + "odškrtnuté Zůstává v USD. Ze všech let dohromady máte 1_000,00_USD."))
    }

    // MARK: The tone of a difference

    @Test func theToneAndThePillFollowTheDifferenceInWholeCrowns() {
        #expect(UsdRateTone(differenceKc: 1) == .better)
        #expect(UsdRateTone(differenceKc: -1) == .worse)
        #expect(UsdRateTone(differenceKc: 0) == .same)
        #expect(UsdRateTone(differenceKc: nil) == .same)
        #expect([UsdRateTone.better, .worse, .same].map(\.pillTone) == [.paid, .review, .neutral])
        #expect(UsdBalanceText.pill(.better, words: .daily) == "Kurz je výš než při přijetí")
        #expect(UsdBalanceText.pill(.worse, words: .uniform) == "Kurz je níž než jednotný")
        #expect(UsdBalanceText.pill(.same, words: .mixed) == "Kurz je stejný")
    }

    // MARK: The header

    @Test func theHeaderSaysWhatTheSelectionCovers() {
        #expect(
            UsdBalanceText.header(year: nil)
                == ScreenHeader(
                    title: "Zůstatek v USD",
                    subtitle: "Všechny roky · kolik z přijatých plateb máte v dolarech a jestli je kurz lepší než "
                        + "v den, kdy přišly"))
        #expect(
            UsdBalanceText.header(year: 2026).subtitle
                == "Platby přijaté v roce 2026 · kolik z nich máte v dolarech a jestli je kurz lepší než v den, "
                + "kdy přišly")
    }
}
