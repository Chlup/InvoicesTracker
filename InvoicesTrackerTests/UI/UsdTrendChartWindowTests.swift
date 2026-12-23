import AppKit
import SwiftUI
import Testing
@testable import InvoicesTracker

/// The chart "Vývoj kurzu" in a window: alone, on invented payments and rates with today 29. 5. 2026, where a test
/// moves its own pointer and presses keys, and in the window of the app.
@Suite(.serialized, .settlesBackups)
@MainActor
struct UsdTrendChartWindowTests {
    init() {
        InvoiceFonts.register()
    }

    /// The width of the window the chart is shown alone in, less the padding around the card.
    private static let cardWidth: CGFloat = 860

    /// What the chart told the test.
    private final class Told {
        var evaluations = 0
        var selected: Int?
        var box: CGRect?

        /// What takes the keys while the days have the focus.
        var days: NSResponder?
    }

    /// The chart alone, holding its mode as the screen's model does.
    private struct Hosted: View {
        let data: UsdTrendChartData
        let told: Told
        @State private var mode = UsdTrendMode.difference

        var body: some View {
            UsdTrendChart(
                data: data, mode: $mode,
                probe: UsdTrendChartProbe(
                    plotEvaluated: { told.evaluations += 1 },
                    selected: { told.selected = $0 },
                    boxPlaced: { told.box = $0 })
            )
            .padding(20)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private static func chart() throws -> UsdTrendChartData {
        let holding = UsdHolding(
            invoiceID: 1, number: "A", numberDigits: "1", clientName: "Alfa Systems",
            issueDate: civilDate("2026-03-02"), paidOn: civilDate("2026-03-02"), receivedMinor: 1_000_000,
            conversion: .cnbDaily,
            rate: StoredRate(
                rate: ExchangeRate(currency: .usd, amount: 1, rate: decimal("20.500")),
                declaredOn: civilDate("2026-03-02")),
            isProvisional: false, isKept: true,
            parts: [UsdConversionPart(conversionID: 7, date: civilDate("2026-04-01"), amountMinor: 200_000)])
        let rates = UsdRates(
            rows: dollarRows(
                from: "2025-11-03", through: "2026-05-29", rate: "21.000", overrides: ["2026-05-11": "20.000"]))
        return try #require(
            UsdTrendChartBuilder.build(
                holdings: [holding], rates: rates, fxStates: [], words: .daily, today: civilDate("2026-05-29")))
    }

