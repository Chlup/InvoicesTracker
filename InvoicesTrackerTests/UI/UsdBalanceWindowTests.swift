import AppKit
import SwiftUI
import Testing
@testable import InvoicesTracker

/// Zůstatek v USD in the window of the app, on the data of `EditorFixture` as of 17. 10. 2026, with its dollar invoice
/// 20260901, paid on 2. 10. 2026, kept in dollars, and an invented one paid on 1. 9. 2025, a part of which is
/// converted.
@Suite(.serialized, .settlesBackups)
@MainActor
struct UsdBalanceWindowTests {
    init() {
        InvoiceFonts.register()
    }

    /// The row of Zůstatek v USD in the list of the sidebar: under the heading of the year with its five screens, the
    /// heading "Evidence" with Odběratelé.
    private static let sidebarRow = 8

    /// Stores the payments the screen shows, and returns the id of the one of 2025.
    @discardableResult
    static func keepDollars(of f: EditorFixture) async throws -> Int64 {
        try await f.addDollarRates(ofYears: [2025])
        var older = UsdBalanceRepositoryTests.invoice("20250901", paid: "2025-09-01")
        older.issueDate = civilDate("2025-08-20")
        let olderID = try await f.database.saveInvoice(older)
        for id in [olderID, 10] {
            #expect(try await f.database.setKeptInUSD(true, invoiceID: id, today: f.app.today))
        }
        try await UsdBalanceRepositoryTests.record(
            100_000, on: civilDate("2025-10-01"), today: f.app.today, in: f.database)
        await f.app.didWrite()
        return olderID
    }

