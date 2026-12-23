import AppKit
import SwiftUI
import Testing
@testable import InvoicesTracker

/// The rate capsule of the toolbar, its menu and the notices of preliminary rates on Zůstatek v USD, in the window of
/// the app, on the payments of `UsdBalanceWindowTests.keepDollars` as of 17. 10. 2026: dollars paid in 2025, which has
/// its uniform rate, and in 2026, which has none.
///
/// The capsule, the menu and its switches are found by what VoiceOver reads them as, and pressed as VoiceOver presses
/// them. One window at a time, so that what a test sees settle is its own window.
@Suite(.serialized, .settlesBackups)
@MainActor
struct UsdRateMenuWindowTests {
    private static let daily = "Přepočet cizích měn: denní kurz"
    private static let byYear = "Přepočet cizích měn: kurz podle roku"
    private static let row2025 = "Přepočet v roce 2025"
    private static let row2026 = "Přepočet v roce 2026"

    init() {
        InvoiceFonts.register()
    }

    @Test func withAllYearsTheMenuStaysOpenAfterASwitchAndShowsTheNewState() async throws {
        try await EditorFixture.with { f in
            try await UsdBalanceWindowTests.keepDollars(of: f)
            try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                f.app.screen = .usdBalance
                try await withAccessibilityElements {
                    try await waitUntil { accessibilityButton(labelled: Self.daily, in: window) != nil }
                    let menu = try await openMenu(labelled: Self.daily, in: window)
                    let unavailable = try #require(segment("Jednotný", of: Self.row2026, in: menu))
                    #expect(unavailable.isAccessibilityEnabled?() == false)
                    #expect(accessibilityHelp(of: unavailable) == "Jednotný kurz zatím není")

                    _ = try #require(segment("Jednotný", of: Self.row2025, in: menu)).accessibilityPerformPress?()

                    try await waitUntil { accessibilityButton(labelled: Self.byYear, in: window) != nil }
                    try await waitUntil { isSelected(segment("Jednotný", of: Self.row2025, in: menu)) }
                    #expect(menu.isVisible)
                    #expect(isSelected(segment("Denní", of: Self.row2026, in: menu)))
                    #expect(try await f.database.yearSettings(2025).incomeFXMethod == .uniform)
                    #expect(try await f.database.yearSettings(2026).incomeFXMethod == .cnbDaily)

                    // The new state can show before the choice is over, while the switches still wait for it.
                    try await waitUntil {
                        segment("Denní", of: Self.row2025, in: menu)?.isAccessibilityEnabled?() == true
                    }
                    _ = try #require(segment("Denní", of: Self.row2025, in: menu)).accessibilityPerformPress?()

                    try await waitUntil { accessibilityButton(labelled: Self.daily, in: window) != nil }
                    try await waitUntil { isSelected(segment("Denní", of: Self.row2025, in: menu)) }
                    #expect(menu.isVisible)
                }
            }
        }
    }

    @Test func aChoiceThatCannotBeSavedIsSaidInTheMenu() async throws {
        try await EditorFixture.with { f in
            try await UsdBalanceWindowTests.keepDollars(of: f)
            try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                f.app.screen = .usdBalance
                try await withAccessibilityElements {
                    try await waitUntil { accessibilityButton(labelled: Self.daily, in: window) != nil }
                    let menu = try await openMenu(labelled: Self.daily, in: window)
                    let database = try #require(f.app.database)
                    try await setDatabaseReadOnly(true, database)

                    _ = try #require(segment("Jednotný", of: Self.row2025, in: menu)).accessibilityPerformPress?()

                    try await waitUntil {
                        accessibilityReadings(in: menu).contains { $0.contains("Změnu se nepodařilo uložit.") }
                    }
                    #expect(menu.isVisible)
                    #expect(isSelected(segment("Denní", of: Self.row2025, in: menu)))
                    try await setDatabaseReadOnly(false, database)
                }
            }
        }
    }

    /// With one year chosen on the screen the menu is the ordinary one of that year, not of the year of the app.
    @Test func withOneYearTheMenuIsTheOrdinaryOneOfThatYear() async throws {
        try await EditorFixture.with { f in
            try await UsdBalanceWindowTests.keepDollars(of: f)
            try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                f.app.screen = .usdBalance
                try await withAccessibilityElements {
                    try await waitUntil { accessibilityButton(labelled: Self.daily, in: window) != nil }
                    f.app.usdBalanceModel.selectedYear = 2025
                    let daily = "Přepočet cizích měn v roce 2025: denní kurz ČNB"
                    try await waitUntil { accessibilityButton(labelled: daily, in: window) != nil }
                    let menu = try await openMenu(labelled: daily, in: window)

                    // The menu reads its year after it has opened.
                    try await waitUntil { accessibilityButton(labelled: "Jednotný kurz 2025", in: menu) != nil }
                    _ = try #require(accessibilityButton(labelled: "Jednotný kurz 2025", in: menu))
                        .accessibilityPerformPress?()

                    let uniform = "Přepočet cizích měn v roce 2025: jednotný kurz"
                    try await waitUntil { accessibilityButton(labelled: uniform, in: window) != nil }
                    try await waitUntil { !menu.isVisible }
                    #expect(try await f.database.yearSettings(2025).incomeFXMethod == .uniform)
                    #expect(f.app.asOf.year == 2026)
                }
            }
        }
    }

    /// Without any year with dollars the toolbar has the ordinary menu of the current year, whatever the year of the
    /// app is.
    @Test func withoutDollarsTheMenuIsThatOfTheCurrentYear() async throws {
        try await EditorFixture.with { f in
            for id in Int64(1)...11 {
                guard var invoice = try await f.database.invoice(id: id), invoice.currency == .usd else { continue }
                invoice.payment = nil
                try await f.database.saveInvoice(invoice)
            }
            await f.app.didWrite()
            f.app.selectYear(2025)
            try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                f.app.screen = .usdBalance
                try await withAccessibilityElements {
                    let daily = "Přepočet cizích měn v roce 2026: denní kurz ČNB"
                    try await waitUntil { accessibilityButton(labelled: daily, in: window) != nil }
                    let menu = try await openMenu(labelled: daily, in: window)

                    // The menu reads its year after it has opened.
                    try await waitUntil { accessibilityButton(labelled: "Jednotný kurz 2026", in: menu) != nil }
                }
            }
        }
    }

    /// Each listed year that converts at a computed rate has its notice, the newest first and 8 points apart, and
    /// Podrobnosti shows Nastavení › Rok of its year. With one year chosen only its notice is left.
    @Test func theNoticesOfTheYearsStandNewestFirstAndPodrobnostiShowsRokOfItsYear() async throws {
        try await EditorFixture.with { f in
            try await UsdBalanceWindowTests.keepDollars(of: f)
            try await storeComputedRatesOf2025And2026(in: f)
            let notice2025 = "Předběžný jednotný kurz 2025"
            let notice2026 = "Předběžný jednotný kurz 2026"
            try await withAppWindow(of: f.app, size: AppWindowSize.large) { window in
                f.app.screen = .usdBalance
                try await withAccessibilityElements {
                    try await waitUntil {
                        containerLabels(in: window).isSuperset(of: [notice2025, notice2026])
                    }
                    try await layOut(window)
                    let newer = try #require(
                        accessibilityElement(labelled: notice2026, in: window)?.accessibilityFrame?())
                    let older = try #require(
                        accessibilityElement(labelled: notice2025, in: window)?.accessibilityFrame?())
                    // The frames are those of the screen, whose y grows upward.
                    #expect(abs(newer.minY - older.maxY - 8) < 0.5, "\(newer) over \(older)")

                    f.app.usdBalanceModel.selectedYear = 2025
                    try await waitUntil { !containerLabels(in: window).contains(notice2026) }

                    let notice = try #require(accessibilityElement(labelled: notice2025, in: window))
                    let details = try #require(
                        accessibilityElement(labelled: "Podrobnosti", role: .button, under: notice))
                    _ = details.accessibilityPerformPress?()

                    try await waitUntil { f.app.screen == .settings && f.app.settingsTab == .year }
                    #expect(f.app.asOf.year == 2025)
                }
            }
        }
    }

    // MARK: Helpers

    /// Sets 2025 and 2026 to their uniform rates and has the app compute both from month-end rates of the ČNB, in place
    /// of the rates of 2025 that ship with the app.
    private func storeComputedRatesOf2025And2026(in f: EditorFixture) async throws {
        try await f.database.execute("DELETE FROM uniform_rate WHERE year = 2025")
        let monthEnds = [
            "2026-01-30", "2026-02-27", "2026-03-31", "2026-04-30", "2026-05-29", "2026-06-30", "2026-07-31",
            "2026-08-31", "2026-09-30",
        ]
        try await f.database.insertCNBRates(
            monthEnds.flatMap { day in
                [
                    CNBRateRow(declaredOn: civilDate(day), currency: .usd, amount: 1, rate: decimal("21.35")),
                    CNBRateRow(declaredOn: civilDate(day), currency: .eur, amount: 1, rate: decimal("24.35")),
                ]
            })
        for year in [2025, 2026] {
            try await f.database.updateYearSettings(year) { $0.incomeFXMethod = .uniform }
        }
        await f.app.didWrite()
        await f.app.updateComputedUniformRates()
    }

    /// The segment `title` of the switch of the row named `row` in `menu`.
    private func segment(_ title: String, of row: String, in menu: NSWindow) -> AnyObject? {
        accessibilityElement(labelled: row, in: menu).flatMap {
            accessibilityElement(labelled: title, role: .button, under: $0)
        }
    }

    private func isSelected(_ element: AnyObject?) -> Bool {
        element?.isAccessibilitySelected?() == true
    }

    /// Opens the menu of the rate capsule that VoiceOver reads as `capsule` in `window`, pressed as VoiceOver presses
    /// it, and gives the popover it is shown in.
    private func openMenu(labelled capsule: String, in window: NSWindow) async throws -> NSWindow {
        _ = try #require(accessibilityButton(labelled: capsule, in: window)).accessibilityPerformPress?()
        try await waitUntil { menuWindow(of: window) != nil }
        return try #require(menuWindow(of: window))
    }

    /// The popover over `window` with the menu of the rate capsule. Nil while it is closed.
    private func menuWindow(of window: NSWindow) -> NSWindow? {
        (window.childWindows ?? []).first { child in
            child.isVisible && containerLabels(in: child).contains("Přepočet cizích měn")
        }
    }
}
