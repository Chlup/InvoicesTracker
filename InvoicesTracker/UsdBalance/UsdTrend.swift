/// The dollars held on one day and what the rate of that day makes of them.
nonisolated struct UsdTrendDay: Sendable, Hashable {
    var day: CivilDate
    var rate: UsdDayRate

    /// The dollars held, in cents.
    var heldMinor: Int64

    /// What the dollars held were worth when they came, in haléře. Nil when none are held, or when the baseline of one
    /// of the invoices that hold them is not known.
    var baseHalere: Int64?

    /// What the dollars held are worth at the rate of the day, less `baseHalere`. Nil when that is.
    var differenceHalere: Int64?
}

/// The days on which an invoice holds dollars: from `first` up to but not including `end`.
nonisolated struct UsdHeldDays: Hashable, Sendable {
    var first: CivilDate

    /// The first day on which nothing is held again, or nil while some of the dollars are left.
    var end: CivilDate?

    func contains(_ day: CivilDate) -> Bool {
        day >= first && end.map { day < $0 } ?? true
    }
}

/// The daily series of the dollars held. An invoice holds, from the day of its payment, the dollars left of it today
/// and everything converted after the day. So converted dollars no longer count on the day of their conversion, and
/// dollars unchecked by hand never count, since nothing says when they left.
nonisolated enum UsdTrend {
    /// The dollars one invoice holds, as the days go by.
    private struct Position {
        let baseline: ExchangeRate?
        var heldMinor: Int64 = 0

        /// What the dollars held were worth when they came, in haléře, rounded once for the invoice.
        var baseHalere: Int64 {
            baseline.map { UsdValuation.halere(heldMinor, at: $0) } ?? 0
        }

        var lacksBaseline: Bool {
            heldMinor > 0 && baseline == nil
        }
    }

    /// The dollars one invoice gains or loses on a day.
    private struct Change {
        let position: Int
        let amountMinor: Int64
    }

    /// The dollars of `holding` that are held on the day of its payment: what is left of it and what is converted
    /// later. Zero means that it never held dollars.
    static func receivedAndHeld(_ holding: UsdHolding) -> Int64 {
        holding.leftMinor + laterParts(of: holding).reduce(0) { $0 + $1.amountMinor }
    }

    /// The days on which `holding` holds dollars, or nil when it never does.
    static func heldDays(of holding: UsdHolding) -> UsdHeldDays? {
        guard receivedAndHeld(holding) > 0 else { return nil }
        // With nothing left, the last conversion takes the last dollar.
        let end = holding.leftMinor > 0 ? nil : laterParts(of: holding).map(\.date).max()
        return UsdHeldDays(first: holding.paidOn, end: end)
    }

    /// The conversions after the day of the payment. A part converted on that day is gone on that day, so it is never
    /// held.
    private static func laterParts(of holding: UsdHolding) -> [UsdConversionPart] {
        holding.parts.filter { $0.date > holding.paidOn }
    }

    /// One value for each day from the first payment that ever held dollars through `today`, or from the first day
    /// from which the rates are complete when some are missing before it. Empty when no dollars were ever held.
    ///
    /// The days are walked once with running sums, and only the invoices whose dollars change on a day are worked out
    /// again, so that the time does not grow with the number of days times the number of invoices.
    static func days(of holdings: [UsdHolding], rates: UsdRates, through today: CivilDate) -> [UsdTrendDay] {
        var positions: [Position] = []
        var changes: [CivilDate: [Change]] = [:]
        for holding in holdings where holding.paidOn <= today {
            let laterParts = laterParts(of: holding)
            let received = receivedAndHeld(holding)
            guard received > 0 else { continue }
            let position = positions.count
            positions.append(Position(baseline: UsdValuation.baseline(of: holding, rates: rates)?.rate))
            changes[holding.paidOn, default: []].append(Change(position: position, amountMinor: received))
            for part in laterParts {
                changes[part.date, default: []].append(Change(position: position, amountMinor: -part.amountMinor))
            }
        }
        guard let start = changes.keys.min() else { return [] }

        var days: [UsdTrendDay] = []
        var heldMinor: Int64 = 0
        var baseHalere: Int64 = 0
        var withoutBaseline = 0
        for offset in 0...today.days(since: start) {
            let day = start.adding(days: offset)
            for change in changes[day] ?? [] {
                let before = positions[change.position]
                positions[change.position].heldMinor += change.amountMinor
                let after = positions[change.position]
                heldMinor += change.amountMinor
                baseHalere += after.baseHalere - before.baseHalere
                withoutBaseline += (after.lacksBaseline ? 1 : 0) - (before.lacksBaseline ? 1 : 0)
            }
            guard let rate = rates.rate(on: day) else {
                // The series starts only after the last day without a rate (`UsdRates.firstCompleteDay`).
                days.removeAll()
                continue
            }
            let base = heldMinor > 0 && withoutBaseline == 0 ? baseHalere : nil
            days.append(
                UsdTrendDay(
                    day: day, rate: rate, heldMinor: heldMinor, baseHalere: base,
                    differenceHalere: base.map { UsdValuation.halere(heldMinor, at: rate.rate) - $0 }))
        }
        return days
    }
}
