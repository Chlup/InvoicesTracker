import Foundation

/// Makes the chart "Vývoj kurzu": one value for each day of `UsdTrend.days`, with the lines, the areas, the scale, the
/// labels, the marks of the payments and conversions and the words of both its modes. The lines are worked out here, so
/// that the view only scales them to its plot.
nonisolated enum UsdTrendChartBuilder {
    /// The least span of the scale of the difference, in haléře: 1 000 Kč.
    private static let minimumDifferenceSpan: Double = 100_000

    /// The least span of the scale of the rate, in thousandths of a crown: 0,200 Kč.
    private static let minimumRateSpan: Double = 200

    /// Under this step of the scale of the difference, in haléře, its labels are whole crowns: 1 000 Kč. Thousands with
    /// one decimal would round such a step away.
    private static let thousandsStep: Double = 100_000

    /// From this step of the scale of the rate, in thousandths of a crown, its labels need two decimals only.
    private static let twoDecimalStep: Double = 100

    /// The most months named under the plot.
    private static let monthLimit = 10

    /// The places, from the first day to today, between which a month is named, so that its name does not run into
    /// those of the two ends.
    private static let monthRange = 0.09...0.94

    /// A day with what was worked out for it, before it has a place in the plot.
    private struct Day {
        let trend: UsdTrendDay
        let rate: Decimal
        let average: Decimal?
        let isAverageUniform: Bool
        let isAverageApproximate: Bool
        let differenceKc: Int64?
        let events: [UsdTrendEvent]
    }

    /// What an invoice that holds dollars adds to the figures of a day.
    private struct HeldInvoice {
        /// The rate its dollars came at, nil when it is not known.
        let rate: Decimal?
        let isApproximate: Bool
    }

    /// A scale of equal round steps from `low` to `high`.
    private struct Scale {
        let low: Double
        let high: Double
        let step: Double

        /// The scale that holds `values`: its span is at least `minimumSpan`, its step is 1, 2, 2,5 or 5 times a power
        /// of ten and about a quarter of the span, and it has at least two steps.
        init(_ values: [Double], minimumSpan: Double) {
            let lowest = values.min() ?? 0
            let highest = values.max() ?? 0
            let raw = max(highest - lowest, minimumSpan) / 4
            let power = pow(10, floor(log10(raw)))
            let step = [1, 2, 2.5, 5].map { $0 * power }.first { $0 >= raw - 1e-9 } ?? 10 * power
            let low = floor(lowest / step + 1e-9) * step
            let high = ceil(highest / step - 1e-9) * step
            self.low = low
            self.high = max(high, low + 2 * step)
            self.step = step
        }

        /// The place of `value` from the top of the scale (0) to its bottom (1).
        func y(_ value: Double) -> Double {
            (high - value) / (high - low)
        }

        /// The values of the lines, from the bottom one.
        var values: [Double] {
            (0...Int(((high - low) / step).rounded())).map { low + Double($0) * step }
        }
    }

    /// A point of a line with what it is compared with, both in the units of the plot.
    private struct Pair {
        let x: Double
        let main: Double
        let reference: Double
    }

    /// The chart of the dollars of `holdings`, compared as `words` say. Nil when there is no day to draw: no dollars
    /// were ever held, or today has no rate.
    static func build(
        holdings: [UsdHolding], rates: UsdRates, fxStates: [YearFXState], words: UsdBaselineWords, today: CivilDate
    ) -> UsdTrendChartData? {
        let trend = UsdTrend.days(of: holdings, rates: rates, through: today)
        guard let first = trend.first?.day else { return nil }
        let days = figures(of: trend, holdings: holdings, rates: rates, fxStates: fxStates, words: words)

        let differences = days.map { $0.trend.differenceHalere.map(Double.init) }
        let dayRates = days.map { thousandths($0.rate) }
        let averages = days.map { $0.average.map(thousandths) }
        let differenceScale = Scale(differences.compactMap(\.self) + [0], minimumSpan: minimumDifferenceSpan)
        let rateScale = Scale(dayRates + averages.compactMap(\.self), minimumSpan: minimumRateSpan)

        let x = { (index: Int) in days.count > 1 ? Double(index) / Double(days.count - 1) : 1 }
        let values = days.indices.map { index in
            let day = days[index]
            return UsdTrendDayValues(
                day: day.trend.day, rate: day.rate, isStandIn: day.trend.rate.isStandIn,
                heldMinor: day.trend.heldMinor, average: day.average, isAverageUniform: day.isAverageUniform,
                isAverageApproximate: day.isAverageApproximate, differenceKc: day.differenceKc,
                differencePoint: differences[index].map {
                    UsdTrendPoint(x: x(index), y: differenceScale.y($0))
                },
                ratePoint: UsdTrendPoint(x: x(index), y: rateScale.y(dayRates[index])), events: day.events)
        }

        let zero = differenceScale.y(0)
        let differenceRuns = runs(
            values.indices.map { index in
                values[index].differencePoint.map { Pair(x: $0.x, main: $0.y, reference: zero) }
            })
        let rateRuns = runs(
            values.indices.map { index in
                averages[index].map {
                    Pair(x: x(index), main: values[index].ratePoint.y, reference: rateScale.y($0))
                }
            })
        let hasConversion = values.contains { $0.events.contains(where: \.isConversion) }

        return UsdTrendChartData(
            difference: UsdTrendSeries(
                heading: "O kolik Kč víc nebo míň by dolary, které jste ten den měli, daly proti " + words.to,
                description: "Rozdíl proti \(words.to) od \(CzechFormat.date(first)) do dneška, dnes "
                    + (values.last.map(differenceText) ?? ""),
                line: UsdTrendShape(runs: differenceRuns.map { $0.map { UsdTrendPoint(x: $0.x, y: $0.main) } }),
                reference: UsdTrendShape(runs: []),
                above: areas(differenceRuns, isAbove: true),
                below: areas(differenceRuns, isAbove: false),
                axis: differenceScale.values.map {
                    UsdTrendAxisValue(
                        y: differenceScale.y($0), label: differenceLabel($0, step: differenceScale.step),
                        isZero: abs($0) < 0.5)
                },
                markers: markers(values) { value in
                    // Without dollars there is no difference, so the mark of a conversion stands on the line of zero.
                    value.differencePoint
                        ?? (value.heldMinor == 0 && value.events.contains(where: \.isConversion)
                            ? UsdTrendPoint(x: value.ratePoint.x, y: zero) : nil)
                },
                legend: legend(words, hasConversion: hasConversion, lines: [])),
            rate: UsdTrendSeries(
                heading: "Kurz ČNB za 1 USD proti kurzu, kterým se počítá příjem z dolarů, které jste ten den měli",
                description: rateDescription(from: first, last: values.last, words: words),
                line: UsdTrendShape(runs: [values.map(\.ratePoint)]),
                reference: UsdTrendShape(runs: rateRuns.map { $0.map { UsdTrendPoint(x: $0.x, y: $0.reference) } }),
                above: areas(rateRuns, isAbove: true),
                below: areas(rateRuns, isAbove: false),
                axis: rateScale.values.map {
                    UsdTrendAxisValue(y: rateScale.y($0), label: rateLabel($0, step: rateScale.step), isZero: false)
                },
                markers: markers(values) { $0.ratePoint },
                legend: legend(
                    words, hasConversion: hasConversion,
                    lines: [
                        UsdTrendLegendItem(symbol: .line, text: "Kurz ČNB"),
                        UsdTrendLegendItem(symbol: .reference, text: words.averageLong),
                    ])),
            months: months(values),
            days: values,
            words: words,
            missingRatesLine: missingRatesLine(holdings, start: first, today: today))
    }

    // MARK: The days

    /// The figures of each day of `trend` that are not its place: the average rate, what it rests on, the difference in
    /// whole crowns and what happened.
    private static func figures(
        of trend: [UsdTrendDay], holdings: [UsdHolding], rates: UsdRates, fxStates: [YearFXState],
        words: UsdBaselineWords
    ) -> [Day] {
        // What changes on a day: the invoices that start or stop holding dollars then.
        var changes: [CivilDate: [(invoice: HeldInvoice, count: Int)]] = [:]
        for holding in holdings {
            guard let held = UsdTrend.heldDays(of: holding) else { continue }
            let baseline = UsdValuation.baseline(of: holding, rates: rates)
            let isApproximate = baseline.map {
                UsdBalanceText.isApproximate($0, paidIn: holding.paidOn.year, fxStates: fxStates)
            }
            let invoice = HeldInvoice(rate: baseline?.rate.perUnit, isApproximate: isApproximate ?? false)
            changes[held.first, default: []].append((invoice, 1))
            if let end = held.end {
                changes[end, default: []].append((invoice, -1))
            }
        }
        let events = events(of: holdings)

        // The invoices held on the day the walk is at: how many are approximate, and how many came at each rate.
        var approximate = 0
        var heldAt: [Decimal?: Int] = [:]
        let apply = { (day: CivilDate) in
            for (invoice, count) in changes[day] ?? [] {
                approximate += invoice.isApproximate ? count : 0
                let held = heldAt[invoice.rate, default: 0] + count
                heldAt[invoice.rate] = held == 0 ? nil : held
            }
        }
        // The chart can start after the first payments, when rates are missing before it.
        if let first = trend.first?.day {
            changes.keys.filter { $0 < first }.sorted().forEach(apply)
        }

        return trend.map { day in
            apply(day.day)
            let average = day.baseHalere.map { Decimal($0) / Decimal(day.heldMinor) }
            // One uniform rate is written as such, with two decimals. An average over several is not a uniform rate.
            let isUniform = words == .uniform && heldAt.count == 1
            // The difference of the two values in whole crowns, as the card of the screen works it out.
            let difference = day.differenceHalere.flatMap { difference in
                day.baseHalere.map { UsdValuation.wholeKc($0 + difference) - UsdValuation.wholeKc($0) }
            }
            return Day(
                trend: day, rate: day.rate.rate.perUnit, average: average, isAverageUniform: isUniform,
                isAverageApproximate: approximate > 0, differenceKc: difference, events: events[day.day] ?? [])
        }
    }

    /// What happened on each day: the payments that ever held dollars, oldest first, and after them what was converted
    /// that day, in one sum.
    private static func events(of holdings: [UsdHolding]) -> [CivilDate: [UsdTrendEvent]] {
        var events: [CivilDate: [UsdTrendEvent]] = [:]
        for holding in holdings where UsdTrend.receivedAndHeld(holding) > 0 {
            events[holding.paidOn, default: []].append(
                UsdTrendEvent(
                    isConversion: false, text: "Přišla platba \(holding.number)",
                    amount: UsdBalanceText.usd(holding.receivedMinor)))
        }
        var converted: [CivilDate: Int64] = [:]
        for part in holdings.flatMap(\.parts) {
            converted[part.date, default: 0] += part.amountMinor
        }
        for (day, amount) in converted {
            events[day, default: []].append(
                UsdTrendEvent(isConversion: true, text: "Směna na Kč", amount: UsdBalanceText.usd(amount)))
        }
        return events
    }

    // MARK: Lines and areas

    /// The runs of the days that have a point, which a day without one parts.
    private static func runs(_ pairs: [Pair?]) -> [[Pair]] {
        pairs.split(whereSeparator: { $0 == nil }).map { $0.compactMap(\.self) }
    }

    /// The outlines between each run and what it is compared with, on the upper side of that or on the lower one. Where
    /// the line crosses, a point is put at the crossing, so that the areas of the two sides never overlap. The upper
    /// side is the smaller `y`.
    private static func areas(_ runs: [[Pair]], isAbove: Bool) -> UsdTrendShape {
        let outlines = runs.filter { $0.count > 1 }.map { run in
            let cut = withCrossings(run)
            let edge = cut.map {
                UsdTrendPoint(x: $0.x, y: isAbove ? min($0.main, $0.reference) : max($0.main, $0.reference))
            }
            return edge + cut.reversed().map { UsdTrendPoint(x: $0.x, y: $0.reference) }
        }
        return UsdTrendShape(runs: outlines, isArea: true)
    }

    /// `run` with a point wherever the line crosses what it is compared with between two days.
    private static func withCrossings(_ run: [Pair]) -> [Pair] {
        var result: [Pair] = []
        for pair in run {
            if let last = result.last {
                let before = last.main - last.reference
                let after = pair.main - pair.reference
                if before * after < 0 {
                    let share = before / (before - after)
                    let y = last.main + (pair.main - last.main) * share
                    result.append(Pair(x: last.x + (pair.x - last.x) * share, main: y, reference: y))
                }
            }
            result.append(pair)
        }
        return result
    }

    /// The marks of the days with a payment or a conversion where `point` puts them. A day with a conversion is marked
    /// as one, also when a payment came too.
    private static func markers(
        _ days: [UsdTrendDayValues], point: (UsdTrendDayValues) -> UsdTrendPoint?
    ) -> [UsdTrendMarker] {
        days.indices.compactMap { index in
            let day = days[index]
            guard !day.events.isEmpty, let place = point(day) else { return nil }
            return UsdTrendMarker(day: index, point: place, isConversion: day.events.contains(where: \.isConversion))
        }
    }

    // MARK: Texts

    /// The first day, the first days of at most ten months and "dnes". A chart of one day has only "dnes".
    private static func months(_ days: [UsdTrendDayValues]) -> [UsdTrendMonthLabel] {
        let today = UsdTrendMonthLabel(x: 1, text: "dnes", kind: .today)
        guard days.count > 1, let first = days.first else { return [today] }
        let starts = days.indices.dropFirst().dropLast().filter { days[$0].day.day == 1 }
        let every = max(1, (starts.count + monthLimit - 1) / monthLimit)
        let named = starts.enumerated().compactMap { number, index -> UsdTrendMonthLabel? in
            let x = Double(index) / Double(days.count - 1)
            guard number % every == 0, monthRange.contains(x) else { return nil }
            let day = days[index].day
            let year = day.month == 1 ? CzechFormat.noBreakSpace + String(day.year) : ""
            return UsdTrendMonthLabel(x: x, text: CzechFormat.monthShort[day.month - 1] + year, kind: .month)
        }
        return [UsdTrendMonthLabel(x: 0, text: CzechFormat.date(first.day), kind: .first)] + named + [today]
    }

    /// A line of the scale of the difference with its sign: "+250" under a step of 1 000 Kč, "+2,5 tis." from it up.
    private static func differenceLabel(_ halere: Double, step: Double) -> String {
        let kc = Int64((halere / 100).rounded())
        guard kc != 0 else { return "0" }
        let magnitude = step < thousandsStep ? CzechFormat.grouped(abs(kc)) : IncomeChartLayout.label(forKc: abs(kc))
        return (kc > 0 ? "+" : "\u{2212}") + magnitude
    }

    private static func rateLabel(_ thousandths: Double, step: Double) -> String {
        CzechFormat.rate(
            Decimal(Int64(thousandths.rounded())) / 1000, fractionDigits: step >= twoDecimalStep ? 2 : 3)
    }

    /// The difference of a day as VoiceOver reads it: nothing held is no difference.
    private static func differenceText(_ day: UsdTrendDayValues) -> String {
        guard day.heldMinor > 0 else { return UsdBalanceText.signedKc(0) }
        return day.differenceKc.map(UsdBalanceText.signedKc) ?? UsdBalanceText.missing
    }

    private static func rateDescription(
        from first: CivilDate, last: UsdTrendDayValues?, words: UsdBaselineWords
    ) -> String {
        var text = "Kurz ČNB za 1 USD od \(CzechFormat.date(first)) do dneška"
        guard let last else { return text }
        text += ", dnes " + UsdBalanceText.rate(last.rate, isApproximate: last.isStandIn)
        if let average = last.average {
            text +=
                ", " + words.averageLong.lowercased() + " "
                + UsdBalanceText.rate(
                    average, isUniform: last.isAverageUniform, isApproximate: last.isAverageApproximate)
        }
        return text
    }

    /// The keys of the legend: those of the `lines`, then the two areas and the marks.
    private static func legend(
        _ words: UsdBaselineWords, hasConversion: Bool, lines: [UsdTrendLegendItem]
    ) -> [UsdTrendLegendItem] {
        var items =
            lines + [
                UsdTrendLegendItem(symbol: .above, text: "kurz výš než " + words.than),
                UsdTrendLegendItem(symbol: .below, text: "kurz níž než " + words.than),
                UsdTrendLegendItem(symbol: .payment, text: "přišla platba"),
            ]
        if hasConversion {
            items.append(UsdTrendLegendItem(symbol: .conversion, text: "směna na Kč"))
        }
        return items
    }

    /// The line that names the years whose rates are missing, when the chart starts after the first payment that ever
    /// held dollars.
    private static func missingRatesLine(_ holdings: [UsdHolding], start: CivilDate, today: CivilDate) -> String? {
        let paid = holdings.filter { $0.paidOn <= today && UsdTrend.receivedAndHeld($0) > 0 }.map(\.paidOn)
        guard let first = paid.min(), first < start else { return nil }
        // The day before the start lacks a rate. Its year is that of the declaration it needs: New Year's Day takes
        // the last rate of the year before, so it alone does not make its own year missing.
        let last = CzechCalendar.rateDeclarationDay(for: start.adding(days: -1)).year
        let years = (min(first.year, last)...last).map(String.init)
        let named =
            years.count == 1
            ? "rok " + years[0]
            : "roky " + years.dropLast().joined(separator: ", ") + " a " + (years.last ?? "")
        return "Za \(named) zatím nejsou stažené kurzy ČNB, graf začíná \(CzechFormat.date(start))."
    }

    /// A rate in thousandths of a crown, the unit of its scale.
    private static func thousandths(_ rate: Decimal) -> Double {
        NSDecimalNumber(decimal: rate * 1000).doubleValue
    }
}