    @Test func theScreenOpensFromTheSidebar() async throws {
        try await EditorFixture.with { f in
            try await Self.keepDollars(of: f)
            try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                try await waitUntil { sidebarList(in: window)?.numberOfRows == 13 }
                let list = try #require(sidebarList(in: window))

                // As a click on the row selects it.
                list.selectRowIndexes(IndexSet(integer: Self.sidebarRow), byExtendingSelection: false)

                try await waitUntil { window.title == "Zůstatek v USD" }
                #expect(f.app.screen == .usdBalance)
                #expect(window.subtitle == UsdBalanceText.header(year: nil).subtitle)
                try await waitUntil { f.app.usdBalanceModel.data != nil }
            }
        }
    }

    @Test func theYearMenuStartsAtAllYearsAndNamesTheChosenOneAndOtherScreensKeepTheirs() async throws {
        try await EditorFixture.with { f in
            try await Self.keepDollars(of: f)
            try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                f.app.screen = .usdBalance
                try await withAccessibilityElements {
                    try await waitUntil { yearMenuName(in: window) == "Rok: všechny" }
                    #expect(f.app.usdBalanceModel.years == [2026, 2025])

                    f.app.usdBalanceModel.selectedYear = 2025

                    try await waitUntil { yearMenuName(in: window) == "Rok 2025" }
                    try await waitUntil { window.subtitle == UsdBalanceText.header(year: 2025).subtitle }
                    #expect(f.app.asOf.year == 2026)

                    f.app.screen = .overview

                    try await waitUntil { yearMenuName(in: window) == "Rok 2026" }
                }
            }
        }
    }

    @Test func thereIsNoYearMenuWithoutPaymentsInDollars() async throws {
        try await EditorFixture.with { f in
            // The sample year has several invoices paid in dollars. None of them keeps its payment.
            for id in Int64(1)...11 {
                guard var invoice = try await f.database.invoice(id: id), invoice.currency == .usd else { continue }
                invoice.payment = nil
                try await f.database.saveInvoice(invoice)
            }
            await f.app.didWrite()
            try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                f.app.screen = .usdBalance
                try await waitUntil { f.app.usdBalanceModel.data != nil }
                #expect(f.app.usdBalanceModel.years.isEmpty)
                try await withAccessibilityElements {
                    try await waitUntil { accessibilityButton(labelled: "Nová faktura", in: window) != nil }
                    try await waitUntil { yearMenu(in: window) == nil }
                    #expect(yearMenu(in: window) == nil)

                    f.app.screen = .overview

                    try await waitUntil { yearMenu(in: window) != nil }
                }
            }
        }
    }

    @Test func aClickOnARowOpensItsInvoiceInTheYearItWasIssued() async throws {
        try await EditorFixture.with { f in
            let olderID = try await Self.keepDollars(of: f)
            try await withAppWindow(of: f.app, size: AppWindowSize.large) { window in
                f.app.screen = .usdBalance
                try await waitUntil { f.app.usdBalanceModel.data != nil }
                let row = try #require(f.app.usdBalanceModel.data?.invoices.first { $0.id == olderID })
                try await withAccessibilityElements {
                    try await waitUntil {
                        accessibilityButton(labelled: row.accessibilityLabel, in: window) != nil
                    }
                    let button = try #require(accessibilityButton(labelled: row.accessibilityLabel, in: window))

                    #expect(button.accessibilityPerformPress?() == true)

                    try await waitUntil { window.title == "Faktury" }
                    #expect(f.app.asOf.year == 2025)
                    try await waitUntil { containerLabels(in: window).contains("Detail faktury") }
                    #expect(accessibilityElement(labelStartingWith: "20250901", in: window) != nil)
                }
            }
        }
    }

    @Test(arguments: [AppWindowSize.minimum, AppWindowSize.large])
    func theScreenFitsTheWindow(size: CGSize) async throws {
        try await EditorFixture.with { f in
            try await Self.keepDollars(of: f)
            try await withAppWindow(of: f.app, size: size) { window in
                f.app.screen = .usdBalance
                try await waitUntil { f.app.usdBalanceModel.data != nil }
                try await withAccessibilityElements {
                    let names = [
                        UsdBalanceText.resultName, UsdBalanceText.chartName, UsdBalanceText.invoicesName,
                        UsdBalanceText.conversionsName,
                    ]
                    try await expectContainers(names, in: window, "Zůstatek v USD")
                    try await expectSettled(window) { windowLayoutProblems(in: window) }
                    let room = window.frame
                    for name in names {
                        let card = try #require(frameOfCard(labelled: name, in: window))
                        #expect(card.maxX <= room.maxX - DesignMetrics.pageTrailing + 0.5, "\(name): \(card)")
                        #expect(card.minX >= room.minX, "\(name): \(card)")
                    }
                }
            }
        }
    }

    @Test func aWriteChangesWhatTheOpenScreenShows() async throws {
        try await EditorFixture.with { f in
            let olderID = try await Self.keepDollars(of: f)
            try await withAppWindow(of: f.app, size: AppWindowSize.large) { window in
                f.app.screen = .usdBalance
                try await waitUntil { f.app.usdBalanceModel.data != nil }
                let row = try #require(f.app.usdBalanceModel.data?.invoices.first { $0.id == olderID })
                try await withAccessibilityElements {
                    try await waitUntil {
                        accessibilityButton(labelled: row.accessibilityLabel, in: window) != nil
                    }

                    #expect(try await f.database.setKeptInUSD(false, invoiceID: olderID, today: f.app.today))
                    await f.app.didWrite()

                    try await waitUntil {
                        accessibilityButton(labelled: row.accessibilityLabel, in: window) == nil
                    }
                    #expect(f.app.usdBalanceModel.data?.invoices.map(\.id) == [10])
                }
            }
        }
    }

    @Test func theEmptyStateLeadsToFaktury() async throws {
        try await EditorFixture.with { f in
            try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                f.app.screen = .usdBalance
                try await waitUntil { f.app.usdBalanceModel.data != nil }
                try await withAccessibilityElements {
                    try await expectContainers([UsdBalanceText.emptyName], in: window, "Zůstatek v USD")
                    #expect(!containerLabels(in: window).contains(UsdBalanceText.resultName))
                    #expect(!containerLabels(in: window).contains(UsdBalanceText.chartName))
                    let button = try #require(
                        accessibilityButton(labelled: UsdBalanceText.openInvoicesButton, in: window))

                    #expect(button.accessibilityPerformPress?() == true)

                    try await waitUntil { window.title == "Faktury" }
                    #expect(f.app.screen == .invoices)
                }
            }
        }
    }

    // MARK: Helpers

    /// What the year menu in the toolbar of `window` is called, or nil while there is none. A menu of the toolbar says
    /// its name as the text of its title, and has it in no other attribute.
    private func yearMenuName(in window: NSWindow) -> String? {
        let selector = NSSelectorFromString("accessibilityTitle")
        guard let menu = yearMenu(in: window) as? NSObject, menu.responds(to: selector) else { return nil }
        let title = menu.perform(selector)?.takeUnretainedValue()
        return (title as? NSAttributedString)?.string ?? title as? String
    }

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
