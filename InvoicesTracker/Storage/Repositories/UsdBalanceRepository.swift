/// What recording a conversion of dollars came to.
nonisolated enum UsdRecording: Sendable, Equatable {
    /// The conversion was stored with this id.
    case recorded(id: Int64)

    /// What the conversion would take is no longer what was shown, so nothing was stored.
    case changed

    /// The amount is not above nothing and at most what is held, or the day is after today. Nothing was stored.
    case refused
}

/// An invoice with a mark or with parts of conversions, as the check after a save and a deletion reads it
/// (`UsdBalanceCheck`): what the mark, the parts and the payment behind them said at one moment. Two traces of one
/// invoice that differ tell that its dollars or its conversions changed. All amounts are cents.
nonisolated struct UsdTrace: Sendable, Hashable {
    var invoiceID: Int64
    var number: String

    /// Whether the invoice is marked as kept in dollars.
    var isKept: Bool

    /// The total of the invoice with VAT.
    var receivedMinor: Int64

    /// The day of the payment, or nil when the invoice has none.
    var paidOn: CivilDate?

    /// Whether money of the invoice can be held in dollars (`Invoice.canHoldUSD`).
    var canHold: Bool

    /// What the conversions took from the invoice, by the day of the conversion, then by its id.
    var parts: [UsdConversionPart]

    /// What the conversions took from the invoice.
    var convertedMinor: Int64 {
        parts.reduce(0) { $0 + $1.amountMinor }
    }

    /// The dollars of the invoice that are still held: what no conversion has taken while the invoice is kept in
    /// dollars, otherwise nothing.
    var leftMinor: Int64 {
        isKept ? receivedMinor - convertedMinor : 0
    }
}

/// Keeps the mark of an invoice and the recorded conversions in step with its payment. Every save and deletion of an
/// invoice reads the trace ahead of its change and settles it afterwards, in the same transaction.
nonisolated enum UsdBalanceCheck {
    /// The trace of the invoice with `invoiceID`, or nil when it has no mark and no parts, which costs one read by
    /// key, or when it is not there.
    static func before(invoiceID: Int64, in connection: SQLiteConnection) throws -> UsdTrace? {
        let id = SQLValue.integer(invoiceID)
        guard let row = try connection.query(UsdBalanceQueries.tracedInvoice, [id]).first else {
            return nil
        }
        let parts = try connection.query(UsdBalanceQueries.partsOfInvoice, [id]).map {
            try UsdConversionPart(row: $0)
        }
        return try UsdTrace(invoiceID: invoiceID, row: row, parts: parts)
    }

    /// Brings the mark and the parts of the invoice of `trace` to what its stored payment now allows, after the
    /// invoice was saved or deleted. `trace` is what `before(invoiceID:in:)` read ahead of that.
    ///
    /// 1. An invoice that can hold no dollars any more, or is gone, loses its mark and its parts.
    /// 2. A part of a conversion dated before the payment goes: the dollars could not have been converted before they
    ///    came.
    /// 3. When more is converted than was received, the parts shrink from the newest conversion until they match.
    /// 4. An invoice that was converted whole and has dollars again is marked again. One whose conversions take all
    ///    that was received is never marked.
    /// 5. A conversion left without parts goes.
    ///
    /// A save that changes neither the day of the payment, the kind of its conversion nor the total changes nothing.
    static func settle(_ trace: UsdTrace, in connection: SQLiteConnection) throws {
        let id = SQLValue.integer(trace.invoiceID)
        let row = try connection.query(UsdBalanceQueries.invoiceToSettle, [id]).first
        // The parts of `now` are still those read before the save, which the steps below change. Only what it says of
        // the invoice and its payment, whether dollars can be held, the day and the total, is to be used.
        let now = try row.map { try UsdTrace(invoiceID: trace.invoiceID, row: $0, parts: trace.parts) }
        if let now, now.canHold, let paidOn = now.paidOn {
            let converted = try shrink(trace, to: now.receivedMinor, paidOn: paidOn, in: connection)
            if converted >= now.receivedMinor {
                try connection.run("DELETE FROM usd_kept WHERE invoice_id = ?", [id])
            } else if trace.convertedMinor >= trace.receivedMinor {
                try connection.run("INSERT OR IGNORE INTO usd_kept(invoice_id) VALUES (?)", [id])
            }
        } else {
            try connection.run("DELETE FROM usd_kept WHERE invoice_id = ?", [id])
            try connection.run("DELETE FROM usd_conversion_part WHERE invoice_id = ?", [id])
        }
        for part in trace.parts {
            try connection.run(UsdBalanceQueries.removeConversionWithoutParts, [.integer(part.conversionID)])
        }
    }

    /// Steps 2 and 3 of `settle(_:in:)`: takes away and shrinks the parts of `trace`, and returns what the remaining
    /// ones add up to.
    private static func shrink(
        _ trace: UsdTrace, to receivedMinor: Int64, paidOn: CivilDate, in connection: SQLiteConnection
    ) throws -> Int64 {
        let valid = trace.parts.filter { $0.date >= paidOn }
        let validMinor = valid.reduce(0) { $0 + $1.amountMinor }
        var excess = max(0, validMinor - receivedMinor)
        var amounts: [Int64: Int64] = [:]
        for part in trace.parts where part.date < paidOn {
            amounts[part.conversionID] = 0
        }
        for part in valid.reversed() where excess > 0 {
            let cut = min(excess, part.amountMinor)
            amounts[part.conversionID] = part.amountMinor - cut
            excess -= cut
        }
        for (conversionID, amount) in amounts {
            let key: [SQLValue] = [.integer(conversionID), .integer(trace.invoiceID)]
            if amount == 0 {
                try connection.run(
                    "DELETE FROM usd_conversion_part WHERE conversion_id = ? AND invoice_id = ?", key)
            } else {
                try connection.run(
                    "UPDATE usd_conversion_part SET amount_minor = ? WHERE conversion_id = ? AND invoice_id = ?",
                    [.integer(amount)] + key)
            }
        }
        return min(validMinor, receivedMinor)
    }
}

