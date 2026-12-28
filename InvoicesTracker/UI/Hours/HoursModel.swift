import Foundation
import Observation

/// The model of Hodiny: holds the month and the day that are shown, loads the data of the month, turns it into view
/// data (`HoursBuilder`) and saves what the person types. The app holds the one model of the screen
/// (`AppModel.hoursModel`), and the model holds the app weakly.
///
/// - The month and its year are the screen's own and are not stored; the year of the app stays as it is. Until another
///   month is picked, the screen follows the current one, also over midnight, and today is selected in it. A picked
///   month has no day selected. Picking the current month follows it again. A selected today moves on with the day.
/// - A load reads the shown month in one call (`Database.hoursSource(month:today:)`). The screen loads again whenever
///   the month or what the data depends on (`AppModel.reloadKey`) changes. Only the newest load shows its result, and
///   the data of the last one stays until then, so that the screen does not flash empty: until a picked month is
///   loaded, the cards show the month before, and what is typed into them is that month's. A load that fails is logged
///   (the domain and the code of the error alone) and shows a line in place of the data. A load that is cancelled
///   keeps what was shown.
/// - A change – hours of a day, further hours of a month, a rate or a template – shows at once and waits to be saved
///   (`HoursChanges`): `saveDelay` after the last change, and at once when the field, the day or the month is left, a
///   template is chosen, an invoice is asked for, or the app quits (`saveNow()`). It carries the day or the month it
///   was made for, with the pay that month showed, so it is stored there whatever is shown by then. What is shown is
///   always what was read with the changes that are being written and those that wait over it, so a load that read
///   before a save never brings back an older value. A load during which a save ended reads again for the same reason.
/// - A save that fails is logged, its changes are dropped, and the screen says so and loads what is stored. The message
///   goes with the next change, with another month and with a button of the invoice.
/// - A change belongs to the data that was open when it was made, the `Database` object, which a restore or an unlock
///   replaces with another: it is written into that data alone. One whose data is no longer open when it would be saved
///   is dropped and logged, and the screen says nothing of it. When the app opens other data or lets the data go, it
///   retires its model (`retire()`), which saves and loads nothing from then on.
/// - A typed text stays in its field until editing ends, and is read key by key. Hours out of their range count as the
///   end of it and a fraction as its whole part; a text that is no number, or an empty one, keeps the hours there are.
///   A field that hands back the text it shows, with no key typed into it, changes nothing: SwiftUI does that as its
///   editing ends.
/// - An emptied rate is one that is not entered. A text that is no rate changes nothing while the typing goes on, as it
///   may be on its way to one. When the typing ends with it – it pauses for `saveDelay`, the field is left, an invoice
///   is asked for, another month is shown, a new day comes or the app quits – the month has the rate again that it had
///   before the edit, also when a readable beginning of the text was saved meanwhile (`takeBackRate()`).
@MainActor
@Observable
final class HoursModel: SavesTypedInput {
    /// What the screen says in place of its cards when the data cannot be loaded.
    static let loadFailureText = "Hodiny se nepodařilo načíst."

    /// What the screen shows: nil until the first load has finished, and after a load that failed.
    private(set) var data: HoursData?

    /// What the screen says in place of its cards when the last load failed, otherwise nil. The row of months stays.
    private(set) var errorText: String?

    /// The month the person picked, or nil while the screen follows the current one.
    private var pickedMonth: YearMonth?

    /// The years that have hours, as the last load found them, with the years of the changes made since.
    private var yearsWithHours: [Int] = []

    /// How the year of the last load converts its income.
    private var loadedFXState: YearFXState?

    /// The app, held weakly: it holds this model (`AppModel.hoursModel`).
    @ObservationIgnored private weak var app: AppModel?

    /// How long after the last change it is saved.
    private let saveDelay: Duration

    /// The wait before a save.
    private let saveTimer: DebounceTimer

    /// The wait before the field of the rate says that its text is no rate.
    private let refusalTimer: DebounceTimer

    /// The data of the month as it is stored: what the last load read, with the saves that have ended since. Nil before
    /// the first load and after a load that failed, when there is nothing to change.
    @ObservationIgnored private var loaded: HoursSource?

