// MARK: - Output

/// What the section "Zůstává v USD" of the detail of an invoice shows.
nonisolated struct UsdFlagDetail: Sendable, Hashable {
    /// One conversion that took from the invoice.
    struct Conversion: Sendable, Hashable, Identifiable {
        /// The id of the conversion.
        var id: Int64

        /// "10. 6. 2026".
        var date: String

        /// What it took from the invoice: "4 000,00 USD".
        var amount: String
    }

    /// What was converted of the payment.
    struct Converted: Sendable, Hashable {
        /// "Směněno 10. 6. 2026" for one conversion, "Směněno na Kč" for more.
        var heading: String

        /// What all of them took.
        var total: String

        /// The conversions, when there is more than one; one is named by the heading.
        var rows: [Conversion]

        /// The share of the payment that stays in the balance, from 0 to 1, which the bar draws.
        var leftShare: Double
    }

    /// Today's value of the dollars left against their value when they came.
    struct Difference: Sendable, Hashable {
        /// "Směna dnes proti dni přijetí", or against the uniform rate of the year.
        var label: String

        /// "+900 Kč", or "–" when a rate is missing.
        var value: String
        var tone: UsdRateTone
    }

    /// Whether the box is checked: the invoice is marked and has dollars left to convert.
    var isChecked: Bool

    /// Whether the box can be pressed, which it cannot once the whole payment was converted.
    var isEnabled: Bool

    /// The dollars of the invoice in the balance, when there are any.
    var left: String?
    var converted: Converted?

    /// There with `left`.
    var difference: Difference?

    /// What the box does or why it cannot, under the rest.
    var hint: String?
}

// MARK: - Builder

/// Turns the dollars of one invoice into the texts of its detail, and says what becomes of them when the invoice loses
/// its payment or the payment gets a later day. What is said to be lost is what the check after a save and a deletion
/// does (`UsdBalanceCheck`).
nonisolated enum UsdFlagBuilder {
    /// The section of the detail for `holding`. `rates` are those from the day of its payment through today: the newest
    /// declared one values the dollars today.
    static func build(_ holding: UsdHolding, rates: UsdRates) -> UsdFlagDetail {
        let left = holding.leftMinor
        let isFull = holding.isWhollyConverted
        let hint: String?
        if isFull {
            hint = "Celou platbu jste směnili na Kč. Zpátky ji vrátíte odebráním směny v Zůstatku v USD."
        } else if holding.isKept {
            hint = nil
        } else if holding.convertedMinor > 0 {
            hint = "Zbylých \(UsdBalanceText.usd(holding.remainderMinor)) se do Zůstatku v USD nepočítá."
        } else {
            hint = "Zaškrtněte, když peníze z faktury necháváte v dolarech. Započítají se do Zůstatku v USD."
        }
        return UsdFlagDetail(
            isChecked: holding.isKept && !isFull, isEnabled: !isFull,
            left: left > 0 ? UsdBalanceText.usd(left) : nil, converted: converted(of: holding),
            difference: left > 0 ? difference(of: holding, rates: rates) : nil, hint: hint)
    }

    /// What deleting the invoice of `holding`, or taking its payment away, does to its dollars: what leaves the balance
    /// and what leaves the recorded conversions, each said only where it applies. Nil when neither does.
    static func lossLine(of holding: UsdHolding?) -> String? {
        guard let holding else { return nil }
        var sentences: [String] = []
        if holding.leftMinor > 0 {
            sentences.append("Zůstatek v USD klesne o \(UsdBalanceText.usd(holding.leftMinor)).")
        }
        if holding.convertedMinor > 0 {
            sentences.append(
                "Směny na Kč se zmenší o \(UsdBalanceText.usd(holding.convertedMinor)), které se vzaly z této faktury.")
        }
        return sentences.isEmpty ? nil : sentences.joined(separator: " ")
    }

    /// What moving the payment of `holding` to `paidOn` does: the conversions dated before that day are taken from the
    /// invoice, as dollars cannot be converted before they came. The dollars return to the balance only when the
    /// invoice is marked after the save, which it is when it is marked now or was converted whole. Nil when no
    /// conversion is dated before the day.
    static func dayNote(of holding: UsdHolding?, paidOn: CivilDate) -> String? {
        guard let holding else { return nil }
        let earlier = holding.parts.filter { $0.date < paidOn }
        guard !earlier.isEmpty else { return nil }
        let days = Set(earlier.map(\.date)).sorted().map { CzechFormat.date($0) }
        let list =
            days.count > 1
            ? days.dropLast().joined(separator: ", ") + " a " + days[days.count - 1]
            : days[0]
        var note =
            earlier.count > 1
            ? "Směny z \(list) byly dřív než nový den platby. Odeberou se z této faktury"
            : "Směna z \(list) byla dřív než nový den platby. Odebere se z této faktury"
        if holding.isKept || holding.isWhollyConverted {
            note += " a dolary se vrátí do zůstatku"
        }
        return note + "."
    }

    /// What the conversions took from the invoice, or nil when none did.
    private static func converted(of holding: UsdHolding) -> UsdFlagDetail.Converted? {
        guard holding.convertedMinor > 0 else { return nil }
        let heading: String
        var rows: [UsdFlagDetail.Conversion] = []
        if let only = holding.parts.first, holding.parts.count == 1 {
            heading = "Směněno \(CzechFormat.date(only.date))"
        } else {
            heading = "Směněno na Kč"
            rows = holding.parts.map {
                UsdFlagDetail.Conversion(
                    id: $0.conversionID, date: CzechFormat.date($0.date), amount: UsdBalanceText.usd($0.amountMinor))
            }
        }
        return UsdFlagDetail.Converted(
            heading: heading, total: UsdBalanceText.usd(holding.convertedMinor), rows: rows,
            leftShare: Double(holding.leftMinor) / Double(holding.receivedMinor))
    }

    /// Today's value of the dollars left against their value at the rate their income is counted by, each rounded to
    /// whole crowns first, as Zůstatek v USD does.
    private static func difference(of holding: UsdHolding, rates: UsdRates) -> UsdFlagDetail.Difference {
        let kc: Int64?
        if let baseline = UsdValuation.baseline(of: holding, rates: rates), let today = rates.latest {
            kc =
                UsdValuation.wholeKc(UsdValuation.halere(holding.leftMinor, at: today.rate))
                - UsdValuation.wholeKc(UsdValuation.halere(holding.leftMinor, at: baseline.rate))
        } else {
            kc = nil
        }
        let against =
            holding.conversion == .uniform ? "jednotnému kurzu \(holding.paidOn.year)" : "dni přijetí"
        return UsdFlagDetail.Difference(
            label: "Směna dnes proti " + against,
            value: kc.map(UsdBalanceText.signedKc) ?? UsdBalanceText.missing, tone: UsdRateTone(differenceKc: kc))
    }
}
