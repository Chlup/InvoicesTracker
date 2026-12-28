import AppKit
import SwiftUI
import Testing
@testable import InvoicesTracker

/// Hodiny in the window of the app, made as the app makes it, on the data of `EditorFixture` as of 17. 10. 2026.
/// - The row of the sidebar, the first of the tools, opens the screen with the twelve months of the year, October
///   selected, and another month is chosen by its segment.
/// - The year menu of the toolbar and the rate capsule with its menu are about the year of Hodiny, and leave the year
///   of the app alone.
/// - Leaving the screen ends the editing of every field and saves what was typed.
/// - A load that fails leaves the row of months, so that another month can be chosen.
/// - The result card shows the hours of the month, the pay, the tiles, the further hours and the invoice buttons. The
///   further hours and the rate are typed and stay with their month, the menu chooses a template, and a button opens
///   the invoice with the hours or says why it cannot.
/// - The page fits the least window and a large one, also with the widest sidebar.
///
/// The controls are found by what VoiceOver reads them as, and pressed as VoiceOver presses them. In every expected
/// string `\u{00A0}` is the no-break space.
@Suite(.serialized, .settlesBackups)
@MainActor
struct HoursWindowTests {
    /// What a page needs is measured in the font it is set in, so the fonts are registered before any test, as the app
    /// does at its launch.
    init() {
        InvoiceFonts.register()
    }

    /// The row of Hodiny in the list of the sidebar: under the heading of the year with its five screens, the heading
    /// "Evidence" with Odběratelé and Zůstatek v USD, and the heading "Nástroje".
    private static let sidebarRow = 10

    private static let subtitle = "Kolik hodin jste v měsíci odpracovali a kolik za ně fakturovat"

    private static let monthNames = [
        "Leden", "Únor", "Březen", "Duben", "Květen", "Červen", "Červenec", "Srpen", "Září", "Říjen", "Listopad",
        "Prosinec",
    ]