    /// The data `loaded` was read from. The changes made on the screen belong to it.
    @ObservationIgnored private weak var loadedFrom: Database?

    /// The day the screen took for today when it last loaded, for it to notice a new one (`followToday()`).
    @ObservationIgnored private var knownToday: CivilDate

    /// The day whose detail is open, if any.
    @ObservationIgnored private var selectedDay: CivilDate?

    /// The text of the field of the selected day while it is edited. It goes whenever another day is selected.
    @ObservationIgnored private var typedDeviation: String?

    /// The text of the field of the further hours while it is edited. It belongs to the month of `loaded` and goes when
    /// another one is loaded.
    @ObservationIgnored private var typedExtraHours: String?

    /// The edit of the rate, from the first key typed into its field until the field is left. It belongs to the month
    /// of `loaded`, as `typedExtraHours` does.
    @ObservationIgnored private var rateEdit: RateEdit?

    /// Whether the screen says that a change could not be saved.
    @ObservationIgnored private var saveFailed = false

    /// The changes that wait to be saved.
    @ObservationIgnored private var waiting = HoursChanges()

    /// The data the waiting changes were made on, nil when none wait. They are written into it alone (`saveNow()`).
    @ObservationIgnored private var changesBelongTo: Database?

    /// The changes that are being written, and the data they are written into.
    @ObservationIgnored private var running: (changes: HoursChanges, database: Database)?

    /// The write that runs. It returns whether the changes were stored.
    @ObservationIgnored private var writeTask: Task<Bool, Never>?

    /// How many loads have started. Only the latest one may show its result.
    @ObservationIgnored private var loadsStarted = 0

    /// How many saves have ended with their changes stored. A load reads again when one ended while it read.
    @ObservationIgnored private var savesFinished = 0

    /// Whether a button of the invoice is being carried out (`act(_:)`).
    @ObservationIgnored private var isActing = false

    /// Whether the app has replaced this model (`retire()`): it then saves and loads nothing, and the screen reads the
    /// app's new model.
    @ObservationIgnored private var isRetired = false

    /// A model of `app` that shows the current month with today selected. It saves `saveDelay` after the last change,
    /// and says that a typed text is no rate `saveDelay` after the last key, waiting both out with `wait`, which a test
    /// replaces with a wait that it ends itself.
    init(
        app: AppModel, saveDelay: Duration = .milliseconds(500),
        wait: @escaping DebounceTimer.Wait = { try await Task.sleep(for: $0) }
    ) {
        self.app = app
        self.saveDelay = saveDelay
        saveTimer = DebounceTimer(wait: wait)
        refusalTimer = DebounceTimer(wait: wait)
        knownToday = app.today
        selectedDay = app.today
    }

    /// An edit of the rate.
    private struct RateEdit {
        /// What the text means.
        enum Reading {
            /// A rate, or none when the field is empty.
            case rate

            /// No rate, while the typing goes on: the text may be on its way to one.
            case unfinished

            /// No rate, and the field says so.
            case refused
        }

        /// The rate the month showed when the typing began, nil when none was entered.
        let rateBefore: Int64?

        var text: String
        var reading = Reading.rate

        /// Whether the edit has changed the rate of the month from `rateBefore`, and that was not taken back.
        var hasChangedRate = false

        /// Whether the month has a rate that the text no longer means: that of a readable beginning of it.
        var leavesBeginning: Bool {
            hasChangedRate && reading != .rate
        }
    }

    // MARK: The month, the year and the day

    /// The month that is shown: the picked one, or the current month while none is picked.
    var month: YearMonth {
        pickedMonth ?? YearMonth(of: today)
    }

    /// The row of months of the shown year. It needs no loaded data.
    var monthRow: HoursMonthRow {
        HoursBuilder.monthRow(selected: month, today: today)
    }

    /// The years to choose from, newest first: those of the app, those that have hours and the shown one, never a year
    /// after the current one.
    var years: [Int] {
        Set(app?.years ?? []).union(yearsWithHours).union([month.year])
            .filter { $0 <= today.year }.sorted(by: >)
    }

