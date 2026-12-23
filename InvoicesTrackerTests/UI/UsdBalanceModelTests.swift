import Foundation
import Testing
@testable import InvoicesTracker

/// The model of "Zůstatek v USD" and the way to the screen, on invented payments as of 17. 10. 2026: the year of the
/// screen, what is loaded, the yearly files of the ČNB that are asked for, and the way from a row to its invoice.
@Suite(.settlesBackups)
@MainActor
struct UsdBalanceModelTests {
    /// Runs `body` with an app on empty data in a folder that is removed afterwards. The cache of the ČNB holds a
    /// dollar rate of every business day from `ratesFrom` through 16. 10. 2026, or none.
    private static func withApp(
        ratesFrom: String? = "2025-01-02", http: StubHTTPClient = StubHTTPClient(),
        clock: ManualClock = ManualClock(localNoon(2026, 10, 17)),
        _ body: (AppModel, Database) async throws -> Void
    ) async throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        let app = makeAppModel(in: directory, clock: clock, http: http)
        try await startFresh(app)
        let database = try #require(app.database)
        if let ratesFrom {
            try await database.insertCNBRates(dollarRows(from: ratesFrom, through: "2026-10-16", rate: "21.000"))
        }
        try await body(app, database)
    }

    /// Stores an invoice of 10 000,00 USD paid on `paid`, marked as still in dollars when `kept`, and returns its id.
    @discardableResult
    private static func store(
        _ number: String, paid: String, kept: Bool = true, in database: Database, app: AppModel
    ) async throws -> Int64 {
        var invoice = UsdBalanceRepositoryTests.invoice(number, paid: paid)
        invoice.issueDate = civilDate(paid)
        let id = try await database.saveInvoice(invoice)
        if kept {
            #expect(try await database.setKeptInUSD(true, invoiceID: id, today: app.today))
        }
        return id
    }

    /// Stores an invoice paid on 1. 9. 2025 with a part of it converted on 1. 10. 2025, a day whose rate the value of
    /// the conversion needs.
    private static func storeConversionOf2025(in database: Database, app: AppModel) async throws {
        try await store("20250901", paid: "2025-09-01", in: database, app: app)
        try await UsdBalanceRepositoryTests.record(
            100_000, on: civilDate("2025-10-01"), today: app.today, in: database)
    }

    private static func yearly(_ year: Int, answeredWith fixture: Int) throws -> (URL, Data) {
        (CNBEndpoints.yearly(year), Data(try cnbFixture("cnb_rok_\(fixture)").utf8))
    }

    /// Gives the payment of the invoice with `id` the day 30. 2. 2026, which does not exist, as a change of the data
    /// outside the app could write it. The data cannot be read then.
    private nonisolated func storeADayThatIsNone(asPaymentOf id: Int64, in database: Database) async throws {
        try await database.write { connection in
            try connection.run(
                "UPDATE payment SET date = ? WHERE invoice_id = ?", [.text("2026-02-30"), .integer(id)])
        }
    }

    // MARK: The year

    @Test func theScreenStartsAtAllYearsAndListsTheYearsByPaymentDayNewestFirst() async throws {
        try await Self.withApp { app, database in
            try await Self.store("20250901", paid: "2025-09-01", in: database, app: app)
            try await Self.store("20260301", paid: "2026-03-02", in: database, app: app)
            let model = app.usdBalanceModel

            await model.load()

            #expect(model.selectedYear == nil)
            #expect(model.years == [2026, 2025])
            #expect(model.fxStates.map(\.year) == [2026, 2025])
            #expect(model.data?.figure == "20\u{00A0}000,00\u{00A0}USD")
            #expect(model.errorText == nil)
        }
    }

    @Test func choosingAYearShowsItsPaymentsAndLeavesTheYearOfTheAppAlone() async throws {
        try await Self.withApp { app, database in
            try await Self.store("20250901", paid: "2025-09-01", in: database, app: app)
            try await Self.store("20260301", paid: "2026-03-02", in: database, app: app)
            let model = app.usdBalanceModel
            await model.load()
            let shown = app.asOf

            model.selectedYear = 2025

            #expect(model.data?.figure == "10\u{00A0}000,00\u{00A0}USD")
            #expect(model.data?.figureLabel == "Zůstává v USD z plateb roku 2025")
            #expect(app.asOf == shown)

            model.selectedYear = nil

            #expect(model.data?.figure == "20\u{00A0}000,00\u{00A0}USD")
        }
    }

    @Test func theSelectedYearStaysListedAfterItsLastPaymentIsRemoved() async throws {
        try await Self.withApp { app, database in
            let older = try await Self.store("20250901", paid: "2025-09-01", in: database, app: app)
            try await Self.store("20260301", paid: "2026-03-02", in: database, app: app)
            let model = app.usdBalanceModel
            await model.load()
            model.selectedYear = 2025

            var invoice = try #require(try await database.invoice(id: older))
            invoice.payment = nil
            try await database.saveInvoice(invoice)
            await model.load()

            #expect(model.selectedYear == 2025)
            #expect(model.years == [2026, 2025])
            #expect(model.fxStates.map(\.year) == [2026, 2025])
            guard case .empty(let title, _)? = model.data?.state else {
                Issue.record("Not empty: \(String(describing: model.data?.state))")
                return
            }
            #expect(title == "Z plateb roku 2025 v USD nic není")

            model.selectedYear = nil

            #expect(model.years == [2026])
            #expect(model.fxStates.map(\.year) == [2026])
        }
    }

    @Test func otherDataStartsAtAllYearsAgain() async throws {
        try await Self.withApp { app, database in
            try await Self.store("20260301", paid: "2026-03-02", in: database, app: app)
            let model = app.usdBalanceModel
            await model.load()
            model.selectedYear = 2026

            app.lockAfterFailedChange(
                .newCode(number: 2, created: civilDate("2026-10-17"), replacedLabel: nil, replacedNumber: 1))

            #expect(app.usdBalanceModel !== model)
            #expect(app.usdBalanceModel.selectedYear == nil)
            #expect(app.usdBalanceModel.data == nil)
        }
    }

    @Test func aRestoreStartsAtAllYearsAgain() async throws {
        try await Self.withApp { app, database in
            try await Self.store("20260301", paid: "2026-03-02", in: database, app: app)
            _ = try await app.backUpNow()
            let backup = try #require(try app.backups.localBackups().first)
            let model = app.usdBalanceModel
            await model.load()
            model.selectedYear = 2026

            _ = try await app.restoreWhileOpen(from: backup.url, recoveryCode: nil)

            #expect(app.usdBalanceModel !== model)
            #expect(app.usdBalanceModel.selectedYear == nil)
            #expect(app.usdBalanceModel.data == nil)
        }
    }

    // MARK: Loading

    @Test func aLoadThatFailsKeepsItsLineWhicheverYearIsChosenAfter() async throws {
        try await Self.withApp { app, database in
            let id = try await Self.store("20260301", paid: "2026-03-02", in: database, app: app)
            let model = app.usdBalanceModel
            await model.load()
            model.selectedYear = 2026
            #expect(model.data != nil)
            try await storeADayThatIsNone(asPaymentOf: id, in: database)

            await model.load()

            #expect(model.data == nil)
            #expect(model.errorText == "Zůstatek v USD se nepodařilo načíst.")

            model.selectedYear = nil

            #expect(model.data == nil)
            #expect(model.errorText == "Zůstatek v USD se nepodařilo načíst.")
        }
    }

    @Test func aLaterLoadPublishesAWriteAndANewRate() async throws {
        try await Self.withApp { app, database in
            let id = try await Self.store("20260301", paid: "2026-03-02", in: database, app: app)
            try await Self.store("20260401", paid: "2026-04-01", in: database, app: app)
            let model = app.usdBalanceModel
            await model.load()

            try await database.setKeptInUSD(false, invoiceID: id, today: app.today)
            await model.load()

            #expect(model.data?.figure == "10\u{00A0}000,00\u{00A0}USD")
            #expect(model.data?.comparison?.rows.first?.value == "210\u{00A0}000\u{00A0}Kč")

            try await database.insertCNBRates(dollarRows(from: "2026-10-16", through: "2026-10-16", rate: "22.000"))
            await model.load()

            #expect(model.data?.comparison?.rows.first?.value == "220\u{00A0}000\u{00A0}Kč")
        }
    }

    /// The first load waits for a yearly file while the data changes and a second load starts and finishes. The data
    /// then changes once more, which no load is told of, and the first load gets its file: the screen keeps what the
    /// second load found, so the first one has published nothing more.
    @Test func onlyTheNewestLoadIsPublished() async throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        let gate = Gate()
        let (url, file) = try Self.yearly(2025, answeredWith: 2025)
        let app = makeAppModel(
            in: directory, http: GatedHTTPClient(base: StubHTTPClient([url: file]), gate: gate))
        try await startFresh(app)
        let database = try #require(app.database)
        try await database.insertCNBRates(dollarRows(from: "2026-01-02", through: "2026-10-16", rate: "21.000"))
        let older = try await Self.store("20250901", paid: "2025-09-01", in: database, app: app)
        try await Self.store("20260301", paid: "2026-03-02", in: database, app: app)
        let model = app.usdBalanceModel

        let first = Task { await model.load() }
        try await waitUntil { model.data != nil }
        #expect(model.data?.figure == "20\u{00A0}000,00\u{00A0}USD")
        try await database.setKeptInUSD(false, invoiceID: older, today: app.today)
        let second = Task { await model.load() }
        // The second load needs no yearly file: the payment it finds is of 2026, whose rates are stored.
        await second.value
        #expect(model.data?.figure == "10\u{00A0}000,00\u{00A0}USD")
        try await database.setKeptInUSD(true, invoiceID: older, today: app.today)
        await gate.open()
        await first.value

        #expect(model.data?.figure == "10\u{00A0}000,00\u{00A0}USD")
    }

    // MARK: The yearly files of the ČNB

    @Test func aYearTheCacheLacksIsDownloadedAndItsValuesFollow() async throws {
        let (url, file) = try Self.yearly(2025, answeredWith: 2025)
        let http = StubHTTPClient([url: file])
        try await Self.withApp(ratesFrom: "2026-01-02", http: http) { app, database in
            try await Self.storeConversionOf2025(in: database, app: app)
            let model = app.usdBalanceModel

            await model.load()

            #expect(http.requests == [url])
            #expect(model.data?.conversions.map(\.rate) == ["20,721"])
            #expect(model.data?.conversions.map(\.value) == ["20\u{00A0}721\u{00A0}Kč"])

            await model.load()

            #expect(http.requests == [url])
        }
    }

    /// The files that answer for 2024 and 2025 hold only 2025, so 2024 stays without its rates.
    @Test func aYearThatWasFetchedIsNotAskedForAgainThatDay() async throws {
        let older = try Self.yearly(2024, answeredWith: 2025)
        let newer = try Self.yearly(2025, answeredWith: 2025)
        let http = StubHTTPClient([older.0: older.1, newer.0: newer.1])
        let clock = ManualClock(localNoon(2026, 10, 17))
        try await Self.withApp(ratesFrom: "2026-01-02", http: http, clock: clock) { app, database in
            try await Self.store("20240902", paid: "2024-09-02", in: database, app: app)
            let model = app.usdBalanceModel

            await model.load()
            await model.load()

            #expect(http.requests == [older.0, newer.0])

            app.handleDayChanged(civilDate("2026-10-19"))
            await model.load()

            #expect(http.requests == [older.0, newer.0, older.0])
        }
    }

    @Test func aDownloadThatFailsIsNotRepeatedWithinALoad() async throws {
        let http = StubHTTPClient()
        try await Self.withApp(ratesFrom: "2026-01-02", http: http) { app, database in
            try await Self.storeConversionOf2025(in: database, app: app)
            let model = app.usdBalanceModel

            await model.load()

            #expect(http.requests == [CNBEndpoints.yearly(2025)])
            #expect(model.data?.conversions.map(\.rate) == ["–"])
        }
    }

    @Test func nothingIsAskedForWhileNothingIsMarkedAndNothingConverted() async throws {
        let http = StubHTTPClient()
        try await Self.withApp(ratesFrom: nil, http: http) { app, database in
            try await Self.store("20250901", paid: "2025-09-01", kept: false, in: database, app: app)
            let model = app.usdBalanceModel

            await model.load()

            #expect(http.requests.isEmpty)
            #expect(model.years == [2025])
        }
    }

    // MARK: Removing a conversion

    /// The dialog stays up while the write runs, so it can be pressed again. Every press but the first does nothing:
    /// also one for another conversion, which the database would remove.
    @Test func aRemovalStartedWhileAnotherRunsDoesNothing() async throws {
        try await Self.withApp { app, database in
            try await Self.store("20250901", paid: "2025-09-01", in: database, app: app)
            for amount: Int64 in [100_000, 200_000] {
                try await UsdBalanceRepositoryTests.record(
                    amount, on: civilDate("2025-10-01"), today: app.today, in: database)
            }
            let model = app.usdBalanceModel
            await model.load()
            let ids = try await database.usdLedger(through: app.today).conversions.map(\.id)
            try #require(ids.count == 2)
            let version = app.reloadKey.dataVersion

            async let first = model.remove(ids[0])
            async let again = model.remove(ids[0])
            async let other = model.remove(ids[1])
            let removed = await [first, again, other]

            #expect(removed.filter(\.self).count == 1)
            #expect(try await UsdBalanceRepositoryTests.counts(in: database) == [1, 1, 1])
            #expect(app.reloadKey.dataVersion == version + 1)
        }
    }

    // MARK: The app

    /// The app holds the model of the screen (`AppModel.usdBalanceModel`), which so holds the app weakly: the app and
    /// its data go when nothing else holds them, also while a removal waits to be confirmed. What is left of the model
    /// has nothing to read, records nothing and removes nothing.
    @Test func theAppIsNotKeptAliveByTheUsdBalanceItHolds() async throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        weak var released: AppModel?
        var held: UsdBalanceModel?
        var id: Int64 = 0
        do {
            let app = makeAppModel(in: directory)
            try await startFresh(app)
            let database = try #require(app.database)
            try await database.insertCNBRates(
                dollarRows(from: "2025-01-02", through: "2026-10-16", rate: "21.000"))
            try await Self.storeConversionOf2025(in: database, app: app)
            let model = app.usdBalanceModel
            await model.load()
            id = try #require(try await database.usdLedger(through: app.today).conversions.first).id
            // As the screen asks the window for the dialog that removes the conversion.
            let summary = try #require(model.removalSummary(of: id))
            app.usdConversionRemoval = UsdConversionRemovalRequest(
                summary: summary, remove: { await model.remove(summary.conversionID) })
            held = model
            released = app
            await database.close()
        }

        #expect(released == nil)
        let orphan = try #require(held)
        #expect(orphan.data != nil)
        #expect(orphan.conversionSheet() == nil)
        #expect(await orphan.remove(id) == false)
        await orphan.loadFXStates()
        #expect(orphan.fxStates.map(\.year) == [2025])
        await orphan.load()
        #expect(orphan.errorText == UsdBalanceText.loadFailure)
        #expect(orphan.data == nil)
    }

    /// A load waits for the yearly files of the ČNB without holding the app.
    @Test func theAppIsNotKeptAliveByALoadThatWaitsForAYearlyFile() async throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        let gate = Gate()
        let (url, file) = try Self.yearly(2025, answeredWith: 2025)
        weak var released: AppModel?
        var held: UsdBalanceModel?
        var loading: Task<Void, Never>?
        do {
            let app = makeAppModel(
                in: directory, http: GatedHTTPClient(base: StubHTTPClient([url: file]), gate: gate))
            try await startFresh(app)
            let database = try #require(app.database)
            try await Self.store("20250901", paid: "2025-09-01", in: database, app: app)
            let model = app.usdBalanceModel
            loading = Task { await model.load() }
            try await waitUntil { model.data != nil }
            held = model
            released = app
        }

        // What the app had started lets go of it in its own time.
        try await waitUntil { released == nil }
        await gate.open()
        await loading?.value

        #expect(held?.errorText == UsdBalanceText.loadFailure)
        #expect(held?.data == nil)
    }

    // MARK: The way to the screen and from it

    @Test func showingTheBalanceSelectsAllYears() async throws {
        try await Self.withApp { app, database in
            try await Self.store("20260301", paid: "2026-03-02", in: database, app: app)
            await app.usdBalanceModel.load()
            app.usdBalanceModel.selectedYear = 2026

            app.showUsdBalance()

            #expect(app.screen == .usdBalance)
            #expect(app.usdBalanceModel.selectedYear == nil)
        }
    }

    @Test func openingAnInvoiceOfAYearShowsItInFakturyOfThatYear() async throws {
        try await EditorFixture.with { f in
            f.app.screen = .usdBalance
            f.app.searchText = "nothing has these words"

            f.app.openInvoice(10, year: 2025)

            #expect(f.app.screen == .invoices)
            #expect(f.app.asOf.year == 2025)
            #expect(f.app.pendingDetailInvoiceID == 10)
            #expect(f.app.searchText.isEmpty)
        }
    }

    @Test func openingAnInvoiceWithoutAYearKeepsTheYearAndTheSearch() async throws {
        try await EditorFixture.with { f in
            f.app.selectYear(2025)
            f.app.searchText = "alfa"

            f.app.openInvoice(10)

            #expect(f.app.screen == .invoices)
            #expect(f.app.asOf.year == 2025)
            #expect(f.app.searchText == "alfa")
        }
    }

    @Test(arguments: [true, false])
    func withAnUnsavedEditorTheYearChangesOnlyAfterZahodit(discards: Bool) async throws {
        try await EditorFixture.with { f in
            f.app.startNewInvoice(templateID: f.dollarTemplate.id)
            await f.app.openEditor()
            f.app.editor?.note = "Typed note"
            f.app.screen = .usdBalance

            f.app.openInvoice(10, year: 2025)

            #expect(f.app.pendingDiscard == .openInvoice(10, year: 2025))
            #expect(f.app.asOf.year == 2026)
            #expect(f.app.screen == .usdBalance)

            if discards {
                f.app.confirmDiscard()
                #expect(f.app.asOf.year == 2025)
                #expect(f.app.pendingDetailInvoiceID == 10)
            } else {
                f.app.cancelDiscard()
                #expect(f.app.asOf.year == 2026)
                #expect(f.app.pendingDetailInvoiceID == nil)
            }
            #expect(f.app.screen == .invoices)
        }
    }
}
