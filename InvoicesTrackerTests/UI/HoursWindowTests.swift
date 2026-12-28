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

    // MARK: Helpers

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