    /// How `year` converts its income, when it is the year the last load read. Nil for another year, before the first
    /// load and after a load that failed.
    func fxState(year: Int) -> YearFXState? {
        loadedFXState?.year == year ? loadedFXState : nil
    }

    /// Today as the app has it, or as the model last knew it once the app has gone.
    private var today: CivilDate {
        app?.today ?? knownToday
    }

    /// Shows `month`, 1 to 12, of the shown year. The screen loads it.
    func selectMonth(_ month: Int) {
        guard let picked = YearMonth(year: self.month.year, month: month) else { return }
        show(picked)
    }

    /// Shows the same month of `year`, which is not after the current one. The year of the app stays as it is.
    func selectYear(_ year: Int) {
        guard year <= today.year, let picked = YearMonth(year: year, month: month.month) else { return }
        show(picked)
    }

    /// Shows the current month, and follows it from now on.
    func returnToCurrentMonth() {
        show(YearMonth(of: today))
    }

    /// Shows `month`, after what was typed has been handed over to be saved now. The current month is followed from now
    /// on and has today selected; another one has no day selected. The month that is shown already keeps its day.
    private func show(_ month: YearMonth) {
        endTyping()
        if month != self.month {
            selectedDay = month.contains(today) ? today : nil
            saveFailed = false
        }
        pickedMonth = month.contains(today) ? nil : month
        rebuild()
        saveWithoutDelay()
    }

    /// Opens the detail of `day`, a day of the shown month, or closes it when it is open already. What was typed for
    /// the day before is saved now.
    func selectDay(_ day: CivilDate) {
        guard month.contains(day) else { return }
        open(day == selectedDay ? nil : day)
    }

    /// Closes the detail of the day. What was typed for it is saved now.
    func closeDay() {
        open(nil)
    }

    /// Opens the detail of `day`, or none, in place of the one that is open, whose typed text goes.
    private func open(_ day: CivilDate?) {
        typedDeviation = nil
        selectedDay = day
        rebuild()
        saveWithoutDelay()
    }

    /// Takes a new day over: a screen that follows the current month selects today when a new month has come, and a
    /// selected today moves on to the new day. What was typed for the day before is saved for it now. A rate whose text
    /// is none goes back to what it was, and the text stays in its field while the month does.
    private func followToday() {
        let before = knownToday
        guard today != before else { return }
        knownToday = today
        takeBackRate()
        let entersNewMonth = pickedMonth == nil && !YearMonth(of: before).contains(today)
        if entersNewMonth || (selectedDay == before && month.contains(today)) {
            open(today)
        }
    }

    // MARK: Loading

    /// How a load ended.
    private enum LoadEnd {
        /// It shows what it read, or that it failed.
        case shown

        /// A newer load has started, which shows its own result.
        case replaced

        /// It was cancelled, other data was opened, or the model has been retired: nothing was shown.
        case dropped
    }

    /// Loads the shown month, as the type describes. Changes that wait but were made on other data than the data open
    /// now are dropped first (`dropStaleChanges()`). The model is known to the app from its first load on, so that a
    /// quit saves what waits (`hasUnsavedInput`). A model whose app has gone has nothing to read, and shows
    /// `errorText`; a retired model loads nothing.
    func load() async {
        _ = await loadMonth()
    }

    /// Loads the shown month and returns how that ended. The month is read again when another one was picked in the
    /// meantime.
    ///
    /// It is also read again when a save ended in the meantime. That is a safeguard: a read that came before the save
    /// normally returns before the save has ended, while its changes still lie over what was read. Nothing promises
    /// that order, though, and the other way round the older values would show, or go into an invoice (`act(_:)`).
    private func loadMonth() async -> LoadEnd {
        guard !isRetired else { return .dropped }
        app?.quitFlushes.register(self)
        loadsStarted += 1
        let thisLoad = loadsStarted
        let openData = app?.database
        dropStaleChanges()
        followToday()
        do {
            while true {
                let (month, saves) = (self.month, savesFinished)
                guard let openData else { throw VaultError.locked }
                let read = try await openData.hoursSource(month: month, today: today)
                if let end = endBeforeShowing(thisLoad, readFrom: openData) {
                    return end
                }
                if month == self.month, saves == savesFinished {
                    take(read, from: openData)
                    return .shown
                }
            }
        } catch is CancellationError {
            return .dropped
        } catch {
            if let end = endBeforeShowing(thisLoad, readFrom: openData) {
                return end
            }
            AppModel.log("Loading Hodiny", failedWith: error)
            showFailedLoad()
            return .shown
        }
    }

