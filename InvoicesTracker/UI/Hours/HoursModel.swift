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
///   was made for, with the pay that month had, so it is stored there whatever is shown by then. What is shown is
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
/// - A rate that is being typed is no change yet. It is only shown over the others (`RateEdit`), as any key can turn it
///   into the beginning of another rate, or of a text that is none. It becomes a change when the typing ends: it pauses
///   for `saveDelay`, the field is left, an invoice is asked for, another month is shown, a new day comes or the app
///   quits (`handOverRate()`). An empty text is a rate that is not entered. A text that is no rate leaves what is shown
///   until the typing ends, and the month then has the rate it had before the edit. Only when a pause had made a
///   beginning of the text a change is there something to undo: the rate before the edit is stored in its place. Hours
///   that change during the edit fix the pay from before it (`payToFix()`).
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

    /// The wait for a pause in the typing of the rate, which ends it (`endRatePause()`).
    private let rateTimer: DebounceTimer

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
    /// and takes the typing of a rate as paused `saveDelay` after the last key, waiting both out with `wait`, which a
    /// test replaces with a wait that it ends itself.
    init(
        app: AppModel, saveDelay: Duration = .milliseconds(500),
        wait: @escaping DebounceTimer.Wait = { try await Task.sleep(for: $0) }
    ) {
        self.app = app
        self.saveDelay = saveDelay
        saveTimer = DebounceTimer(wait: wait)
        rateTimer = DebounceTimer(wait: wait)
        knownToday = app.today
        selectedDay = app.today
    }

    /// An edit of the rate: what is typed into its field, which is shown over the data of the month (`shownSource()`)
    /// and becomes a change when the typing ends (`handOverRate()`).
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

        /// The pay the month showed when the typing began. Its rate is nil when none was entered.
        let payBefore: WorkPay

        var text: String
        var reading = Reading.unfinished

        /// The pay by the last text that was a rate, or empty. Nil before there is one, and once the typing has ended
        /// with a text that is no rate.
        var typedPay: WorkPay?

        /// Whether a rate of the edit has become a change, so that the data of the month may have it.
        var isHandedOver = false

        /// The pay the month is to have when the typing ends now, nil when that is the pay it has without the edit.
        var payAtEnd: WorkPay? {
            reading == .rate ? typedPay : isHandedOver ? payBefore : nil
        }

        /// The pay the month shows while the typing goes on, nil when that is the pay it has without the edit.
        var shownPay: WorkPay? {
            typedPay ?? payAtEnd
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
    /// selected today moves on to the new day. What was typed for the day before is saved for it now. The typing of a
    /// rate ends as it does with a pause: the text stays in its field while the month does.
    private func followToday() {
        let before = knownToday
        guard today != before else { return }
        knownToday = today
        if rateEdit != nil {
            refuseUnfinishedRate()
            rateTimer.restart(after: .zero) {
                await self.endRatePause()
            }
        }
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
        let fixing = payToFix()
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
        let fixing = payToFix()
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
        let pay = Self.pay(of: option, rate: option.templateRateMinor, in: source.month)
        change { $0.pay[pay.month] = pay }
        rebuild()
        saveWithoutDelay()
    }

    /// `text` has been typed into the field of the rate, which keeps it until editing ends. A rate above zero shows at
    /// once as the rate of the month, and an empty field as one that is not entered; the month, and the later ones
    /// without a choice of their own, get it when the typing ends. Any other text, and a rate at which the hours of the
    /// month come to more than an invoice takes, is no rate: what is shown stays until the typing has paused, and then
    /// the field says so and the rate before the edit shows again (`endRatePause()`). Every key starts the wait for the
    /// pause again.
    func typeRate(_ text: String) {
        guard takesChanges, let source = shownSource(), var pay = Self.pay(in: source), let field = data?.pay,
            rateEdit != nil || text != field.rateText
        else {
            return
        }
        var edit = rateEdit ?? RateEdit(payBefore: pay, text: text)
        edit.text = text
        let isEmpty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let rate = isEmpty ? nil : Self.rate(from: text, for: source)
        if isEmpty || rate != nil {
            if rate != pay.rateMinor {
                saveFailed = false
            }
            pay.rateMinor = rate
            edit.typedPay = pay
            edit.reading = .rate
        } else if edit.reading == .rate {
            edit.reading = .unfinished
        }
        rateEdit = edit
        rateTimer.restart(after: saveDelay) {
            await self.endRatePause()
        }
        rebuild()
    }

    /// The person has left the field of the rate: it shows the rate again in place of what was typed, without the
    /// refusal, and what waits is saved now. When the text was no rate, that is the rate before the edit.
    func endRateEditing() {
        endRateEdit()
        rebuild()
        saveWithoutDelay()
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

    /// The pay the month of `source` has, or nil without a client. Its rate is nil when none is entered.
    private static func pay(in source: HoursSource) -> WorkPay? {
        choice(in: source).map { pay(of: $0.selected, rate: $0.rateMinor, in: source.month) }
    }

    /// The pay that bills the hours of `month` by `option` at `rate` minor units an hour.
    private static func pay(of option: WorkPayOption, rate: Int64?, in month: YearMonth) -> WorkPay {
        WorkPay(
            month: month, clientID: option.client.id, templateID: option.template?.id,
            currency: option.client.currency, rateMinor: rate)
    }

    /// The pay for hours that change now to fix: the one the month has without the rate that is being typed, which may
    /// turn out to be none. When it is one, it is stored for the month and the fixed pay does not count
    /// (`Database.saveWork(pay:days:months:)`). Nil while the month has no rate.
    private func payToFix() -> WorkPay? {
        let pay: WorkPay?
        if let rateEdit, rateEdit.isHandedOver {
            pay = rateEdit.payBefore
        } else {
            pay = enteredSource().flatMap(Self.pay(in:))
        }
        return pay?.rateMinor == nil ? nil : pay
    }

    /// The typing of the rate has paused. A rate is saved now. In place of a text that is none the rate before the edit
    /// shows again, and the field says what it takes; before the pause it says nothing, so that a text on its way to a
    /// rate, such as "0" of "0,50", is never refused. When the typing has gone on before an earlier save has ended, the
    /// next pause saves, so that the total does not jump under the hands of the person.
    private func endRatePause() async {
        refuseUnfinishedRate()
        let text = rateEdit?.text
        await waitForWrites()
        guard rateEdit?.text == text else { return }
        await saveNow()
    }

    /// The typing of the rate has ended. When its text is none, the field says so and the month shows the rate before
    /// the edit again.
    private func refuseUnfinishedRate() {
        guard !isRetired, rateEdit?.reading == .unfinished else { return }
        rateEdit?.reading = .refused
        rateEdit?.typedPay = nil
        rebuild()
    }

    /// The pay that the edit of the rate has still to hand over when the typing ends now, nil when the month has it
    /// already: the typed one, or the one from before the edit in place of a beginning that was handed over.
    private var payToHandOver: WorkPay? {
        guard let pay = rateEdit?.payAtEnd, let source = enteredSource(),
            pay.rateMinor != Self.choice(in: source)?.rateMinor
        else {
            return nil
        }
        return pay
    }

    /// Makes what was typed as the rate a change, as the typing has ended (`payToHandOver`). The message of a save that
    /// failed stays, as this is nothing the person does. The caller saves the change at once, or ends the edit, so that
    /// a rate handed over by an edit that goes on is one that was written, and shows the result (`rebuild()`).
    private func handOverRate() {
        if let pay = payToHandOver {
            changesBelongTo = loadedFrom
            waiting.pay[pay.month] = pay
            rateEdit?.isHandedOver = true
        }
        if rateEdit?.reading != .rate {
            rateEdit?.typedPay = nil
        }
    }

    /// Ends the edit of the rate, after what was typed has been handed over (`handOverRate()`).
    private func endRateEdit() {
        handOverRate()
        dropRateEdit()
    }

    /// Drops the edit of the rate, with its refusal and what was not handed over.
    private func dropRateEdit() {
        rateEdit = nil
        rateTimer.cancel()
    }

    /// Ends the typing into all fields. What was typed as hours waits to be saved already, and what was typed as the
    /// rate does from now on (`endRateEdit()`). The caller saves it.
    private func endTyping() {
        typedDeviation = nil
        typedExtraHours = nil
        endRateEdit()
    }

    /// Drops what was typed into the fields, on data that is no longer open. The changes are left as they are.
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
    /// meanwhile. A rate typed since the click counts, a text that is none does not. A second click while the first is
    /// being carried out does nothing.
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
        guard end == .shown else { return }
        refuseUnfinishedRate()
        guard let app, let source = shownSource(), source.month == month,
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

    /// The data of the loaded month as the screen shows it: as it was entered (`enteredSource()`), with the rate that
    /// is being typed over it. Nil while nothing is loaded.
    private func shownSource() -> HoursSource? {
        guard let source = enteredSource() else { return nil }
        guard let pay = rateEdit?.shownPay, pay.rateMinor != Self.choice(in: source)?.rateMinor else { return source }
        return HoursChanges(pay: [pay.month: pay]).applied(to: source)
    }

    /// The data of the loaded month with the changes that are being written and those that wait over it, and without
    /// the rate that is being typed. Changes made on other data are not in it. Nil while nothing is loaded.
    private func enteredSource() -> HoursSource? {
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

    /// Whether something entered is not written yet: a change that waits to be saved, a save that runs, or what was
    /// typed as the rate (`payToHandOver`).
    var hasUnsavedInput: Bool {
        waitsToBeSaved || writeTask != nil
    }

    /// Whether a change waits to be saved, or what was typed as the rate has still to become one.
    private var waitsToBeSaved: Bool {
        !waiting.isEmpty || payToHandOver != nil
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

    /// Saves the changes `saveDelay` from now, in place of a save that waited already.
    private func saveAfterDelay() {
        restartSave(after: saveDelay)
    }

    /// Saves the changes as soon as it can, without waiting out the delay.
    private func saveWithoutDelay() {
        restartSave(after: .zero)
    }

    /// Saves the changes that wait after `delay`. A rate that is being typed is left alone: its typing has a wait of
    /// its own (`endRatePause()`).
    private func restartSave(after delay: Duration) {
        guard !waiting.isEmpty else { return }
        saveTimer.restart(after: delay) {
            await self.waitForWrites()
            await self.saveChanges()
        }
    }

    /// Returns once no save runs.
    private func waitForWrites() async {
        while let earlier = writeTask {
            _ = await earlier.value
        }
    }

    /// Saves everything that was entered, and returns when it is written: the changes that wait, and what was typed as
    /// the rate, which ends its typing (`handOverRate()`). The screen calls this when it goes, the app when it quits,
    /// and a button of the invoice before it is carried out. When a save already runs, this waits for it and then saves
    /// what has come since. A retired model does nothing.
    func saveNow() async {
        saveTimer.cancel()
        await waitForWrites()
        guard !isRetired else { return }
        handOverRate()
        rebuild()
        await saveChanges()
    }

    /// Writes the changes that wait into the data they were made on, and returns when they are written. No other write
    /// may run (`waitForWrites()`). Changes whose data is no longer open are dropped instead (`dropChanges()`). When
    /// the changes cannot be stored, the month is loaded again. A model whose app has gone writes nothing, and a
    /// retired model does nothing.
    private func saveChanges() async {
        saveTimer.cancel()
        guard !isRetired, !waiting.isEmpty else { return }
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
    /// is stored. A field that was typed into again since keeps its text; that of the rate does when the new text was a
    /// rate. When the text of the rate is none by now, the rate from before the edit is saved in place of a beginning
    /// that an earlier save has stored.
    private func forgetTexts(of changes: HoursChanges) {
        if let day = selectedDay, changes.days[day] != nil, waiting.days[day] == nil {
            typedDeviation = nil
        }
        guard let month = loaded?.month else { return }
        if changes.months[month] != nil, waiting.months[month] == nil {
            typedExtraHours = nil
        }
        if let pay = changes.pay[month], waiting.pay[month] == nil, let edit = rateEdit,
            edit.typedPay == nil || edit.typedPay == pay
        {
            if edit.reading == .rate {
                dropRateEdit()
            } else {
                endRateEdit()
                saveAfterDelay()
            }
        }
    }

    /// Drops what waits to be saved when the app has data open other than the data it was entered on
    /// (`dropChanges()`). A load does this before it shows the data open now, which can then be changed.
    private func dropStaleChanges() {
        if waitsToBeSaved, let openData = app?.database, (changesBelongTo ?? loadedFrom) !== openData {
            dropChanges()
        }
    }

    /// Drops the changes that wait to be saved, which were made on data that is no longer open, with what was typed
    /// into the fields, so that nothing of them is written. Dropped changes are logged.
    private func dropChanges() {
        if waitsToBeSaved {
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