    @Test func theScreenOpensFromTheSidebar() async throws {
        try await EditorFixture.with { f in
            try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                try await waitUntil { sidebarList(in: window)?.numberOfRows == 14 }
                let list = try #require(sidebarList(in: window))

                // As a click on the row selects it.
                list.selectRowIndexes(IndexSet(integer: Self.sidebarRow), byExtendingSelection: false)

                try await waitUntil { window.title == "Hodiny" }
                #expect(f.app.screen == .hours)
                #expect(window.subtitle == Self.subtitle)
                try await waitUntil { f.app.hoursModel.data != nil }
                try await withAccessibilityElements {
                    try await expectContainers(["Měsíc"], in: window, "Hodiny")
                    for (index, name) in Self.monthNames.enumerated() {
                        let segment = try #require(
                            accessibilityButton(labelled: "\(name) 2026", in: window), "\(name)")
                        #expect((segment.isAccessibilitySelected?() == true) == (index == 9), "\(name)")
                    }
                    try await waitUntil { showsText(HoursText.note, in: window) }
                    #expect(returnLink(in: window) == nil)

                    _ = try #require(accessibilityButton(labelled: "Září 2026", in: window))
                        .accessibilityPerformPress?()

                    try await waitUntil { f.app.hoursModel.data?.calendar.heading == "Září 2026" }
                    try await waitUntil { returnLink(in: window) != nil }
                    #expect(
                        accessibilityButton(labelled: "Září 2026", in: window)?.isAccessibilitySelected?() == true)

                    _ = try #require(returnLink(in: window)).accessibilityPerformPress?()

                    try await waitUntil { f.app.hoursModel.data?.calendar.heading == "Říjen 2026" }
                    try await waitUntil { returnLink(in: window) == nil }
                }
            }
        }
    }

    @Test func theYearMenuIsTheScreensOwn() async throws {
        try await EditorFixture.with { f in
            try await f.database.saveWork(
                pay: [], days: [WorkDayChange(day: civilDate("2025-05-06"), hours: 1)], months: [])
            await f.app.didWrite()
            try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                f.app.screen = .hours
                try await waitUntil { f.app.hoursModel.years == [2026, 2025] }
                try await withAccessibilityElements {
                    try await waitUntil { yearMenuName(in: window) == "Rok 2026" }

                    try await choose("2025", inTheYearMenuOf: window)

                    try await waitUntil { yearMenuName(in: window) == "Rok 2025" }
                    #expect(f.app.hoursModel.month == YearMonth(year: 2025, month: 10))
                    #expect(f.app.asOf.year == 2026)
                    try await waitUntil { accessibilityButton(labelled: "Říjen 2025", in: window) != nil }

                    f.app.screen = .overview

                    try await waitUntil { yearMenuName(in: window) == "Rok 2026" }

                    f.app.screen = .hours

                    try await waitUntil { yearMenuName(in: window) == "Rok 2025" }
                }
            }
        }
    }

    @Test func theRateCapsuleFollowsTheYearOfTheScreen() async throws {
        try await EditorFixture.with { f in
            try await f.database.updateYearSettings(2025) { $0.incomeFXMethod = .uniform }
            await f.app.didWrite()
            try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                f.app.screen = .hours
                try await withAccessibilityElements {
                    let current = "Přepočet cizích měn v roce 2026: denní kurz ČNB"
                    let uniform = "Přepočet cizích měn v roce 2025: jednotný kurz"
                    let daily = "Přepočet cizích měn v roce 2025: denní kurz ČNB"
                    try await waitUntil { accessibilityButton(labelled: current, in: window) != nil }

                    f.app.hoursModel.selectYear(2025)

                    try await waitUntil { accessibilityButton(labelled: uniform, in: window) != nil }
                    let menu = try await openRateMenu(labelled: uniform, in: window)
                    _ = try #require(accessibilityButton(labelled: "Denní kurz ČNB", in: menu))
                        .accessibilityPerformPress?()

                    try await waitUntil { !menu.isVisible }
                    try await waitUntil { accessibilityButton(labelled: daily, in: window) != nil }
                    #expect(try await f.database.yearSettings(2025).incomeFXMethod == .cnbDaily)
                    #expect(f.app.asOf.year == 2026)

                    f.app.screen = .overview

                    try await waitUntil { accessibilityButton(labelled: current, in: window) != nil }
                }
            }
        }
    }

    /// The choice is stored and read again for Hodiny even when no screen is there to load it, and even when another
    /// screen has been chosen since the menu was opened.
    @Test func aChoiceOfTheMenuOfHodinyIsReadForItAtOnce() async throws {
        try await EditorFixture.with { f in
            f.app.screen = .hours
            f.app.hoursModel.selectYear(2025)
            await f.app.hoursModel.load()
            #expect(f.app.hoursModel.fxState(year: 2025)?.effective == .cnbDaily)
            let menu = RateMenuModel(app: f.app, year: 2025, screen: .hours)
            f.app.screen = .overview

            #expect(await menu.choose(.uniform))

            #expect(f.app.hoursModel.fxState(year: 2025)?.effective == .uniform)
        }
    }

    @Test func theMenuOfHodinySaysTheChoiceChangesOnlyTheEstimate() async throws {
        try await EditorFixture.with { f in
            // Without the payments of the invoices in other currencies, the year has no foreign income.
            for id in Int64(1)...11 {
                guard var invoice = try await f.database.invoice(id: id), !invoice.currency.isCZK else { continue }
                invoice.payment = nil
                try await f.database.saveInvoice(invoice)
            }
            await f.app.didWrite()
            try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                f.app.screen = .hours
                try await withAccessibilityElements {
                    let capsule = "Přepočet cizích měn v roce 2026: denní kurz ČNB"
                    let onHours =
                        "V roce 2026 nepřišla žádná platba v cizí měně – volba změní jen odhad v Kč tady v Hodinách."
                    let elsewhere = "V roce 2026 nepřišla žádná platba v cizí měně – volba nic nemění."
                    try await waitUntil { f.app.hoursModel.data != nil }
                    try await waitUntil { accessibilityButton(labelled: capsule, in: window) != nil }

                    let menu = try await openRateMenu(labelled: capsule, in: window)

                    try await waitUntil { showsText(onHours, in: menu) }
                    #expect(!showsText(elsewhere, in: menu))
                    _ = try #require(accessibilityButton(labelled: "Denní kurz ČNB", in: menu))
                        .accessibilityPerformPress?()
                    try await waitUntil { !menu.isVisible }

                    f.app.screen = .overview

                    try await waitUntil { window.title == "Přehled" }
                    try await waitUntil { accessibilityButton(labelled: capsule, in: window) != nil }
                    let other = try await openRateMenu(labelled: capsule, in: window)
                    try await waitUntil { showsText(elsewhere, in: other) }
                    #expect(!showsText(onHours, in: other))
                    _ = try #require(accessibilityButton(labelled: "Denní kurz ČNB", in: other))
                        .accessibilityPerformPress?()
                    try await waitUntil { !other.isVisible }
                }
            }
        }
    }

    /// The app holds the model, so a half-typed text would still be in its field when the person comes back.
    @Test func leavingTheScreenEndsTheTypingAndSavesIt() async throws {
        try await EditorFixture.with { f in
            // A model that would save by itself only long after the test is over.
            let model = HoursModel(app: f.app, saveDelay: .seconds(3600))
            f.app.hoursModel = model
            try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                f.app.screen = .hours
                try await waitUntil { model.data?.day != nil }
                try await layOut(window)
                let deviation = model.data?.day?.fieldText
                let extraHours = model.data?.extraHours.fieldText
                let rate = model.data?.pay.rateText
                model.typeDeviation("a")
                model.typeExtraHours("b")
                model.typeRate("c")
                #expect(model.data?.day?.fieldText == "a")
                #expect(model.data?.extraHours.fieldText == "b")
                #expect(model.data?.pay.rateText == "c")

                f.app.screen = .overview

                try await waitUntil { model.data?.pay.rateText == rate }
                #expect(model.data?.day?.fieldText == deviation)
                #expect(model.data?.extraHours.fieldText == extraHours)

                f.app.screen = .hours
                try await waitUntil { window.title == "Hodiny" }
                try await layOut(window)
                model.typeRate("80")
                #expect(model.hasUnsavedInput)

                f.app.screen = .overview

                try await waitUntil { !model.hasUnsavedInput }
                #expect(try await f.database.integer("SELECT coalesce(max(rate_minor), 0) FROM work_pay") == 8_000)
            }
        }
    }

    @Test func aFailedLoadLeavesTheMonthsToChoose() async throws {
        try await EditorFixture.with { f in
            // A day of October that cannot be read, as a change of the data outside the app could write it.
            try await f.database.execute("INSERT INTO work_day (date, hours) VALUES ('2026-10-1x', 1)")
            try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                f.app.screen = .hours
                try await waitUntil { f.app.hoursModel.errorText != nil }
                try await withAccessibilityElements {
                    try await waitUntil { showsText("Hodiny se nepodařilo načíst.", in: window) }
                    #expect(!showsText(HoursText.note, in: window))

                    _ = try #require(accessibilityButton(labelled: "Září 2026", in: window))
                        .accessibilityPerformPress?()

                    try await waitUntil { f.app.hoursModel.data != nil }
                    #expect(f.app.hoursModel.errorText == nil)
                    try await waitUntil { showsText(HoursText.note, in: window) }
                    #expect(!showsText("Hodiny se nepodařilo načíst.", in: window))
                }
            }
        }
    }

    // MARK: The result card

    @Test func theCardShowsTheHoursThePayAndTheTiles() async throws {
        try await EditorFixture.with { f in
            try await f.database.saveWork(
                pay: [],
                days: [
                    WorkDayChange(day: civilDate("2026-10-01"), hours: 2),
                    WorkDayChange(day: civilDate("2026-10-07"), hours: -4),
                ], months: [])
            await f.app.didWrite()
            try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                _ = try await showHours(of: f.app, in: window)
                try await withAccessibilityElements {
                    try await expectContainers(
                        ["Kolik hodin fakturovat", "Odměna za měsíc", "Další hodiny"], in: window, "Hodiny")
                    for reading in [
                        "K fakturaci za říjen 2026, 174\u{00A0}h, ", "Pracovní doba, 176\u{00A0}h, 22",
                        "Přesčasy, +2\u{00A0}h, 1\u{00A0}den",
                        "Neodpracováno, \u{2212}4\u{00A0}h, 1\u{00A0}den",
                    ] {
                        try await waitUntil { frameOfText(startingWith: reading, in: window) != nil }
                    }
                    #expect(hourField(labelled: "Další hodiny", in: window)?.stringValue == "0")
                    #expect(accessibilityButton(labelled: "Ubrat hodinu z dalších hodin", in: window) != nil)
                    #expect(accessibilityButton(labelled: "Přidat hodinu k dalším hodinám", in: window) != nil)
                    #expect(showsText("nepatří k žádnému dni", in: window))
                }
            }
        }
    }

    @Test func theFurtherHoursAreTypedAndStepped() async throws {
        try await whileTypingAlone {
            try await EditorFixture.with { f in
                // A model that would save by itself only long after the test is over.
                f.app.hoursModel = HoursModel(app: f.app, saveDelay: .seconds(3600))
                try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                    let model = try await showHours(of: f.app, in: window)
                    try await withAccessibilityElements {
                        try await waitUntil { hourField(labelled: "Další hodiny", in: window) != nil }
                        let field = try #require(hourField(labelled: "Další hodiny", in: window))
                        let minus = "Ubrat hodinu z dalších hodin"
                        let plus = "Přidat hodinu k dalším hodinám"
                        #expect(accessibilityButton(labelled: minus, in: window)?.isAccessibilityEnabled?() == false)
                        let total = model.data?.pay.amount

                        try type("12", into: field, in: window)

                        try await waitUntil {
                            frameOfText(startingWith: "K fakturaci za říjen 2026, 188\u{00A0}h, ", in: window) != nil
                        }
                        #expect(model.data?.pay.amount != total)
                        #expect(showsText(model.data?.pay.amount ?? "", in: window))
                        #expect(field.currentEditor() != nil)
                        #expect(try await storedExtraHours(f, month: "2026-10") == 0)

                        #expect(window.makeFirstResponder(nil))
                        try await waitUntil { !model.hasUnsavedInput }
                        #expect(try await storedExtraHours(f, month: "2026-10") == 12)

                        try press(plus, in: window)
                        try await waitUntil { field.stringValue == "13" }
                        try press(minus, in: window)
                        try press(minus, in: window)
                        try await waitUntil { field.stringValue == "11" }
                        #expect(accessibilityButton(labelled: minus, in: window)?.isAccessibilityEnabled?() == true)
                        for _ in 0..<11 {
                            try press(minus, in: window)
                        }
                        try await waitUntil { field.stringValue == "0" }
                        try await waitUntil {
                            accessibilityButton(labelled: minus, in: window)?.isAccessibilityEnabled?() == false
                        }

                        try type("12,5", into: field, in: window)

                        let hint = "Zapisují se jen celé hodiny, počítá se 12\u{00A0}h."
                        try await waitUntil { showsText(hint, in: window) }
                        #expect(field.stringValue == "12,5")
                        #expect(window.makeFirstResponder(nil))
                        try await waitUntil { field.stringValue == "12" }
                        try await waitUntil { !showsText(hint, in: window) }
                        try await waitUntil { !model.hasUnsavedInput }
                        #expect(try await storedExtraHours(f, month: "2026-10") == 12)
                    }
                }
            }
        }
    }

    /// The focus is still in the field when another month is chosen, so the field, which SwiftUI asks for its text as
    /// its editing ends, must not hand the text of one month to another. SwiftUI may draw the field for the new month
    /// before it hands anything back, so this also passes without the identity of the fields and the refusal of their
    /// binding, which the next test checks by itself.
    @Test func whatIsTypedStaysWithItsMonth() async throws {
        try await whileTypingAlone {
            try await EditorFixture.with { f in
                try await f.database.saveWork(
                    pay: [
                        WorkPay(
                            month: YearMonth(of: civilDate("2026-09-01")), clientID: f.bravoID,
                            templateID: f.dollarTemplate.id, currency: .usd, rateMinor: 6_000)
                    ], days: [], months: [])
                await f.app.didWrite()
                f.app.hoursModel = HoursModel(app: f.app, saveDelay: .seconds(3600))
                try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                    let model = try await showHours(of: f.app, in: window)
                    try await withAccessibilityElements {
                        try await waitUntil { hourField(labelled: "Další hodiny", in: window) != nil }
                        let extra = try #require(hourField(labelled: "Další hodiny", in: window))
                        try type("12", into: extra, in: window)

                        try press("Září 2026", in: window)

                        try await waitUntil { model.data?.calendar.heading == "Září 2026" }
                        try await layOut(window)
                        try await waitUntil {
                            hourField(labelled: "Další hodiny", in: window)?.stringValue == "0"
                        }
                        #expect(window.makeFirstResponder(nil))
                        try await layOut(window)
                        await model.saveNow()
                        #expect(hourField(labelled: "Další hodiny", in: window)?.stringValue == "0")
                        #expect(try await storedExtraHours(f, month: "2026-10") == 12)
                        #expect(try await storedExtraHours(f, month: "2026-09") == 0)

                        try press("Říjen 2026", in: window)
                        try await waitUntil { model.data?.calendar.heading == "Říjen 2026" }
                        try await layOut(window)
                        let rateLabel = "Hodinová sazba bez DPH"
                        try await waitUntil { textField(labelled: rateLabel, in: window)?.stringValue == "60,00" }
                        let rate = try #require(textField(labelled: rateLabel, in: window))
                        try type("80", into: rate, in: window)

                        try press("Září 2026", in: window)

                        try await waitUntil { model.data?.calendar.heading == "Září 2026" }
                        try await layOut(window)
                        try await waitUntil { textField(labelled: rateLabel, in: window)?.stringValue == "60,00" }
                        #expect(window.makeFirstResponder(nil))
                        try await layOut(window)
                        await model.saveNow()
                        #expect(textField(labelled: rateLabel, in: window)?.stringValue == "60,00")
                        #expect(try await storedRate(f, month: "2026-10") == 8_000)
                        #expect(try await storedRate(f, month: "2026-09") == 6_000)
                    }
                }
            }
        }
    }

    /// Return can come before the screen has been drawn again with the key that was typed, and the field must not then
    /// take the text from before the key back.
    @Test(arguments: [false, true])
    func returnKeepsWhatIsTypedInTheFurtherHoursAndTheRate(redrawnFirst: Bool) async throws {
        try await whileTypingAlone {
            try await EditorFixture.with { f in
                f.app.hoursModel = HoursModel(app: f.app, saveDelay: .seconds(3600))
                try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                    let model = try await showHours(of: f.app, in: window)
                    try await withAccessibilityElements {
                        let rateLabel = "Hodinová sazba bez DPH"
                        try await waitUntil { textField(labelled: rateLabel, in: window) != nil }
                        let extra = try #require(hourField(labelled: "Další hodiny", in: window))
                        try type("20", into: extra, in: window)
                        if redrawnFirst {
                            try await layOut(window)
                        }

                        try pressReturn(in: extra)

                        try await waitUntil { !model.hasUnsavedInput }
                        try await layOut(window)
                        #expect(extra.stringValue == "20")
                        #expect(try await storedExtraHours(f, month: "2026-10") == 20)

                        let rate = try #require(textField(labelled: rateLabel, in: window))
                        try type("20", into: rate, in: window)
                        if redrawnFirst {
                            try await layOut(window)
                        }

                        try pressReturn(in: rate)

                        try await waitUntil { !model.hasUnsavedInput }
                        try await layOut(window)
                        #expect(rate.stringValue == "20,00")
                        #expect(try await storedRate(f, month: "2026-10") == 2_000)
                    }
                }
            }
        }
    }

    /// The box of a field of hours is higher and wider than the line of its text.
    @Test func aClickAnywhereInTheBoxOfAFieldFocusesIt() async throws {
        try await whileTypingAlone {
            try await EditorFixture.with { f in
                try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                    _ = try await showHours(of: f.app, in: window)
                    try await withAccessibilityElements {
                        try await waitUntil { hourField(labelled: "Další hodiny", in: window) != nil }
                        let field = try #require(hourField(labelled: "Další hodiny", in: window))
                        // The box is 56 by 28 points around the middle of the text.
                        let box = CGSize(width: 56, height: 28)
                        for (x, y) in [(0.0, 0.45), (0.0, -0.45), (-0.46, 0.0), (0.46, 0.0)] {
                            #expect(window.makeFirstResponder(nil))
                            let middle = frameInWindow(field)
                            let point = CGPoint(x: middle.midX + x * box.width, y: middle.midY + y * box.height)

                            try await click(at: point, in: window)

                            try await waitUntil { field.currentEditor() != nil }
                        }
                    }
                }
            }
        }
    }

    /// The field has the focus and holds what was typed while the button beside it is pressed.
    @Test func aStepOfTheFocusedFieldIsKept() async throws {
        try await whileTypingAlone {
            try await EditorFixture.with { f in
                f.app.hoursModel = HoursModel(app: f.app, saveDelay: .seconds(3600))
                try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                    let model = try await showHours(of: f.app, in: window)
                    try await withAccessibilityElements {
                        try await waitUntil { hourField(labelled: "Další hodiny", in: window) != nil }
                        let field = try #require(hourField(labelled: "Další hodiny", in: window))
                        try type("12", into: field, in: window)
                        try await layOut(window)

                        try press("Přidat hodinu k dalším hodinám", in: window)

                        try await waitUntil { field.stringValue == "13" }
                        #expect(window.makeFirstResponder(nil))
                        try await layOut(window)
                        try await waitUntil { !model.hasUnsavedInput }
                        #expect(field.stringValue == "13")
                        #expect(try await storedExtraHours(f, month: "2026-10") == 13)
                    }
                }
            }
        }
    }

    @Test func aTemplateChosenWhileARateIsTypedBringsItsOwnRate() async throws {
        try await whileTypingAlone {
            try await EditorFixture.with { f in
                f.app.hoursModel = HoursModel(app: f.app, saveDelay: .seconds(3600))
                try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                    let model = try await showHours(of: f.app, in: window)
                    try await withAccessibilityElements {
                        let rateLabel = "Hodinová sazba bez DPH"
                        try await waitUntil { textField(labelled: rateLabel, in: window) != nil }
                        let rate = try #require(textField(labelled: rateLabel, in: window))
                        try type("80", into: rate, in: window)
                        try await layOut(window)

                        try press("Šablona faktury: Software development", in: window)
                        try await waitUntil { templateMenu(of: window) != nil }
                        let menu = try #require(templateMenu(of: window))
                        try press("Služby pro Alfa", in: menu)

                        try await waitUntil { !menu.isVisible }
                        try await waitUntil {
                            textField(labelled: rateLabel, in: window)?.stringValue == "600,00"
                        }
                        #expect(window.makeFirstResponder(nil))
                        try await layOut(window)
                        await model.saveNow()
                        #expect(textField(labelled: rateLabel, in: window)?.stringValue == "600,00")
                        #expect(try await storedRate(f, month: "2026-10") == 60_000)
                    }
                }
            }
        }
    }

    @Test func leavingTheScreenFromAFieldSavesWhatIsInIt() async throws {
        try await whileTypingAlone {
            try await EditorFixture.with { f in
                f.app.hoursModel = HoursModel(app: f.app, saveDelay: .seconds(3600))
                try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                    let model = try await showHours(of: f.app, in: window)
                    try await withAccessibilityElements {
                        try await waitUntil { hourField(labelled: "Další hodiny", in: window) != nil }
                        let field = try #require(hourField(labelled: "Další hodiny", in: window))
                        try type("12", into: field, in: window)

                        f.app.screen = .overview

                        try await waitUntil { window.title == "Přehled" }
                        try await layOut(window)
                        try await waitUntil { !model.hasUnsavedInput }
                        #expect(try await storedExtraHours(f, month: "2026-10") == 12)
                        _ = try await showHours(of: f.app, in: window)
                        try await waitUntil {
                            hourField(labelled: "Další hodiny", in: window)?.stringValue == "12"
                        }
                    }
                }
            }
        }
    }

    @Test func aSaveThatFailedIsSaidOnTheCard() async throws {
        try await EditorFixture.with { f in
            try await f.database.execute(
                "CREATE TRIGGER refuse_write BEFORE INSERT ON work_extra BEGIN SELECT RAISE(ABORT, 'refused'); END")
            try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                _ = try await showHours(of: f.app, in: window)
                try await withAccessibilityElements {
                    #expect(!showsText("Hodiny se nepodařilo uložit.", in: window))

                    try press("Přidat hodinu k dalším hodinám", in: window)

                    try await waitUntil { showsText("Hodiny se nepodařilo uložit.", in: window) }
                    try await waitUntil { hourField(labelled: "Další hodiny", in: window)?.stringValue == "0" }
                }
            }
        }
    }

    @Test func withoutAClientTheMenuAndTheRateCannotBeUsed() async throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        let app = makeAppModel(in: directory, clock: ManualClock(localNoon(2026, 10, 17)), http: StubHTTPClient())
        try await startFresh(app)
        try await withAppWindow(of: app, size: AppWindowSize.minimum) { window in
            _ = try await showHours(of: app, in: window)
            try await withAccessibilityElements {
                let menu = "Šablona faktury: Žádná šablona"
                try await waitUntil { accessibilityButton(labelled: menu, in: window) != nil }
                #expect(accessibilityButton(labelled: menu, in: window)?.isAccessibilityEnabled?() == false)
                let rate = try #require(textField(labelled: "Hodinová sazba bez DPH", in: window))
                #expect(!rate.isEnabled)
                #expect(
                    accessibilityButton(labelled: "Vytvořit fakturu", in: window)?.isAccessibilityEnabled?() == false)
                #expect(showsText("Zatím nemáte žádného odběratele – přidejte ho v části Odběratelé.", in: window))
            }
        }
    }

    /// What a field of one month hands back once another month is shown is dropped.
    @Test func aFieldDrawnForOneMonthRefusesTextAfterAnother() async throws {
        try await EditorFixture.with { f in
            let model = HoursModel(app: f.app, saveDelay: .seconds(3600))
            await model.load()
            let october = model.data?.calendar.heading
            let field = model.fieldText(
                "0", current: { $0.calendar.heading == october ? $0.extraHours.fieldText : nil },
                type: model.typeExtraHours)
            field.wrappedValue = "12"
            #expect(field.wrappedValue == "12")

            model.selectMonth(9)
            await model.load()
            field.wrappedValue = "7"
            await model.saveNow()

            #expect(model.data?.extraHours.fieldText == "0")
            #expect(field.wrappedValue == "0")
            let stored = (
                october: try await storedExtraHours(f, month: "2026-10"),
                september: try await storedExtraHours(f, month: "2026-09"))
            #expect(stored == (october: 12, september: 0))
        }
    }

    @Test func aTypedRateChangesTheTotalAndIsSaved() async throws {
        try await whileTypingAlone {
            try await EditorFixture.with { f in
                f.app.hoursModel = HoursModel(app: f.app, saveDelay: .seconds(3600))
                try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                    let model = try await showHours(of: f.app, in: window)
                    try await withAccessibilityElements {
                        let label = "Hodinová sazba bez DPH"
                        try await waitUntil { textField(labelled: label, in: window) != nil }
                        let field = try #require(textField(labelled: label, in: window))
                        #expect(field.stringValue == "70,00")

                        try type("1", into: field, in: window)
                        // 176 hours at 1, 11, 115 and 1150,5 USD.
                        for (key, total) in [
                            ("", "176,00"), ("1", "1\u{00A0}936,00"), ("5", "20\u{00A0}240,00"),
                            ("0,5", "202\u{00A0}488,00"),
                        ] {
                            if !key.isEmpty {
                                try append(key, to: field)
                            }
                            let amount = total + "\u{00A0}USD"
                            try await waitUntil { model.data?.pay.amount == amount }
                            try await waitUntil { showsText(amount, in: window) }
                        }
                        #expect(field.currentEditor() != nil)
                        #expect(try await storedRate(f, month: "2026-10") == 0)

                        #expect(window.makeFirstResponder(nil))

                        try await waitUntil { field.stringValue == "1\u{00A0}150,50" }
                        try await waitUntil { !model.hasUnsavedInput }
                        #expect(try await storedRate(f, month: "2026-10") == 115_050)
                    }
                }
            }
        }
    }

    @Test func theMenuChoosesATemplate() async throws {
        try await EditorFixture.with { f in
            try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                let model = try await showHours(of: f.app, in: window)
                try await withAccessibilityElements {
                    let button = "Šablona faktury: Software development"
                    try await waitUntil { accessibilityButton(labelled: button, in: window) != nil }

                    try press(button, in: window)

                    try await waitUntil { templateMenu(of: window) != nil }
                    let menu = try #require(templateMenu(of: window))
                    try await expectContainers(["Šablona faktury"], in: menu, "the menu")
                    for (name, isChosen) in [
                        ("Software development", true), ("Služby pro Alfa", false),
                        ("Cetus Data s.r.o. (bez šablony)", false),
                    ] {
                        let choice = try #require(accessibilityButton(labelled: name, in: menu), "\(name)")
                        #expect((choice.isAccessibilitySelected?() == true) == isChosen, "\(name)")
                    }

                    try press("Služby pro Alfa", in: menu)

                    try await waitUntil { !menu.isVisible }
                    try await waitUntil {
                        accessibilityButton(labelled: "Šablona faktury: Služby pro Alfa", in: window) != nil
                    }
                    try await waitUntil {
                        textField(labelled: "Hodinová sazba bez DPH", in: window)?.stringValue == "600,00"
                    }
                    #expect(model.data?.pay.rateUnit == "Kč/h")
                    #expect(showsText("Kč/h", in: window))
                    try await waitUntil { !model.hasUnsavedInput }
                    #expect(try await storedRate(f, month: "2026-10") == 60_000)
                }
            }
        }
    }

    @Test func theButtonOpensThePrefilledInvoice() async throws {
        try await EditorFixture.with { f in
            try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                _ = try await showHours(of: f.app, in: window)
                try await withAccessibilityElements {
                    try await waitUntil { accessibilityButton(labelled: "Vytvořit fakturu", in: window) != nil }

                    try press("Vytvořit fakturu", in: window)

                    try await waitUntil { window.title == "Nová faktura" }
                    #expect(f.app.screen == .invoices)
                    try await waitUntil { f.app.editor != nil }
                    let editor = try #require(f.app.editor)
                    #expect(editor.items.map(\.quantityText) == ["176"])
                    #expect(editor.items.map(\.unitPriceText) == ["70,00"])
                    #expect(editor.clientID == f.bravoID)
                }
            }
        }
    }

    @Test func aDisabledButtonSaysWhy() async throws {
        try await EditorFixture.with { f in
            try await f.database.saveWork(
                pay: [
                    WorkPay(
                        month: YearMonth(of: civilDate("2026-10-01")), clientID: f.cetusID, templateID: nil,
                        currency: .czk, rateMinor: nil)
                ], days: [], months: [])
            await f.app.didWrite()
            try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                _ = try await showHours(of: f.app, in: window)
                try await withAccessibilityElements {
                    try await waitUntil { accessibilityButton(labelled: "Vytvořit fakturu", in: window) != nil }
                    #expect(
                        accessibilityButton(labelled: "Vytvořit fakturu", in: window)?.isAccessibilityEnabled?()
                            == false)
                    #expect(showsText("Nejdřív zadejte hodinovou sazbu.", in: window))
                    #expect(showsText("zadejte sazbu", in: window))
                    #expect(showsText("—", in: window))
                }
            }
        }
    }

    @Test(arguments: [AppWindowSize.minimum, AppWindowSize.large])
    func thePageFitsTheWindow(size: CGSize) async throws {
        try await EditorFixture.with { f in
            try await withAppWindow(of: f.app, size: size) { window in
                _ = try await showHours(of: f.app, in: window)
                try await expectSettled(window) { windowLayoutProblems(in: window) + viewsOutside(window) }
                widenSidebar(of: window)
                try await expectSettled(window) { windowLayoutProblems(in: window) + viewsOutside(window) }
            }
        }
    }

    // MARK: Helpers

    /// Shows Hodiny in `window`, which is made the key window as a person's click makes it, once its model has loaded,
    /// and gives the model.
    private func showHours(of app: AppModel, in window: NSWindow) async throws -> HoursModel {
        window.makeKeyAndOrderFront(nil)
        app.screen = .hours
        try await waitUntil { window.title == "Hodiny" }
        try await waitUntil { app.hoursModel.data != nil }
        try await layOut(window)
        return app.hoursModel
    }

    /// Presses the button that VoiceOver reads under `label` in `window`, as VoiceOver presses it.
    private func press(_ label: String, in window: NSWindow) throws {
        let button = try #require(accessibilityButton(labelled: label, in: window), "No button \(label)")
        _ = button.accessibilityPerformPress?()
    }

    /// The field of hours that VoiceOver reads under `label` in `window`, or nil. Its field has no bezel of AppKit, so
    /// VoiceOver frames its text a little narrower than the field, and `textField(labelled:in:)` would not find it:
    /// the field is the one that has its middle there.
    private func hourField(labelled label: String, in window: NSWindow) -> NSTextField? {
        guard let content = window.contentView,
            let element = accessibilityElement(role: .textField, labelled: label, in: window),
            let frame = element.accessibilityFrame?()
        else {
            return nil
        }
        return editableTextFields(in: content).first { field in
            let onScreen = window.convertToScreen(frameInWindow(field))
            return (onScreen.midX - frame.midX).magnitude < 0.5 && (onScreen.midY - frame.midY).magnitude < 0.5
        }
    }

    /// Types `text` into `field` as a person does: the field takes the focus and its text is replaced, and the change
    /// reaches the binding as the keys do.
    private func type(_ text: String, into field: NSTextField, in window: NSWindow) throws {
        #expect(window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
    }

    /// Presses Return in `field`, which has the focus.
    private func pressReturn(in field: NSTextField) throws {
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    }

    /// Clicks the left mouse button at `point` of `window`, in the coordinates of the window, as the mouse does: a
    /// press and its release, in the key window.
    private func click(at point: CGPoint, in window: NSWindow) async throws {
        window.makeKeyAndOrderFront(nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                    pressure: type == .leftMouseDown ? 1 : 0))
            window.sendEvent(event)
            try await Task.sleep(for: .milliseconds(60))
        }
    }

    /// Types `text` after what `field`, which has the focus, holds.
    private func append(_ text: String, to field: NSTextField) throws {
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        editor.insertText(text, replacementRange: editor.selectedRange())
    }

    /// The stored further hours of `month`, such as "2026-10", or 0 without a row.
    private func storedExtraHours(_ fixture: EditorFixture, month: String) async throws -> Int64 {
        try await fixture.database.integer(
            "SELECT coalesce(max(hours), 0) FROM work_extra WHERE month = ?", [.text(month)])
    }

    /// The stored rate of the row of `month`, such as "2026-10", or 0 without a row.
    private func storedRate(_ fixture: EditorFixture, month: String) async throws -> Int64 {
        try await fixture.database.integer(
            "SELECT coalesce(max(rate_minor), 0) FROM work_pay WHERE month = ?", [.text(month)])
    }

    /// The popover of the menu of the templates over `window`. Nil while it is closed.
    private func templateMenu(of window: NSWindow) -> NSWindow? {
        (window.childWindows ?? []).first { child in
            child.isVisible && accessibilityButton(labelled: "Služby pro Alfa", in: child) != nil
        }
    }

    /// The link that goes back to the current month, or nil while `window` offers none.
    private func returnLink(in window: NSWindow) -> AnyObject? {
        accessibilityElement(role: .link, labelled: "Zpět na tento měsíc", in: window)
    }

    /// What the year menu in the toolbar of `window` is called, or nil while there is none. A menu of the toolbar says
    /// its name as the text of its title, and has it in no other attribute.
    private func yearMenuName(in window: NSWindow) -> String? {
        let selector = NSSelectorFromString("accessibilityTitle")
        guard let menu = yearMenu(in: window) as? NSObject, menu.responds(to: selector) else { return nil }
        let title = menu.perform(selector)?.takeUnretainedValue()
        return (title as? NSAttributedString)?.string ?? title as? String
    }

    /// Chooses the item `title` of the year menu in the toolbar of `window`, as a click on it in the open menu does.
    private func choose(_ title: String, inTheYearMenuOf window: NSWindow) async throws {
        try await waitUntil { yearMenuHolding(title, in: window) != nil }
        let menu = try #require(yearMenuHolding(title, in: window))
        menu.performActionForItem(at: menu.indexOfItem(withTitle: title))
    }

    /// The menu in the toolbar of `window` that has an item `title`: the one a toolbar item offers where it does not
    /// fit, which holds the items of its menu.
    private func yearMenuHolding(_ title: String, in window: NSWindow) -> NSMenu? {
        (window.toolbar?.items ?? []).compactMap { $0.menuFormRepresentation?.submenu }.first { menu in
            menu.delegate?.menuNeedsUpdate?(menu)
            return menu.indexOfItem(withTitle: title) >= 0
        }
    }

    /// Opens the menu of the rate capsule that VoiceOver reads as `capsule` in `window`, and gives its popover.
    private func openRateMenu(labelled capsule: String, in window: NSWindow) async throws -> NSWindow {
        _ = try #require(accessibilityButton(labelled: capsule, in: window)).accessibilityPerformPress?()
        try await waitUntil { rateMenu(of: window) != nil }
        return try #require(rateMenu(of: window))
    }

    /// The popover of the menu of the rate capsule over `window`. Nil while it is closed.
    private func rateMenu(of window: NSWindow) -> NSWindow? {
        (window.childWindows ?? []).first { child in
            child.isVisible && accessibilityButton(labelled: "Denní kurz ČNB", in: child) != nil
        }
    }

    /// The list of the sidebar in `window`, or nil while it has none.
    private func sidebarList(in window: NSWindow) -> NSOutlineView? {
        guard let content = window.contentView else { return nil }
        return outlines(in: content).first
    }

    private func outlines(in view: NSView) -> [NSOutlineView] {
        if let outline = view as? NSOutlineView {
            return [outline]
        }
        return view.subviews.flatMap { outlines(in: $0) }
    }
}
