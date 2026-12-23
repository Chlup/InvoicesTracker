import Foundation

/// Makes the texts and figures of "Zůstatek v USD". Every figure in whole crowns is rounded from its own haléře, and a
/// difference is that of the two figures as they are shown. A value that needs a rate that is not stored reads "–", and
/// so does everything worked out from it.
nonisolated enum UsdBalanceBuilder {
    /// A holding with the rate its dollars are compared with.
    private struct Priced {
        let holding: UsdHolding
        let baseline: UsdBaseline?

        /// Whether the baseline is a stand-in or preliminary.
        let isApproximate: Bool

        /// What `minor` cents of the payment were worth when they came, in haléře.
        func baseHalere(_ minor: Int64) -> Int64? {
            baseline.map { UsdValuation.halere(minor, at: $0.rate) }
        }
    }

    /// The texts and figures of the screen for the payments of `input.year`, or of all years.
    static func build(_ input: UsdBalanceInput) -> UsdBalanceData {
        let received = input.ledger.holdings.filter { $0.paidOn <= input.today }
        let selected = received.filter { input.year == nil || $0.paidOn.year == input.year }
        let priced = selected.map { price($0, input: input) }
        let held = priced.filter { $0.holding.leftMinor > 0 }
        let left = held.reduce(Int64(0)) { $0 + $1.holding.leftMinor }
        let leftInAll = received.reduce(Int64(0)) { $0 + $1.leftMinor }
        let words = UsdBaselineWords.of(selected.filter { $0.leftMinor > 0 || !$0.parts.isEmpty })
        let conversions = conversions(priced, input: input)
        let comparison = comparison(held, words: words, input: input)
        let differences = conversions.map(\.differenceKc)
        let totalDifference = differences.contains(nil) ? nil : differences.compactMap(\.self).reduce(0, +)

        return UsdBalanceData(
            state: left == 0 && conversions.isEmpty ? empty(year: input.year, leftInAll: leftInAll) : .content,
            figureLabel: input.year.map { "Zůstává v USD z plateb roku \($0)" } ?? "Zůstává v USD",
            figure: UsdBalanceText.usd(left),
            sentence: sentence(held, of: selected, year: input.year, leftInAll: leftInAll),
            canConvert: leftInAll > 0,
            words: words,
            comparison: comparison,
            comparisonUnavailable: !held.isEmpty && comparison == nil ? UsdBalanceText.comparisonUnavailable : nil,
            invoicesTitle: CzechCount.counted(
                held.count, one: "faktura", few: "faktury", many: "faktur", separator: CzechFormat.noBreakSpace)
                + " s penězi v USD",
            invoiceColumns: [
                "Číslo", "Odběratel", "Zaplaceno", "Zůstává v USD", words.rateColumn, words.crownColumn,
                "V Kč dnes", UsdBalanceText.differenceLabel,
            ],
            invoices: held.map { invoiceRow($0, today: input.rates.latest) },
            conversionsTitle: CzechCount.counted(
                conversions.count, one: "směna", few: "směny", many: "směn", separator: CzechFormat.noBreakSpace)
                + " na Kč",
            conversionColumns: [
                "Datum", "Směněno", "Kurz ČNB", "V Kč ten den", words.crownColumn, UsdBalanceText.differenceLabel,
                "Z faktur",
            ],
            conversions: conversions.map(\.row),
            conversionTotal: UsdBalanceText.usd(conversions.reduce(Int64(0)) { $0 + $1.amountMinor }),
            conversionDifference: signed(totalDifference),
            conversionDifferenceTone: UsdRateTone(differenceKc: totalDifference),
            note: note(words),
            chart: UsdTrendChartBuilder.build(
                holdings: selected, rates: input.rates, fxStates: input.fxStates, words: words, today: input.today))
    }

    /// `holding` with its baseline and whether that is only approximate.
    private static func price(_ holding: UsdHolding, input: UsdBalanceInput) -> Priced {
        let baseline = UsdValuation.baseline(of: holding, rates: input.rates)
        let isApproximate = baseline.map {
            UsdBalanceText.isApproximate($0, paidIn: holding.paidOn.year, fxStates: input.fxStates)
        }
        return Priced(holding: holding, baseline: baseline, isApproximate: isApproximate ?? false)
    }

    // MARK: The card

    /// The card for a selection with nothing to show, which says where to mark the dollars and, for a year, how many
    /// there are in all.
    private static func empty(year: Int?, leftInAll: Int64) -> UsdBalanceData.State {
        let title = year.map { "Z plateb roku \($0) v USD nic není" } ?? "V USD zatím nic není"
        let inAll = year != nil && leftInAll > 0 ? inAllYears(leftInAll) + " " : ""
        return .empty(
            title: title,
            text: inAll
                + "Když necháváte peníze z faktury v dolarech, zaškrtněte v jejím detailu Zůstává v USD. Tady pak "
                + "uvidíte, kolik jich máte a jestli je kurz lepší než v den, kdy přišly.")
    }

    /// The sentence that names the dollars held from the payments of all years.
    private static func inAllYears(_ minor: Int64) -> String {
        "Ze všech let dohromady máte \(UsdBalanceText.usd(minor))."
    }

    /// Where the dollars held are from: the one invoice, or how many invoices and between which days, and how many of
    /// them are partly converted. When the `selected` payments hold none, what became of them (`nothingLeft`). With a
    /// year selected it also names the dollars of all years when they differ.
    private static func sentence(_ held: [Priced], of selected: [UsdHolding], year: Int?, leftInAll: Int64) -> String {
        let holdings = held.map(\.holding)
        var text: String
        if let first = holdings.first, let last = holdings.last {
            let partly = holdings.filter { $0.convertedMinor > 0 }.count
            if holdings.count == 1 {
                text =
                    "Z faktury \(first.number) zaplacené \(CzechFormat.date(first.paidOn))"
                    + (partly > 0 ? ", která je zčásti směněná na Kč." : ".")
            } else {
                let counted = CzechCount.counted(
                    holdings.count, one: "faktura zaplacená", few: "faktury zaplacené", many: "faktur zaplacených",
                    separator: CzechFormat.noBreakSpace)
                text = "\(counted) od \(CzechFormat.date(first.paidOn)) do \(CzechFormat.date(last.paidOn))."
                if partly > 0 {
                    text +=
                        " "
                        + CzechCount.noun(
                            for: partly, one: "Jedna z nich je zčásti směněná na Kč.",
                            few: "Zčásti směněné na Kč jsou z nich \(partly).",
                            many: "Zčásti směněných na Kč je z nich \(partly).")
                }
            }
        } else {
            text = nothingLeft(selected, year: year)
        }
        let left = holdings.reduce(Int64(0)) { $0 + $1.leftMinor }
        if year != nil && leftInAll != left {
            text += " " + inAllYears(leftInAll)
        }
        return text
    }

    /// Why the `selected` payments hold no dollars. They are all converted only when every one that a conversion took
    /// from was taken whole. Otherwise the person unchecked the rest of some of them by hand, and that was never
    /// converted.
    private static func nothingLeft(_ selected: [UsdHolding], year: Int?) -> String {
        if selected.allSatisfy({ $0.parts.isEmpty || $0.isWhollyConverted }) {
            let from = year.map { " z plateb roku \($0)" } ?? ""
            return "Všechno, co jste\(from) v dolarech nechali, už je směněné na Kč."
        }
        let start = year.map { "Z plateb roku \($0) v dolarech" } ?? "V dolarech"
        return start + " nic nezůstává. Co se nesměnilo na Kč, má v detailu faktury odškrtnuté Zůstává v USD."
    }

    /// Today's value of the dollars held against their value when they came. Nil when none are held, when no rate is
    /// stored at all, or when the baseline of one of the invoices that hold them is not known.
    private static func comparison(
        _ held: [Priced], words: UsdBaselineWords, input: UsdBalanceInput
    ) -> UsdBalanceData.Comparison? {
        let parts = held.compactMap { priced in
            priced.baseline.map { (leftMinor: priced.holding.leftMinor, rate: $0.rate) }
        }
        guard !held.isEmpty, parts.count == held.count, let today = input.rates.latest else { return nil }
        let left = parts.reduce(Int64(0)) { $0 + $1.leftMinor }
        let now = UsdValuation.wholeKc(UsdValuation.halere(left, at: today.rate))
        let base = UsdValuation.wholeKc(parts.reduce(Int64(0)) { $0 + UsdValuation.halere($1.leftMinor, at: $1.rate) })
        let difference = now - base
        let average = parts.reduce(Decimal(0)) { $0 + Decimal($1.leftMinor) * $1.rate.perUnit } / Decimal(left)
        let isApproximate = held.contains(where: \.isApproximate)
        let perDollar = DecimalMath.rounded(today.rate.perUnit - average, scale: 3, .plain)

        return UsdBalanceData.Comparison(
            heading: "Směna dnes proti " + words.to,
            pill: UsdBalanceText.pill(UsdRateTone(differenceKc: difference), words: words),
            pillTone: UsdRateTone(differenceKc: difference).pillTone,
            rows: [
                UsdBalanceData.Line(
                    sign: "", label: "Směna dnes",
                    note: "kurz ČNB z \(CzechFormat.date(today.declaredOn)): "
                        + perDollarRate(UsdBalanceText.rate(today.rate.perUnit)),
                    value: CzechFormat.wholeKc(now)),
                UsdBalanceData.Line(
                    sign: "−", label: words.valueLabel,
                    note: baseNote(held, average: average, isApproximate: isApproximate, rates: input.rates),
                    value: UsdBalanceText.estimate(CzechFormat.wholeKc(base), if: isApproximate)),
            ],
            differenceLabel: UsdBalanceText.differenceLabel,
            difference: UsdBalanceText.signedKc(difference),
            percent: percent(difference, of: base),
            note: (perDollar > 0 ? "+" : "") + CzechFormat.rate(perDollar) + CzechFormat.noBreakSpace
                + "Kč na každý dolar",
            tone: UsdRateTone(differenceKc: difference))
    }

    /// The rate or rates behind the value of the dollars held when they came: the uniform rate of the one year, or the
    /// average over the dollars held, or the ČNB rate of the one payment with the day it was declared.
    private static func baseNote(
        _ held: [Priced], average: Decimal, isApproximate: Bool, rates: UsdRates
    ) -> String {
        let averaged = perDollarRate(UsdBalanceText.rate(average, isApproximate: isApproximate))
        let words = UsdBaselineWords.of(held.map(\.holding))
        if words == .mixed {
            return "kurzem zvoleným pro rok platby, průměrně " + averaged
        }
        if words == .uniform {
            let years = Set(held.map(\.holding.paidOn.year))
            guard years.count == 1, let year = years.first, let baseline = held.first?.baseline else {
                return "jednotné kurzy let, průměrně " + averaged
            }
            let name = (isApproximate ? "předběžný " : "") + "jednotný kurz \(year)"
            let sign = isApproximate ? " ≈" + CzechFormat.noBreakSpace : " = "
            return name + sign + perDollarRate(UsdBalanceText.rate(baseline.rate.perUnit, isUniform: true))
        }
        guard held.count == 1, let holding = held.first?.holding, let day = declarationDay(of: holding, rates: rates)
        else {
            return "kurzy ČNB ke dni přijetí, průměrně " + averaged
        }
        return "kurz ČNB z \(CzechFormat.date(day)): " + averaged
    }

    /// The day the ČNB declared the baseline of a payment converted daily.
    private static func declarationDay(of holding: UsdHolding, rates: UsdRates) -> CivilDate? {
        if !holding.isProvisional, let stored = holding.rate {
            return stored.declaredOn
        }
        return rates.rate(on: holding.paidOn)?.declaredOn
    }

    /// A written rate with its unit: "21,300 Kč/USD".
    private static func perDollarRate(_ rate: String) -> String {
        rate + CzechFormat.noBreakSpace + "Kč/USD"
    }

    /// The difference as a share of the value when the money came, such as "+1,4 %", or "" when that value is nothing.
    private static func percent(_ difference: Int64, of base: Int64) -> String {
        guard base != 0 else { return "" }
        let share = DecimalMath.rounded(Decimal(difference) / Decimal(base), scale: 3, .plain)
        return (share > 0 ? "+" : "") + CzechFormat.percent(share)
    }

    // MARK: The tables

    /// The row of an invoice with dollars left, valued at the rate of its payment and at today's.
    private static func invoiceRow(_ priced: Priced, today: UsdDayRate?) -> UsdBalanceData.InvoiceRow {
        let holding = priced.holding
        let base = priced.baseHalere(holding.leftMinor).map(UsdValuation.wholeKc)
        let now = today.map { UsdValuation.wholeKc(UsdValuation.halere(holding.leftMinor, at: $0.rate)) }
        let difference = base.flatMap { base in now.map { $0 - base } }
        let left = UsdBalanceText.usd(holding.leftMinor)
        let shownDifference = signed(difference)
        return UsdBalanceData.InvoiceRow(
            id: holding.invoiceID,
            issueYear: holding.issueDate.year,
            number: holding.number,
            clientName: holding.clientName,
            paidOn: CzechFormat.date(holding.paidOn),
            partOf: holding.convertedMinor > 0 ? partOf(holding.receivedMinor) : nil,
            left: left,
            rate: priced.baseline.map {
                UsdBalanceText.rate($0.rate.perUnit, isUniform: $0.isUniform, isApproximate: priced.isApproximate)
            } ?? UsdBalanceText.missing,
            base: crowns(base, isApproximate: priced.isApproximate),
            today: crowns(now, isApproximate: false),
            difference: shownDifference,
            tone: UsdRateTone(differenceKc: difference),
            accessibilityLabel: "Otevřít fakturu \(holding.number), v USD zůstává \(left), "
                + "rozdíl \(shownDifference)")
    }

    /// A row of the conversions with the figures the totals are summed from.
    private struct Conversion {
        let row: UsdBalanceData.ConversionRow
        let amountMinor: Int64
        let differenceKc: Int64?
    }

    /// The conversions that took from the payments of the selection, newest first, each with only what it took from
    /// them.
    private static func conversions(_ priced: [Priced], input: UsdBalanceInput) -> [Conversion] {
        let selected = Dictionary(uniqueKeysWithValues: priced.map { ($0.holding.invoiceID, $0) })
        return input.ledger.conversions.compactMap { conversion in
            let parts = conversion.parts.compactMap { part in
                selected[part.invoiceID].map { (priced: $0, amountMinor: part.amountMinor) }
            }
            guard !parts.isEmpty else { return nil }
            let amount = parts.reduce(Int64(0)) { $0 + $1.amountMinor }
            let rate = input.rates.rate(on: conversion.date)
            let value = rate.map { UsdValuation.wholeKc(UsdValuation.halere(amount, at: $0.rate)) }
            let baseParts = parts.compactMap { $0.priced.baseHalere($0.amountMinor) }
            let base = baseParts.count == parts.count ? UsdValuation.wholeKc(baseParts.reduce(0, +)) : nil
            let difference = value.flatMap { value in base.map { value - $0 } }
            let date = CzechFormat.date(conversion.date)
            let isStandIn = rate?.isStandIn ?? false
            let row = UsdBalanceData.ConversionRow(
                id: conversion.id,
                date: date,
                partOf: amount < conversion.amountMinor ? partOf(conversion.amountMinor) : nil,
                amount: UsdBalanceText.usd(amount),
                rate: rate.map { UsdBalanceText.rate($0.rate.perUnit, isApproximate: isStandIn) }
                    ?? UsdBalanceText.missing,
                value: crowns(value, isApproximate: isStandIn),
                base: crowns(base, isApproximate: parts.contains { $0.priced.isApproximate }),
                difference: signed(difference),
                tone: UsdRateTone(differenceKc: difference),
                from: parts.map(\.priced.holding.number).joined(separator: ", "),
                removeAccessibilityLabel: "Odebrat směnu z " + date)
            return Conversion(row: row, amountMinor: amount, differenceKc: difference)
        }
    }

    /// "z 5 000,00 ·" before a figure that is only a part of `minor` cents.
    private static func partOf(_ minor: Int64) -> String {
        "z \(CzechFormat.amount(minor)) ·"
    }

    /// A value in whole crowns as a cell shows it, or "–" when it is not known.
    private static func crowns(_ kc: Int64?, isApproximate: Bool) -> String {
        kc.map { UsdBalanceText.estimate(CzechFormat.wholeKc($0), if: isApproximate) } ?? UsdBalanceText.missing
    }

    /// A difference with its sign, or "–" when it is not known.
    private static func signed(_ difference: Int64?) -> String {
        difference.map(UsdBalanceText.signedKc) ?? UsdBalanceText.missing
    }

    /// The note under the screen, which says what the balance is and what the rates are compared with.
    private static func note(_ words: UsdBaselineWords) -> String {
        let compared =
            words == .daily
            ? "Porovnává se s kurzem ČNB ke dni přijetí. "
            : "Porovnává se s kurzem, kterým se počítá příjem z platby – přepnete ho nahoře v liště. "
        return "Zůstatek je součet zaplacených faktur, které mají v detailu zaškrtnuté Zůstává v USD, bez toho, co "
            + "jste směnili. Směna se odečítá od nejstarší platby; celá směněná faktura se sama odškrtne. "
            + compared + "Banka mění svým kurzem, proto vyjde trochu jinak. Příjem ani odvody směna nemění."
    }
}
