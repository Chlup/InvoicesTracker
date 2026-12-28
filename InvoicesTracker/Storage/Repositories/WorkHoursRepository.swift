import Foundation

/// Everything the screen of the hours is made of for one month, read in one call so that its parts agree.
nonisolated struct HoursSource: Sendable {
    /// The month that was asked about.
    var month: YearMonth

    /// The deviations of the days of the month, by day.
    var deviations: [CivilDate: Int]

    /// The further hours of the month, which belong to no day, 0 when it has none.
    var extraHours: Int

    /// The years that have a deviation on some day or further hours in some month, ascending.
    var yearsWithHours: [Int]

    /// All rows of pay, the oldest first.
    var pay: [WorkPay]

    /// All templates, in the order of `Database.templates()`.
    var templates: [InvoiceTemplate]

    /// All clients, in the order of `Database.clients()`.
    var clients: [Client]

    /// The invoices whose DUZP is in the month, drafts too, newest first as in the lists.
    var invoices: [Invoice]

    /// How the year of the month converts its income.
    var fxState: YearFXState

    /// For each foreign currency of a client, the rate that turns an estimate in it into crowns. A currency whose rate
    /// cannot be told has no entry.
    var crownRates: [CurrencyCode: ExchangeRate]
}

/// The statements of the repository of the hours.
private nonisolated enum WorkHoursQueries {
    /// Arguments: the first and the last day.
    static let daysBetween = "SELECT date, hours FROM work_day WHERE date BETWEEN ? AND ?"

    /// The year of every day with a deviation and of every month with further hours, each once, ascending.
    static let yearsWithHours = """
        SELECT substr(date, 1, 4) FROM work_day UNION SELECT substr(month, 1, 4) FROM work_extra ORDER BY 1
        """

    /// Arguments: a month. Its further hours, or no row.
    static let extraOfMonth = "SELECT hours FROM work_extra WHERE month = ?"

    /// Arguments: the month, the hours.
    static let storeExtra = """
        INSERT INTO work_extra(month, hours) VALUES (?, ?)
        ON CONFLICT(month) DO UPDATE SET hours = excluded.hours
        """

    /// Arguments: the month.
    static let removeExtra = "DELETE FROM work_extra WHERE month = ?"

    static let pay = "SELECT month, client_id, template_id, currency, rate_minor FROM work_pay ORDER BY month"

    /// Arguments: a month. A row when pay holds in it: one of the month or of an earlier one.
    static let payHoldingIn = "SELECT 1 FROM work_pay WHERE month <= ? LIMIT 1"

    /// Arguments: the month, the client, the template, the currency, the rate.
    static let storePay = """
        INSERT INTO work_pay(month, client_id, template_id, currency, rate_minor) VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(month) DO UPDATE SET
            client_id = excluded.client_id, template_id = excluded.template_id, currency = excluded.currency,
            rate_minor = excluded.rate_minor
        """

    /// Arguments: the day, the hours.
    static let storeDay = """
        INSERT INTO work_day(date, hours) VALUES (?, ?)
        ON CONFLICT(date) DO UPDATE SET hours = excluded.hours
        """

    /// Arguments: the day.
    static let removeDay = "DELETE FROM work_day WHERE date = ?"
}

extension Database {
    /// What the screen of the hours shows for `month` as of `today`, read in one call on the database, so that no write
    /// comes in between.
    ///
    /// An estimate in a foreign currency is converted at the uniform rate when the year of the month converts at it and
    /// has the currency, otherwise at the ČNB rate of the month's last day, or of today when that is earlier
    /// (`dayRate(_:on:)`). Rates are only read: nothing is downloaded.
    func hoursSource(month: YearMonth, today: CivilDate) throws -> HoursSource {
        let deviations = try read { connection in
            var deviations: [CivilDate: Int] = [:]
            let arguments: [SQLValue] = [.day(month.firstDay), .day(month.lastDay)]
            for row in try connection.query(WorkHoursQueries.daysBetween, arguments) {
                deviations[try row.day(0)] = row.int(1)
            }
            return deviations
        }
        let extraHours = try read { connection in
            try connection.query(WorkHoursQueries.extraOfMonth, [.text(month.iso)]).first?.int(0) ?? 0
        }
        let years = try read { connection in
            try connection.query(WorkHoursQueries.yearsWithHours).map { try $0.yearOfStoredDate(0) }
        }
        let pay = try read { connection in
            try connection.query(WorkHoursQueries.pay).map { try WorkPay(row: $0) }
        }
        let clients = try clients()
        let invoices = try read { connection in
            try Invoice.load(
                where: InvoiceQueries.taxableBetween, [.day(month.firstDay), .day(month.lastDay)], in: connection)
        }
        let fxState = try fxState(year: month.year, today: today)

        let rateDay = min(month.lastDay, today)
        var crownRates: [CurrencyCode: ExchangeRate] = [:]
        for currency in Set(clients.map(\.currency)) where !currency.isCZK {
            if fxState.effective == .uniform, let uniform = try uniformRate(currency, year: month.year) {
                crownRates[currency] = uniform.exchangeRate
            } else {
                crownRates[currency] = try dayRate(currency, on: rateDay)?.rate
            }
        }

        return HoursSource(
            month: month, deviations: deviations, extraHours: extraHours, yearsWithHours: years, pay: pay,
            templates: try templates(), clients: clients, invoices: invoices, fxState: fxState,
            crownRates: crownRates)
    }