    /// How the load numbered `load`, which started while the app had `database` open (nil when it had none), ended
    /// without showing what it read, or nil when it may show it: it is the newest load and was not cancelled, the model
    /// has not been retired, and the data open now is still `database`.
    private func endBeforeShowing(_ load: Int, readFrom database: Database?) -> LoadEnd? {
        if Task.isCancelled || isRetired || app?.database !== database {
            return .dropped
        }
        return load == loadsStarted ? nil : .replaced
    }

    /// Shows `source`, which was read from `database`. The texts typed into the fields of another month, or of other
    /// data, go, and what they changed in that month is saved now.
    private func take(_ source: HoursSource, from database: Database) {
        if loadedFrom !== database {
            dropTypedTexts()
        } else if loaded?.month != source.month {
            endTyping()
            saveWithoutDelay()
        }
        loaded = source
        loadedFrom = database
        loadedFXState = source.fxState
        errorText = nil
        rebuild()
    }

    /// Shows `errorText` in place of the data, and saves what was typed. The years to choose from stay, so that another
    /// one can be picked.
    private func showFailedLoad() {
        endTyping()
        saveWithoutDelay()
        loaded = nil
        loadedFrom = nil
        loadedFXState = nil
        data = nil
        errorText = Self.loadFailureText
    }

    /// Reads again how the shown year converts its income, so that the capsule and the menu show a choice as soon as it
    /// is stored. The estimate in crowns follows with the load that the write of the choice starts. A failure is logged
    /// and leaves what was loaded.
    func loadFXState() async {
        guard !isRetired, let database = app?.database else { return }
        let year = month.year
        do {
            let state = try await database.fxState(year: year, today: today)
            guard !isRetired, app?.database === database, month.year == year else { return }
            loadedFXState = state
        } catch {
            AppModel.log("Reading the conversion of the year of Hodiny", failedWith: error)
        }
    }

    // MARK: The hours of the day

    /// `text` has been typed into the field of the open day, which keeps it until editing ends. The whole hours it
    /// means, held to the range of the day (`HoursBuilder.deviation(from:on:)`), become the deviation at once. An empty
    /// text, or one that is no number, keeps the deviation there is.
    func typeDeviation(_ text: String) {
        guard takesChanges, let day = data?.day, typedDeviation != nil || text != day.fieldText else { return }
        typedDeviation = text
        if let typed = HoursBuilder.deviation(from: text, on: day.day) {
            store(deviation: typed.hours, on: day.day)
        }
        rebuild()
    }

    /// The person has left the field of the open day: it shows the deviation again in place of what was typed, and what
    /// waits is saved now.
    func endDeviationEditing() {
        typedDeviation = nil
        rebuild()
        saveWithoutDelay()
    }

    /// Adds `hours` to the deviation of the open day, held to the range of the day.
    func changeDeviation(by hours: Int) {
        guard let source = shownSource(), let day = data?.day?.day else { return }
        setDeviation((source.deviations[day] ?? 0) + hours)
    }

    /// Makes `hours`, held to the range of the day, the deviation of the open day, in place of what is being typed.
    func setDeviation(_ hours: Int) {
        guard takesChanges, let day = data?.day?.day else { return }
        typedDeviation = nil
        store(deviation: Self.held(hours, to: WorkHours.deviationRange(on: day)), on: day)
        rebuild()
    }

    /// Notes that `day`, a day of the loaded month, differs from its regular hours by `hours` from now on. Nothing is
    /// saved when it does already.
    private func store(deviation hours: Int, on day: CivilDate) {
        guard let source = shownSource(), hours != source.deviations[day] ?? 0 else { return }
        let fixing = shownPay(in: source)
        change { $0.days[day] = WorkDayChange(day: day, hours: hours, fixing: fixing) }
    }

    // MARK: The further hours of the month

