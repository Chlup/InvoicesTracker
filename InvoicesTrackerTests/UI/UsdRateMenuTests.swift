import Foundation
import Testing
@testable import InvoicesTracker

/// The rate capsule and its menu while Zůstatek v USD shows all years: what they say of years in the states a year can
/// be in (`UsdRateMenuBuilder`), and a switch of one year (`UsdRateMenuModel`), as of 17. 10. 2026. The data is
/// invented; 2025 has the uniform rates that ship with the app and 2026 has none.
@Suite(.settlesBackups)
@MainActor
struct UsdRateMenuTests {
    private static let today = civilDate("2026-10-17")

    /// A year paid in dollars that was set to `chosen`, with a uniform rate of `rate` crowns of `origin`, or without
    /// one.
    private static func state(
        _ year: Int, _ chosen: IncomeFXMethod, rate: String? = "22.00", origin: UniformRateOrigin = .manual
    ) -> YearFXState {
        let rates = rate.map {
            UniformRate(
                year: year, currency: .usd, amount: 1, rate: decimal($0), instruction: "", origin: origin,
                computedMonths: origin == .computed ? 9 : nil)
        }
        return YearFXState(
            year: year, chosen: chosen, rates: rates.map { [$0] } ?? [], paidCurrencies: [.usd], today: today)
    }

    // MARK: The capsule

    @Test func theCapsuleOfYearsAllAtTheDailyRatesSaysSoWithoutATint() {
        let capsule = UsdRateMenuBuilder.capsule(states: [Self.state(2026, .cnbDaily), Self.state(2025, .cnbDaily)])

        #expect(capsule.title == "Denní kurz")
        #expect(capsule.tone == .daily)
        #expect(capsule.accessibilityLabel == "Přepočet cizích měn: denní kurz")
    }

    @Test func theCapsuleOfYearsAllAtTheirUniformRatesIsBlue() {
        let capsule = UsdRateMenuBuilder.capsule(states: [Self.state(2025, .uniform), Self.state(2024, .uniform)])

        #expect(capsule.title == "Jednotný kurz")
        #expect(capsule.tone == .uniform)
        #expect(capsule.accessibilityLabel == "Přepočet cizích měn: jednotný kurz")
    }

    @Test func theCapsuleOfUniformYearsWithAComputedRateIsPreliminaryAndOrange() {
        let capsule = UsdRateMenuBuilder.capsule(states: [
            Self.state(2026, .uniform, origin: .computed), Self.state(2025, .uniform),
        ])

        #expect(capsule.title == "Jednotný kurz · předběžný")
        #expect(capsule.tone == .preliminary)
        #expect(capsule.accessibilityLabel == "Přepočet cizích měn: jednotný kurz · předběžný")
    }

    /// Years that differ read "Kurz podle roku", blue with a uniform year and orange with a computed one. A year set to
    /// the uniform rate it does not have converts at the daily rates, and so counts as one of them.
    @Test func theCapsuleOfYearsThatDifferSaysTheRateGoesByTheYear() {
        let mixed = UsdRateMenuBuilder.capsule(states: [Self.state(2026, .cnbDaily), Self.state(2025, .uniform)])
        let computed = UsdRateMenuBuilder.capsule(states: [
            Self.state(2026, .uniform, origin: .computed), Self.state(2025, .cnbDaily),
        ])
        let lacking = UsdRateMenuBuilder.capsule(states: [
            Self.state(2026, .uniform, rate: nil), Self.state(2025, .cnbDaily),
        ])

        #expect(mixed.title == "Kurz podle roku")
        #expect(mixed.tone == .uniform)
        #expect(mixed.accessibilityLabel == "Přepočet cizích měn: kurz podle roku")
        #expect(computed.title == "Kurz podle roku")
        #expect(computed.tone == .preliminary)
        #expect(lacking.title == "Denní kurz")
        #expect(lacking.tone == .daily)
    }

    // MARK: The menu

