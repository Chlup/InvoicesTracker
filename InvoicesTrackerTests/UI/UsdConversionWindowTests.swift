import AppKit
import SwiftUI
import Testing
@testable import InvoicesTracker

/// Recording and removing a conversion of dollars in the window of the app, on the data of
/// `UsdBalanceWindowTests.keepDollars(of:)` as of 17. 10. 2026: 9 000,00 USD left of the invoice 20250901, from which
/// 1 000,00 USD were converted on 1. 10. 2025, and the dollar invoice 20260901.
@Suite(.serialized, .settlesBackups)
@MainActor
struct UsdConversionWindowTests {
    private static let title = "Zapsat směnu na Kč"
    private static let removeLabel = "Odebrat směnu z 1.\u{00A0}10.\u{00A0}2025"
    private static let removalTitle = "Odebrat směnu z 1.\u{00A0}10.\u{00A0}2025?"

    init() {
        InvoiceFonts.register()
    }

    // MARK: The sheet

    @Test func theButtonOpensTheSheetWhereTypingShowsWhatIsTakenAndReturnSaves() async throws {
        try await Self.withScreen { f, window in
            let sheet = try await openSheet(in: window)
            #expect(containerLabels(in: sheet).contains(Self.title))
            #expect(!containerLabels(in: sheet).contains("Vezme se z faktur"))
            #expect(isEnabled("Zapsat směnu", in: sheet) == false)

            try type("500", into: try await amountField(in: sheet), in: sheet)

            try await waitUntil { containerLabels(in: sheet).contains("Vezme se z faktur") }
            #expect(showsText("zůstane z ní 8\u{00A0}500,00\u{00A0}USD", in: sheet))
            try await waitUntil { isEnabled("Zapsat směnu", in: sheet) == true }
            // The shortcuts of the sheet follow what is enabled only once it is laid out again.
            try await layOut(sheet)

            #expect(try press(.return, in: sheet))

            try await waitUntil { window.sheets.isEmpty }
            #expect(try await UsdBalanceRepositoryTests.counts(in: f.database) == [2, 2, 2])
            try await waitUntil { showsText(f.app.banner?.text ?? "", in: window) }
            #expect(f.app.banner?.text.hasPrefix("Směna 500,00\u{00A0}USD je zapsaná.") == true)
        }
    }