    /// `text` has been typed into the field of the further hours, which keeps it until editing ends. The whole hours it
    /// means, held to their range (`HoursBuilder.extraHours(from:)`), become the further hours of the month at once. An
    /// empty text, or one that is no number, keeps the hours there are.
    func typeExtraHours(_ text: String) {
        guard takesChanges, let field = data?.extraHours, typedExtraHours != nil || text != field.fieldText else {
            return
        }
        typedExtraHours = text
        if let typed = HoursBuilder.extraHours(from: text) {
            store(extraHours: typed.hours)
        }
        rebuild()
    }

    /// The person has left the field of the further hours: it shows them again in place of what was typed, and what
    /// waits is saved now.
    func endExtraHoursEditing() {
        typedExtraHours = nil
        rebuild()
        saveWithoutDelay()
    }

    /// Adds `hours` to the further hours of the month, held to their range, in place of what is being typed.
    func changeExtraHours(by hours: Int) {
        guard takesChanges, let source = shownSource() else { return }
        typedExtraHours = nil
        store(extraHours: Self.held(source.extraHours + hours, to: WorkHours.extraHoursRange))
        rebuild()
    }

    /// Notes that the loaded month has `hours` further hours from now on. Nothing is saved when it has them already.
    private func store(extraHours hours: Int) {
        guard let source = shownSource(), hours != source.extraHours else { return }
        let month = source.month
        let fixing = shownPay(in: source)
        change { $0.months[month] = WorkMonthChange(month: month, hours: hours, fixing: fixing) }
    }

    /// `hours`, or the end of `range` they lie beyond.
    private static func held(_ hours: Int, to range: ClosedRange<Int>) -> Int {
        min(max(hours, range.lowerBound), range.upperBound)
    }

    // MARK: The template and the rate

    /// Bills the hours of the month, and of the later ones without a choice of their own, by the entry `id` of the
    /// menu, at the rate of its template, and saves that now. Nothing changes when it is chosen already.
    func choosePay(_ id: WorkPayOption.ID) {
        guard takesChanges, let source = shownSource(), let choice = Self.choice(in: source),
            choice.selected.id != id, let option = choice.options.first(where: { $0.id == id })
        else {
            return
        }
        dropRateEdit()
        store(rate: option.templateRateMinor, of: option, in: source.month)
        rebuild()
        saveWithoutDelay()
    }

    /// `text` has been typed into the field of the rate, which keeps it until editing ends. A rate above zero becomes
    /// the rate of the month, and of the later ones without a choice of their own, at once, and an empty field makes it
    /// one that is not entered. Any other text, and a rate at which the hours of the month come to more than an invoice
    /// takes, is no rate: nothing changes until the typing has paused, and then the field says so and the rate before
    /// the edit holds again (`refuseRate()`). Every key starts the wait of the save again.
    func typeRate(_ text: String) {
        guard takesChanges, let source = shownSource(), let choice = Self.choice(in: source),
            let field = data?.pay, rateEdit != nil || text != field.rateText
        else {
            return
        }
        var edit = rateEdit ?? RateEdit(rateBefore: choice.rateMinor, text: text)
        edit.text = text
        let isEmpty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let rate = isEmpty ? nil : Self.rate(from: text, for: source)
        if isEmpty || rate != nil {
            refusalTimer.cancel()
            edit.reading = .rate
            if rate != choice.rateMinor {
                edit.hasChangedRate = true
                store(rate: rate, of: choice.selected, in: source.month)
            }
        } else if edit.reading != .refused {
            edit.reading = .unfinished
            refusalTimer.restart(after: saveDelay) {
                await self.refuseRate()
            }
        }
        rateEdit = edit
        saveAfterDelay()
        rebuild()
    }

    /// The person has left the field of the rate: it shows the rate again in place of what was typed, without the
    /// refusal, and what waits is saved now. When the text was no rate, that is the rate before the edit.
    func endRateEditing() {
        endRateEdit()
        rebuild()
        saveWithoutDelay()
    }

    /// Notes that `month` is billed by `option` at `rate` minor units an hour from now on.
    private func store(rate: Int64?, of option: WorkPayOption, in month: YearMonth) {
        change {
            $0.pay[month] = WorkPay(
                month: month, clientID: option.client.id, templateID: option.template?.id,
                currency: option.client.currency, rateMinor: rate)
        }
    }

