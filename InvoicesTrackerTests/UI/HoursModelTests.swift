import Foundation
import Testing
@testable import InvoicesTracker

/// The model of Hodiny: the month, the day and the years it shows, how the hours of a day, the further hours of a month
/// and the rate are typed, changed and saved, what a load and a save that run at the same time show, and what the
/// buttons of the invoice do. The data is the editor's fixture as of 17. 10. 2026, a Saturday: October 2026 has 176
/// working hours and no invoice, and the template that holds without a choice is the one in dollars at 70,00 USD an
/// hour. The tests of data that is replaced start fresh data with a backup of their own instead. A model saves 500 ms
/// after the last change unless a test says otherwise; the tests that watch the wait give it a `ManualDelay`. In every
/// expected string `\u{00A0}` is the no-break space and `\u{2212}` the minus.
@Suite(.settlesBackups)
@MainActor
struct HoursModelTests {
    // MARK: Helpers

    private let october = YearMonth(of: civilDate("2026-10-01"))
    private let november = YearMonth(of: civilDate("2026-11-01"))
    private let september = YearMonth(of: civilDate("2026-09-01"))

    /// A Wednesday and a Thursday of October without a holiday.
    private let wednesday = civilDate("2026-10-07")
    private let thursday = civilDate("2026-10-08")

    /// A model of `f`'s app that has loaded, which waits for `delay` before it saves where one is given.
    private func loadedModel(of f: EditorFixture, delay: ManualDelay? = nil) async -> HoursModel {
        let model: HoursModel
        if let delay {
            model = HoursModel(app: f.app, saveDelay: .milliseconds(500), wait: delay.wait)
        } else {
            model = HoursModel(app: f.app)
        }
        await model.load()
        return model
    }

    /// What the data stores of `month`.
    private func stored(_ month: YearMonth, in f: EditorFixture) async throws -> HoursSource {
        try await f.database.hoursSource(month: month, today: f.app.today)
    }

    /// Moves the clock of `f` to noon of the day given and tells the app of the new day, as midnight does.
    private func moveClock(of f: EditorFixture, to year: Int, _ month: Int, _ day: Int) async throws {
        f.clock.set(localNoon(year, month, day))
        f.app.handleDayChanged(try #require(CivilDate(year: year, month: month, day: day)))
        await f.app.computedRatesOfNewDays?.value
    }

    /// The pay of `month` from the crown template of `f` at `rate`.
    private func crownPay(_ month: YearMonth, rate: Int64?, in f: EditorFixture) -> WorkPay {
        WorkPay(
            month: month, clientID: f.alfaID, templateID: f.crownTemplate.id, currency: .czk, rateMinor: rate)
    }

    /// The pay of `month` from the dollar template of `f` at `rate`, which is the template's own unless given.
    private func dollarPay(_ month: YearMonth, rate: Int64? = 7_000, in f: EditorFixture) -> WorkPay {
        WorkPay(
            month: month, clientID: f.bravoID, templateID: f.dollarTemplate.id, currency: .usd, rateMinor: rate)
    }

    /// Makes the data refuse every new or changed row of `table`, until `acceptWrites(in:)`.
    private func refuseWrites(to table: String, in database: Database) async throws {
        try await database.execute(
            "CREATE TRIGGER refuse_write BEFORE INSERT ON \(table) BEGIN SELECT RAISE(ABORT, 'refused'); END")
    }

    private func acceptWrites(in database: Database) async throws {
        try await database.execute("DROP TRIGGER refuse_write")
    }

    // MARK: The month, the day and the years

    @Test func theScreenOpensOnTheCurrentMonthWithTodaySelected() async throws {
        try await EditorFixture.with { f in
            let model = HoursModel(app: f.app)
            #expect(model.data == nil)
            #expect(model.month == october)
            #expect(model.monthRow.selected == 10)
            #expect(!model.monthRow.offersReturn)

            await model.load()

            let data = try #require(model.data)
            #expect(model.errorText == nil)
            #expect(data.calendar.heading == "Říjen 2026")
            #expect(data.day?.title == "Sobota 17.\u{00A0}10.\u{00A0}2026")
            #expect(data.figure.figure == "176\u{00A0}h")
            #expect(data.pay.amount == "12\u{00A0}320,00\u{00A0}USD")
            #expect(!model.hasUnsavedInput)
        }
    }

    @Test(arguments: [9, 11])
    func anotherMonthSelectsNoDay(month: Int) async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)

            model.selectMonth(month)