nonisolated extension UsdTrendChartData {
    /// The box of the day at `index`, the nearest day for an index outside the chart.
    func bubble(at index: Int) -> UsdTrendBubble {
        let day = day(at: index)
        var rows = [
            UsdTrendBubble.Row(
                label: "Kurz ČNB", value: UsdBalanceText.rate(day.rate, isApproximate: day.isStandIn))
        ]
        if day.heldMinor > 0 {
            let average = day.average.map {
                UsdBalanceText.rate($0, isUniform: day.isAverageUniform, isApproximate: day.isAverageApproximate)
            }
            rows += [
                UsdTrendBubble.Row(label: words.average, value: average ?? UsdBalanceText.missing),
                UsdTrendBubble.Row(label: "V USD", value: UsdBalanceText.usd(day.heldMinor)),
                UsdTrendBubble.Row(
                    label: UsdBalanceText.differenceLabel,
                    value: day.differenceKc.map(UsdBalanceText.signedKc) ?? UsdBalanceText.missing,
                    tone: UsdRateTone(differenceKc: day.differenceKc)),
            ]
        }
        return UsdTrendBubble(
            title: CzechFormat.date(day.day), rows: rows,
            nothing: day.heldMinor > 0 ? nil : "Ten den v USD nic nebylo.", events: day.events)
    }

    /// What VoiceOver reads of the day at `index` in `mode`: the day and its rate, or its difference.
    func spokenValue(at index: Int, mode: UsdTrendMode) -> String {
        let day = day(at: index)
        let value =
            switch mode {
            case .rate:
                UsdBalanceText.rate(day.rate, isApproximate: day.isStandIn) + CzechFormat.noBreakSpace + "Kč"
            case .difference:
                if day.heldMinor == 0 {
                    UsdBalanceText.signedKc(0)
                } else {
                    day.differenceKc.map(UsdBalanceText.signedKc) ?? UsdBalanceText.missing
                }
            }
        return CzechFormat.date(day.day) + ", " + value
    }

    /// Where the line of `mode` is on the day at `index`, nil where it has a gap.
    func point(at index: Int, mode: UsdTrendMode) -> UsdTrendPoint? {
        let day = day(at: index)
        return switch mode {
        case .difference: day.heldMinor > 0 ? day.differencePoint : nil
        case .rate: day.ratePoint
        }
    }

    private func day(at index: Int) -> UsdTrendDayValues {
        days[min(max(index, 0), days.count - 1)]
    }
}