    /// The rate `text` means, in minor units, or nil when it is none: it must be above zero, and the hours of the month
    /// of `source` must come to an amount an invoice takes (`EditorLimits.amount`).
    private static func rate(from text: String, for source: HoursSource) -> Int64? {
        guard let rate = AmountParser.minor(text), rate > 0 else { return nil }
        let summary = WorkMonthSummary(
            month: source.month, deviations: source.deviations, extraHours: source.extraHours)
        return Decimal(summary.billableHours) * Decimal(rate) < EditorLimits.amount ? rate : nil
    }

    /// Whose hours the month of `source` has and at which rate, or nil without a client.
    private static func choice(in source: HoursSource) -> WorkPayChoice? {
        WorkPayLookup.choice(
            for: source.month, pay: source.pay, templates: source.templates, clients: source.clients)
    }

    /// The pay the month of `source` shows, for the hours entered in it to fix, or nil while it shows no rate.
    private func shownPay(in source: HoursSource) -> WorkPay? {
        guard let choice = Self.choice(in: source), let rate = choice.rateMinor else { return nil }
        return WorkPay(
            month: source.month, clientID: choice.selected.client.id, templateID: choice.selected.template?.id,
            currency: choice.selected.client.currency, rateMinor: rate)
    }

    /// The typing has paused with a text that is no rate: the rate before the edit holds again, the field says what it
    /// takes, and what waits is saved. Before the pause the field says nothing, so that a text on its way to a rate,
    /// such as "0" of "0,50", is never refused. A field that says so already goes on saying it.
    private func refuseRate() async {
        guard !isRetired, rateEdit?.reading == .unfinished else { return }
        takeBackRate()
        rateEdit?.reading = .refused
        rebuild()
        await saveAfterPause()
    }

    /// Gives the month the rate before the edit again when the text in the field is no rate but a readable beginning of
    /// it has become the rate. A beginning that was never stored, and is not being stored, goes without a trace. In
    /// place of one that was, the rate before is stored. The caller shows the result (`rebuild()`).
    private func takeBackRate() {
        guard let edit = rateEdit, edit.leavesBeginning else { return }
        rateEdit?.hasChangedRate = false
        guard takesChanges, let source = shownSource(), let choice = Self.choice(in: source) else { return }
        var others = waiting
        others.pay[source.month] = nil
        let withoutEdit = self.source(with: others).flatMap(Self.choice(in:))
        if withoutEdit?.selected.id == choice.selected.id, withoutEdit?.rateMinor == edit.rateBefore {
            waiting = others
        } else if choice.rateMinor != edit.rateBefore {
            store(rate: edit.rateBefore, of: choice.selected, in: source.month)
        }
    }

    /// Ends the edit of the rate, after a text that is no rate has been taken back (`takeBackRate()`).
    private func endRateEdit() {
        takeBackRate()
        dropRateEdit()
    }

    /// Drops the edit of the rate, with its refusal, also one that waits for the typing to pause. What the edit changed
    /// stays.
    private func dropRateEdit() {
        rateEdit = nil
        refusalTimer.cancel()
    }

    /// Ends the typing into all fields. What was typed as hours stays and waits to be saved, and so does a rate, unless
    /// the text in its field is none (`endRateEdit()`). The caller saves it.
    private func endTyping() {
        typedDeviation = nil
        typedExtraHours = nil
        endRateEdit()
    }

    /// Drops what was typed into the fields, on data that is no longer open. What it changed is left as it is.
    private func dropTypedTexts() {
        typedDeviation = nil
        typedExtraHours = nil
        dropRateEdit()
    }

    // MARK: The invoice