            #expect(model.month == YearMonth(year: 2026, month: month))
            #expect(model.monthRow.selected == month)
            #expect(model.monthRow.offersReturn)
            await model.load()
            #expect(model.data?.calendar.heading == (month == 9 ? "Září 2026" : "Listopad 2026"))
            #expect(model.data?.day == nil)
        }
    }

    @Test func aDayOpensAndASecondClickClosesIt() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)

            model.selectDay(wednesday)
            #expect(model.data?.day?.day == wednesday)
            model.selectDay(wednesday)
            #expect(model.data?.day == nil)
            model.selectDay(thursday)
            #expect(model.data?.day?.day == thursday)
            model.closeDay()
            #expect(model.data?.day == nil)
        }
    }

    @Test func aYearKeepsTheMonthAndLeavesTheYearOfTheAppAlone() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)
            let shown = f.app.asOf
            #expect(model.fxState(year: 2026)?.year == 2026)

            model.selectYear(2025)
            await model.load()

            #expect(model.month == YearMonth(year: 2025, month: 10))
            #expect(model.data?.calendar.heading == "Říjen 2025")
            #expect(model.data?.day == nil)
            #expect(model.fxState(year: 2025)?.year == 2025)
            #expect(model.fxState(year: 2026) == nil)
            #expect(f.app.asOf == shown)

            // A year after the current one is not offered, and is not shown either.
            model.selectYear(2027)
            #expect(model.month.year == 2025)
        }
    }

    @Test func theYearsAreThoseOfTheAppThoseWithHoursAndTheSelectedOne() async throws {
        try await EditorFixture.with { f in
            try await f.database.saveWork(
                pay: [],
                days: [
                    WorkDayChange(day: civilDate("2023-05-02"), hours: 1),
                    WorkDayChange(day: civilDate("2028-01-03"), hours: 1),
                ], months: [])
            let model = await loadedModel(of: f)
            #expect(f.app.years == [2026])
            #expect(model.years == [2026, 2023])

            model.selectYear(2024)
            #expect(model.years == [2026, 2024, 2023])
            await model.load()
            #expect(model.years == [2026, 2024, 2023])

            model.selectYear(2026)
            #expect(model.years == [2026, 2023])

            // Hours just typed list their year at once, before anything is loaded again.
            model.selectYear(2024)
            await model.load()
            model.typeExtraHours("5")
            model.selectYear(2026)
            #expect(model.years == [2026, 2024, 2023])
            await model.saveNow()
            await model.load()
            #expect(model.years == [2026, 2024, 2023])
        }
    }

    @Test(arguments: [false, true])
    func theScreenFollowsMidnightUntilAnotherMonthIsPicked(returningByTheLink: Bool) async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)

            try await moveClock(of: f, to: 2026, 11, 1)
            #expect(model.month == november)
            await model.load()

            #expect(model.data?.calendar.heading == "Listopad 2026")
            #expect(model.data?.day?.day == civilDate("2026-11-01"))
            #expect(!model.monthRow.offersReturn)

            // A picked month stays over midnight.
            model.selectMonth(10)
            try await moveClock(of: f, to: 2026, 12, 1)
            await model.load()
            #expect(model.month == october)
            #expect(model.data?.day == nil)

            // The current month, by the link or by its segment, is followed again.
            if returningByTheLink {
                model.returnToCurrentMonth()
            } else {
                model.selectMonth(12)
            }
            await model.load()
            #expect(model.month == YearMonth(year: 2026, month: 12))
            #expect(model.data?.day?.day == civilDate("2026-12-01"))
            try await moveClock(of: f, to: 2027, 1, 2)
            await model.load()
            #expect(model.month == YearMonth(year: 2027, month: 1))
            #expect(model.data?.calendar.heading == "Leden 2027")
            #expect(model.data?.day?.day == civilDate("2027-01-02"))
        }
    }

    @Test func onlyTodayMovesTheSelectedDayAtMidnight() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)

            try await moveClock(of: f, to: 2026, 10, 18)
            await model.load()
            #expect(model.data?.day?.day == civilDate("2026-10-18"))

            model.selectDay(wednesday)
            try await moveClock(of: f, to: 2026, 10, 19)
            await model.load()
            #expect(model.data?.day?.day == wednesday)

            model.closeDay()
            try await moveClock(of: f, to: 2026, 10, 20)
            await model.load()
            #expect(model.data?.day == nil)
        }
    }

    /// What waits at midnight belongs to the month it was typed in, not to the one that begins.
    @Test func whatWaitsAsAMonthEndsIsStoredForThatMonth() async throws {
        try await EditorFixture.with { f in
            let delay = ManualDelay()
            try await moveClock(of: f, to: 2026, 10, 31)
            let model = await loadedModel(of: f, delay: delay)
            #expect(model.data?.day?.day == civilDate("2026-10-31"))
            model.typeExtraHours("12")
            model.typeRate("80")

            try await moveClock(of: f, to: 2026, 11, 1)
            await model.load()

            #expect(model.data?.calendar.heading == "Listopad 2026")
            #expect(model.data?.extraHours.fieldText == "0")
            try await waitUntil { !model.hasUnsavedInput }
            let keptOfOctober = try await stored(october, in: f)
            let keptOfNovember = try await stored(november, in: f)
            #expect(keptOfOctober.extraHours == 12)
            #expect(keptOfOctober.pay == [dollarPay(october, rate: 8_000, in: f)])
            #expect(keptOfNovember.extraHours == 0)
            #expect(keptOfNovember.deviations.isEmpty)
        }
    }

    // MARK: The hours of a day

    @Test func aTypedTextBelongsToTheDayItWasTypedFor() async throws {
        try await EditorFixture.with { f in
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            model.typeDeviation("2")
            #expect(model.data?.day?.fieldText == "2")

            // Midnight comes before the hours are saved, and the screen shows the new day.
            try await moveClock(of: f, to: 2026, 10, 18)
            await model.load()

            #expect(model.data?.day?.day == civilDate("2026-10-18"))
            #expect(model.data?.day?.fieldText == "0")
            try await waitUntil { !model.hasUnsavedInput }
            #expect(try await stored(october, in: f).deviations == [civilDate("2026-10-17"): 2])

            // So it is when the person selects another day.
            model.selectDay(wednesday)
            model.typeDeviation("3")
            model.selectDay(thursday)

            #expect(model.data?.day?.day == thursday)
            #expect(model.data?.day?.fieldText == "0")
            try await waitUntil { !model.hasUnsavedInput }
            #expect(
                try await stored(october, in: f).deviations == [civilDate("2026-10-17"): 2, wednesday: 3])
            #expect(delay.armed == 0)
        }
    }

    @Test func aDeviationShowsAtOnceAndIsStoredOnceAfterTheDelay() async throws {
        try await EditorFixture.with { f in
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            model.selectDay(wednesday)
            let version = f.app.reloadKey.dataVersion

            model.typeDeviation("1")
            model.typeDeviation("12")

            #expect(model.data?.figure.figure == "188\u{00A0}h")
            #expect(model.data?.day?.fieldText == "12")
            #expect(model.data?.day?.hours == "20\u{00A0}h")
            #expect(model.hasUnsavedInput)
            try await waitUntil { delay.started == 2 && delay.armed == 1 }
            #expect(try await stored(october, in: f).deviations.isEmpty)

            #expect(delay.fire())

            try await waitUntil { !model.hasUnsavedInput }
            #expect(try await stored(october, in: f).deviations == [wednesday: 12])
            #expect(f.app.reloadKey.dataVersion == version + 1)
            // The field keeps what was typed until it is left.
            #expect(model.data?.day?.fieldText == "12")
            model.endDeviationEditing()
            #expect(model.data?.day?.fieldText == "+12")
            #expect(!model.hasUnsavedInput)
        }
    }

    /// The ways a person leaves what they typed before the delay is over.
    enum Leaving: CaseIterable {
        case theField, anotherDay, closingTheDay, anotherMonth, anotherYear, theCurrentMonth, saving
    }

    @Test(arguments: Leaving.allCases)
    func leavingWhatWasTypedStoresItWithoutTheDelay(leaving: Leaving) async throws {
        try await EditorFixture.with { f in
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            model.selectDay(wednesday)
            model.typeDeviation("\u{2212}4")
            model.typeExtraHours("6")

            switch leaving {
            case .theField: model.endDeviationEditing()
            case .anotherDay: model.selectDay(thursday)
            case .closingTheDay: model.closeDay()
            case .anotherMonth: model.selectMonth(11)
            case .anotherYear: model.selectYear(2025)
            case .theCurrentMonth: model.returnToCurrentMonth()
            case .saving: await model.saveNow()
            }

            try await waitUntil { !model.hasUnsavedInput }
            let kept = try await stored(october, in: f)
            #expect(kept.deviations == [wednesday: -4])
            #expect(kept.extraHours == 6)
        }
    }

    @Test(arguments: ["abc", "", "-"])
    func aTextThatIsNoNumberChangesNothing(text: String) async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)
            model.selectDay(wednesday)
            model.setDeviation(2)
            await model.saveNow()

            model.typeDeviation(text)

            #expect(model.data?.day?.fieldText == text)
            #expect(model.data?.figure.figure == "178\u{00A0}h")
            #expect(!model.hasUnsavedInput)
            model.endDeviationEditing()
            #expect(model.data?.day?.fieldText == "+2")
            let deviations = try await stored(october, in: f).deviations
            #expect(deviations == [wednesday: 2])
        }
    }

    @Test func theButtonsOfADayStopAtItsRange() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)

            // The selected day is a Saturday, which has nothing to take off.
            model.changeDeviation(by: -1)
            #expect(model.data?.day?.fieldText == "0")
            model.setDeviation(23)
            model.changeDeviation(by: 1)
            model.changeDeviation(by: 1)
            #expect(model.data?.day?.fieldText == "+24")

            model.selectDay(wednesday)
            model.typeDeviation("abc")
            model.changeDeviation(by: 1)
            #expect(model.data?.day?.fieldText == "+1")
            model.setDeviation(15)
            model.changeDeviation(by: 1)
            model.changeDeviation(by: 1)
            #expect(model.data?.day?.fieldText == "+16")
            model.setDeviation(-7)
            model.changeDeviation(by: -1)
            model.changeDeviation(by: -1)
            #expect(model.data?.day?.fieldText == "\u{2212}8")
            await model.saveNow()

            let deviations = try await stored(october, in: f).deviations
            #expect(deviations == [civilDate("2026-10-17"): 24, wednesday: -8])
        }
    }

    @Test func noHoursRemoveTheRow() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)
            model.selectDay(wednesday)
            model.setDeviation(2)
            model.typeExtraHours("6")
            await model.saveNow()
            let rows = [
                try await f.database.integer("SELECT count(*) FROM work_day"),
                try await f.database.integer("SELECT count(*) FROM work_extra"),
            ]
            #expect(rows == [1, 1])

            model.typeDeviation("0")
            model.typeExtraHours("0")
            await model.saveNow()

            #expect(model.data?.figure.figure == "176\u{00A0}h")
            let rowsLeft = [
                try await f.database.integer("SELECT count(*) FROM work_day"),
                try await f.database.integer("SELECT count(*) FROM work_extra"),
            ]
            #expect(rowsLeft == [0, 0])
        }
    }

    /// SwiftUI hands the text of a field to the model as its editing ends, also when nothing was typed into it. That
    /// changes nothing, and does not count as typing: the field shows what a later load finds.
    @Test func theTextAFieldShowsChangesNothingWhenItIsHandedBack() async throws {
        try await EditorFixture.with { f in
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            model.selectDay(wednesday)
            let shown = try #require(model.data)

            model.typeDeviation(try #require(shown.day?.fieldText))
            model.typeExtraHours(shown.extraHours.fieldText)
            model.typeRate(shown.pay.rateText)

            #expect(model.data == shown)
            #expect(!model.hasUnsavedInput)
            #expect(delay.started == 0)
            try await f.database.saveWork(
                pay: [dollarPay(october, rate: 8_000, in: f)], days: [WorkDayChange(day: wednesday, hours: 3)],
                months: [WorkMonthChange(month: october, hours: 4)])
            await model.load()
            #expect(model.data?.day?.fieldText == "+3")
            #expect(model.data?.extraHours.fieldText == "4")
            #expect(model.data?.pay.rateText == "80,00")
        }
    }

    // MARK: The further hours of a month

    @Test func theFurtherHoursOfAMonthAreAddedAndSaved() async throws {
        try await EditorFixture.with { f in
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            model.selectDay(wednesday)

            model.typeExtraHours("1")
            model.typeExtraHours("12")

            #expect(model.data?.figure.figure == "188\u{00A0}h")
            #expect(model.data?.extraHours.fieldText == "12")
            #expect(model.data?.day?.day == wednesday)
            try await waitUntil { delay.started == 2 && delay.armed == 1 }
            #expect(try await stored(october, in: f).extraHours == 0)

            #expect(delay.fire())

            try await waitUntil { !model.hasUnsavedInput }
            #expect(try await stored(october, in: f).extraHours == 12)
            #expect(try await stored(september, in: f).extraHours == 0)
            #expect(try await stored(november, in: f).extraHours == 0)

            // Leaving the field stores without the delay.
            model.typeExtraHours("13")
            model.endExtraHoursEditing()
            try await waitUntil { !model.hasUnsavedInput }
            #expect(try await stored(october, in: f).extraHours == 13)
            #expect(model.data?.day?.day == wednesday)
        }
    }

    @Test func furtherHoursBelongToTheMonthTheyWereTypedFor() async throws {
        try await EditorFixture.with { f in
            try await f.database.saveWork(
                pay: [], days: [], months: [WorkMonthChange(month: november, hours: 3)])
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            model.typeExtraHours("12")

            model.selectMonth(11)
            await model.load()

            #expect(model.data?.extraHours.fieldText == "3")
            try await waitUntil { !model.hasUnsavedInput }
            #expect(try await stored(october, in: f).extraHours == 12)
            #expect(try await stored(november, in: f).extraHours == 3)
        }
    }

    /// Until the picked month is loaded, the screen shows the month before with its fields. What is typed there is
    /// that month's, and does not stay in the field once the picked month is shown.
    @Test func whatIsTypedBeforeThePickedMonthIsLoadedBelongsToTheMonthShown() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)
            model.selectMonth(11)
            #expect(model.data?.calendar.heading == "Říjen 2026")

            model.typeExtraHours("12")
            model.typeRate("80")
            await model.load()

            #expect(model.data?.calendar.heading == "Listopad 2026")
            #expect(model.data?.extraHours.fieldText == "0")
            #expect(model.data?.pay.rateText == "80,00")
            await model.saveNow()
            let keptOfOctober = try await stored(october, in: f)
            let keptOfNovember = try await stored(november, in: f)
            #expect(keptOfOctober.extraHours == 12)
            #expect(keptOfNovember.extraHours == 0)
            #expect(keptOfNovember.pay == [dollarPay(october, rate: 8_000, in: f)])
        }
    }

    @Test(arguments: [("12,5", 12), ("-4", 0), ("1000", 999)])
    func furtherHoursCountAsWholeHoursWithinTheirRange(text: String, hours: Int) async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)
            model.changeExtraHours(by: 5)

            model.typeExtraHours(text)

            #expect(model.data?.extraHours.fieldText == text)
            #expect(model.data?.extraHours.hintIsAttention == true)
            model.endExtraHoursEditing()
            #expect(model.data?.extraHours.fieldText == String(hours))
            await model.saveNow()
            let kept = try await stored(october, in: f)
            #expect(kept.extraHours == hours)
        }
    }

    @Test(arguments: ["abc", ""])
    func furtherHoursThatAreNoNumberChangeNothing(text: String) async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)
            model.changeExtraHours(by: 5)
            await model.saveNow()

            model.typeExtraHours(text)

            #expect(model.data?.extraHours.fieldText == text)
            #expect(model.data?.figure.figure == "181\u{00A0}h")
            #expect(!model.hasUnsavedInput)
            model.endExtraHoursEditing()
            #expect(model.data?.extraHours.fieldText == "5")
            let kept = try await stored(october, in: f)
            #expect(kept.extraHours == 5)
        }
    }

    @Test func theButtonsOfTheFurtherHoursStopAtTheirRange() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)

            model.changeExtraHours(by: -1)
            #expect(model.data?.extraHours.fieldText == "0")
            #expect(!model.hasUnsavedInput)
            model.typeExtraHours("998")
            model.changeExtraHours(by: 1)
            model.changeExtraHours(by: 1)
            #expect(model.data?.extraHours.fieldText == "999")
            await model.saveNow()
            let kept = try await stored(october, in: f)
            #expect(kept.extraHours == 999)
        }
    }

    // MARK: The pay a month keeps

    @Test(arguments: [false, true])
    func theFirstDeviationOfAMonthFixesItsRate(byFurtherHours: Bool) async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)
            if byFurtherHours {
                model.typeExtraHours("2")
            } else {
                model.setDeviation(2)
            }
            #expect(model.data?.pay.rateNote.contains("platí od října 2026") == true)
            await model.saveNow()
            #expect(try await stored(october, in: f).pay == [dollarPay(october, in: f)])

            var dearer = f.dollarTemplate
            dearer.items[0].unitPriceMinor = 9_000
            try await f.database.saveTemplate(dearer)
            await model.load()

            // October keeps what it was worked for; September, where nothing was entered, takes the new price.
            #expect(model.data?.pay.amount == "12\u{00A0}460,00\u{00A0}USD")
            model.selectMonth(9)
            await model.load()
            #expect(model.data?.pay.rateText == "90,00")
        }
    }

    @Test func hoursThatAreTakenBackBeforeTheSaveFixNoRate() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)
            model.setDeviation(2)

            model.setDeviation(0)
            await model.saveNow()

            let database = f.database
            let rowsOfPay = try await database.integer("SELECT count(*) FROM work_pay")
            let rowsOfDays = try await database.integer("SELECT count(*) FROM work_day")
            #expect(rowsOfPay == 0)
            #expect(rowsOfDays == 0)
        }
    }

    @Test func aDeviationWithoutARateStoresNoPay() async throws {
        try await EditorFixture.with { f in
            try await f.database.deleteTemplate(id: f.dollarTemplate.id)
            try await f.database.deleteTemplate(id: f.crownTemplate.id)
            let model = await loadedModel(of: f)
            #expect(model.data?.pay.amount == "—")

            model.setDeviation(2)
            await model.saveNow()

            #expect(try await stored(october, in: f).deviations == [civilDate("2026-10-17"): 2])
            #expect(try await f.database.integer("SELECT count(*) FROM work_pay") == 0)
        }
    }

    @Test func hoursSavedAfterAnotherMonthWasPickedFixTheRateOfTheirOwnMonth() async throws {
        try await EditorFixture.with { f in
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            model.selectMonth(9)
            await model.load()
            model.selectDay(civilDate("2026-09-08"))
            model.typeDeviation("1")

            model.selectMonth(11)
            await model.load()
            try await waitUntil { !model.hasUnsavedInput }

            #expect(try await stored(september, in: f).deviations == [civilDate("2026-09-08"): 1])
            #expect(try await stored(september, in: f).pay == [dollarPay(september, in: f)])
        }
    }

    @Test func choosingATemplateStoresTheShownMonthAndLeavesTheEarlierOnes() async throws {
        try await EditorFixture.with { f in
            let may = try #require(YearMonth(year: 2026, month: 5))
            try await f.database.saveWork(pay: [dollarPay(may, rate: 6_500, in: f)], days: [], months: [])
            let model = await loadedModel(of: f)
            #expect(model.data?.pay.rateText == "65,00")
            model.typeRate("66")

            model.choosePay(.template(f.crownTemplate.id))

            #expect(model.data?.pay.picker.title == "Služby pro Alfa")
            #expect(model.data?.pay.rateText == "600,00")
            #expect(model.data?.pay.amount == "105\u{00A0}600,00\u{00A0}Kč")
            await model.saveNow()
            #expect(
                try await stored(october, in: f).pay
                    == [dollarPay(may, rate: 6_500, in: f), crownPay(october, rate: 60_000, in: f)])

            model.selectMonth(5)
            await model.load()
            #expect(model.data?.pay.picker.title == "Software development")
            #expect(model.data?.pay.rateText == "65,00")
        }
    }

    @Test func choosingWhatIsChosenOrWhatIsNotOfferedChangesNothing() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)
            let shown = model.data

            model.choosePay(.template(f.dollarTemplate.id))
            model.choosePay(.template(999))

            #expect(model.data == shown)
            #expect(!model.hasUnsavedInput)
        }
    }

    @Test func aTypedRateIsStoredForTheShownMonth() async throws {
        try await EditorFixture.with { f in
            let delay = ManualDelay()
            try await f.database.saveWork(
                pay: [crownPay(october, rate: 60_000, in: f)], days: [], months: [])
            let model = await loadedModel(of: f, delay: delay)
            model.selectMonth(11)
            await model.load()

            model.typeRate("1 150,50")

            // November 2026 has 168 working hours.
            #expect(model.data?.pay.amount == "193\u{00A0}284,00\u{00A0}Kč")
            #expect(model.data?.pay.rateText == "1 150,50")
            #expect(try await stored(november, in: f).pay.count == 1)
            try await waitUntil { delay.armed == 1 }
            #expect(delay.fire())
            try await waitUntil { !model.hasUnsavedInput }
            #expect(
                try await stored(november, in: f).pay
                    == [crownPay(october, rate: 60_000, in: f), crownPay(november, rate: 115_050, in: f)])
            model.endRateEditing()
            #expect(model.data?.pay.rateText == "1\u{00A0}150,50")
        }
    }

    @Test func anEmptiedRateIsStoredAsNotEntered() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)

            model.typeRate("")
            model.endRateEditing()
            try await waitUntil { !model.hasUnsavedInput }

            #expect(model.data?.pay.rateText == "")
            #expect(model.data?.pay.amount == "—")
            #expect(model.data?.pay.rateError == nil)
            #expect(try await stored(october, in: f).pay == [dollarPay(october, rate: nil, in: f)])
        }
    }

    @Test(arguments: ["0", "-5", "abc", "56818181,82"])
    func aRateThatIsNotTakenIsRefusedOnceTheTypingPauses(text: String) async throws {
        try await EditorFixture.with { f in
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)

            // 176 hours at 56 818 181,82 USD are 10 000 000 000,32 USD, more than an invoice takes.
            model.typeRate(text)

            #expect(model.data?.pay.rateText == text)
            #expect(model.data?.pay.amount == "12\u{00A0}320,00\u{00A0}USD")
            #expect(model.data?.pay.rateError == nil)
            #expect(!model.hasUnsavedInput)
            try await waitUntil { delay.armed == 1 }
            #expect(delay.fire())
            try await waitUntil { model.data?.pay.rateError == HoursText.rateRefused }

            model.endRateEditing()

            #expect(model.data?.pay.rateText == "70,00")
            #expect(model.data?.pay.rateError == nil)
            await model.saveNow()
            #expect(try await f.database.integer("SELECT count(*) FROM work_pay") == 0)
        }
    }

    @Test func aValidRateTakesTheRefusalAwayAndTheHighestOneIsTaken() async throws {
        try await EditorFixture.with { f in
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            model.typeRate("abc")
            try await waitUntil { delay.armed == 1 }
            #expect(delay.fire())
            try await waitUntil { model.data?.pay.rateError != nil }

            model.typeRate("56818181,81")

            #expect(model.data?.pay.rateError == nil)
            await model.saveNow()
            #expect(try await stored(october, in: f).pay.map(\.rateMinor) == [5_681_818_181])

            // Leaving the field before the pause drops the refusal that waits.
            model.typeRate("abc")
            try await waitUntil { delay.armed == 1 }
            model.endRateEditing()
            try await waitUntil { delay.armed == 0 }
            #expect(model.data?.pay.rateError == nil)
        }
    }

    // MARK: A rate that is no rate when the typing ends

    /// Ends every wait of `delay` once `waits` of them run, as a pause of the typing does.
    private func pause(_ delay: ManualDelay, ending waits: Int) async throws {
        try await waitUntil { delay.armed == waits }
        while delay.fire() {}
    }

    /// What October shows before its rate is typed over, and whether the first key is saved before the second comes.
    enum RateStart: CaseIterable {
        case ofTheTemplate, ofTheTemplateWithASave, stored, storedWithASave

        var isStored: Bool { self == .stored || self == .storedWithASave }
        var savesBetweenTheKeys: Bool { self == .ofTheTemplateWithASave || self == .storedWithASave }
    }

    /// The ways the typing of a rate ends.
    enum RateEnd: CaseIterable {
        case aPause, leavingTheField, anInvoice, anotherMonth, anotherYear, aNewDay, aNewMonth, aQuit
    }

    /// "9x" is typed over a rate key by key, so that its beginning is a rate for a moment. The month keeps the rate it
    /// had, also when the beginning was saved. What was never stored leaves no row behind.
    @Test(arguments: RateStart.allCases, RateEnd.allCases)
    func theReadableBeginningOfNoRateIsTakenBack(start: RateStart, end: RateEnd) async throws {
        try await EditorFixture.with { f in
            if start.isStored {
                try await f.database.saveWork(pay: [crownPay(october, rate: 60_000, in: f)], days: [], months: [])
            }
            let before = start.isStored ? "105\u{00A0}600,00\u{00A0}Kč" : "12\u{00A0}320,00\u{00A0}USD"
            let beginning = "1\u{00A0}584,00\u{00A0}" + (start.isStored ? "Kč" : "USD")
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            #expect(model.data?.pay.amount == before)

            model.typeRate("9")
            #expect(model.data?.pay.amount == beginning)
            if start.savesBetweenTheKeys {
                try await pause(delay, ending: 1)
                try await waitUntil { !model.hasUnsavedInput }
                #expect(try await stored(october, in: f).pay.map(\.rateMinor) == [900])
            }
            model.typeRate("9x")
            #expect(model.data?.pay.amount == beginning)
            #expect(model.data?.pay.rateError == nil)

            switch end {
            case .aPause:
                try await pause(delay, ending: 1)
                try await waitUntil { model.data?.pay.rateError == HoursText.rateRefused }
                #expect(model.data?.pay.rateText == "9x")
                #expect(model.data?.pay.amount == before)
            case .leavingTheField:
                model.endRateEditing()
                #expect(model.data?.pay.rateText == (start.isStored ? "600,00" : "70,00"))
                #expect(model.data?.pay.amount == before)
            case .anInvoice:
                await model.act(.create)
                guard case .new(_, _, let hours?)? = f.app.editorRequest else {
                    Issue.record("No new invoice: \(String(describing: f.app.editorRequest))")
                    return
                }
                #expect(hours.rateMinor == (start.isStored ? 60_000 : 7_000))
            case .anotherMonth:
                model.selectMonth(11)
                await model.load()
                #expect(model.data?.pay.rateText == (start.isStored ? "600,00" : "70,00"))
            case .anotherYear:
                model.selectYear(2025)
                await model.load()
            case .aNewDay:
                try await moveClock(of: f, to: 2026, 10, 18)
                await model.load()
                #expect(model.data?.pay.amount == before)
            case .aNewMonth:
                try await moveClock(of: f, to: 2026, 11, 1)
                await model.load()
                #expect(model.data?.pay.rateText == (start.isStored ? "600,00" : "70,00"))
            case .aQuit:
                await f.app.flushUnsavedInput()
                #expect(!f.app.hasUnsavedInput)
            }

            try await waitUntil { !model.hasUnsavedInput }
            let kept = try await stored(october, in: f).pay
            switch start {
            case .ofTheTemplate: #expect(kept.isEmpty)
            case .ofTheTemplateWithASave: #expect(kept == [dollarPay(october, in: f)])
            case .stored, .storedWithASave: #expect(kept == [crownPay(october, rate: 60_000, in: f)])
            }
        }
    }

    /// The field of October is there until the picked November is loaded. What is typed into it by then is no rate when
    /// November comes.
    @Test func noRateTypedBeforeThePickedMonthIsLoadedIsTakenBack() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f, delay: ManualDelay())
            model.selectMonth(11)
            model.typeRate("9")
            model.typeRate("9x")

            await model.load()

            #expect(model.data?.calendar.heading == "Listopad 2026")
            #expect(model.data?.pay.rateText == "70,00")
            #expect(!model.hasUnsavedInput)
            let rowsOfPay = try await f.database.integer("SELECT count(*) FROM work_pay")
            #expect(rowsOfPay == 0)
        }
    }

    /// A load that fails takes the field away, and with it the text that was no rate.
    @Test func aFailedLoadTakesNoRateBack() async throws {
        try await EditorFixture.with { f in
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            model.typeRate("9")
            try await pause(delay, ending: 1)
            try await waitUntil { !model.hasUnsavedInput }
            model.typeRate("9x")
            try await f.database.execute("DROP TABLE work_extra")

            await model.load()

            #expect(model.errorText == HoursModel.loadFailureText)
            try await waitUntil { !model.hasUnsavedInput }
            let rate = try await f.database.integer("SELECT coalesce(max(rate_minor), 0) FROM work_pay")
            #expect(rate == 7_000)
        }
    }

    /// A text on its way to a rate, such as "1 150,", is no rate for a moment. The total stays at what was readable.
    @Test func theTotalDoesNotJumpWhileARateIsTyped() async throws {
        try await EditorFixture.with { f in
            try await f.database.saveWork(pay: [crownPay(october, rate: 60_000, in: f)], days: [], months: [])
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            var amounts: [String?] = []

            for text in ["1", "1 150", "1 150,", "1 150,5"] {
                model.typeRate(text)
                amounts.append(model.data?.pay.amount)
                #expect(model.data?.pay.rateError == nil)
            }

            #expect(
                amounts == [
                    "176,00\u{00A0}Kč", "202\u{00A0}400,00\u{00A0}Kč", "202\u{00A0}400,00\u{00A0}Kč",
                    "202\u{00A0}488,00\u{00A0}Kč",
                ])
            try await pause(delay, ending: 1)
            try await waitUntil { !model.hasUnsavedInput }
            #expect(try await stored(october, in: f).pay == [crownPay(october, rate: 115_050, in: f)])
        }
    }

    /// A save that had to wait for an earlier one finds a text on its way to a rate when its turn comes. It leaves the
    /// total alone, and the rate is saved once it is typed.
    @Test(.hangGuard) func aSaveThatWaitedDoesNotMakeTheTotalJump() async throws {
        try await EditorFixture.with { f in
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            let hold = DatabaseHold(f.database)
            defer { hold.end() }
            model.typeRate("1")
            let earlier = Task.immediate { await model.saveNow() }
            model.typeRate("1 150")
            try await pause(delay, ending: 1)
            await letWaitingJobsRun()
            model.typeRate("1 150,")

            hold.end()
            await earlier.value
            await letWaitingJobsRun()

            #expect(model.data?.pay.amount == "202\u{00A0}400,00\u{00A0}USD")
            #expect(model.hasUnsavedInput)
            model.typeRate("1 150")
            try await pause(delay, ending: 1)
            try await waitUntil { !model.hasUnsavedInput }
            #expect(try await stored(october, in: f).pay == [dollarPay(october, rate: 115_000, in: f)])
        }
    }

    @Test(arguments: [false, true])
    func anEmptiedRateThatBecomesNoRateIsTakenBack(isSavedBetween: Bool) async throws {
        try await EditorFixture.with { f in
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            model.typeRate("")
            #expect(model.data?.pay.amount == "—")
            if isSavedBetween {
                try await pause(delay, ending: 1)
                try await waitUntil { !model.hasUnsavedInput }
                #expect(try await stored(october, in: f).pay == [dollarPay(october, rate: nil, in: f)])
            }

            for text in ["a", "ab", "abc"] {
                model.typeRate(text)
                #expect(model.data?.pay.amount == "—")
            }
            model.endRateEditing()

            #expect(model.data?.pay.rateText == "70,00")
            try await waitUntil { !model.hasUnsavedInput }
            let kept = try await stored(october, in: f).pay
            #expect(kept == (isSavedBetween ? [dollarPay(october, in: f)] : []))
        }
    }

    /// The rate before the edit is the one the field showed when the typing began, until the field is left.
    @Test func aRateAfterOneThatWasNoneCountsAndTheRateBeforeTheEditStays() async throws {
        try await EditorFixture.with { f in
            try await f.database.saveWork(pay: [crownPay(october, rate: 60_000, in: f)], days: [], months: [])
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            model.typeRate("9")
            model.typeRate("9x")
            try await pause(delay, ending: 1)
            try await waitUntil { model.data?.pay.rateError != nil }

            model.typeRate("800")
            #expect(model.data?.pay.rateError == nil)
            #expect(model.data?.pay.amount == "140\u{00A0}800,00\u{00A0}Kč")
            try await pause(delay, ending: 1)
            try await waitUntil { !model.hasUnsavedInput }
            #expect(try await stored(october, in: f).pay == [crownPay(october, rate: 80_000, in: f)])
            model.typeRate("800x")
            model.endRateEditing()
            #expect(model.data?.pay.rateText == "600,00")
            await model.saveNow()
            #expect(try await stored(october, in: f).pay == [crownPay(october, rate: 60_000, in: f)])

            // A rate that was left is the one before the next edit.
            model.typeRate("800")
            model.endRateEditing()
            model.typeRate("8")
            model.typeRate("8x")
            model.endRateEditing()
            #expect(model.data?.pay.rateText == "800,00")
            await model.saveNow()
            #expect(try await stored(october, in: f).pay == [crownPay(october, rate: 80_000, in: f)])
        }
    }

    /// The first hours of a month fix the rate it shows, which is the beginning of a text that turns out to be none.
    @Test func hoursEnteredBesideNoRateDoNotKeepItsBeginning() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)
            model.typeRate("9")
            model.setDeviation(2)
            model.typeRate("9x")

            model.endRateEditing()
            await model.saveNow()

            #expect(model.data?.pay.rateText == "70,00")
            let kept = try await stored(october, in: f)
            #expect(kept.pay == [dollarPay(october, in: f)])
            #expect(kept.deviations == [civilDate("2026-10-17"): 2])
        }
    }

    // MARK: Hours changed while a rate is typed

    /// The field whose hours change while the rate is typed.
    enum HoursField: CaseIterable {
        case ofTheDay, further

        /// Adds two hours in `model`, by the buttons of the field.
        @MainActor
        func addTwoHours(to model: HoursModel) {
            switch self {
            case .ofTheDay: model.changeDeviation(by: 2)
            case .further: model.changeExtraHours(by: 2)
            }
        }

        /// The hours `source` has of the field, the day being the selected 17. 10. 2026.
        func hours(in source: HoursSource) -> Int {
            switch self {
            case .ofTheDay: source.deviations[civilDate("2026-10-17")] ?? 0
            case .further: source.extraHours
            }
        }
    }

    /// Types "9" as the rate and lets a pause of the typing store it.
    private func storeNine(in model: HoursModel, delay: ManualDelay, of f: EditorFixture) async throws {
        model.typeRate("9")
        try await pause(delay, ending: 1)
        try await waitUntil { !model.hasUnsavedInput }
        #expect(try await stored(october, in: f).pay.map(\.rateMinor) == [900])
    }

    /// Gives the dollar template of `f` the price `price`, zero being no rate.
    private func setPrice(_ price: Int64, in f: EditorFixture) async throws {
        var template = f.dollarTemplate
        template.items[0].unitPriceMinor = price
        try await f.database.saveTemplate(template)
    }

    /// The first hours of a month fix the rate it had before the edit, although the field was empty as they came.
    @Test(arguments: HoursField.allCases, [false, true])
    func hoursBesideAnEmptiedRateThatBecomesNoneFixTheRate(field: HoursField, isNineStored: Bool) async throws {
        try await EditorFixture.with { f in
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            if isNineStored {
                try await storeNine(in: model, delay: delay, of: f)
            }
            model.typeRate("")
            model.typeRate("a")

            field.addTwoHours(to: model)
            #expect(model.data?.pay.amount == "—")
            model.endRateEditing()

            #expect(model.data?.pay.rateText == "70,00")
            await model.saveNow()
            let kept = try await stored(october, in: f)
            #expect(field.hours(in: kept) == 2)
            #expect(kept.pay == [dollarPay(october, in: f)])
            try await setPrice(9_000, in: f)
            await model.load()
            #expect(model.data?.pay.amount == "12\u{00A0}460,00\u{00A0}USD")
        }
    }

    /// Hours fix no rate in a month that had none before the edit. Only a beginning that was stored leaves a row.
    @Test(arguments: HoursField.allCases, [false, true])
    func hoursBesideNoRateInAMonthWithoutARateFixNone(field: HoursField, isNineStored: Bool) async throws {
        try await EditorFixture.with { f in
            try await setPrice(0, in: f)
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            #expect(model.data?.pay.rateText == "")
            if isNineStored {
                try await storeNine(in: model, delay: delay, of: f)
            }
            model.typeRate("9")
            model.typeRate("9x")

            field.addTwoHours(to: model)
            #expect(model.data?.pay.amount == "1\u{00A0}602,00\u{00A0}USD")
            model.endRateEditing()

            #expect(model.data?.pay.amount == "—")
            await model.saveNow()
            let kept = try await stored(october, in: f)
            #expect(field.hours(in: kept) == 2)
            #expect(kept.pay == (isNineStored ? [dollarPay(october, rate: nil, in: f)] : []))
            try await setPrice(9_000, in: f)
            await model.load()
            #expect(model.data?.pay.rateText == (isNineStored ? "" : "90,00"))
        }
    }

    /// A save of a beginning fails after the text has become none and hours were changed. The month has the rate before
    /// the edit again, and so has what is saved next.
    @Test(.hangGuard, arguments: HoursField.allCases, [false, true])
    func hoursDoNotKeepABeginningWhoseSaveFails(field: HoursField, isNineStored: Bool) async throws {
        try await EditorFixture.with { f in
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            if isNineStored {
                try await storeNine(in: model, delay: delay, of: f)
            }
            try await refuseWrites(to: "work_pay", in: f.database)
            let hold = DatabaseHold(f.database)
            defer { hold.end() }
            model.typeRate(isNineStored ? "95" : "9")
            let save = Task.immediate { await model.saveNow() }
            model.typeRate(isNineStored ? "95x" : "9x")
            field.addTwoHours(to: model)

            hold.end()
            await save.value

            #expect(model.data?.saveFailure == HoursText.saveFailed)
            #expect(model.data?.pay.rateText == "70,00")
            #expect(model.data?.pay.amount == "12\u{00A0}460,00\u{00A0}USD")
            try await acceptWrites(in: f.database)
            await model.saveNow()
            #expect(model.data?.pay.amount == "12\u{00A0}460,00\u{00A0}USD")
            let kept = try await stored(october, in: f)
            #expect(field.hours(in: kept) == 2)
            #expect(kept.pay == [dollarPay(october, in: f)])
        }
    }

    /// Hours changed while the first rate of a month is being saved do not keep it when that save fails, whether its
    /// text is still a rate by then or not: the month has none, and no row of pay.
    @Test(.hangGuard, arguments: HoursField.allCases, [false, true])
    func hoursDoNotKeepAFirstRateWhoseSaveFails(field: HoursField, isNoneByThen: Bool) async throws {
        try await EditorFixture.with { f in
            try await setPrice(0, in: f)
            let model = await loadedModel(of: f, delay: ManualDelay())
            try await refuseWrites(to: "work_pay", in: f.database)
            let hold = DatabaseHold(f.database)
            defer { hold.end() }
            model.typeRate("9")
            let save = Task.immediate { await model.saveNow() }
            if isNoneByThen {
                model.typeRate("9x")
            }
            field.addTwoHours(to: model)

            hold.end()
            await save.value

            #expect(model.data?.saveFailure == HoursText.saveFailed)
            #expect(model.data?.pay.rateText == "")
            #expect(model.data?.pay.amount == "—")
            try await acceptWrites(in: f.database)
            await model.saveNow()
            let kept = try await stored(october, in: f)
            #expect(field.hours(in: kept) == 2)
            #expect(kept.pay.isEmpty)
        }
    }

    /// Hours changed while a rate is typed are billed by the new rate, which is the one row of pay there is.
    @Test(arguments: HoursField.allCases, [false, true])
    func hoursBesideANewRateAreBilledByIt(field: HoursField, isNineStored: Bool) async throws {
        try await EditorFixture.with { f in
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            if isNineStored {
                try await storeNine(in: model, delay: delay, of: f)
            }
            model.typeRate("8")
            field.addTwoHours(to: model)
            model.typeRate("80")

            model.endRateEditing()
            await model.saveNow()

            #expect(model.data?.pay.amount == "14\u{00A0}240,00\u{00A0}USD")
            let kept = try await stored(october, in: f)
            #expect(field.hours(in: kept) == 2)
            #expect(kept.pay == [dollarPay(october, rate: 8_000, in: f)])
        }
    }

    /// The typing of the rate has a wait of its own. Its end stores the hours that wait as well, in one save.
    @Test func aPauseStoresTheRateWithTheHoursBesideIt() async throws {
        try await EditorFixture.with { f in
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            let version = f.app.reloadKey.dataVersion
            model.setDeviation(2)
            try await waitUntil { delay.armed == 1 }
            model.typeRate("80")
            try await waitUntil { delay.armed == 2 }

            // The wait that started last is that of the rate.
            #expect(delay.fire())
            try await waitUntil { !model.hasUnsavedInput }

            try await waitUntil { delay.armed == 0 }
            #expect(f.app.reloadKey.dataVersion == version + 1)
            #expect(model.data?.pay.rateText == "80")
            let kept = try await stored(october, in: f)
            #expect(kept.deviations == [civilDate("2026-10-17"): 2])
            #expect(kept.pay == [dollarPay(october, rate: 8_000, in: f)])
        }
    }

    /// A rate that could not be saved goes from its field, unless another one was typed since, which is saved next.
    @Test(.hangGuard, arguments: [false, true])
    func aRateWhoseSaveFailsGoesUnlessAnotherWasTyped(isTypedSince: Bool) async throws {
        try await EditorFixture.with { f in
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            try await refuseWrites(to: "work_pay", in: f.database)
            let hold = DatabaseHold(f.database)
            defer { hold.end() }
            model.typeRate("80")
            let save = Task.immediate { await model.saveNow() }
            if isTypedSince {
                model.typeRate("90")
            }

            hold.end()
            await save.value

            #expect(model.data?.saveFailure == HoursText.saveFailed)
            #expect(model.data?.pay.rateText == (isTypedSince ? "90" : "70,00"))
            #expect(model.hasUnsavedInput == isTypedSince)
            try await acceptWrites(in: f.database)
            await model.saveNow()
            let kept = try await stored(october, in: f).pay
            #expect(kept == (isTypedSince ? [dollarPay(october, rate: 9_000, in: f)] : []))
        }
    }

    /// "9" was stored, and the save of "95" fails once the text is "95x". The field shows the rate before the edit, and
    /// it is saved in place of "9" without the person doing anything.
    @Test(.hangGuard) func aStoredBeginningIsTakenBackWhenTheSaveOfTheNextOneFails() async throws {
        try await EditorFixture.with { f in
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            try await storeNine(in: model, delay: delay, of: f)
            try await refuseWrites(to: "work_pay", in: f.database)
            let hold = DatabaseHold(f.database)
            defer { hold.end() }
            model.typeRate("95")
            let save = Task.immediate { await model.saveNow() }
            model.typeRate("95x")
            hold.end()
            await save.value
            #expect(model.data?.pay.rateText == "70,00")
            #expect(model.hasUnsavedInput)

            try await acceptWrites(in: f.database)
            try await pause(delay, ending: 1)
            try await waitUntil { !model.hasUnsavedInput }

            #expect(try await stored(october, in: f).pay == [dollarPay(october, in: f)])
        }
    }

    /// A new price of the template holds in a month whose rate was typed over with a text that is none.
    @Test func aNewPriceOfTheTemplateIsTakenBesideNoRate() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f, delay: ManualDelay())
            model.typeRate("70,00x")
            try await setPrice(9_000, in: f)
            await model.load()
            #expect(model.data?.pay.amount == "15\u{00A0}840,00\u{00A0}USD")

            model.endRateEditing()
            await model.saveNow()

            #expect(model.data?.pay.rateText == "90,00")
            let rowsOfPay = try await f.database.integer("SELECT count(*) FROM work_pay")
            #expect(rowsOfPay == 0)
        }
    }

    /// Hours are saved at once when their day is closed, also while a rate is being typed. The rate waits for the
    /// typing to end, and the total does not jump.
    @Test func hoursSavedWhileARateIsTypedLeaveItAlone() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f, delay: ManualDelay())
            model.typeRate("1 150")
            model.typeRate("1 150,")
            model.setDeviation(2)

            model.closeDay()
            try await waitUntil { !model.hasUnsavedInput }

            #expect(model.data?.pay.amount == "204\u{00A0}700,00\u{00A0}USD")
            #expect(model.data?.pay.rateError == nil)
            let saved = try await stored(october, in: f)
            #expect(saved.deviations == [civilDate("2026-10-17"): 2])
            #expect(saved.pay == [dollarPay(october, in: f)])
            model.typeRate("1 150,5")
            model.endRateEditing()
            await model.saveNow()
            #expect(try await stored(october, in: f).pay == [dollarPay(october, rate: 115_050, in: f)])
        }
    }

    /// The typing pauses while hours are being saved, and goes on before the rate could be: it was never stored.
    @Test(.hangGuard) func aBeginningThatWaitedForAnotherSaveLeavesNoRow() async throws {
        try await EditorFixture.with { f in
            try await setPrice(0, in: f)
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            let hold = DatabaseHold(f.database)
            defer { hold.end() }
            model.setDeviation(2)
            let save = Task.immediate { await model.saveNow() }
            model.typeRate("9")
            try await pause(delay, ending: 1)
            await letWaitingJobsRun()
            model.typeRate("9x")

            hold.end()
            await save.value
            await letWaitingJobsRun()
            #expect(model.data?.pay.amount == "1\u{00A0}602,00\u{00A0}USD")
            model.endRateEditing()
            await model.saveNow()

            let rowsOfPay = try await f.database.integer("SELECT count(*) FROM work_pay")
            #expect(rowsOfPay == 0)
        }
    }

    /// The message of a save that failed is about the hours, and goes only when the person does something.
    @Test(.hangGuard) func aRateTakenBackLeavesTheMessageOfAFailedSave() async throws {
        try await EditorFixture.with { f in
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            try await storeNine(in: model, delay: delay, of: f)
            try await refuseWrites(to: "work_day", in: f.database)
            let hold = DatabaseHold(f.database)
            defer { hold.end() }
            model.setDeviation(2)
            let save = Task.immediate { await model.saveNow() }
            model.typeRate("9x")
            hold.end()
            await save.value
            #expect(model.data?.saveFailure == HoursText.saveFailed)

            try await pause(delay, ending: 1)
            try await waitUntil { !model.hasUnsavedInput }

            #expect(model.data?.pay.rateError == HoursText.rateRefused)
            #expect(model.data?.saveFailure == HoursText.saveFailed)
            #expect(try await stored(october, in: f).pay == [dollarPay(october, in: f)])
            // The next rate that is typed takes it away.
            model.typeRate("80")
            #expect(model.data?.saveFailure == nil)
        }
    }

    /// Hours are read key by key as well, and keep what was readable.
    @Test func hoursKeepTheirReadableBeginning() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)
            for text in ["3", "3x"] {
                model.typeDeviation(text)
                model.typeExtraHours(text)
            }

            await model.saveNow()

            let kept = try await stored(october, in: f)
            #expect(kept.deviations == [civilDate("2026-10-17"): 3])
            #expect(kept.extraHours == 3)
        }
    }

    // MARK: Loads and saves that meet

    /// The load has read the month before the hours were typed, and the save cannot write yet: the data is held after
    /// the read. The screen shows the typed hours after the load, after the save and after another load.
    @Test(.hangGuard) func aLoadNeverBringsBackAnOlderValue() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)
            model.selectDay(wednesday)
            let load = Task.immediate { await model.load() }
            let hold = DatabaseHold(f.database)
            defer { hold.end() }

            model.typeDeviation("2")
            model.typeExtraHours("6")
            model.typeRate("80")
            let save = Task.immediate { await model.saveNow() }
            await load.value

            #expect(model.hasUnsavedInput)
            #expect(model.data?.figure.figure == "184\u{00A0}h")
            #expect(model.data?.pay.amount == "14\u{00A0}720,00\u{00A0}USD")
            // A change made while the save runs is kept beside it.
            model.typeDeviation("3")
            hold.end()
            await save.value
            #expect(model.data?.figure.figure == "185\u{00A0}h")
            await model.saveNow()
            #expect(!model.hasUnsavedInput)
            #expect(model.data?.figure.figure == "185\u{00A0}h")

            await model.load()

            #expect(model.data?.figure.figure == "185\u{00A0}h")
            #expect(model.data?.pay.amount == "14\u{00A0}800,00\u{00A0}USD")
            let deviations = try await stored(october, in: f).deviations
            #expect(deviations == [wednesday: 3])
        }
    }

    /// Only the newest load shows what it read. The older one has read September when August is picked, and ends while
    /// the load of August cannot read yet.
    @Test(.hangGuard) func aLoadThatEndsLateNeverReplacesANewerOne() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)
            model.selectMonth(9)
            let older = Task.immediate { await model.load() }
            let hold = DatabaseHold(f.database)
            defer { hold.end() }
            model.selectMonth(8)
            let newer = Task.immediate { await model.load() }

            await older.value

            #expect(model.data?.calendar.heading == "Říjen 2026")
            hold.end()
            await newer.value
            #expect(model.data?.calendar.heading == "Srpen 2026")
        }
    }

    /// A month picked while a load reads another one is read by that load too, without a load of its own.
    @Test(.hangGuard) func aLoadReadsTheMonthThatWasPickedMeanwhile() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)
            let load = Task.immediate { await model.load() }
            model.selectMonth(9)

            await load.value

            #expect(model.data?.calendar.heading == "Září 2026")
        }
    }

    @Test func aCancelledLoadKeepsWhatWasShown() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)
            let shown = model.data
            model.selectMonth(9)
            let load = Task.immediate { await model.load() }

            load.cancel()
            await load.value

            #expect(model.errorText == nil)
            #expect(model.data?.calendar == shown?.calendar.withoutSelection)
        }
    }

    @Test func aFailedLoadShowsOneLine() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)
            f.app.database = nil

            await model.load()

            #expect(HoursModel.loadFailureText == "Hodiny se nepodařilo načíst.")
            #expect(model.errorText == HoursModel.loadFailureText)
            #expect(model.data == nil)
            #expect(model.fxState(year: 2026) == nil)
            #expect(model.monthRow.months.count == 12)

            // Another month can still be picked, and shows itself once the data can be read.
            model.selectMonth(9)
            #expect(model.monthRow.selected == 9)
            f.app.database = f.database
            await model.load()
            #expect(model.errorText == nil)
            #expect(model.data?.calendar.heading == "Září 2026")
        }
    }

    @Test func aFailedSaveSaysSoAndShowsWhatIsStored() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)
            model.selectDay(wednesday)
            model.setDeviation(1)
            await model.saveNow()
            try await refuseWrites(to: "work_day", in: f.database)
            let version = f.app.reloadKey.dataVersion

            model.typeDeviation("5")
            model.typeExtraHours("6")
            #expect(model.data?.figure.figure == "187\u{00A0}h")
            await model.saveNow()

            #expect(model.data?.saveFailure == HoursText.saveFailed)
            #expect(model.data?.figure.figure == "177\u{00A0}h")
            #expect(model.data?.day?.fieldText == "+1")
            #expect(model.data?.extraHours.fieldText == "0")
            #expect(!model.hasUnsavedInput)
            #expect(f.app.reloadKey.dataVersion == version)
            // A load does not take the message away, the next change does.
            await model.load()
            #expect(model.data?.saveFailure == HoursText.saveFailed)
            try await acceptWrites(in: f.database)
            model.setDeviation(3)
            #expect(model.data?.saveFailure == nil)
            await model.saveNow()
            #expect(model.data?.saveFailure == nil)
            #expect(try await stored(october, in: f).deviations == [wednesday: 3])
        }
    }

    /// What was typed while the save that failed ran is no part of it: it stays in its field and is saved, and the
    /// screen goes on saying that the hours before it were not.
    @Test(.hangGuard) func aFailedSaveKeepsWhatWasTypedSince() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)
            model.selectDay(wednesday)
            try await refuseWrites(to: "work_day", in: f.database)
            let hold = DatabaseHold(f.database)
            defer { hold.end() }
            model.typeDeviation("5")
            let save = Task.immediate { await model.saveNow() }
            model.typeExtraHours("6 ")

            hold.end()
            await save.value

            #expect(model.data?.saveFailure == HoursText.saveFailed)
            #expect(model.data?.day?.fieldText == "0")
            #expect(model.data?.extraHours.fieldText == "6 ")
            await model.saveNow()
            #expect(model.data?.saveFailure == HoursText.saveFailed)
            let kept = try await stored(october, in: f)
            #expect(kept.deviations.isEmpty)
            #expect(kept.extraHours == 6)

            // Another month has nothing to say of it.
            model.selectMonth(9)
            #expect(model.data?.saveFailure == nil)
        }
    }

    @Test func theConversionOfTheYearCanBeReadAlone() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)
            #expect(model.fxState(year: 2026)?.chosen == .cnbDaily)
            var settings = try await f.database.yearSettings(2026)
            settings.incomeFXMethod = .uniform
            try await f.database.saveYearSettings(settings)

            await model.loadFXState()

            #expect(model.fxState(year: 2026)?.chosen == .uniform)
        }
    }

    // MARK: The app

    @Test func aQuitStoresWhatWaits() async throws {
        try await EditorFixture.with { f in
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            #expect(!f.app.hasUnsavedInput)
            model.typeDeviation("2")
            #expect(f.app.hasUnsavedInput)

            await f.app.flushUnsavedInput()

            #expect(!f.app.hasUnsavedInput)
            let deviations = try await stored(october, in: f).deviations
            #expect(deviations == [civilDate("2026-10-17"): 2])
        }
    }

    /// The app holds the model of Hodiny (`AppModel.hoursModel`), which so holds the app weakly: the app and its data
    /// go when nothing else holds them, also while hours wait to be saved. What is left of the model has no data to
    /// read, and says so.
    @Test func theAppIsNotKeptAliveByTheHoursItHolds() async throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        weak var released: AppModel?
        var held: HoursModel?
        do {
            let app = makeAppModel(in: directory)
            try await startFresh(app)
            held = app.hoursModel
            #expect(app.hoursModel === held)
            await held?.load()
            held?.setDeviation(2)
            #expect(held?.hasUnsavedInput == true)
            released = app
            await app.database?.close()
        }

        #expect(released == nil)
        let orphan = try #require(held)
        #expect(orphan.month == october)
        await orphan.load()
        #expect(orphan.errorText == HoursModel.loadFailureText)
        await orphan.loadFXState()
        await orphan.act(.create)
        await orphan.saveNow()
        #expect(!orphan.hasUnsavedInput)
    }

    // MARK: Data that is replaced

    /// An app on fresh data in `directory` with one further hour in October, the local backup of that data, and a model
    /// of Hodiny that has loaded and waits for `delay` before it saves: the app's own (`AppModel.hoursModel`) unless
    /// `heldByTheApp` is false.
    private func backedUpHours(
        in directory: URL, delay: ManualDelay, heldByTheApp: Bool = true
    ) async throws -> (app: AppModel, model: HoursModel, backup: BackupListing) {
        let app = try await makeSettingsApp(in: directory)
        let model = HoursModel(app: app, saveDelay: .milliseconds(500), wait: delay.wait)
        if heldByTheApp {
            app.hoursModel = model
        }
        await model.load()
        model.changeExtraHours(by: 1)
        await model.saveNow()
        await app.didWriteAndBackUp()
        let backup = try #require(try app.backups.localBackups().first)
        return (app, model, backup)
    }

    /// The further hours of October in the data `app` has open, and how many days have a deviation there.
    private func storedHours(of app: AppModel) async throws -> [Int64] {
        let database = try #require(app.database)
        return [
            Int64(try await database.hoursSource(month: october, today: app.today).extraHours),
            try await database.integer("SELECT count(*) FROM work_day"),
        ]
    }

    @Test func aRestoreRetiresTheModelAndTheHoursThatWaitedInIt() async throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        let delay = ManualDelay()
        let (app, model, backup) = try await backedUpHours(in: directory, delay: delay)
        model.typeExtraHours("20")
        model.setDeviation(2)
        try await waitUntil { delay.armed == 1 }

        _ = try await app.restoreWhileOpen(from: backup.url, recoveryCode: nil)

        #expect(app.hoursModel !== model)
        #expect(!model.hasUnsavedInput)
        #expect(!app.hasUnsavedInput)
        #expect(delay.armed == 0)
        // Neither what is left of its wait, nor a change, a load or a quit brings the old model back.
        delay.fire()
        await letWaitingJobsRun()
        await model.load()
        model.changeExtraHours(by: 1)
        #expect(!model.hasUnsavedInput)
        await model.saveNow()
        await app.flushUnsavedInput()
        #expect(try await storedHours(of: app) == [1, 0])
        await app.hoursModel.load()
        #expect(app.hoursModel.data?.extraHours.fieldText == "1")
    }

    @Test func aFailedChangeThatLocksTheAppRetiresTheModel() async throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        let delay = ManualDelay()
        let (app, model, backup) = try await backedUpHours(in: directory, delay: delay)
        model.typeExtraHours("20")
        try await waitUntil { delay.armed == 1 }
        let trap = VaultStepTrap.failingRestoreBeforeTheSwap(of: app)
        defer { trap.release() }

        await #expect(throws: (any Error).self) {
            try await app.restoreWhileOpen(from: backup.url, recoveryCode: nil)
        }

        #expect(app.phase == .locked)
        #expect(app.hoursModel !== model)
        #expect(!model.hasUnsavedInput)
        #expect(delay.armed == 0)
        trap.release()
        await app.unlockWithDevice()
        #expect(app.phase == .ready)
        delay.fire()
        await letWaitingJobsRun()
        await model.saveNow()
        #expect(try await storedHours(of: app) == [1, 0])
    }

    /// Even a model that the app does not hold, and so never retires, writes hours only into the data they were typed
    /// on: once that data has been replaced, saving drops them, and so does a load, which then shows the data open now.
    /// What it still shows of the replaced data cannot be changed.
    @Test(arguments: [false, true])
    func hoursTypedOnReplacedDataAreNeverWrittenIntoTheDataOpenNow(loadingFirst: Bool) async throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        let delay = ManualDelay()
        let (app, model, backup) = try await backedUpHours(in: directory, delay: delay, heldByTheApp: false)
        model.typeExtraHours("20")

        _ = try await app.restoreWhileOpen(from: backup.url, recoveryCode: nil)

        #expect(model.hasUnsavedInput)
        let shown = model.data
        model.setDeviation(2)
        #expect(model.data == shown)
        if loadingFirst {
            await model.load()
            #expect(!model.hasUnsavedInput)
            #expect(model.data?.extraHours.fieldText == "1")
        }
        await model.saveNow()
        #expect(!model.hasUnsavedInput)
        #expect(try await storedHours(of: app) == [1, 0])

        // The data open now takes changes once it is shown.
        await model.load()
        model.changeExtraHours(by: 1)
        await model.saveNow()
        #expect(try await storedHours(of: app) == [2, 0])
    }

    /// A rate that is still being typed when its data is replaced is dropped as the hours are.
    @Test(arguments: [false, true])
    func aRateTypedOnReplacedDataIsNeverWrittenIntoTheDataOpenNow(loadingFirst: Bool) async throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        let app = try await makeSettingsApp(in: directory)
        _ = try await #require(app.database).saveClient(Client(name: "Alfa s.r.o.", currency: .czk))
        await app.didWriteAndBackUp()
        let backup = try #require(try app.backups.localBackups().first)
        let model = HoursModel(app: app, saveDelay: .milliseconds(500), wait: ManualDelay().wait)
        await model.load()
        model.typeRate("9")

        _ = try await app.restoreWhileOpen(from: backup.url, recoveryCode: nil)

        #expect(model.hasUnsavedInput)
        if loadingFirst {
            await model.load()
            #expect(!model.hasUnsavedInput)
            #expect(model.data?.pay.rateText == "")
        }
        await model.saveNow()
        #expect(!model.hasUnsavedInput)
        let database = try #require(app.database)
        let clients = try await database.integer("SELECT count(*) FROM client")
        let rowsOfPay = try await database.integer("SELECT count(*) FROM work_pay")
        #expect(clients == 1)
        #expect(rowsOfPay == 0)
    }

    /// A save that runs when a restore closes its data cannot be written. The hours were typed on the data that was
    /// replaced, so the screen says nothing of a failure and the data open now has none of them.
    @Test(.hangGuard, arguments: [true, false])
    func aSaveCutOffByARestoreSaysNothing(heldByTheApp: Bool) async throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        let delay = ManualDelay()
        let (app, model, backup) = try await backedUpHours(in: directory, delay: delay, heldByTheApp: heldByTheApp)
        let replaced = try #require(app.database)
        var hold: DatabaseHold?
        defer { hold?.end() }
        var save: Task<Void, Never>?
        app.vault.stepObserver = { step in
            guard step == .databaseReplaced else { return }
            hold = DatabaseHold(replaced)
            model.typeExtraHours("20")
            save = Task.immediate { await model.saveNow() }
        }

        _ = try await app.restoreWhileOpen(from: backup.url, recoveryCode: nil)
        app.vault.stepObserver = nil
        #expect(app.database !== replaced)
        #expect(model.hasUnsavedInput)
        if !heldByTheApp {
            // The data open now shows nothing of what is being written into the data before it.
            await model.load()
            #expect(model.data?.extraHours.fieldText == "1")
        }
        hold?.end()
        await save?.value

        #expect(!model.hasUnsavedInput)
        #expect(model.data?.saveFailure == nil)
        if !heldByTheApp {
            #expect(model.data?.extraHours.fieldText == "1")
        }
        #expect(try await storedHours(of: app) == [1, 0])
    }

    // MARK: The invoice

    @Test func creatingAnInvoiceTakesTheHoursThatWaited() async throws {
        try await EditorFixture.with { f in
            let delay = ManualDelay()
            let model = await loadedModel(of: f, delay: delay)
            model.selectDay(wednesday)
            model.typeDeviation("2")

            await model.act(.create)

            #expect(!model.hasUnsavedInput)
            let deviations = try await stored(october, in: f).deviations
            #expect(deviations == [wednesday: 2])
            #expect(f.app.screen == .invoices)
            let hours = HoursPrefill(month: october, hours: 178, rateMinor: 7_000, currency: .usd)
            #expect(
                f.app.editorRequest
                    == .new(templateID: f.dollarTemplate.id, clientID: f.bravoID, hours: hours))
            await f.app.openEditor()
            #expect(f.app.editor?.items.map(\.quantityText) == ["178"])
            #expect(f.app.editor?.items.map(\.unitPriceText) == ["70,00"])
        }
    }

    /// What is typed as the rate between the click and the end of the load: the invoice has the rate the month has
    /// then, which is the one before the edit when the text is none.
    @Test(.hangGuard, arguments: [(["9", "9x"], Int64(7_000)), (["8", "80"], Int64(8_000))])
    func aRateTypedAfterTheClickReachesTheInvoiceOnlyWhenItIsOne(texts: [String], rate: Int64) async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f, delay: ManualDelay())
            let hold = DatabaseHold(f.database)
            defer { hold.end() }
            let action = Task.immediate { await model.act(.create) }
            for text in texts {
                model.typeRate(text)
            }

            hold.end()
            await action.value

            let hours = HoursPrefill(month: october, hours: 176, rateMinor: rate, currency: .usd)
            #expect(
                f.app.editorRequest
                    == .new(templateID: f.dollarTemplate.id, clientID: f.bravoID, hours: hours))
            let amount = rate == 7_000 ? "12\u{00A0}320,00\u{00A0}USD" : "14\u{00A0}080,00\u{00A0}USD"
            #expect(model.data?.pay.amount == amount)
        }
    }

    @Test func aClientWithoutATemplateGetsABlankInvoice() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)
            model.choosePay(.client(f.cetusID))
            model.typeRate("500")

            await model.act(.create)

            let hours = HoursPrefill(month: october, hours: 176, rateMinor: 50_000, currency: .czk)
            #expect(f.app.editorRequest == .new(templateID: nil, clientID: f.cetusID, hours: hours))
        }
    }

    /// Stores an invoice for Bravo of 100 hours with its DUZP on `duzp`, and returns its id.
    private func storeInvoice(
        _ number: String, issued: String, duzp: String, status: InvoiceStatus = .issued, in f: EditorFixture
    ) async throws -> Int64 {
        var invoice = Invoice.fixture(
            number: number, currency: .usd, issued: issued, duzp: duzp, dueDate: "2026-11-30",
            items: [
                InvoiceItem(description: "Práce", quantity: decimal("100"), unit: "h", unitPriceMinor: 7_000)
            ],
            vatMode: .outsideCountry, status: status)
        invoice.clientID = f.bravoID
        invoice.client = ClientSnapshot(client: SearchFixtures.bravo)
        return try await f.database.saveInvoice(invoice)
    }

    @Test func fillingADraftPutsTheHoursIntoIt() async throws {
        try await EditorFixture.with { f in
            let id = try await storeInvoice(
                "20261001", issued: "2026-10-31", duzp: "2026-10-31", status: .draft, in: f)
            let model = await loadedModel(of: f)
            model.typeExtraHours("4")

            await model.act(.fillDraft)

            let hours = HoursPrefill(month: october, hours: 180, rateMinor: 7_000, currency: .usd)
            #expect(f.app.editorRequest == .edit(id, hours: hours))
            await f.app.openEditor()
            #expect(f.app.editor?.items.map(\.quantityText) == ["180"])
            // The invoice itself waits for the person to save it.
            #expect(try await f.stored(id).items.map(\.quantity) == [100])
        }
    }

    @Test func anotherInvoiceCanBeStartedBesideADraft() async throws {
        try await EditorFixture.with { f in
            _ = try await storeInvoice(
                "20261001", issued: "2026-10-31", duzp: "2026-10-31", status: .draft, in: f)
            let model = await loadedModel(of: f)

            await model.act(.createAnother)

            let hours = HoursPrefill(month: october, hours: 176, rateMinor: 7_000, currency: .usd)
            #expect(
                f.app.editorRequest
                    == .new(templateID: f.dollarTemplate.id, clientID: f.bravoID, hours: hours))
        }
    }

    /// The new invoice starts with all the hours of the month, though the issued one has 100 of them.
    @Test func anotherInvoiceCanBeStartedBesideAnIssuedOne() async throws {
        try await EditorFixture.with { f in
            _ = try await storeInvoice("20261001", issued: "2026-10-17", duzp: "2026-10-31", in: f)
            let model = await loadedModel(of: f)

            await model.act(.createAnother)

            let hours = HoursPrefill(month: october, hours: 176, rateMinor: 7_000, currency: .usd)
            #expect(
                f.app.editorRequest
                    == .new(templateID: f.dollarTemplate.id, clientID: f.bravoID, hours: hours))
        }
    }

    @Test func openingAnInvoiceShowsTheYearItWasIssuedIn() async throws {
        try await EditorFixture.with { f in
            let id = try await storeInvoice("20260100", issued: "2026-01-05", duzp: "2025-12-31", in: f)
            f.app.selectYear(2025)
            let model = await loadedModel(of: f)
            model.selectYear(2025)
            model.selectMonth(12)
            await model.load()
            #expect(model.data?.invoice.buttons.map(\.kind) == [.open, .createAnother])

            await model.act(.open)

            #expect(f.app.screen == .invoices)
            #expect(f.app.asOf.year == 2026)
            #expect(f.app.pendingDetailInvoiceID == id)
            #expect(f.app.editorRequest == nil)
        }
    }

    /// The month has got its invoice since the screen last loaded, so the button of an empty month must not start a
    /// second one: that is left to the button that says so.
    @Test func anActionThatTheNewerDataDoesNotOfferOnlyShowsThatData() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)
            #expect(model.data?.invoice.buttons.map(\.kind) == [.create])
            _ = try await storeInvoice("20261001", issued: "2026-10-17", duzp: "2026-10-31", in: f)
            f.app.screen = .overview

            await model.act(.create)

            #expect(f.app.editorRequest == nil)
            #expect(f.app.screen == .overview)
            #expect(model.data?.invoice.buttons.map(\.kind) == [.open, .createAnother])
        }
    }

    @Test func noInvoiceIsStartedWhenTheHoursCannotBeSaved() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)
            try await refuseWrites(to: "work_day", in: f.database)
            model.setDeviation(2)

            await model.act(.create)

            #expect(f.app.editorRequest == nil)
            #expect(model.data?.saveFailure == HoursText.saveFailed)

            // Asked again with nothing left to save, it starts with the hours that are stored.
            await model.act(.create)
            #expect(model.data?.saveFailure == nil)
            guard case .new(_, _, let hours?)? = f.app.editorRequest else {
                Issue.record("No new invoice: \(String(describing: f.app.editorRequest))")
                return
            }
            #expect(hours.hours == 176)
        }
    }

    /// The write of the hours has the screen load again, which takes the place of the load of the button: the button
    /// still does what it is for, once. A second click while the first runs does nothing.
    @Test(.hangGuard) func anActionOutlivesANewerLoadAndRunsOnce() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)
            let generation = f.app.editorGeneration
            let hold = DatabaseHold(f.database)
            defer { hold.end() }

            let first = Task.immediate { await model.act(.create) }
            let second = Task.immediate { await model.act(.create) }
            let load = Task.immediate { await model.load() }
            hold.end()
            await first.value
            await second.value
            await load.value

            #expect(f.app.editorRequest != nil)
            #expect(f.app.editorGeneration == generation + 1)
        }
    }

    /// The person has moved on: an invoice for the month they left would come as a surprise, and one for the month they
    /// picked was not asked for.
    @Test(.hangGuard) func anotherMonthPickedMeanwhileStartsNoInvoice() async throws {
        try await EditorFixture.with { f in
            let model = await loadedModel(of: f)
            let hold = DatabaseHold(f.database)
            defer { hold.end() }

            let action = Task.immediate { await model.act(.create) }
            model.selectMonth(11)
            hold.end()
            await action.value

            #expect(f.app.editorRequest == nil)
            #expect(model.data?.calendar.heading == "Listopad 2026")
        }
    }

    @Test func theHoursLeaveTheYearTheLeviesAndTheBudgetAlone() async throws {
        try await EditorFixture.with { f in
            let overview = OverviewModel(app: f.app)
            let budget = BudgetModel(app: f.app)
            await overview.load()
            await budget.load()
            let shownOverview = try #require(overview.data)
            let shownBudget = try #require(budget.data)
            let asOf = f.app.asOf
            let years = f.app.years
            let model = await loadedModel(of: f)

            model.setDeviation(5)
            model.typeExtraHours("50")
            model.typeRate("99")
            await model.saveNow()
            await overview.load()
            await budget.load()

            #expect(overview.data == shownOverview)
            #expect(budget.data == shownBudget)
            #expect(f.app.asOf == asOf)
            #expect(f.app.years == years)
        }
    }
}

private extension HoursData.Calendar {
    /// The calendar with no day selected.
    var withoutSelection: HoursData.Calendar {
        var calendar = self
        for index in calendar.days.indices {
            calendar.days[index].isSelected = false
        }
        return calendar
    }
}