    /// Stores the rows of `pay`, each replacing the row of its month, then the changes of `days` and then those of
    /// `months`, all in one transaction. A change of zero hours removes the deviation of its day, or the further hours
    /// of its month. The `fixing` pay of a change is stored when the change is not zero and no row of pay is in its
    /// month or before it, which includes the rows of `pay`.
    ///
    /// Throws `WorkHoursError.hoursOutOfRange` for a deviation that the day cannot have or further hours out of
    /// `WorkHours.extraHoursRange`, and `WorkHoursError.rateNotPositive` for a rate of zero or less, and stores nothing
    /// of the call then.
    func saveWork(pay: [WorkPay], days: [WorkDayChange], months: [WorkMonthChange]) throws {
        guard days.allSatisfy({ WorkHours.deviationRange(on: $0.day).contains($0.hours) }),
            months.allSatisfy({ WorkHours.extraHoursRange.contains($0.hours) })
        else {
            throw WorkHoursError.hoursOutOfRange
        }
        let fixed = days.compactMap(\.fixing) + months.compactMap(\.fixing)
        guard (pay + fixed).compactMap(\.rateMinor).allSatisfy({ $0 > 0 }) else {
            throw WorkHoursError.rateNotPositive
        }
        try write { connection in
            for row in pay {
                try connection.run(WorkHoursQueries.storePay, row.values)
            }
            for change in days {
                guard change.hours != 0 else {
                    try connection.run(WorkHoursQueries.removeDay, [.day(change.day)])
                    continue
                }
                try connection.run(WorkHoursQueries.storeDay, [.day(change.day), .int(change.hours)])
                try Self.storeUnlessPayHolds(change.fixing, in: connection)
            }
            for change in months {
                guard change.hours != 0 else {
                    try connection.run(WorkHoursQueries.removeExtra, [.text(change.month.iso)])
                    continue
                }
                try connection.run(WorkHoursQueries.storeExtra, [.text(change.month.iso), .int(change.hours)])
                try Self.storeUnlessPayHolds(change.fixing, in: connection)
            }
        }
    }

    /// Stores `fixing`, if there is one, unless a row of pay is in its month or before it.
    private static func storeUnlessPayHolds(_ fixing: WorkPay?, in connection: SQLiteConnection) throws {
        guard let fixing,
            try connection.query(WorkHoursQueries.payHoldingIn, [.text(fixing.month.iso)]).isEmpty
        else {
            return
        }
        try connection.run(WorkHoursQueries.storePay, fixing.values)
    }
}

private nonisolated extension WorkPay {
    /// A row of `WorkHoursQueries.pay`.
    init(row: SQLRow) throws {
        guard let month = YearMonth(iso: row.text(0)) else {
            throw StoredValueError.unreadable(column: 0, expected: "month")
        }
        self.init(
            month: month, clientID: row.int64(1), templateID: row.optionalInt64(2), currency: try row.currency(3),
            rateMinor: row.optionalInt64(4))
    }

    /// The arguments of `WorkHoursQueries.storePay`.
    var values: [SQLValue] {
        [
            .text(month.iso), .integer(clientID), templateID.map { .integer($0) } ?? .null, .currency(currency),
            rateMinor.map { .integer($0) } ?? .null,
        ]
    }
}