/// The statements of the repository of the dollars.
nonisolated enum UsdBalanceQueries {
    /// Every holding: the invoices that can hold dollars (`Invoice.canHoldUSD`) and were paid by a day. Arguments:
    /// the day.
    static let holdings = holdings(where: "1 = 1")

    /// The holding of one invoice, found by its key. Arguments: the id of the invoice, the day.
    static let holdingOfInvoice = holdings(where: "invoice.id = ?")

    /// Every part of every conversion, by the day of the conversion, then by its id. No arguments.
    static let parts = parts(where: "1 = 1")

    /// The parts taken from one invoice, found through their index. Arguments: the id of the invoice.
    static let partsOfInvoice = parts(where: "usd_conversion_part.invoice_id = ?")

    /// The columns `UsdTrace(invoiceID:row:parts:)` reads, of an invoice that has a mark or a part, found by its key,
    /// as the marks and the parts are. No row for any other invoice. Arguments: the id of the invoice.
    static let tracedInvoice = """
        \(invoiceToSettle)
          AND (EXISTS (SELECT 1 FROM usd_kept WHERE usd_kept.invoice_id = invoice.id)
            OR EXISTS (SELECT 1 FROM usd_conversion_part WHERE usd_conversion_part.invoice_id = invoice.id))
        """

    /// The columns `UsdTrace(invoiceID:row:parts:)` reads, of one invoice with or without a payment. Arguments: the id
    /// of the invoice.
    static let invoiceToSettle = """
        SELECT invoice.number, invoice.total_minor, payment.date,
               EXISTS (SELECT 1 FROM usd_kept WHERE usd_kept.invoice_id = invoice.id),
               coalesce(\(canHold), 0)
        FROM invoice LEFT JOIN payment ON payment.invoice_id = invoice.id
        WHERE invoice.id = ?
        """

    /// Removes a conversion that no part is left of. Arguments: the id of the conversion.
    static let removeConversionWithoutParts = """
        DELETE FROM usd_conversion WHERE id = ?
          AND NOT EXISTS (SELECT 1 FROM usd_conversion_part WHERE conversion_id = usd_conversion.id)
        """

    /// `Invoice.canHoldUSD` over an invoice joined with its payment. Without a payment it is false or null.
    private static let canHold = """
        (invoice.currency = '\(CurrencyCode.usd.code)' AND invoice.status = '\(InvoiceStatus.issued.rawValue)'
          AND invoice.total_minor > 0 AND payment.conversion <> '\(PaymentConversion.bankCZK.rawValue)')
        """

    /// Marks again the invoices that a conversion was one of those to take all of, which is what removing it returns
    /// dollars to. An invoice that still has a remainder keeps the mark it has, so one that was unchecked by hand stays
    /// unchecked. To be run before the conversion is deleted. Arguments: the id of the conversion.
    static let keepWhollyConvertedOfConversion = """
        INSERT OR IGNORE INTO usd_kept(invoice_id)
        SELECT invoice.id FROM usd_conversion_part AS part JOIN invoice ON invoice.id = part.invoice_id
        WHERE part.conversion_id = ? AND invoice.total_minor <=
            (SELECT sum(amount_minor) FROM usd_conversion_part WHERE invoice_id = invoice.id)
        """

    /// The columns `UsdHolding(row:parts:)` reads, of the holdings that `condition` selects. The arguments of the
    /// condition come before the day. The total is the one stored with the invoice, so no items are read.
    private static func holdings(where condition: String) -> String {
        """
        SELECT invoice.id, invoice.number, invoice.number_digits, invoice.client_name, invoice.issue_date,
               payment.date, invoice.total_minor, payment.conversion, payment.rate_currency, payment.rate_amount,
               payment.rate_value, payment.rate_declared_on, payment.provisional,
               EXISTS (SELECT 1 FROM usd_kept WHERE usd_kept.invoice_id = invoice.id)
        FROM invoice JOIN payment ON payment.invoice_id = invoice.id
        WHERE \(condition) AND \(canHold) AND payment.date <= ?
        """
    }

    /// The parts that `condition` selects, each with the invoice it was taken from and the day of its conversion.
    private static func parts(where condition: String) -> String {
        """
        SELECT usd_conversion_part.invoice_id, usd_conversion.id, usd_conversion.date,
               usd_conversion_part.amount_minor
        FROM usd_conversion_part
        JOIN usd_conversion ON usd_conversion.id = usd_conversion_part.conversion_id
        WHERE \(condition)
        ORDER BY usd_conversion.date, usd_conversion.id
        """
    }
}