    /// Shows the chart alone and gives `body` the window, what the chart tells and the frame of the days in the window.
    /// Alone in its window, the days are the one view that takes the keys and get the focus on their own, which selects
    /// the last one. `body` starts as the screen does, with neither: it can bring the focus back to the days with
    /// `told.days`.
    private static func withChart(
        _ body: (NSWindow, Told, UsdTrendChartData, CGRect) async throws -> Void
    ) async throws {
        let data = try chart()
        let told = Told()
        try await withHostedView(Hosted(data: data, told: told), ignoringTheRealPointer: true) { window in
            try await withAccessibilityElements {
                try await waitUntil { accessibilityElement(labelled: UsdBalanceText.chartDayName, in: window) != nil }
                let last = data.days.count - 1
                try await Self.until(window) { told.selected == last }
                told.days = window.firstResponder
                #expect(window.makeFirstResponder(nil))
                try await Self.until(window) { told.selected == nil }
                try await layOut(window)
                told.box = nil
                let days = try #require(accessibilityElement(labelled: UsdBalanceText.chartDayName, in: window))
                let frame = window.convertFromScreen(try #require(days.accessibilityFrame?()))
                try await body(window, told, data, frame)
            }
        }
    }

    @Test func thePointerSelectsADayAndItsBoxStaysInsideTheCardWhileThePlotIsNotWorkedOutAgain() async throws {
        try await Self.withChart { window, told, data, days in
            let last = data.days.count - 1
            let evaluations = told.evaluations
            #expect(evaluations > 0)

            let first = CGPoint(x: days.minX + 1, y: days.midY)
            try await Self.point(at: first, in: window) { told.selected == 0 && told.box != nil }
            try await layOut(window)
            let atStart = try #require(told.box, "selected \(String(describing: told.selected))")
            #expect(atStart.width == 280)
            #expect(atStart.minX >= 0 && atStart.maxX <= Self.cardWidth, "\(atStart)")

            let today = CGPoint(x: days.maxX - 1, y: days.midY)
            try await Self.point(at: today, in: window) { told.selected == last && told.box != atStart }
            try await layOut(window)
            let atEnd = try #require(told.box)
            #expect(atEnd.minX >= 0 && atEnd.maxX <= Self.cardWidth, "\(atEnd)")
            #expect(atEnd.minX > atStart.minX)

            for step in 1...20 {
                let x = days.minX + days.width * CGFloat(step) / 21
                try movePointer(to: CGPoint(x: x, y: days.midY), in: window)
                try await Task.sleep(for: .milliseconds(5))
            }
            let middle = CGPoint(x: days.midX, y: days.midY)
            try await Self.point(at: middle, in: window) {
                told.selected == last / 2 || told.selected == last / 2 + 1
            }

            try await Self.point(at: TestWindow.restingPointer, in: window) { told.selected == nil }
            try await layOut(window)
            #expect(told.evaluations == evaluations)

            // Another mode is another plot, which the count shows.
            let rate = try #require(accessibilityButton(labelled: UsdBalanceText.chartRateTitle, in: window))
            #expect(rate.accessibilityPerformPress?() == true)
            try await Self.until(window) { told.evaluations > evaluations }
        }
    }

    @Test func gainingTheFocusSelectsTheLastDayAndTheArrowKeysMoveUntilTheDayIsDropped() async throws {
        try await Self.withChart { window, told, data, days in
            let last = data.days.count - 1
            window.makeKeyAndOrderFront(nil)
            // Where the box of one of the last days stands, left of its day.
            let height = try #require(window.contentView).bounds.height
            let without = try Self.pointsLeftOfTheLastDay(of: window, days: days, height: height)

            // As Tab brings the focus to the days.
            #expect(window.makeFirstResponder(told.days))
            try await Self.until(window) { told.selected == last }
            try await layOut(window)
            #expect(try Self.pointsLeftOfTheLastDay(of: window, days: days, height: height) != without)

            try key(.right, in: window)
            try await layOut(window)
            #expect(told.selected == last)
            try key(.left, in: window)
            try await Self.until(window) { told.selected == last - 1 }
            try key(.left, in: window)
            try await Self.until(window) { told.selected == last - 2 }
            try key(.right, in: window)
            try await Self.until(window) { told.selected == last - 1 }

            // The pointer wins when it moves.
            try await Self.point(at: CGPoint(x: days.minX + 1, y: days.midY), in: window) { told.selected == 0 }
            try key(.right, in: window)
            try await Self.until(window) { told.selected == 1 }

            try key(.escape, in: window)
            try await Self.until(window) { told.selected == nil }
            try await layOut(window)
            #expect(try Self.pointsLeftOfTheLastDay(of: window, days: days, height: height) == without)
            // With no day selected the arrows start at the last one.
            try key(.right, in: window)
            try await Self.until(window) { told.selected == last }

            #expect(window.makeFirstResponder(nil))
            try await Self.until(window) { told.selected == nil }

            // A day chosen before the focus comes stays chosen.
            try await Self.point(at: CGPoint(x: days.minX + 1, y: days.midY), in: window) { told.selected == 0 }
            #expect(window.makeFirstResponder(told.days))
            try await layOut(window)
            #expect(told.selected == 0)
        }
    }

    @Test func theDotOfTheSelectedDayStandsOffItsLineInARingOfTheCard() async throws {
        try await Self.withChart { window, told, data, days in
            // The difference is flat around the middle day, so the line runs level through the dot.
            let index = (data.days.count - 1) / 2
            let day = try #require(data.days[index].differencePoint)
            let height = try #require(window.contentView).bounds.height
            let centre = CGPoint(
                x: days.minX + days.width * day.x, y: height - days.maxY + 12 + 184 * day.y)
            // Beside the dot: a point of the ring, and a point of the line past it.
            let ring = CGPoint(x: centre.x + 6, y: centre.y)
            let line = CGPoint(x: centre.x + 10, y: centre.y)
            let card = CGPoint(x: centre.x + 10, y: centre.y - 40)
            try await layOut(window)
            let before = try WindowPicture(of: window)
            #expect(before.bytes(at: ring) == before.bytes(at: line))
            #expect(!Self.isNear(before.bytes(at: ring), before.bytes(at: card)))

            try await Self.point(at: CGPoint(x: days.minX + days.width * day.x, y: days.midY), in: window) {
                told.selected == index
            }
            try await layOut(window)

            let after = try WindowPicture(of: window)
            #expect(Self.isNear(after.bytes(at: ring), after.bytes(at: card)), "\(after.bytes(at: ring))")
            #expect(Self.isNear(after.bytes(at: centre), before.bytes(at: line)), "\(after.bytes(at: centre))")
        }
    }

    @Test func aDragThatEndsOutsideTheDaysDropsTheDay() {
        let size = CGSize(width: 500, height: 200)

        for inside in [CGPoint(x: 0, y: 0), CGPoint(x: 250, y: 100), CGPoint(x: 500, y: 200)] {
            #expect(UsdTrendChart.keepsDay(afterDragEndingAt: inside, in: size), "\(inside)")
        }
        for outside in [
            CGPoint(x: -1, y: 100), CGPoint(x: 501, y: 100), CGPoint(x: 250, y: -1), CGPoint(x: 250, y: 201),
        ] {
            #expect(!UsdTrendChart.keepsDay(afterDragEndingAt: outside, in: size), "\(outside)")
        }
    }

    @Test func voiceOverReadsTheChartAndStepsThroughItsDays() async throws {
        try await Self.withChart { window, told, data, _ in
            let last = data.days.count - 1
            let day = { try #require(accessibilityElement(labelled: UsdBalanceText.chartDayName, in: window)) }
            #expect(accessibilityElement(labelled: data.difference.description, in: window) != nil)
            #expect(try day().accessibilityValueDescription?() == data.spokenValue(at: last, mode: .difference))

            _ = try day().accessibilityPerformDecrement?()

            try await waitUntil { told.selected == last - 1 }
            try await waitUntil {
                (try? day().accessibilityValueDescription?()) == data.spokenValue(at: last - 1, mode: .difference)
            }

            let rate = try #require(accessibilityButton(labelled: UsdBalanceText.chartRateTitle, in: window))
            #expect(rate.accessibilityPerformPress?() == true)

            // What is shown changed, so the day is dropped.
            try await waitUntil { told.selected == nil }
            try await waitUntil {
                accessibilityElement(labelled: data.rate.description, in: window) != nil
                    && (try? day().accessibilityValueDescription?()) == data.spokenValue(at: last, mode: .rate)
            }
        }
    }

    @Test func aChartOfOneDayHasThatDayToSelect() async throws {
        let holding = UsdHolding(
            invoiceID: 1, number: "A", numberDigits: "1", clientName: "Alfa Systems",
            issueDate: civilDate("2026-05-29"), paidOn: civilDate("2026-05-29"), receivedMinor: 100_000,
            conversion: .cnbDaily, rate: nil, isProvisional: true, isKept: true, parts: [])
        let data = try #require(
            UsdTrendChartBuilder.build(
                holdings: [holding],
                rates: UsdRates(rows: dollarRows(from: "2026-05-04", through: "2026-05-29", rate: "21.000")),
                fxStates: [], words: .daily, today: civilDate("2026-05-29")))
        let told = Told()
        try await withHostedView(Hosted(data: data, told: told), ignoringTheRealPointer: true) { window in
            try await withAccessibilityElements {
                try await Self.until(window) {
                    accessibilityElement(labelled: UsdBalanceText.chartDayName, in: window) != nil
                }
                let days = try #require(accessibilityElement(labelled: UsdBalanceText.chartDayName, in: window))
                let frame = window.convertFromScreen(try #require(days.accessibilityFrame?()))
                #expect(days.accessibilityValueDescription?() == data.spokenValue(at: 0, mode: .difference))

                try await Self.point(at: CGPoint(x: frame.midX, y: frame.midY), in: window) {
                    told.selected == 0 && told.box != nil
                }
                let box = try #require(told.box)
                #expect(box.minX >= 0 && box.maxX <= Self.cardWidth, "\(box)")
            }
        }
    }

    @Test func theScreenHasTheChartUnderTheResultAndKeepsWhatItShows() async throws {
        try await EditorFixture.with { f in
            try await UsdBalanceWindowTests.keepDollars(of: f)
            try await withAppWindow(of: f.app, size: AppWindowSize.large) { window in
                f.app.screen = .usdBalance
                try await waitUntil { f.app.usdBalanceModel.data?.chart != nil }
                #expect(f.app.usdBalanceModel.chartMode == .difference)
                try await withAccessibilityElements {
                    try await expectContainers(
                        [UsdBalanceText.chartName, UsdBalanceText.chartModeName], in: window, "Zůstatek v USD")
                    let chart = try #require(frameOfCard(labelled: UsdBalanceText.chartName, in: window))
                    let result = try #require(frameOfCard(labelled: UsdBalanceText.resultName, in: window))
                    let invoices = try #require(frameOfCard(labelled: UsdBalanceText.invoicesName, in: window))
                    // The origin of the screen is at the bottom left.
                    #expect(chart.maxY <= result.minY)
                    #expect(invoices.maxY <= chart.minY)

                    let rate = try #require(accessibilityButton(labelled: UsdBalanceText.chartRateTitle, in: window))
                    #expect(rate.accessibilityPerformPress?() == true)
                    try await waitUntil { f.app.usdBalanceModel.chartMode == .rate }

                    f.app.screen = .overview
                    try await waitUntil { window.title != "Zůstatek v USD" }
                    f.app.screen = .usdBalance

                    let line = try #require(f.app.usdBalanceModel.data?.chart?.rate.description)
                    try await waitUntil { accessibilityElement(labelled: line, in: window) != nil }
                    #expect(f.app.usdBalanceModel.chartMode == .rate)
                }
            }
        }
    }

    // MARK: Helpers

    /// Whether two colours are the same to the eye: the edges of shapes are blended a little.
    private static func isNear(_ a: [Int], _ b: [Int]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) <= 8 }
    }

