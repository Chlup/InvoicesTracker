import Foundation
import Observation

// MARK: - What the sheet shows

/// Everything the sheet that records a conversion shows that depends on what is typed and on the data.
nonisolated struct UsdConversionSheetData: Sendable, Equatable {
    /// What the conversion takes from one invoice.
    struct Row: Sendable, Equatable, Identifiable {
        /// The id of the invoice.
        var id: Int64
        var number: String
        var amount: String
        var paidOn: String

        /// What the conversion leaves of the invoice.
        var outcome: String
    }

    /// The conversion against the value of the same dollars when they came.
    struct Difference: Sendable, Equatable {
        var label: String
        var figure: String

        /// The two values the difference is made of, and the rate of the conversion.
        var calculation: String
        var tone: UsdRateTone
    }

    /// Why the amount typed cannot be converted, or nil when it can, and while nothing is typed.
    var error: String?

    /// Whether the error is that the amount is more than is held, which frames the field in red.
    var isOver = false

    /// The button that fills in all that is held on the day, or nil when nothing is.
    var everything: String?

    /// Whether what is typed is an amount that can be converted. The rows, the difference and the rest follow only
    /// then.
    var canSave = false

    /// The invoices the conversion takes from, the oldest payment first.
    var rows: [Row] = []

    /// Nil while it cannot be saved, and while a rate the difference needs is missing.
    var difference: Difference?

    /// What stands in place of the difference when a rate it needs is missing.
    var unavailable: String?

    /// The dollars that stay, in all years.
    var rest = ""
}

/// The texts of the sheet that records a conversion, and how it works out what it shows.
nonisolated enum UsdConversionSheetBuilder {
    static let title = "Zapsat směnu na Kč"
    static let subtitle = "Směněné dolary se odečtou od nejstarších plateb, ze všech let."
    static let dayLabel = "Datum směny"
    static let amountLabel = "Směňuji"
    static let amountPrompt = "0,00"
    static let currency = "USD"
    static let rowsTitle = "Vezme se z faktur"
    static let restLabel = "V USD pak zůstane"
    static let cancelButton = "Zrušit"
    static let saveButton = "Zapsat směnu"
    static let changed = "Zůstatek se mezitím změnil. Zkontrolujte, z čeho se směna vezme."
    static let failed = "Směnu se nepodařilo zapsat."

    /// The amount `text` says, in cents, when it is one that a conversion can have.
    static func amount(_ text: String) -> Int64? {
        AmountParser.minor(text).flatMap { $0 > 0 ? $0 : nil }
    }

    /// What the sheet shows for a conversion of the amount typed in `text` on `day`.
    static func build(
        ledger: UsdLedger, rates: UsdRates, fxStates: [YearFXState], day: CivilDate, today: CivilDate, text: String
    ) -> UsdConversionSheetData {
        let amount = amount(text)
        let draw = ledger.draw(amount ?? 0, on: day)
        var data = UsdConversionSheetData()
        if draw.availableMinor > 0 {
            data.everything = "Všechno (\(UsdBalanceText.usd(draw.availableMinor)))"
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return data }
        guard let amount else {
            data.error =
                AmountParser.minor(text) == nil
                ? "Zadejte částku ve tvaru 9 000 nebo 9 000,50." : "Zadejte částku větší než nula."
            return data
        }
        guard amount <= draw.availableMinor else {
            let onTheDay = "Ke dni \(CzechFormat.date(day))"
            data.isOver = true
            data.error =
                draw.availableMinor > 0
                ? "\(onTheDay) máte v USD jen \(UsdBalanceText.usd(draw.availableMinor))."
                : "\(onTheDay) v USD nic nemáte."
            return data
        }
        data.canSave = true
        data.rows = draw.parts.map { part in
            UsdConversionSheetData.Row(
                id: part.invoiceID, number: part.number, amount: UsdBalanceText.usd(part.amountMinor),
                paidOn: "zaplaceno \(CzechFormat.date(part.paidOn))",
                outcome: part.leftMinor > 0
                    ? "zůstane z ní \(UsdBalanceText.usd(part.leftMinor))" : "nezůstane z ní nic, odškrtne se")
        }
        data.rest = UsdBalanceText.usd(ledger.leftMinor - amount)
        data.difference = difference(
            of: draw, amount: amount, on: day, today: today, ledger: ledger, rates: rates, fxStates: fxStates)
        if data.difference == nil {
            data.unavailable = UsdBalanceText.comparisonUnavailable
        }
        return data
    }

    /// The banner that says what the conversion of `amountMinor` cents, taken as `draw` says, did.
    static func saved(_ amountMinor: Int64, _ draw: UsdDraw) -> String {
        var text = "Směna \(UsdBalanceText.usd(amountMinor)) je zapsaná."
        let whole = draw.parts.filter { $0.leftMinor == 0 }.map(\.number)
        if !whole.isEmpty {
            let start =
                whole.count == 1
                ? "Celá je teď na Kč platba z faktury" : "Celé jsou teď na Kč platby z faktur"
            text += " \(start) \(whole.joined(separator: ", "))."
        }
        for part in draw.parts where part.leftMinor > 0 {
            text += " Z faktury \(part.number) zůstává \(UsdBalanceText.usd(part.leftMinor))."
        }
        return text
    }

    /// The value of the conversion at the rate of its day against the value of the same dollars when they came. Nil
    /// when the rate of the day or the baseline of one of the parts is not known.
    private static func difference(
        of draw: UsdDraw, amount: Int64, on day: CivilDate, today: CivilDate, ledger: UsdLedger, rates: UsdRates,
        fxStates: [YearFXState]
    ) -> UsdConversionSheetData.Difference? {
        let taken = draw.parts.compactMap { part in
            ledger.holdings.first { $0.invoiceID == part.invoiceID }.map { (holding: $0, minor: part.amountMinor) }
        }
        let priced = taken.compactMap { part in
            UsdValuation.baseline(of: part.holding, rates: rates).map {
                (baseline: $0, year: part.holding.paidOn.year, minor: part.minor)
            }
        }
        guard priced.count == draw.parts.count, let rate = rates.rate(on: day) else { return nil }
        let value = UsdValuation.wholeKc(UsdValuation.halere(amount, at: rate.rate))
        let base = UsdValuation.wholeKc(
            priced.reduce(Int64(0)) { $0 + UsdValuation.halere($1.minor, at: $1.baseline.rate) })
        let isApproximate = priced.contains {
            UsdBalanceText.isApproximate($0.baseline, paidIn: $0.year, fxStates: fxStates)
        }
        let words = UsdBaselineWords.of(taken.map(\.holding))
        let declared = rate.declaredOn == day ? "" : " z \(CzechFormat.date(rate.declaredOn))"
        return UsdConversionSheetData.Difference(
            label: "Směna \(day == today ? "dnes" : CzechFormat.date(day)) proti \(words.to)",
            figure: UsdBalanceText.signedKc(value - base),
            calculation: UsdBalanceText.estimate(CzechFormat.wholeKc(value), if: rate.isStandIn)
                + " kurzem ČNB \(UsdBalanceText.rate(rate.rate.perUnit, isApproximate: rate.isStandIn))\(declared), "
                + "\(words.calculation) \(UsdBalanceText.estimate(CzechFormat.wholeKc(base), if: isApproximate))",
            tone: UsdRateTone(differenceKc: value - base))
    }
}

