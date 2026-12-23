import Foundation
import Testing
@testable import InvoicesTracker

/// Which payments in dollars the database keeps as still in dollars and the conversions of them to crowns, on
/// invented data.
struct UsdBalanceRepositoryTests {
    static let today = civilDate("2026-05-20")
    static let conversionDay = civilDate("2026-05-11")

    // MARK: Invented data

    /// An issued invoice in dollars of `minor` cents without VAT, paid on `paid` (not paid when nil).
    static func invoice(
        _ number: String, minor: Int64 = 1_000_000, paid: String? = "2026-03-02",
        conversion: PaymentConversion = .cnbDaily, currency: CurrencyCode = .usd, status: InvoiceStatus = .issued,
        review: ReviewFlag? = nil
    ) -> Invoice {
        Invoice.fixture(
            number: number, currency: currency, issued: "2026-02-20", duzp: "2026-02-20", dueDate: "2026-03-06",
            items: [.fixture("1", at: minor)], vatMode: .none, status: status, review: review,
            payment: paid.map {
                Payment.fixture(
                    on: $0, conversion: conversion, net: 0, vat: 0,
                    rate: storedRate("USD", "20.500", declaredOn: $0))
            })
    }

    /// Stores A (10 000,00 USD paid on 2 March) and B (5 000,00 USD paid on 1 April), both kept in dollars, and
    /// returns their ids.
    static func storeExample(in database: Database) async throws -> (a: Int64, b: Int64) {
        let a = try await database.saveInvoice(invoice("20260301"))
        let b = try await database.saveInvoice(invoice("20260401", minor: 500_000, paid: "2026-04-01"))
        #expect(try await database.setKeptInUSD(true, invoiceID: a, today: today))
        #expect(try await database.setKeptInUSD(true, invoiceID: b, today: today))
        return (a, b)
    }

    /// Records a conversion of `amount` cents on `day`, the day of the example unless another is given, as the dialog
    /// that showed it on `today` would.
    @discardableResult
    static func record(
        _ amount: Int64, on day: CivilDate = conversionDay, today: CivilDate = today, in database: Database
    ) async throws -> UsdRecording {
        let shown = try await database.usdLedger(through: today).draw(amount, on: day)
        return try await database.recordUsdConversion(of: amount, on: day, shown: shown, today: today)
    }

    /// How many invoices are marked, how many conversions are recorded and how many parts they have.
    static func counts(in database: Database) async throws -> [Int64] {
        var counts: [Int64] = []
        for table in ["usd_kept", "usd_conversion", "usd_conversion_part"] {
            counts.append(try await database.integer("SELECT count(*) FROM \(table)"))
        }
        return counts
    }

    // MARK: The ledger

    @Test func theLedgerHoldsEveryInvoiceThatCanHoldDollarsWithWhatItsPaymentSays() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let later = try await database.saveInvoice(Self.invoice("20260402", minor: 500_000, paid: "2026-04-01"))
        var vat = Self.invoice("20260301", conversion: .uniform)
        vat.vatMode = .domestic21
        vat.payment?.provisional = true
        let earlier = try await database.saveInvoice(vat)

        let ledger = try await database.usdLedger(through: Self.today)