/// The data of "Zůstatek v USD" as `Database.usdBalanceSource` reads them.
nonisolated struct UsdBalanceSource: Sendable {
    var ledger: UsdLedger
    var fxStates: [YearFXState]
    var rates: UsdRates

    /// The day of the first payment that ever held dollars, or nil when none does.
    var firstDay: CivilDate?
}

extension Database {
    /// What "Zůstatek v USD" shows as of `today`, read in one call on the database, so that no write comes in between:
    /// the ledger, how each of its years, `selectedYear` and the year of `today` converts its income, the newest first,
    /// and the dollar rates from the first payment that ever held dollars, in the balance or in a conversion, through
    /// `today`. There are no rates while no payment holds any.
    func usdBalanceSource(selectedYear: Int?, today: CivilDate) throws -> UsdBalanceSource {
        let ledger = try usdLedger(through: today)
        var years = Set(ledger.years)
        years.insert(today.year)
        if let selectedYear {
            years.insert(selectedYear)
        }
        let fxStates = try years.sorted(by: >).map { try fxState(year: $0, today: today) }
        let first = ledger.holdings.first { $0.leftMinor > 0 || !$0.parts.isEmpty }?.paidOn
        let rows = try first.map { try usdRateRows(from: $0, through: today) } ?? []
        return UsdBalanceSource(ledger: ledger, fxStates: fxStates, rates: UsdRates(rows: rows), firstDay: first)
    }

    /// The dollars of every invoice that can hold them and was paid on or before `today`, with what was converted of
    /// each.
    func usdLedger(through today: CivilDate) throws -> UsdLedger {
        try read { connection in
            var parts: [Int64: [UsdConversionPart]] = [:]
            for row in try connection.query(UsdBalanceQueries.parts) {
                parts[row.int64(0), default: []].append(try UsdConversionPart(row: row))
            }
            let holdings = try connection.query(UsdBalanceQueries.holdings, [.day(today)]).map { row in
                try UsdHolding(row: row, parts: parts[row.int64(0)] ?? [])
            }
            return UsdLedger(holdings: holdings)
        }
    }

    /// The holding of the invoice with `id`, or nil when it cannot hold dollars, was paid after `today` or is not
    /// there.
    func usdHolding(ofInvoice id: Int64, today: CivilDate) throws -> UsdHolding? {
        try read { connection in
            guard
                let row = try connection.query(
                    UsdBalanceQueries.holdingOfInvoice, [.integer(id), .day(today)]
                ).first
            else {
                return nil
            }
            let parts = try connection.query(UsdBalanceQueries.partsOfInvoice, [.integer(id)]).map {
                try UsdConversionPart(row: $0)
            }
            return try UsdHolding(row: row, parts: parts)
        }
    }

