import Foundation

/// The words for the rate the dollars are compared with, which is the rate their income is counted by: the ČNB rate of
/// the day the money came, the uniform rate of its year, or both when the payments differ.
nonisolated struct UsdBaselineWords: Sendable, Hashable {
    /// What today's rate is compared with, after "proti".
    var to: String

    /// What today's rate is higher or lower than, after "než".
    var than: String

    /// The column of the rate of a payment.
    var rateColumn: String

    /// The column of the value in crowns at that rate.
    var crownColumn: String

    /// The line of the calculation that takes that value away.
    var valueLabel: String

    /// What stands before that value in the sentence that works out a conversion: "při přijetí 247 000 Kč".
    var calculation: String

    /// The short name of the average of the rates, for the box of a day in the chart.
    var average: String

    /// The same in full, for the legend of the chart.
    var averageLong: String

    /// Every payment is converted at the ČNB rate of its day.
    static let daily = UsdBaselineWords(
        to: "dni přijetí", than: "při přijetí", rateColumn: "Kurz při přijetí", crownColumn: "V Kč při přijetí",
        valueLabel: "Hodnota při přijetí", calculation: "při přijetí", average: "Průměr při přijetí",
        averageLong: "Průměrný kurz při přijetí")

    /// Every payment is converted at a uniform rate.
    static let uniform = UsdBaselineWords(
        to: "jednotnému kurzu", than: "jednotný", rateColumn: "Jednotný kurz", crownColumn: "V Kč jednotným",
        valueLabel: "Hodnota jednotným kurzem", calculation: "jednotným kurzem", average: "Jednotný kurz",
        averageLong: "Jednotný kurz, kterým se počítá příjem")

    /// Some payments are converted at the rate of their day and others at a uniform rate.
    static let mixed = UsdBaselineWords(
        to: "kurzu příjmu", than: "kurz příjmu", rateColumn: "Kurz příjmu", crownColumn: "V Kč jako příjem",
        valueLabel: "Hodnota jako příjem", calculation: "jako příjem", average: "Průměr příjmu",
        averageLong: "Průměrný kurz, kterým se počítá příjem")

    /// The words for the payments of `holdings`, by how each was converted. Without any they are those of the daily
    /// rate.
    static func of(_ holdings: [UsdHolding]) -> UsdBaselineWords {
        guard holdings.contains(where: { $0.conversion == .uniform }) else { return .daily }
        return holdings.allSatisfy { $0.conversion == .uniform } ? .uniform : .mixed
    }
}

/// The texts of "Zůstatek v USD" that do not depend on its data, and how it writes its amounts, rates and differences.
nonisolated enum UsdBalanceText {
    /// What stands for a value that cannot be worked out because a rate is missing.
    static let missing = "–"

    static let title = "Zůstatek v USD"
    static let loadFailure = "Zůstatek v USD se nepodařilo načíst."
    static let comparisonUnavailable = "Porovnání se ukáže, až se stáhnou kurzy ČNB."
    static let differenceLabel = "Rozdíl"
    static let invoicesHint = "od nejstarší – v tomhle pořadí se z nich směňuje"
    static let conversionTotalLabel = "Směněno celkem"
    static let conversionDifferenceLabel = "Rozdíl celkem"
    static let convertButton = "Zapsat směnu na Kč…"
    static let openInvoicesButton = "Otevřít Faktury"
    static let removeButton = "Odebrat…"

    /// The name of the card of the chart.
    static let chartName = "Vývoj kurzu"

    /// The name of the choice of what the chart shows, and its two choices.
    static let chartModeName = "Co graf ukazuje"
    static let chartDifferenceTitle = "Rozdíl v Kč"
    static let chartRateTitle = "Kurz USD"

    /// The name of the element that steps through the days of the chart.
    static let chartDayName = "Den v grafu"

    /// The first choice of the year menu of the screen.
    static let allYears = "Vše"

    /// What VoiceOver reads for the year menu of the screen with `year` chosen, or all years for nil.
    static func yearMenuName(_ year: Int?) -> String {
        year.map { "Rok \($0)" } ?? "Rok: všechny"
    }

    /// The names VoiceOver reads for the parts of the screen.
    static let resultName = "Kolik zůstává v USD"
    static let emptyName = "Zůstatek v USD je prázdný"
    static let invoicesName = "Faktury s penězi v USD"
    static let invoicesSummaryName = "Souhrn"
    static let conversionsName = "Směny na Kč"
    static let conversionsSummaryName = "Souhrn směn"

    /// The title of the screen and the line under it, which says whose payments `year` covers: all of them for nil.
    static func header(year: Int?) -> ScreenHeader {
        let covered =
            year.map { "Platby přijaté v roce \($0) · kolik z nich máte" }
            ?? "Všechny roky · kolik z přijatých plateb máte"
        return ScreenHeader(
            title: title, subtitle: covered + " v dolarech a jestli je kurz lepší než v den, kdy přišly")
    }

    /// What the pill says of a rate against the one when the money came.
    static func pill(_ tone: UsdRateTone, words: UsdBaselineWords) -> String {
        switch tone {
        case .better: "Kurz je výš než " + words.than
        case .worse: "Kurz je níž než " + words.than
        case .same: "Kurz je stejný"
        }
    }

    /// An amount of cents: "9 000,00 USD".
    static func usd(_ minor: Int64) -> String {
        CzechFormat.money(Money(minor: minor, currency: .usd))
    }

    /// A difference in whole crowns with its sign: "+900 Kč", "−900 Kč" and "0 Kč".
    static func signedKc(_ kc: Int64) -> String {
        (kc > 0 ? "+" : "") + CzechFormat.wholeKc(kc)
    }

    /// `text` with "≈" before it when what it says rests on a stand-in or a preliminary rate.
    static func estimate(_ text: String, if isApproximate: Bool) -> String {
        isApproximate ? "≈" + CzechFormat.noBreakSpace + text : text
    }

    /// A rate in crowns for one dollar: "21,400", with two decimals for a uniform rate, and "≈ 21,400" for one that is
    /// a stand-in or preliminary.
    static func rate(_ perDollar: Decimal, isUniform: Bool = false, isApproximate: Bool = false) -> String {
        estimate(CzechFormat.rate(perDollar, fractionDigits: isUniform ? 2 : 3), if: isApproximate)
    }

    /// Whether `baseline` of a payment received in `year` is only approximate: it stands in for a rate that is not
    /// declared yet, or it is a uniform rate the app computed (`YearFXState.usesComputedRate`).
    static func isApproximate(_ baseline: UsdBaseline, paidIn year: Int, fxStates: [YearFXState]) -> Bool {
        baseline.isStandIn
            || (baseline.isUniform && fxStates.contains { $0.year == year && $0.usesComputedRate })
    }
}

nonisolated extension ExchangeRate {
    /// The crowns for one unit of the currency, whatever number of units the rate is quoted for.
    var perUnit: Decimal {
        rate / Decimal(amount)
    }
}