    /// Carries out the button `kind` of the invoice: saves what waits, loads the month again, and then opens the editor
    /// on a new invoice or on the draft with the hours, or shows the invoice. What is opened or filled, and with which
    /// hours, is taken from the newly loaded data; when that no longer offers the button, it is only shown. Nothing is
    /// opened when the hours cannot be saved, which the screen then says, or when the person has picked another month
    /// meanwhile. A second click while the first is being carried out does nothing.
    func act(_ kind: HoursData.InvoiceAction.Kind) async {
        guard !isActing, let month = loaded?.month else { return }
        isActing = true
        defer { isActing = false }
        endTyping()
        saveFailed = false
        rebuild()
        await saveNow()
        guard !saveFailed else { return }
        var end = await loadMonth()
        while end == .replaced {
            end = await loadMonth()
        }
        guard end == .shown, let app, let source = shownSource(), source.month == month,
            let selected = Self.choice(in: source)?.selected, let action = data?.invoice,
            action.buttons.contains(where: { $0.kind == kind && $0.isEnabled })
        else {
            return
        }
        switch kind {
        case .create, .createAnother:
            guard let hours = action.prefill else { return }
            app.startNewInvoice(templateID: selected.template?.id, clientID: selected.client.id, hours: hours)
        case .fillDraft:
            guard let id = action.invoiceID, let hours = action.prefill else { return }
            app.fillDraft(id, hours: hours)
        case .open:
            guard let id = action.invoiceID else { return }
            app.openInvoice(id, year: action.invoiceIssueYear)
        }
    }

    // MARK: Building

    /// The data of the loaded month as the screen shows it: with the changes that are being written and those that wait
    /// over it. Changes made on other data are not in it. Nil while nothing is loaded.
    private func shownSource() -> HoursSource? {
        source(with: waiting)
    }

    /// The data of the loaded month as it would be shown if `waiting` were the changes that wait.
    private func source(with waiting: HoursChanges) -> HoursSource? {
        guard var source = loaded else { return nil }
        if let running, running.database === loadedFrom {
            source = running.changes.applied(to: source)
        }
        if let changesBelongTo, changesBelongTo === loadedFrom {
            source = waiting.applied(to: source)
        }
        return source
    }

    /// Builds the data of the screen again from what was loaded and the changes, the day and the texts of now.
    private func rebuild() {
        guard let source = shownSource() else { return }
        if source.yearsWithHours != yearsWithHours {
            yearsWithHours = source.yearsWithHours
        }
        let built = HoursBuilder.build(
            HoursInput(
                today: today, source: source, selectedDay: selectedDay, typedDeviation: typedDeviation,
                typedExtraHours: typedExtraHours, typedRate: rateEdit?.text,
                rateIsRefused: rateEdit?.reading == .refused, saveFailed: saveFailed))
        if built != data {
            data = built
        }
    }

    // MARK: Saving

    /// Whether a change is not written yet: one that waits to be saved, a save that runs, or a rate that is to be taken
    /// back because the text in its field is none.
    var hasUnsavedInput: Bool {
        !waiting.isEmpty || writeTask != nil || rateEdit?.leavesBeginning == true
    }

    /// Whether the screen can be changed: something is loaded, and the data it was read from is still open. A retired
    /// model takes no change.
    private var takesChanges: Bool {
        guard !isRetired, loaded != nil, let openData = app?.database else { return false }
        return openData === loadedFrom
    }

    /// Makes the change `edit` to the changes that wait, and saves them `saveDelay` after the last one. The message of
    /// a save that failed goes. Callers make sure that the screen can be changed (`takesChanges`), so that all changes
    /// that wait belong to the same data, and show the result (`rebuild()`).
    private func change(_ edit: (inout HoursChanges) -> Void) {
        changesBelongTo = loadedFrom
        edit(&waiting)
        saveFailed = false
        saveAfterDelay()
    }

    /// Saves what waits `saveDelay` from now, in place of a save that waited already.
    private func saveAfterDelay() {
        restartSave(after: saveDelay)
    }

    /// Saves what waits as soon as it can, without waiting out the delay.
    private func saveWithoutDelay() {
        restartSave(after: .zero)
    }

    private func restartSave(after delay: Duration) {
        guard !waiting.isEmpty else { return }
        saveTimer.restart(after: delay) {
            await self.saveAfterPause()
        }
    }

    /// Saves what waits once an earlier save has ended, unless a rate is being typed whose text is none for now and has
    /// changed the rate before: the next key or the end of that typing saves (`typeRate(_:)`, `refuseRate()`,
    /// `endRateEditing()`), so that the total does not jump back under the hands of the person.
    private func saveAfterPause() async {
        while let earlier = writeTask {
            _ = await earlier.value
        }
        guard rateEdit?.leavesBeginning != true else { return }
        await saveNow()
    }

