import Foundation
import Observation

/// The model of Zůstatek v USD: loads the dollars of the invoices, their conversions and the dollar rates, keeps the
/// year the screen shows, and turns them into what the screen says (`UsdBalanceBuilder`).
///
/// The year is the screen's own and has nothing to do with the year of the app. It starts at all years, is not stored,
/// and other data gets a new model. Choosing a year builds the data again from what is loaded.
///
/// The screen loads again whenever what the data depends on changes (`AppModel.reloadKey`), and only the newest load
/// shows its result. A load publishes what the cache of the ČNB can value first. Then it asks for the yearly files of
/// the years that lack rates, by the rules of `RateYearFetches`, and reads once more; nothing is asked for while
/// nothing is marked and nothing converted. A load that fails shows a line in place of the page.
///
/// The app holds this model (`AppModel.usdBalanceModel`), so the model holds the app weakly: otherwise neither of them
/// would ever be released. A model whose app has gone has nothing to read and nothing to change: a load shows the line
/// of a failed one, and no conversion is recorded or removed. A load does not hold the app while it waits for the
/// yearly files either.
@MainActor
@Observable
final class UsdBalanceModel {
    /// The year whose payments the screen shows, or nil for all years.
    var selectedYear: Int? {
        didSet {
            if selectedYear != oldValue {
                rebuild()
            }
        }
    }

    /// What the chart shows. Like the year it is the screen's own, is not stored and starts anew with a new model.
    var chartMode = UsdTrendMode.difference

    /// The dollars of the invoices as the last load found them.
    private(set) var ledger = UsdLedger(holdings: [])

    /// The dollar rates the last load found.
    private(set) var rates = UsdRates(rows: [])

    /// What the screen shows: nil until the first load has finished, and after a load that failed.
    private(set) var data: UsdBalanceData?

    /// What the screen says in place of the page when the last load failed, otherwise nil.
    private(set) var errorText: String?

    /// How the years the last load listed convert their income.
    private var loadedStates: [YearFXState] = []

    /// The today of the last load, or nil while there is none that succeeded.
    @ObservationIgnored private var loadedDay: CivilDate?

    /// How many loads have started. Only the latest one may show its result.
    @ObservationIgnored private var loadsStarted = 0

    /// Whether a conversion is being removed.
    @ObservationIgnored private var isRemoving = false

    /// The app, held weakly: it holds this model (`AppModel.usdBalanceModel`).
    @ObservationIgnored private weak var app: AppModel?

    init(app: AppModel) {
        self.app = app
    }

    /// The years to choose from, newest first: those in which a payment came that can hold dollars, and the selected
    /// year while it is selected, also when its last payment is gone.
    var years: [Int] {
        var years = Set(ledger.years)
        if let selectedYear {
            years.insert(selectedYear)
        }
        return years.sorted(by: >)
    }

    /// How each listed year converts its income, one for each of `years`.
    var fxStates: [YearFXState] {
        let listed = Set(years)
        return loadedStates.filter { listed.contains($0.year) }
    }

    /// How `year` converts its income, as the last load found it, for a listed year and for the current year, whose
    /// rate menu the toolbar has while no year is listed. Nil for another year, and before the first load.
    func fxState(year: Int) -> YearFXState? {
        loadedStates.first { $0.year == year }
    }

    // MARK: Conversions

    /// The sheet that records a conversion, on the ledger and the rates that are loaded, all years of them. Nil when
    /// the app has gone, which leaves nothing to record into.
    func conversionSheet() -> UsdConversionSheetModel? {
        app.map { UsdConversionSheetModel(app: $0, ledger: ledger, rates: rates, fxStates: loadedStates) }
    }

    /// What the dialog that removes the conversion `id` says, or nil when nothing loaded has it.
    func removalSummary(of id: Int64) -> UsdRemovalSummary? {
        UsdRemovalBuilder.summary(of: id, ledger: ledger, rates: rates)
    }