    /// The line about a balance that changed stays in the sheet while the screen behind it loads the change, and goes
    /// once another amount is typed.
    @Test func theLineAboutAChangedBalanceStaysUntilTheAmountIsTypedAgain() async throws {
        try await Self.withScreen { f, window in
            let sheet = try await openSheet(in: window)
            let field = try await amountField(in: sheet)
            try type("500", into: field, in: sheet)
            try await waitUntil { isEnabled("Zapsat směnu", in: sheet) == true }
            try await layOut(sheet)
            let older = try #require(
                try await f.database.usdLedger(through: f.app.today).holdings.first { $0.number == "20250901" })
            #expect(try await f.database.setKeptInUSD(false, invoiceID: older.invoiceID, today: f.app.today))

            #expect(try press(.return, in: sheet))

            try await waitUntil { showsText(UsdConversionSheetBuilder.changed, in: sheet) }
            let figure = f.app.usdBalanceModel.data?.figure
            await f.app.didWrite()
            try await waitUntil { f.app.usdBalanceModel.data?.figure != figure }
            try await layOut(sheet)
            #expect(showsText(UsdConversionSheetBuilder.changed, in: sheet))
            #expect(field.stringValue == "500")

            try type("400", into: field, in: sheet)

            try await waitUntil { !showsText(UsdConversionSheetBuilder.changed, in: sheet) }
        }
    }

    @Test func escClosesTheSheetAndRecordsNothing() async throws {
        try await Self.withScreen { f, window in
            let sheet = try await openSheet(in: window)
            try type("500", into: try await amountField(in: sheet), in: sheet)
            try await waitUntil { isEnabled("Zapsat směnu", in: sheet) == true }

            #expect(try press(.escape, in: sheet))

            try await waitUntil { window.sheets.isEmpty }
            #expect(try await UsdBalanceRepositoryTests.counts(in: f.database) == [2, 1, 1])
        }
    }

    @Test func theDayCannotBeAfterToday() async throws {
        try await Self.withScreen { f, window in
            let sheet = try await openSheet(in: window)

            try await waitUntil { sheet.contentView.map { !datePickers(in: $0).isEmpty } == true }
            let content = try #require(sheet.contentView)
            let picker = try #require(datePickers(in: content).first)
            let latest = try #require(picker.maxDate)
            let zone = f.app.dependencies.timeZone()

            #expect(CivilDate.today(now: latest, timeZone: zone) == civilDate("2026-10-17"))
            #expect(CivilDate.today(now: picker.dateValue, timeZone: zone) == civilDate("2026-10-17"))
        }
    }

    @Test func underTheLockTheSheetIsCoveredAndKeepsWhatIsTyped() async throws {
        try await Self.withScreen { f, window in
            let sheet = try await openSheet(in: window)
            let field = try await amountField(in: sheet)
            try type("500", into: field, in: sheet)
            #expect(IdleLockSheets.guarded.contains(sheet))

            try lock(f)

            try await waitUntil { containerLabels(in: sheet).contains("Zamčeno") }
            #expect(!containerLabels(in: sheet).contains(Self.title))
            try await layOut(sheet)
            _ = try press(.return, in: sheet)
            try await layOut(sheet)
            #expect(window.sheets.first === sheet)
            #expect(field.stringValue == "500")
            #expect(try await UsdBalanceRepositoryTests.counts(in: f.database) == [2, 1, 1])
        }
    }

    @Test func theSheetGoesWhenTheDataAreLocked() async throws {
        try await Self.withScreen { f, window in
            _ = try await openSheet(in: window)

            f.app.lockAfterFailedChange(
                .newCode(number: 2, created: civilDate("2026-10-17"), replacedLabel: nil, replacedNumber: 1))

            try await waitUntil { window.sheets.isEmpty }
        }
    }

    // MARK: Removing

    @Test func odebratOpensTheDialogInTheWindowAndRemovesTheConversion() async throws {
        try await Self.withScreen { f, window in
            try await openRemoval(in: window)
            #expect(window.sheets.isEmpty)
            #expect(dialogLabel(in: window) == Self.removalTitle)
            // The note of the dialog is read as one element, its title and its text together.
            #expect(accessibilityReadings(in: window).contains { $0.contains("Dolary se vrátí do zůstatku.") })
            #expect(showsText("Vrátí se k faktuře 20250901", in: window))

            try pressButton("Odebrat směnu", in: window)

            try await waitUntil { f.app.usdConversionRemoval == nil }
            #expect(try await UsdBalanceRepositoryTests.counts(in: f.database) == [2, 0, 0])
            try await waitUntil { accessibilityButton(labelled: Self.removeLabel, in: window) == nil }
        }
    }

    @Test func odebratIsAButtonAndItsRowIsStillReadTogether() async throws {
        try await Self.withScreen { _, window in
            try await waitUntil { accessibilityButton(labelled: Self.removeLabel, in: window) != nil }
            let button = try #require(accessibilityButton(labelled: Self.removeLabel, in: window))

            #expect(button.accessibilityRole?() == .button)
            let readings = accessibilityReadings(in: window)
            #expect(
                readings.contains { $0.contains("1.\u{00A0}10.\u{00A0}2025") && $0.contains("20250901") },
                "No row is read together: \(readings)")
        }
    }

    @Test func escClosesTheDialogAndRemovesNothing() async throws {
        try await Self.withScreen { f, window in
            try await openRemoval(in: window)
            try await layOut(window)

            try await waitUntil {
                _ = try? press(.escape, in: window)
                return f.app.usdConversionRemoval == nil
            }

            #expect(try await UsdBalanceRepositoryTests.counts(in: f.database) == [2, 1, 1])
        }
    }

    @Test func theDialogGoesWithTheScreen() async throws {
        try await Self.withScreen { f, window in
            try await openRemoval(in: window)

            f.app.screen = .overview

            try await waitUntil { f.app.usdConversionRemoval == nil }
        }
    }

    @Test func underTheLockTheDialogIsCoveredAndStays() async throws {
        try await Self.withScreen { f, window in
            try await openRemoval(in: window)

            try lock(f)

            try await waitUntil { accessibilityReadings(in: window).contains("InvoicesTracker je zamčený") }
            #expect(dialogLabel(in: window) == nil)
            #expect(f.app.usdConversionRemoval != nil)
            #expect(try await UsdBalanceRepositoryTests.counts(in: f.database) == [2, 1, 1])
        }
    }

    // MARK: Helpers

    /// Runs `body` with the window of the app on Zůstatek v USD, among the tests that type into a window.
    private static func withScreen(_ body: (EditorFixture, NSWindow) async throws -> Void) async throws {
        try await whileTypingAlone {
            try await EditorFixture.with { f in
                try await UsdBalanceWindowTests.keepDollars(of: f)
                try await withAppWindow(of: f.app, size: AppWindowSize.minimum) { window in
                    f.app.screen = .usdBalance
                    try await waitUntil { f.app.usdBalanceModel.data != nil }
                    try await withAccessibilityElements {
                        try await body(f, window)
                    }
                }
            }
        }
    }

    private func openSheet(in window: NSWindow) async throws -> NSWindow {
        try await waitUntil { accessibilityButton(labelled: UsdBalanceText.convertButton, in: window) != nil }
        try pressButton(UsdBalanceText.convertButton, in: window)
        try await waitUntil { window.sheets.count == 1 }
        let sheet = try #require(window.sheets.first)
        try await waitUntil { containerLabels(in: sheet).contains(Self.title) }
        return sheet
    }

    private func openRemoval(in window: NSWindow) async throws {
        try await waitUntil { accessibilityButton(labelled: Self.removeLabel, in: window) != nil }
        try pressButton(Self.removeLabel, in: window)
        try await waitUntil { dialogLabel(in: window) == Self.removalTitle }
    }

    private func dialogLabel(in window: NSWindow) -> String? {
        accessibilityElement(identifiedBy: WindowDialog.accessibilityID, in: window)?.accessibilityLabel?()
    }

    private func pressButton(_ label: String, in window: NSWindow) throws {
        let button = try #require(accessibilityButton(labelled: label, in: window), "No button \(label)")
        _ = button.accessibilityPerformPress?()
    }

    private func isEnabled(_ label: String, in window: NSWindow) -> Bool? {
        accessibilityButton(labelled: label, in: window)?.isAccessibilityEnabled?()
    }

    private func amountField(in sheet: NSWindow) async throws -> NSTextField {
        try await waitUntil { field(in: sheet) != nil }
        return try #require(field(in: sheet))
    }

    private func field(in sheet: NSWindow) -> NSTextField? {
        guard let content = sheet.contentView else { return nil }
        return editableTextFields(in: content).first { $0.placeholderString == "0,00" }
    }

    /// Types `text` into `field` as a person does: the field takes the focus and its text is replaced.
    private func type(_ text: String, into field: NSTextField, in window: NSWindow) throws {
        #expect(window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
    }

    /// Locks the app after inactivity.
    private func lock(_ f: EditorFixture) throws {
        f.clock.advance(by: 10 * 60)
        f.app.checkIdleLock(now: f.clock.now())
        try #require(f.app.isIdleLocked)
    }
}
