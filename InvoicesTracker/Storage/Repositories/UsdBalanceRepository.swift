/// What recording a conversion of dollars came to.
nonisolated enum UsdRecording: Sendable, Equatable {
    /// The conversion was stored with this id.
    case recorded(id: Int64)

    /// What the conversion would take is no longer what was shown, so nothing was stored.
    case changed

    /// The amount is not above nothing and at most what is held, or the day is after today. Nothing was stored.
    case refused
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
        WHERE \(condition) AND invoice.currency = '\(CurrencyCode.usd.code)'
          AND invoice.status = '\(InvoiceStatus.issued.rawValue)' AND invoice.total_minor > 0
          AND payment.conversion <> '\(PaymentConversion.bankCZK.rawValue)' AND payment.date <= ?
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

extension Database {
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

private nonisolated extension UsdConversionPart {
    /// A row of `UsdBalanceQueries.parts`, whose first column is the invoice the part was taken from.
    init(row: SQLRow) throws {
        self.init(conversionID: row.int64(1), date: try row.day(2), amountMinor: row.int64(3))
    }
}