    /// Marks the money of the invoice as still in dollars, or takes the mark away. Returns whether the invoice is now
    /// marked as asked. Only marking is refused: for an invoice that holds no dollars as of `today` (`usdHolding`)
    /// and for one that was converted whole. A call that changes nothing writes nothing.
    @discardableResult
    func setKeptInUSD(_ kept: Bool, invoiceID: Int64, today: CivilDate) throws -> Bool {
        let isMarked = try read { connection in
            try connection.scalar("SELECT 1 FROM usd_kept WHERE invoice_id = ?", [.integer(invoiceID)]) != nil
        }
        if kept {
            guard let holding = try usdHolding(ofInvoice: invoiceID, today: today), !holding.isWhollyConverted else {
                return false
            }
        }
        if kept != isMarked {
            let sql =
                kept
                ? "INSERT INTO usd_kept(invoice_id) VALUES (?)"
                : "DELETE FROM usd_kept WHERE invoice_id = ?"
            try write { connection in
                try connection.run(sql, [.integer(invoiceID)])
            }
        }
        return true
    }

    /// Records that `amountMinor` cents were converted to crowns on `day`, taken from the oldest payments
    /// (`UsdLedger.draw`), and takes the mark from the invoices it takes whole. `shown` is what the person was shown
    /// that it would take: when the data give something else by now, nothing is stored, so that no other invoice is
    /// ever touched than those shown. What it takes is worked out and stored in one call on the database, so nothing
    /// comes in between.
    func recordUsdConversion(
        of amountMinor: Int64, on day: CivilDate, shown: UsdDraw, today: CivilDate
    ) throws -> UsdRecording {
        guard amountMinor > 0, day <= today else {
            return .refused
        }
        let draw = try usdLedger(through: today).draw(amountMinor, on: day)
        guard draw == shown else {
            return .changed
        }
        guard amountMinor <= draw.availableMinor else {
            return .refused
        }
        let id = try write { connection in
            try connection.run("INSERT INTO usd_conversion(date) VALUES (?)", [.day(day)])
            let id = connection.lastInsertRowID
            for part in draw.parts {
                try connection.run(
                    "INSERT INTO usd_conversion_part(conversion_id, invoice_id, amount_minor) VALUES (?, ?, ?)",
                    [.integer(id), .integer(part.invoiceID), .integer(part.amountMinor)]
                )
                if part.leftMinor == 0 {
                    try connection.run("DELETE FROM usd_kept WHERE invoice_id = ?", [.integer(part.invoiceID)])
                }
            }
            return id
        }
        return .recorded(id: id)
    }

    /// Removes the conversion with `id`, which returns its dollars to the invoices they were taken from. An invoice
    /// that was converted whole is marked as kept in dollars again. Returns false, and writes nothing, when there is
    /// no such conversion.
    @discardableResult
    func removeUsdConversion(id: Int64) throws -> Bool {
        let exists = try read { connection in
            try connection.scalar("SELECT 1 FROM usd_conversion WHERE id = ?", [.integer(id)]) != nil
        }
        guard exists else {
            return false
        }
        try write { connection in
            try connection.run(UsdBalanceQueries.keepWhollyConvertedOfConversion, [.integer(id)])
            try connection.run("DELETE FROM usd_conversion WHERE id = ?", [.integer(id)])
        }
        return true
    }
}

private nonisolated extension UsdHolding {
    /// A row of `UsdBalanceQueries.holdings` with what the conversions took from its invoice.
    init(row: SQLRow, parts: [UsdConversionPart]) throws {
        self.init(
            invoiceID: row.int64(0), number: row.text(1), numberDigits: row.text(2), clientName: row.text(3),
            issueDate: try row.day(4), paidOn: try row.day(5), receivedMinor: row.int64(6),
            conversion: try row.choice(7), rate: try row.optionalStoredRate(8), isProvisional: row.bool(12),
            isKept: row.bool(13), parts: parts
        )
    }
}

private nonisolated extension UsdTrace {
    /// A row of `UsdBalanceQueries.invoiceToSettle` with what the conversions took from its invoice.
    init(invoiceID: Int64, row: SQLRow, parts: [UsdConversionPart]) throws {
        self.init(
            invoiceID: invoiceID, number: row.text(0), isKept: row.bool(3), receivedMinor: row.int64(1),
            paidOn: row.optionalText(2) == nil ? nil : try row.day(2), canHold: row.bool(4), parts: parts
        )
    }
}

private nonisolated extension UsdConversionPart {
    /// A row of `UsdBalanceQueries.parts`, whose first column is the invoice the part was taken from.
    init(row: SQLRow) throws {
        self.init(conversionID: row.int64(1), date: try row.day(2), amountMinor: row.int64(3))
    }
}
