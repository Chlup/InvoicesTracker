import Foundation
import Testing
@testable import InvoicesTracker

/// What the database keeps of the hours of the days and of the hourly rate of the months, and what the screen of the
/// hours reads of them, on invented data.
struct WorkHoursRepositoryTests {
    static let today = civilDate("2026-12-15")

    // MARK: Invented data

    private static func month(_ iso: String) -> YearMonth {
        YearMonth(iso: iso)!
    }

    /// The pay of a month for the client with `clientID`, in dollars at 60,00 USD an hour unless given.
    private static func pay(
        _ month: String, clientID: Int64, templateID: Int64? = nil, currency: CurrencyCode = .usd,
        rate: Int64? = 6_000
    ) -> WorkPay {
        WorkPay(
            month: Self.month(month), clientID: clientID, templateID: templateID, currency: currency, rateMinor: rate)
    }

    private static func change(_ day: String, _ hours: Int, fixing: WorkPay? = nil) -> WorkDayChange {
        WorkDayChange(day: civilDate(day), hours: hours, fixing: fixing)
    }

    private static func extra(_ month: String, _ hours: Int, fixing: WorkPay? = nil) -> WorkMonthChange {
        WorkMonthChange(month: Self.month(month), hours: hours, fixing: fixing)
    }

    /// Stores a client invoiced in `currency` and returns its id.
    private static func saveClient(
        _ name: String = "Alfa Systems s.r.o.", currency: CurrencyCode = .usd, in database: Database
    ) async throws -> Int64 {
        var client = Client()
        client.name = name
        client.currency = currency
        return try await database.saveClient(client)
    }

    /// Everything stored of the month.
    private static func source(_ month: String, in database: Database) async throws -> HoursSource {
        try await database.hoursSource(month: Self.month(month), today: today)
    }

    // MARK: Days