        #expect(ledger.holdings.map(\.invoiceID) == [earlier, later])
        let holding = try #require(ledger.holdings.first)
        #expect(holding.number == "20260301")
        #expect(holding.numberDigits == "20260301")
        #expect(holding.clientName == "Alfa Systems s.r.o.")
        #expect(holding.issueDate == civilDate("2026-02-20"))
        #expect(holding.paidOn == civilDate("2026-03-02"))
        #expect(holding.receivedMinor == 1_210_000)
        #expect(holding.conversion == .uniform)
        #expect(holding.rate == storedRate("USD", "20.500", declaredOn: "2026-03-02"))
        #expect(holding.isProvisional)
        #expect(!holding.isKept)
        #expect(holding.parts.isEmpty)
        #expect(try await database.usdHolding(ofInvoice: earlier, today: Self.today) == holding)
    }

    // MARK: Recording and removing

    @Test func recordingTheWorkedExampleUnchecksTheInvoiceTakenWhole() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let (a, b) = try await Self.storeExample(in: database)

        let result = try await Self.record(1_200_000, in: database)

        let ledger = try await database.usdLedger(through: Self.today)
        let conversion = try #require(ledger.conversions.first)
        #expect(result == .recorded(id: conversion.id))
        #expect(ledger.conversions.count == 1)
        #expect(conversion.date == Self.conversionDay)
        #expect(conversion.amountMinor == 1_200_000)
        #expect(
            conversion.parts == [
                UsdConversion.Part(invoiceID: a, amountMinor: 1_000_000),
                UsdConversion.Part(invoiceID: b, amountMinor: 200_000),
            ])
        let whole = try #require(ledger.holdings.first { $0.invoiceID == a })
        #expect(!whole.isKept)
        #expect(whole.isWhollyConverted)
        let partly = try #require(ledger.holdings.first { $0.invoiceID == b })
        #expect(partly.isKept)
        #expect(partly.leftMinor == 300_000)
        #expect(ledger.leftMinor == 300_000)
    }

    @Test func removingAConversionReturnsItsDollarsAndChecksTheInvoiceAgain() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        _ = try await Self.storeExample(in: database)
        let before = try await database.usdLedger(through: Self.today)
        guard case .recorded(let id) = try await Self.record(1_200_000, in: database) else {
            Issue.record("The conversion was not recorded.")
            return
        }

        let removed = try await database.removeUsdConversion(id: id)

        #expect(removed)
        #expect(try await database.usdLedger(through: Self.today) == before)
        #expect(try await Self.counts(in: database) == [2, 0, 0])
    }

    @Test func removingAConversionLeavesAnInvoiceUncheckedByHandUnchecked() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let (_, b) = try await Self.storeExample(in: database)
        guard case .recorded(let id) = try await Self.record(1_200_000, in: database) else {
            Issue.record("The conversion was not recorded.")
            return
        }
        try await database.setKeptInUSD(false, invoiceID: b, today: Self.today)

        try await database.removeUsdConversion(id: id)

        let holding = try #require(try await database.usdHolding(ofInvoice: b, today: Self.today))
        #expect(!holding.isKept)
        #expect(holding.leftMinor == 0)
        #expect(holding.parts.isEmpty)
    }

    @Test(arguments: [0, 1])
    func anInvoiceConvertedWholeByTwoConversionsIsCheckedAgainWhenEitherIsRemoved(removed: Int) async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let id = try await database.saveInvoice(Self.invoice("20260301"))
        #expect(try await database.setKeptInUSD(true, invoiceID: id, today: Self.today))
        let amounts: [Int64] = [400_000, 600_000]
        var conversions: [Int64] = []
        for amount in amounts {
            guard case .recorded(let conversion) = try await Self.record(amount, in: database) else {
                Issue.record("The conversion was not recorded.")
                return
            }
            conversions.append(conversion)
        }

        #expect(try await database.removeUsdConversion(id: conversions[removed]))

        let holding = try #require(try await database.usdHolding(ofInvoice: id, today: Self.today))
        #expect(holding.isKept)
        #expect(holding.leftMinor == amounts[removed])
        #expect(holding.parts.map(\.amountMinor) == [amounts[1 - removed]])
    }

    @Test func removingAConversionThatIsNotThereChangesNothing() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let writes = await database.writeCount

        #expect(try await database.removeUsdConversion(id: 7) == false)
        #expect(await database.writeCount == writes)
    }

    @Test func aConversionShownFromAnOldLedgerIsNotStored() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let (_, b) = try await Self.storeExample(in: database)
        let shown = try await database.usdLedger(through: Self.today).draw(1_200_000, on: Self.conversionDay)
        try await database.setKeptInUSD(false, invoiceID: b, today: Self.today)

        let result = try await database.recordUsdConversion(
            of: 1_200_000, on: Self.conversionDay, shown: shown, today: Self.today)

        #expect(result == .changed)
        #expect(try await Self.counts(in: database) == [1, 0, 0])
    }

    @Test(arguments: [(Int64(0), "2026-05-11"), (Int64(1_500_001), "2026-05-11"), (Int64(100), "2026-05-21")])
    func aConversionOfNothingOfTooMuchOrOfTomorrowIsRefused(amount: Int64, day: String) async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        _ = try await Self.storeExample(in: database)
        let shown = try await database.usdLedger(through: Self.today).draw(amount, on: civilDate(day))
        let writes = await database.writeCount

        let result = try await database.recordUsdConversion(
            of: amount, on: civilDate(day), shown: shown, today: Self.today)

        #expect(result == .refused)
        #expect(try await Self.counts(in: database) == [2, 0, 0])
        #expect(await database.writeCount == writes)
    }

    // MARK: The flag

    @Test func onlyAnInvoiceThatCanHoldDollarsIsChecked() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        var zero = Self.invoice("20260308", minor: 0)
        zero.items = []
        let refused: [(String, Invoice)] = [
            ("crowns", Self.invoice("20260302", conversion: .czk, currency: .czk)),
            ("euros", Self.invoice("20260303", currency: .eur)),
            ("draft", Self.invoice("20260304", status: .draft)),
            ("unpaid", Self.invoice("20260305", paid: nil)),
            ("paid in crowns by the bank", Self.invoice("20260306", conversion: .bankCZK)),
            ("paid after today", Self.invoice("20260307", paid: "2026-05-21")),
            ("total of nothing", zero),
        ]

        for (name, invoice) in refused {
            let id = try await database.saveInvoice(invoice)
            #expect(try await database.setKeptInUSD(true, invoiceID: id, today: Self.today) == false, "\(name)")
            #expect(try await database.usdHolding(ofInvoice: id, today: Self.today) == nil, "\(name)")
        }
        #expect(try await database.setKeptInUSD(true, invoiceID: 999, today: Self.today) == false)
        #expect(try await database.usdLedger(through: Self.today).holdings.isEmpty)
        #expect(try await Self.counts(in: database) == [0, 0, 0])
    }

    @Test func aWhollyConvertedInvoiceIsNotChecked() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let (a, _) = try await Self.storeExample(in: database)
        try await Self.record(1_000_000, in: database)

        #expect(try await database.setKeptInUSD(true, invoiceID: a, today: Self.today) == false)
        #expect(try await Self.counts(in: database) == [1, 1, 1])
    }

    @Test func checkingAndUncheckingTwiceKeepsOneRowOrNone() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let id = try await database.saveInvoice(Self.invoice("20260301"))

        #expect(try await database.setKeptInUSD(true, invoiceID: id, today: Self.today))
        #expect(try await database.setKeptInUSD(true, invoiceID: id, today: Self.today))
        #expect(try await Self.counts(in: database) == [1, 0, 0])

        #expect(try await database.setKeptInUSD(false, invoiceID: id, today: Self.today))
        #expect(try await database.setKeptInUSD(false, invoiceID: id, today: Self.today))
        #expect(try await Self.counts(in: database) == [0, 0, 0])
    }

    @Test func anInvoiceToCheckStillHoldsItsDollars() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let id = try await database.saveInvoice(Self.invoice("20260301", review: ReviewFlag(reason: "Storno")))

        #expect(try await database.setKeptInUSD(true, invoiceID: id, today: Self.today))
        #expect(try await database.usdLedger(through: Self.today).leftMinor == 1_000_000)
    }

    // MARK: Which invoices can hold dollars

    @Test func anInvoiceSaysWhetherItCanHoldDollars() {
        #expect(Self.invoice("1").canHoldUSD)
        #expect(Self.invoice("1", conversion: .uniform).canHoldUSD)
        #expect(Self.invoice("1", review: ReviewFlag(reason: "Storno")).canHoldUSD)
        #expect(!Self.invoice("1", currency: .eur).canHoldUSD)
        #expect(!Self.invoice("1", status: .draft).canHoldUSD)
        #expect(!Self.invoice("1", paid: nil).canHoldUSD)
        #expect(!Self.invoice("1", conversion: .bankCZK).canHoldUSD)
        #expect(!Self.invoice("1", minor: 0).canHoldUSD)
    }

    // MARK: Indexes

    /// The invoice detail of Faktury reads one invoice's holding, and every save of an invoice reads its trace, so
    /// neither must read the others.
    @Test func theHoldingOfOneInvoiceIsFoundByItsKeyAndItsPartsThroughTheirIndex() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let statements: [(sql: String, arguments: [SQLValue])] = [
            (UsdBalanceQueries.holdingOfInvoice, [.integer(1), .day(Self.today)]),
            (UsdBalanceQueries.partsOfInvoice, [.integer(1)]),
            (UsdBalanceQueries.tracedInvoice, [.integer(1)]),
            (UsdBalanceQueries.invoiceToSettle, [.integer(1)]),
            (UsdBalanceQueries.removeConversionWithoutParts, [.integer(1)]),
        ]

        for statement in statements {
            let plan = try await database.read { connection in
                try connection.query("EXPLAIN QUERY PLAN " + statement.sql, statement.arguments).map { $0.text(3) }
            }
            #expect(!plan.contains { $0.hasPrefix("SCAN") }, "\(statement.sql): \(plan)")
        }
    }
}