    /// The colours of `window`, whose content is `height` high, at points of the upper part of the plot left of today:
    /// where the box of one of the last days covers the lines and the labels, and where nothing of a selection reaches
    /// but the box.
    private static func pointsLeftOfTheLastDay(of window: NSWindow, days: CGRect, height: CGFloat) throws -> [[Int]] {
        let picture = try WindowPicture(of: window)
        let top = height - days.maxY
        return stride(from: days.maxX - 270, to: days.maxX - 40, by: 3).flatMap { x in
            stride(from: top + 8, to: top + 110, by: 3).map { y in picture.bytes(at: CGPoint(x: x, y: y)) }
        }
    }

    /// Moves the pointer of `window` to `point` until `condition` holds. SwiftUI takes a hand-made event of the
    /// pointer late now and then, and the next one then makes up for it, as the events of a moving pointer do.
    private static func point(
        at point: CGPoint, in window: NSWindow, sourceLocation: SourceLocation = #_sourceLocation,
        until condition: @MainActor () -> Bool
    ) async throws {
        var looks = 0
        try await Self.until(window, sourceLocation: sourceLocation) {
            if condition() {
                return true
            }
            // Again only every so often, so that SwiftUI has the time to act on the last move.
            if looks.isMultiple(of: 20) {
                try? movePointer(to: point, in: window)
            }
            looks += 1
            return false
        }
    }

    /// Waits for `condition`, drawing `window` before each look: a window of a test run may be hidden under others,
    /// where SwiftUI puts off what follows a change until the window is drawn.
    private static func until(
        _ window: NSWindow, sourceLocation: SourceLocation = #_sourceLocation, _ condition: @MainActor () -> Bool
    ) async throws {
        try await waitUntil(sourceLocation: sourceLocation) {
            window.contentView?.needsLayout = true
            window.layoutIfNeeded()
            window.displayIfNeeded()
            return condition()
        }
    }

    private enum Key {
        case left, right, escape

        var characters: String {
            switch self {
            case .left: "\u{F702}"
            case .right: "\u{F703}"
            case .escape: "\u{1B}"
            }
        }

        var code: UInt16 {
            switch self {
            case .left: 123
            case .right: 124
            case .escape: 53
            }
        }
    }

    /// Hands `window` a key-down event of `key`, for the view that has the focus.
    private func key(_ key: Key, in window: NSWindow) throws {
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: key.characters,
                charactersIgnoringModifiers: key.characters, isARepeat: false, keyCode: key.code))
        window.sendEvent(event)
    }
}
