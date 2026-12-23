/// What one conversion took from one invoice, as its holding lists it.
nonisolated struct UsdConversionPart: Sendable, Hashable {
    var conversionID: Int64

    /// The day of the conversion.
    var date: CivilDate
    var amountMinor: Int64
}

/// The dollars of one paid invoice: what came, what of it was converted to crowns, and whether the rest is kept in
/// dollars. All amounts are cents.
nonisolated struct UsdHolding: Sendable, Hashable, Identifiable {
    var invoiceID: Int64
    var number: String
    var numberDigits: String
    var clientName: String
    var issueDate: CivilDate

    /// The day the money arrived.
    var paidOn: CivilDate

    /// The total of the invoice with VAT.
    var receivedMinor: Int64

    /// How the payment was converted to crowns: `.cnbDaily` or `.uniform`.
    var conversion: PaymentConversion

    /// The rate of the payment.
    var rate: StoredRate?

    /// Whether the rate of the payment only stands in for the one it waits for.
    var isProvisional: Bool

    /// Whether the person marked the money of the invoice as still in dollars.
    var isKept: Bool

    /// What the conversions took from the invoice, by the day of the conversion, then by its id.
    var parts: [UsdConversionPart]

    var id: Int64 {
        invoiceID
    }

    /// What the conversions took from the invoice.
    var convertedMinor: Int64 {
        parts.reduce(0) { $0 + $1.amountMinor }
    }

    /// What no conversion has taken, whether it is kept in dollars or not.
    var remainderMinor: Int64 {
        receivedMinor - convertedMinor
    }

    /// The dollars of the invoice that are still held: the remainder while the invoice is kept in dollars, otherwise
    /// nothing.
    var leftMinor: Int64 {
        isKept ? remainderMinor : 0
    }

    /// Whether the conversions took all that came. Such an invoice is never kept in dollars.
    var isWhollyConverted: Bool {
        remainderMinor <= 0
    }
}

/// A recorded conversion of dollars to crowns and what it took from each invoice.
nonisolated struct UsdConversion: Sendable, Hashable, Identifiable {
    /// What the conversion took from one invoice.
    struct Part: Sendable, Hashable {
        var invoiceID: Int64
        var amountMinor: Int64
    }

    var id: Int64
    var date: CivilDate

    /// The parts, in the order of the holdings of the ledger.
    var parts: [Part]

    /// The dollars converted, in cents: the sum of the parts.
    var amountMinor: Int64 {
        parts.reduce(0) { $0 + $1.amountMinor }
    }
}

/// What a conversion of an amount on a day would take, as it is shown before it is recorded.
nonisolated struct UsdDraw: Sendable, Hashable {
    /// What the conversion would take from one invoice and what it would leave there.
    struct Part: Sendable, Hashable {
        var invoiceID: Int64
        var number: String
        var paidOn: CivilDate
        var amountMinor: Int64
        var leftMinor: Int64
    }

    /// The dollars kept from payments received by the day of the conversion.
    var availableMinor: Int64

    /// The parts, the oldest payment first.
    var parts: [Part]
}

/// Every invoice that can hold dollars with what is left of its payment, which is what the balance in dollars is
/// made of.
nonisolated struct UsdLedger: Sendable, Hashable {
    /// The holdings by the day of payment, then by the digits of the number, then by the id of the invoice.
    var holdings: [UsdHolding]

    /// Puts `holdings` in the order of the ledger, whatever order they come in.
    init(holdings: [UsdHolding]) {
        self.holdings = holdings.sorted {
            ($0.paidOn, $0.numberDigits, $0.invoiceID) < ($1.paidOn, $1.numberDigits, $1.invoiceID)
        }
    }

    /// The recorded conversions, the newest first: by their day, then by their id.
    var conversions: [UsdConversion] {
        var byID: [Int64: UsdConversion] = [:]
        for holding in holdings {
            for part in holding.parts {
                let taken = UsdConversion.Part(invoiceID: holding.invoiceID, amountMinor: part.amountMinor)
                byID[part.conversionID, default: UsdConversion(id: part.conversionID, date: part.date, parts: [])]
                    .parts.append(taken)
            }
        }
        return byID.values.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    /// The dollars held, in cents.
    var leftMinor: Int64 {
        holdings.reduce(0) { $0 + $1.leftMinor }
    }

    /// The years in which the money of a holding arrived, the newest first.
    var years: [Int] {
        Set(holdings.map(\.paidOn.year)).sorted(by: >)
    }

    /// What a conversion of `amountMinor` cents on `day` takes: the dollars of the oldest payments first, and only of
    /// payments received by that day, since dollars cannot be converted before they came. An amount above what is
    /// available takes all of it.
    func draw(_ amountMinor: Int64, on day: CivilDate) -> UsdDraw {
        var available: Int64 = 0
        var wanted = max(0, amountMinor)
        var parts: [UsdDraw.Part] = []
        for holding in holdings where holding.paidOn <= day && holding.leftMinor > 0 {
            available += holding.leftMinor
            let taken = min(wanted, holding.leftMinor)
            guard taken > 0 else { continue }
            wanted -= taken
            parts.append(
                UsdDraw.Part(
                    invoiceID: holding.invoiceID, number: holding.number, paidOn: holding.paidOn, amountMinor: taken,
                    leftMinor: holding.leftMinor - taken))
        }
        return UsdDraw(availableMinor: available, parts: parts)
    }
}

nonisolated extension Invoice {
    /// Whether money of the invoice can be held in dollars: it is in dollars, issued, for more than nothing, and paid
    /// in dollars, which a payment entered as the crowns the bank credited is not. Whether it is to be checked makes
    /// no difference.
    var canHoldUSD: Bool {
        guard let payment else { return false }
        return currency == .usd && status == .issued && totalMinor > 0 && payment.conversion != .bankCZK
    }
}
