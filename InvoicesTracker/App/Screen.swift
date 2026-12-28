import Foundation

/// A screen of the window: an item of the sidebar.
nonisolated enum Screen: String, CaseIterable, Hashable, Sendable {
    case overview
    case invoices
    case advances
    case computation
    case prediction
    case clients
    case usdBalance
    case hours
    case simulator
    case budget
    case settings
    case importer

    /// The name of the screen in the sidebar.
    var title: String {
        switch self {
        case .overview: "Přehled"
        case .invoices: "Faktury"
        case .advances: "Zálohy a odpočty"
        case .computation: "Výpočet"
        case .prediction: "Odhad odvodů"
        case .clients: "Odběratelé"
        case .usdBalance: UsdBalanceText.title
        case .hours: "Hodiny"
        case .simulator: "Simulátor"
        case .budget: "Rozpočet"
        case .settings: "Nastavení"
        case .importer: "Import"
        }
    }

    /// Whether the screen shows the green banner of its actions itself, under its tabs, rather than the window above
    /// it: Nastavení, whose banner belongs to a tab.
    var showsItsOwnBanner: Bool {
        self == .settings
    }

    /// Whether the screen shows its numbers converted at the uniform rate of the year, so that the notice that the rate
    /// is preliminary (`PreliminaryRateNotice`) stands under the banner of the window on it: Přehled, Faktury, Zálohy
    /// a odpočty, Výpočet, Odhad odvodů and Rozpočet. This is about the one notice of the year shown: Zůstatek v USD
    /// shows several years at once, and the window gives it a notice for each of them that converts at a computed rate.
    /// Hodiny has none: its only converted amount is already marked "≈", and the rate capsule says "předběžný".
    var showsPreliminaryRateNotice: Bool {
        switch self {
        case .overview, .invoices, .advances, .computation, .prediction, .budget: true
        case .clients, .usdBalance, .hours, .simulator, .settings, .importer: false
        }
    }

    /// The title and the line under it at the top of the screen, when it shows `year` with the reporting cutoff `asOf`
    /// and the year converts its income in other currencies by `incomeFX` (`YearFXState.effective`), which Faktury
    /// names. `today` is the day Odhad odvodů makes its estimate as of: it names it, whatever `asOf` is. The money
    /// of the current year is received up to `today` even though the cutoff reaches the end of the month, so the lines
    /// that name the day of the income name `min(asOf, today)` there. The title is the name of the screen in the
    /// sidebar (`title`), except that of Import, which reads Import faktur. `computedRate` says that the uniform rate
    /// of the year is one the app computed (`YearFXState.usesComputedRate`), which Faktury then names preliminary.
    /// `usdYear` is the year Zůstatek v USD has chosen for itself, or nil for all years; `year` does not apply there.
    func header(
        year: Int, asOf: CivilDate, today: CivilDate, incomeFX: IncomeFXMethod, computedRate: Bool = false,
        usdYear: Int? = nil
    ) -> ScreenHeader {
        let ofYear = "Rok \(year) · "
        let received = asOf.year == today.year ? min(asOf, today) : asOf
        switch self {
        case .overview:
            return ScreenHeader(
                title: "Přehled", subtitle: ofYear + "příjmy od 1.\u{00A0}1. do " + CzechFormat.date(received))
        case .invoices:
            let uniform = computedRate ? "předběžným jednotným kurzem" : "jednotným kurzem"
            let conversion =
                incomeFX == .uniform ? uniform : "kurzem ČNB ke dni platby, nezaplacené ke dni vystavení"
            return ScreenHeader(title: "Faktury", subtitle: ofYear + "částky bez DPH, v Kč " + conversion)
        case .advances:
            return ScreenHeader(
                title: "Zálohy a odpočty", subtitle: ofYear + "zálohy po měsících, odpočty a slevy na dani")
        case .computation:
            return ScreenHeader(
                title: "Výpočet",
                subtitle: ofYear + "k " + CzechFormat.date(received) + " · " + Self.rulesText(year: year))
        case .prediction:
            // A year is over for the prediction from its last day on: then nothing is estimated any more.
            let isOver = PredictionInput.isClosed(year: year, today: today)
            let line =
                isOver
                ? "skutečnost za celý rok"
                : "odhad příjmů a odvodů za celý rok z faktur do " + CzechFormat.date(today)
            return ScreenHeader(title: "Odhad odvodů", subtitle: ofYear + line)
        case .clients:
            return ScreenHeader(title: "Odběratelé", subtitle: "Výchozí údaje a šablony pro nové faktury")
        case .usdBalance:
            return UsdBalanceText.header(year: usdYear)
        case .hours:
            return ScreenHeader(
                title: "Hodiny", subtitle: "Kolik hodin jste v měsíci odpracovali a kolik za ně fakturovat")
        case .simulator:
            return ScreenHeader(title: "Simulátor", subtitle: "Kolik zaplatíte na odvodech při zvoleném příjmu")
        case .budget:
            return ScreenHeader(
                title: "Rozpočet",
                subtitle: ofYear + "jak rozdělit čistý příjem na náklady, útratu, úspory a investice")
        case .settings:
            return ScreenHeader(title: "Nastavení", subtitle: "Aplikace, moje údaje, zabezpečení a rok \(year)")
        case .importer:
            return ScreenHeader(
                title: "Import faktur",
                subtitle: "Exporty CSV a ISDOC z Fakturoidu · obvykle jen jednou, při přechodu do aplikace")
        }
    }

    /// "verze 2026.1 · ověřeno 20. 10. 2026": the rules `year` is computed with — its own, or those of the nearest year
    /// that has rules — and when they were checked. Výpočet and Nastavení › Rok name them so.
    static func rulesText(year: Int) -> String {
        let rules = TaxRules.forYear(year).rules
        return "verze \(rules.year).1 · " + rules.verification
    }
}

/// The title of a screen and the line under it, at the top of the window.
nonisolated struct ScreenHeader: Hashable, Sendable {
    var title: String
    var subtitle: String
}