    @Test func aDeviationIsStoredChangedAndRemovedByZero() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }

        try await database.saveWork(
            pay: [], days: [Self.change("2026-10-07", 2), Self.change("2026-10-10", 5)], months: [])
        var stored = try await Self.source("2026-10", in: database).deviations
        #expect(stored == [civilDate("2026-10-07"): 2, civilDate("2026-10-10"): 5])

        try await database.saveWork(pay: [], days: [Self.change("2026-10-07", -8)], months: [])
        stored = try await Self.source("2026-10", in: database).deviations
        #expect(stored == [civilDate("2026-10-07"): -8, civilDate("2026-10-10"): 5])

        try await database.saveWork(pay: [], days: [Self.change("2026-10-07", 0)], months: [])
        stored = try await Self.source("2026-10", in: database).deviations
        #expect(stored == [civilDate("2026-10-10"): 5])
        #expect(try await database.integer("SELECT count(*) FROM work_day") == 1)
    }

    @Test(arguments: [("2026-10-07", 17), ("2026-10-07", -9), ("2026-10-10", -1), ("2026-10-10", 25)])
    func aDayRefusesHoursItCannotHave(day: String, hours: Int) async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let clientID = try await Self.saveClient(in: database)

        await #expect(throws: WorkHoursError.hoursOutOfRange) {
            try await database.saveWork(
                pay: [Self.pay("2026-10", clientID: clientID)],
                days: [Self.change("2026-10-06", 1), Self.change(day, hours)], months: [])
        }

        #expect(try await database.integer("SELECT count(*) FROM work_day") == 0)
        #expect(try await database.integer("SELECT count(*) FROM work_pay") == 0)
    }

    @Test func aDayTakesTheMostAndTheLeastHoursItCanHave() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }

        try await database.saveWork(
            pay: [],
            days: [Self.change("2026-10-06", -8), Self.change("2026-10-07", 16), Self.change("2026-10-10", 24)],
            months: [])

        #expect(try await database.integer("SELECT sum(hours) FROM work_day") == 32)
    }

    // MARK: Further hours

    @Test func theFurtherHoursOfAMonthAreStoredReplacedAndRemovedByZero() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }

        try await database.saveWork(
            pay: [], days: [], months: [Self.extra("2026-10", 6), Self.extra("2026-11", 999)])
        #expect(try await Self.source("2026-10", in: database).extraHours == 6)
        #expect(try await Self.source("2026-11", in: database).extraHours == 999)
        #expect(try await Self.source("2026-09", in: database).extraHours == 0)

        try await database.saveWork(pay: [], days: [], months: [Self.extra("2026-10", 1)])
        #expect(try await Self.source("2026-10", in: database).extraHours == 1)

        try await database.saveWork(pay: [], days: [], months: [Self.extra("2026-10", 0)])
        #expect(try await Self.source("2026-10", in: database).extraHours == 0)
        #expect(try await database.integer("SELECT count(*) FROM work_extra") == 1)
    }

    @Test(arguments: [-1, 1000])
    func furtherHoursOutOfRangeAreRefusedAndNothingOfTheCallIsStored(hours: Int) async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let clientID = try await Self.saveClient(in: database)

        await #expect(throws: WorkHoursError.hoursOutOfRange) {
            try await database.saveWork(
                pay: [Self.pay("2026-10", clientID: clientID)], days: [Self.change("2026-10-07", 1)],
                months: [Self.extra("2026-09", 3), Self.extra("2026-10", hours)])
        }

        #expect(try await database.integer("SELECT count(*) FROM work_pay") == 0)
        #expect(try await database.integer("SELECT count(*) FROM work_day") == 0)
        #expect(try await database.integer("SELECT count(*) FROM work_extra") == 0)
    }

    @Test func aFailureInsideTheWriteStoresNothingOfTheDaysAndTheFurtherHours() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        // No client has this id, so the pay is refused by the database after the day and the further hours are in.
        let orphan = Self.pay("2026-10", clientID: 999)

        await #expect {
            try await database.saveWork(
                pay: [], days: [Self.change("2026-10-07", 1)], months: [Self.extra("2026-10", 3, fixing: orphan)])
        } throws: { isConstraintViolation($0) }

        #expect(try await database.integer("SELECT count(*) FROM work_day") == 0)
        #expect(try await database.integer("SELECT count(*) FROM work_extra") == 0)
        #expect(try await database.integer("SELECT count(*) FROM work_pay") == 0)
    }

    @Test func theFirstFurtherHoursFixThePayOnlyWhereNoRowHolds() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let clientID = try await Self.saveClient(in: database)
        let june = Self.pay("2026-06", clientID: clientID)

        // Hours of zero fix nothing.
        try await database.saveWork(pay: [], days: [], months: [Self.extra("2026-06", 0, fixing: june)])
        #expect(try await Self.source("2026-06", in: database).pay.isEmpty)

        // No row at all: the pay shown is stored.
        try await database.saveWork(pay: [], days: [], months: [Self.extra("2026-06", 5, fixing: june)])
        #expect(try await Self.source("2026-06", in: database).pay == [june])

        // A row before the month holds in it: the pay shown is ignored.
        try await database.saveWork(
            pay: [], days: [],
            months: [Self.extra("2026-08", 5, fixing: Self.pay("2026-08", clientID: clientID, rate: 1))])
        #expect(try await Self.source("2026-08", in: database).pay == [june])
    }

    @Test(arguments: [Int64(0), -1])
    func aRateOfNothingThatFurtherHoursWouldFixIsRefused(rate: Int64) async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let clientID = try await Self.saveClient(in: database)
        let bad = Self.pay("2026-10", clientID: clientID, rate: rate)

        await #expect(throws: WorkHoursError.rateNotPositive) {
            try await database.saveWork(pay: [], days: [], months: [Self.extra("2026-10", 1, fixing: bad)])
        }

        #expect(try await database.integer("SELECT count(*) FROM work_extra") == 0)
    }

    @Test func theYearsWithHoursIncludeThoseOfFurtherHoursAloneEachOnce() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }

        try await database.saveWork(
            pay: [], days: [Self.change("2026-10-07", 1)],
            months: [Self.extra("2026-03", 2), Self.extra("2027-01", 2), Self.extra("2024-12", 2)])

        #expect(try await Self.source("2026-10", in: database).yearsWithHours == [2024, 2026, 2027])
    }

    // MARK: Pay

    @Test func aMonthKeepsItsOwnPay() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let clientID = try await Self.saveClient(in: database)
        let january = Self.pay("2026-01", clientID: clientID)
        let june = Self.pay("2026-06", clientID: clientID, rate: 7_000)

        try await database.saveWork(pay: [june, january], days: [], months: [])
        #expect(try await Self.source("2026-10", in: database).pay == [january, june])

        let changed = Self.pay("2026-06", clientID: clientID, currency: .eur, rate: nil)
        try await database.saveWork(pay: [changed], days: [], months: [])

        let pay = try await Self.source("2026-10", in: database).pay
        #expect(pay == [january, changed])
        #expect(pay.last?.rateMinor == nil)
        #expect(try await database.integer("SELECT count(*) FROM work_pay") == 2)
    }

    @Test(arguments: [Int64(0), -1])
    func aRateOfNothingIsRefusedAndStoresNothing(rate: Int64) async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let clientID = try await Self.saveClient(in: database)
        let bad = Self.pay("2026-10", clientID: clientID, rate: rate)

        await #expect(throws: WorkHoursError.rateNotPositive) {
            try await database.saveWork(pay: [bad], days: [Self.change("2026-10-07", 1)], months: [])
        }
        await #expect(throws: WorkHoursError.rateNotPositive) {
            try await database.saveWork(pay: [], days: [Self.change("2026-10-07", 1, fixing: bad)], months: [])
        }

        #expect(try await database.integer("SELECT count(*) FROM work_day") == 0)
        #expect(try await database.integer("SELECT count(*) FROM work_pay") == 0)
    }

    @Test func theFirstDeviationFixesThePayOnlyWhereNoRowHolds() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let clientID = try await Self.saveClient(in: database)
        let june = Self.pay("2026-06", clientID: clientID)

        // No row at all: the pay shown is stored.
        try await database.saveWork(pay: [], days: [Self.change("2026-06-01", 1, fixing: june)], months: [])
        #expect(try await Self.source("2026-06", in: database).pay == [june])

        // A row in the month: the pay shown is ignored.
        try await database.saveWork(
            pay: [], days: [Self.change("2026-06-02", 1, fixing: Self.pay("2026-06", clientID: clientID, rate: 1))],
            months: [])
        #expect(try await Self.source("2026-06", in: database).pay == [june])

        // A row before the month: ignored too.
        try await database.saveWork(
            pay: [], days: [Self.change("2026-08-03", 1, fixing: Self.pay("2026-08", clientID: clientID, rate: 1))],
            months: [])
        #expect(try await Self.source("2026-08", in: database).pay == [june])

        // Only a later row: the earlier month has none of its own, so it is stored.
        let march = Self.pay("2026-03", clientID: clientID, rate: 5_000)
        try await database.saveWork(pay: [], days: [Self.change("2026-03-02", 1, fixing: march)], months: [])
        #expect(try await Self.source("2026-06", in: database).pay == [march, june])
    }

    @Test func removingADeviationFixesNoPay() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let clientID = try await Self.saveClient(in: database)

        try await database.saveWork(
            pay: [], days: [Self.change("2026-10-07", 0, fixing: Self.pay("2026-10", clientID: clientID))], months: [])

        #expect(try await database.integer("SELECT count(*) FROM work_pay") == 0)
    }

    @Test func thePayOfTheSameCallWinsOverThePayThatADeviationFixes() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let clientID = try await Self.saveClient(in: database)
        let chosen = Self.pay("2026-10", clientID: clientID, rate: 8_000)

        try await database.saveWork(
            pay: [chosen], days: [Self.change("2026-10-07", 1, fixing: Self.pay("2026-10", clientID: clientID))],
            months: [])

        #expect(try await Self.source("2026-10", in: database).pay == [chosen])
    }

    // MARK: The source

    @Test func theSourceHasTheDeviationsOfTheMonthAndTheYearsTemplatesAndClients() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let bravo = try await Self.saveClient("Bravo", in: database)
        let alfa = try await Self.saveClient("Alfa", currency: .czk, in: database)
        let templateID = try await database.saveTemplate(
            InvoiceTemplate(
                name: "Měsíční vývoj", clientID: alfa,
                items: [TemplateItem(description: "Vývoj", quantity: 1, unit: "hod", unitPriceMinor: 60_000)],
                vatMode: .domestic21, dueDays: 14))
        try await database.saveWork(
            pay: [Self.pay("2026-10", clientID: alfa, templateID: templateID, currency: .czk)],
            days: [
                Self.change("2027-01-04", 1), Self.change("2026-10-01", 2), Self.change("2026-10-31", 3),
                Self.change("2026-09-30", 4), Self.change("2026-11-02", 5), Self.change("2025-05-05", 6),
            ], months: [])

        let source = try await Self.source("2026-10", in: database)

        #expect(source.month == Self.month("2026-10"))
        #expect(source.deviations == [civilDate("2026-10-01"): 2, civilDate("2026-10-31"): 3])
        #expect(source.yearsWithHours == [2025, 2026, 2027])
        #expect(source.templates.map(\.id) == [templateID])
        #expect(source.pay.map(\.templateID) == [templateID])
        #expect(source.clients.map(\.id) == [alfa, bravo])
        #expect(source.fxState.year == 2026)
    }

    @Test func theSourceHasTheInvoicesWithDUZPInTheMonth() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let later = try await database.saveInvoice(
            Invoice.fixture(number: "20261101", issued: "2026-11-02", duzp: "2026-10-31"))
        let draft = try await database.saveInvoice(
            Invoice.fixture(number: "20261002", duzp: "2026-10-15", status: .draft))
        try await database.saveInvoice(
            Invoice.fixture(number: "20260930", issued: "2026-10-01", duzp: "2026-09-30"))
        try await database.saveInvoice(
            Invoice.fixture(number: "20261103", issued: "2026-10-30", duzp: "2026-11-01"))

        let invoices = try await Self.source("2026-10", in: database).invoices

        #expect(invoices.map(\.id) == [later, draft])
        #expect(invoices.map(\.items.count) == [1, 1])
    }

    // MARK: The crown rate

    /// A database with a client in dollars and the ČNB rates of dollars of `rows`, each a day and a rate.
    private static func database(
        withDollarRates rows: [(day: String, rate: String)]
    ) async throws -> (Database, URL) {
        let (database, directory) = try makeDatabase()
        _ = try await saveClient(in: database)
        try await database.insertCNBRates(
            rows.map {
                CNBRateRow(declaredOn: civilDate($0.day), currency: .usd, amount: 1, rate: decimal($0.rate))
            })
        return (database, directory)
    }

    private static func exchange(_ currency: CurrencyCode, _ rate: String) -> ExchangeRate {
        ExchangeRate(currency: currency, amount: 1, rate: decimal(rate))
    }

    private static func uniformRate(_ currency: CurrencyCode, _ rate: String) -> UniformRate {
        UniformRate(
            year: 2026, currency: currency, amount: 1, rate: decimal(rate), instruction: "GFŘ-D-75", origin: .manual)
    }

    @Test func theCrownRateIsTheUniformOneWhereTheYearConvertsAtItAndHasTheCurrency() async throws {
        let (database, directory) = try await Self.database(withDollarRates: [("2026-10-30", "21.500")])
        defer { removeTemporaryDirectory(directory) }
        _ = try await Self.saveClient("Euro", currency: .eur, in: database)
        _ = try await Self.saveClient("Koruna", currency: .czk, in: database)
        try await database.insertCNBRates([
            CNBRateRow(declaredOn: civilDate("2026-10-30"), currency: .eur, amount: 1, rate: decimal("24.300"))
        ])
        try await database.saveUniformRates([Self.uniformRate(.usd, "22.000")], year: 2026)

        // The year converts at the ČNB rate, whatever uniform rates are stored.
        var rates = try await Self.source("2026-10", in: database).crownRates
        #expect(rates == [.usd: Self.exchange(.usd, "21.500"), .eur: Self.exchange(.eur, "24.300")])

        try await database.updateYearSettings(2026) { $0.incomeFXMethod = .uniform }

        // It converts at the uniform rate now. The euro has none, so it keeps the ČNB rate.
        rates = try await Self.source("2026-10", in: database).crownRates
        #expect(rates == [.usd: Self.exchange(.usd, "22.000"), .eur: Self.exchange(.eur, "24.300")])
    }

    @Test func theCrownRateOfAMonthThatHasEndedIsThatOfItsLastDay() async throws {
        // 31 October 2026 is a Saturday, so its rate is the one declared on Friday the 30th.
        let (database, directory) = try await Self.database(
            withDollarRates: [("2026-10-29", "21.100"), ("2026-10-30", "21.500"), ("2026-12-15", "23.000")])
        defer { removeTemporaryDirectory(directory) }

        #expect(try await Self.source("2026-10", in: database).crownRates == [.usd: Self.exchange(.usd, "21.500")])
    }

    @Test func theCrownRateOfTheRunningMonthIsThatOfToday() async throws {
        let (database, directory) = try await Self.database(
            withDollarRates: [("2026-12-14", "22.100"), ("2026-12-15", "22.500")])
        defer { removeTemporaryDirectory(directory) }

        #expect(try await Self.source("2026-12", in: database).crownRates == [.usd: Self.exchange(.usd, "22.500")])
        // A month still to come is converted at the rate of today too.
        #expect(try await Self.source("2027-02", in: database).crownRates == [.usd: Self.exchange(.usd, "22.500")])
    }

    @Test func theCrownRateOfADayAfterTheNewestDeclarationIsTheNewestDeclaredOne() async throws {
        let (database, directory) = try await Self.database(
            withDollarRates: [("2026-12-09", "22.100"), ("2026-12-10", "22.200")])
        defer { removeTemporaryDirectory(directory) }

        #expect(try await Self.source("2026-12", in: database).crownRates == [.usd: Self.exchange(.usd, "22.200")])
    }

    @Test func thereIsNoCrownRateWhereTheStoredRatesHaveAHole() async throws {
        // Nothing around 31 October is stored, but a later declaration is.
        let (database, directory) = try await Self.database(
            withDollarRates: [("2026-10-20", "21.100"), ("2026-11-10", "21.500")])
        defer { removeTemporaryDirectory(directory) }

        #expect(try await Self.source("2026-10", in: database).crownRates.isEmpty)
    }
}