    @Test func theMenuHasARowForEachYearWithItsUniformRateAndTheSideThatIsOn() {
        let content = UsdRateMenuBuilder.content(states: [
            Self.state(2026, .uniform, rate: nil), Self.state(2025, .uniform, rate: "21.35", origin: .computed),
            Self.state(2024, .cnbDaily, rate: "21.84"),
        ])

        #expect(content.heading == "Kurz, kterým se počítá příjem z plateb")
        #expect(
            content.note
                == "Volba platí pro celou aplikaci a každý rok si ji pamatuje zvlášť. Tady určuje, s čím se dnešní"
                + " kurz porovnává.")
        #expect(
            content.rows == [
                UsdRateMenuRow(
                    year: 2026, detail: "jednotný kurz zatím není", isUniform: false, canChooseUniform: false),
                UsdRateMenuRow(
                    year: 2025, detail: "jednotný ≈ 21,35\u{00A0}Kč, předběžný", isUniform: true,
                    canChooseUniform: true),
                UsdRateMenuRow(
                    year: 2024, detail: "jednotný = 21,84\u{00A0}Kč", isUniform: false, canChooseUniform: true),
            ])
    }

    // MARK: A switch

    /// An app model that has gone through the first launch, with a payment in dollars in 2025 and one in 2026, its
    /// screen Zůstatek v USD loaded and the choices of 2025 stored.
    private func makeApp(in directory: URL) async throws -> (app: AppModel, database: Database) {
        let app = makeAppModel(in: directory)
        try await startFresh(app)
        let database = try #require(app.database)
        try await database.insertCNBRates(try cnbYearlyRows([2025, 2026]).filter { $0.currency == .usd })
        try await database.saveYearSettings(YearSettings(year: 2025))
        for (number, day) in [("20250901", "2025-09-01"), ("20260301", "2026-03-02")] {
            var invoice = UsdBalanceRepositoryTests.invoice(number, paid: day)
            invoice.payment = try await app.convert(invoice, paidOn: civilDate(day), method: .cnbDaily, in: database)
            try await database.saveInvoice(invoice)
        }
        await app.didWrite()
        await app.usdBalanceModel.load()
        return (app, database)
    }

    @Test func aSwitchChangesItsYearAloneAndTheMenuShowsTheNewState() async throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        let (app, database) = try await makeApp(in: directory)
        let menu = UsdRateMenuModel(app: app)
        #expect(menu.content.rows.map(\.year) == [2026, 2025])
        #expect(menu.content.rows.map(\.isUniform) == [false, false])

        await menu.choose(.uniform, year: 2025)

        #expect(menu.failure == nil)
        #expect(!menu.isChoosing)
        #expect(menu.content.rows.map(\.isUniform) == [false, true])
        #expect(try await database.yearSettings(2025).incomeFXMethod == .uniform)
        #expect(try await database.storedSettingsYears() == [2025, 2026])
        #expect(try await database.yearSettings(2026).incomeFXMethod == .cnbDaily)

        await menu.choose(.cnbDaily, year: 2025)

        #expect(menu.content.rows.map(\.isUniform) == [false, false])
    }

    @Test func aSwitchThatCannotBeSavedIsSaidInTheMenuAndGoesAwayWithTheNextOne() async throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        let (app, database) = try await makeApp(in: directory)
        let menu = UsdRateMenuModel(app: app)
        try await setDatabaseReadOnly(true, database)

        await menu.choose(.uniform, year: 2025)

        #expect(menu.failure == "Změnu se nepodařilo uložit.")
        #expect(menu.content.rows.map(\.isUniform) == [false, false])

        try await setDatabaseReadOnly(false, database)
        await menu.choose(.uniform, year: 2025)

        #expect(menu.failure == nil)
        #expect(menu.content.rows.map(\.isUniform) == [false, true])
    }

    /// While a choice waits for its turn and is stored, the menu says it is choosing, so that its switches wait.
    @Test(.hangGuard)
    func theSwitchesWaitWhileAChoiceIsMade() async throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        let (app, _) = try await makeApp(in: directory)
        let menu = UsdRateMenuModel(app: app)
        let gate = Gate()
        let holding = Task { await app.convertPaymentsInTurn { _ in await gate.pass() } }
        await gate.untilARequestWaits()

        let choice = Task { await menu.choose(.uniform, year: 2025) }
        try await waitUntil { menu.isChoosing }
        await gate.open()

        await choice.value
        _ = await holding.value
        #expect(!menu.isChoosing)
    }

    // MARK: The ordinary menu of another year

    /// With one year chosen on Zůstatek v USD the menu is about that year, whatever the year of the app is.
    @Test func theOrdinaryMenuOfAGivenYearIsAboutThatYear() async throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        let (app, database) = try await makeApp(in: directory)
        #expect(app.asOf.year == 2026)
        let menu = RateMenuModel(app: app, year: 2025, screen: .usdBalance)

        await menu.load()

        #expect(menu.content?.heading == "Cizí měny v roce 2025")
        #expect(menu.content?.items.map(\.isEnabled) == [true, true])

        #expect(await menu.choose(.uniform))

        #expect(try await database.yearSettings(2025).incomeFXMethod == .uniform)
        #expect(app.usdBalanceModel.fxStates.map(\.effective) == [.cnbDaily, .uniform])
        #expect(app.asOf.year == 2026)
    }

    /// The model of the screen knows how the current year converts its income although no dollars came in it, and does
    /// not list it.
    @Test func theCurrentYearIsKnownWithoutDollarsAndNotListed() async throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        let app = makeAppModel(in: directory)
        try await startFresh(app)

        await app.usdBalanceModel.load()

        #expect(app.usdBalanceModel.fxState(year: 2026)?.year == 2026)
        #expect(app.usdBalanceModel.years.isEmpty)
        #expect(app.usdBalanceModel.fxStates.isEmpty)
    }
}