// MARK: - The model

/// The sheet "Zapsat směnu na Kč": the day of the conversion and the dollars converted, and what follows from them
/// (`UsdConversionSheetBuilder`). It starts from the ledger and the rates that the screen has loaded, all years of
/// them, and records exactly what it shows: when the data give something else by the time of the press, nothing is
/// stored, the sheet reads them again, and only the next press records.
///
/// It belongs to the data it was opened on. Once they are replaced or locked, it saves nothing.
@MainActor
@Observable
final class UsdConversionSheetModel: Identifiable {
    nonisolated let id = UUID()

    /// The day the dollars were converted, never after today.
    var day: CivilDate {
        didSet {
            if day > app.today {
                day = app.today
            } else if day != oldValue {
                failure = nil
            }
        }
    }

    /// The dollars converted, as typed.
    var amountText = "" {
        didSet {
            if amountText != oldValue {
                failure = nil
            }
        }
    }

    /// Why the latest press recorded nothing, or nil until it does. A change of the day or of the amount takes it
    /// away: it spoke of what was shown for them then, and other rows stand under it after.
    private(set) var failure: String?

    /// Whether a press is being recorded, or has been: the sheet then records nothing more.
    private(set) var isSaving = false

    private(set) var ledger: UsdLedger
    private(set) var rates: UsdRates
    private(set) var fxStates: [YearFXState]

    private let app: AppModel

    /// The model of the screen over the data the sheet was opened on, which other data replace.
    @ObservationIgnored private weak var screenModel: UsdBalanceModel?

    init(app: AppModel, ledger: UsdLedger, rates: UsdRates, fxStates: [YearFXState]) {
        self.app = app
        self.ledger = ledger
        self.rates = rates
        self.fxStates = fxStates
        day = app.today
        screenModel = app.usdBalanceModel
    }

    /// What the sheet shows.
    var data: UsdConversionSheetData {
        UsdConversionSheetBuilder.build(
            ledger: ledger, rates: rates, fxStates: fxStates, day: day, today: app.today, text: amountText)
    }

    /// What a conversion of the amount typed on the day takes; nothing while the text is no amount.
    var draw: UsdDraw {
        ledger.draw(UsdConversionSheetBuilder.amount(amountText) ?? 0, on: day)
    }

    var rows: [UsdConversionSheetData.Row] {
        data.rows
    }

    var error: String? {
        data.error
    }

    var canSave: Bool {
        data.canSave
    }

    /// Fills in all the dollars held on the day, written so that reading it back gives exactly that amount.
    func useEverything() {
        amountText = CzechFormat.amount(draw.availableMinor)
    }

    /// Records the conversion as it is shown, tells the app of the write and says in the banner what it did. Returns
    /// whether it was recorded, which is when the sheet closes. Nothing happens while another press is being recorded,
    /// when the amount cannot be converted, and when the data were replaced or locked.
    func save() async -> Bool {
        guard !isSaving, canSave, let amount = UsdConversionSheetBuilder.amount(amountText),
            screenModel === app.usdBalanceModel, let database = app.database
        else {
            return false
        }
        isSaving = true
        failure = nil
        let shown = draw
        do {
            let today = app.today
            let recording = try await database.recordUsdConversion(of: amount, on: day, shown: shown, today: today)
            if case .recorded = recording {
                await app.didWrite()
                app.showBanner(UsdConversionSheetBuilder.saved(amount, shown))
                return true
            }
            let source = try await database.usdBalanceSource(selectedYear: nil, today: today)
            ledger = source.ledger
            rates = source.rates
            fxStates = source.fxStates
            failure = UsdConversionSheetBuilder.changed
        } catch {
            AppModel.log("Recording a conversion of dollars", failedWith: error)
            failure = UsdConversionSheetBuilder.failed
        }
        isSaving = false
        return false
    }
}