    /// Removes the conversion `id`, tells the app of the write and says so in the banner. Returns whether it was
    /// removed. A model of data that were replaced or locked, or whose app has gone, removes nothing, and neither does
    /// a second call while one runs. A failure is logged.
    func remove(_ id: Int64) async -> Bool {
        guard !isRemoving, let app, app.usdBalanceModel === self, let database = app.database,
            let summary = removalSummary(of: id)
        else {
            return false
        }
        isRemoving = true
        defer { isRemoving = false }
        do {
            guard try await database.removeUsdConversion(id: id) else { return false }
        } catch {
            AppModel.log("Removing a conversion of dollars", failedWith: error)
            return false
        }
        await app.didWrite()
        app.showBanner(summary.banner)
        return true
    }

    // MARK: Loading

    /// Reads again how the years convert their income and builds the data again with it, so that the capsule and the
    /// menu show a choice as soon as it is stored. Nothing else is taken over and no yearly file is asked for: the load
    /// that the write of the choice starts does that. A failure is logged and leaves what was loaded.
    func loadFXStates() async {
        guard let app, let database = app.database else { return }
        do {
            loadedStates = try await database.usdBalanceSource(selectedYear: selectedYear, today: app.today).fxStates
            rebuild()
        } catch {
            AppModel.log("Reading the conversions of the years of Zůstatek v USD", failedWith: error)
        }
    }

    /// Loads the data as of today, as the type describes. A failure is logged (the domain and the code of the error
    /// alone) and shows `errorText`.
    func load() async {
        loadsStarted += 1
        let thisLoad = loadsStarted
        do {
            let start = try loadStart()
            guard let missing = try await read(start.database, today: start.today, load: thisLoad), !missing.isEmpty
            else {
                return
            }
            let refresh = start.refresh
            try await start.fetches.fetch(missing, for: start.attempt) { years in
                guard let refresh else { return false }
                return await refresh.fetchYears(years)
            }
            guard thisLoad == loadsStarted else { return }
            _ = try await read(start.database, today: start.today, load: thisLoad)
        } catch is CancellationError {
            return
        } catch {
            guard thisLoad == loadsStarted else { return }
            AppModel.log("Loading Zůstatek v USD", failedWith: error)
            ledger = UsdLedger(holdings: [])
            rates = UsdRates(rows: [])
            loadedStates = []
            // Nothing is loaded, so a choice of a year must not build a page of no data in place of the line.
            loadedDay = nil
            data = nil
            errorText = UsdBalanceText.loadFailure
        }
    }

    /// What a load takes from the app before it reads anything. None of it keeps the app alive, so a load that waits
    /// does not either.
    private struct LoadStart {
        let database: Database
        let today: CivilDate
        let fetches: RateYearFetches

        /// This load among those that ask for yearly files.
        let attempt: RateYearFetches.Load
        let refresh: RefreshCoordinator?
    }

    /// Throws `VaultError.locked` while the data is locked and once the app has gone.
    private func loadStart() throws -> LoadStart {
        guard let app, let database = app.database else { throw VaultError.locked }
        let today = app.today
        return LoadStart(
            database: database, today: today, fetches: app.rateYearFetches,
            attempt: app.rateYearFetches.startLoad(database: database, today: today), refresh: app.refresh)
    }

    /// Reads and publishes the data as of `today`, and returns the years whose rates it lacks, or nil when a newer load
    /// than `load` has started and nothing was published. Throws `VaultError.locked`, publishing nothing, when the app
    /// has gone while the data was read.
    private func read(_ database: Database, today: CivilDate, load: Int) async throws -> Set<Int>? {
        let source = try await database.usdBalanceSource(selectedYear: selectedYear, today: today)
        guard load == loadsStarted else { return nil }
        guard let app else { throw VaultError.locked }
        ledger = source.ledger
        rates = source.rates
        loadedStates = source.fxStates
        loadedDay = today
        errorText = nil
        rebuild()
        guard let first = source.firstDay else { return [] }
        let expected = RefreshPlanner.expectedNewestDeclaration(now: app.dependencies.clock.now())
        return Set(source.rates.missingYears(from: first, through: today, expectedNewest: expected))
    }

    /// Builds `data` for the selected year from what the last load found. Nothing while there is no load to build from.
    private func rebuild() {
        guard let loadedDay else { return }
        data = UsdBalanceBuilder.build(
            UsdBalanceInput(
                ledger: ledger, rates: rates, fxStates: loadedStates, year: selectedYear, today: loadedDay))
    }
}