    /// Writes the changes that wait into the data they were made on, and returns when they are written. The end of the
    /// wait calls this, as do leaving a field, a day, a month or the screen, the choice of a template, a button of the
    /// invoice and a quit. When a save already runs, this waits for it and then saves what has come since. A rate whose
    /// text is none is taken back first (`takeBackRate()`), so that a quit in the middle of the typing does not leave
    /// its beginning. Changes whose data is no longer open are dropped instead (`dropChanges()`). When the changes
    /// cannot be stored, the month is loaded again. A model whose app has gone writes nothing, and a retired model does
    /// nothing.
    func saveNow() async {
        saveTimer.cancel()
        while let earlier = writeTask {
            _ = await earlier.value
        }
        guard !isRetired else { return }
        takeBackRate()
        rebuild()
        guard !waiting.isEmpty else { return }
        guard let app, let database = changesBelongTo, app.database === database else {
            dropChanges()
            return
        }
        let changes = waiting
        waiting = HoursChanges()
        changesBelongTo = nil
        running = (changes, database)
        let task = Task {
            let isStored = await self.write(changes, into: database)
            self.writeTask = nil
            return isStored
        }
        writeTask = task
        if await !task.value {
            await load()
        }
    }

    /// Stores `changes` in `database` in one transaction and returns whether that went well. What was stored becomes a
    /// part of the loaded data, and the app is told of the write. A failure is logged, and the changes go with the
    /// texts they were typed as, except where the person has changed the same thing again since. The screen says that
    /// they could not be saved, unless their data is no longer open.
    private func write(_ changes: HoursChanges, into database: Database) async -> Bool {
        do {
            try await database.saveWork(
                pay: changes.payRows, days: changes.dayChanges, months: changes.monthChanges)
        } catch {
            AppModel.log("Saving the hours", failedWith: error)
            running = nil
            if app?.database === database, !isRetired {
                saveFailed = true
                forgetTexts(of: changes)
            }
            rebuild()
            return false
        }
        running = nil
        savesFinished += 1
        if loadedFrom === database, let loaded {
            self.loaded = changes.applied(to: loaded)
        }
        rebuild()
        if let app, app.database === database {
            await app.didWrite()
        }
        return true
    }

    /// Drops the texts of the fields whose values are in `changes`, which were not stored, so that the fields show what
    /// is stored. A field that was typed into again since keeps its text.
    private func forgetTexts(of changes: HoursChanges) {
        if let day = selectedDay, changes.days[day] != nil, waiting.days[day] == nil {
            typedDeviation = nil
        }
        guard let month = loaded?.month else { return }
        if changes.months[month] != nil, waiting.months[month] == nil {
            typedExtraHours = nil
        }
        if changes.pay[month] != nil, waiting.pay[month] == nil {
            dropRateEdit()
        }
    }

    /// Drops the changes that wait when the app has data open other than the data they were made on
    /// (`dropChanges()`). A load does this before it shows the data open now, which can then be changed.
    private func dropStaleChanges() {
        if !waiting.isEmpty, let openData = app?.database, changesBelongTo !== openData {
            dropChanges()
        }
    }

    /// Drops the changes that wait to be saved, which were made on data that is no longer open, with what was typed
    /// into the fields, so that nothing of them is written. Dropped changes are logged.
    private func dropChanges() {
        if !waiting.isEmpty {
            AppModel.log("Dropped the changes of Hodiny made on data that is no longer open")
        }
        saveTimer.cancel()
        waiting = HoursChanges()
        changesBelongTo = nil
        dropTypedTexts()
    }

    /// Retires the model, which the app replaces with a new one when it opens other data or lets the data go
    /// (`AppModel.adopt(_:)`, `AppModel.lockAfterFailedChange(_:)`): the changes that wait to be saved are dropped with
    /// what was typed, and from now on the model saves and loads nothing, so that it never writes into the data opened
    /// since. A write that runs goes on into the data it was started for.
    func retire() {
        isRetired = true
        dropChanges()
    }
}
