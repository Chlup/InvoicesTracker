import SwiftUI

/// The sizes of the chart "Vývoj kurzu", in points.
private nonisolated enum UsdTrendMetrics {
    /// The height of the plot, and the part of it the scale takes: from `scaleTop` down by `scaleHeight`, so that a
    /// mark at either end of the scale is not cut.
    static let plotHeight: CGFloat = 200
    static let scaleTop: CGFloat = 12
    static let scaleHeight: CGFloat = 184

    /// The width of the labels of the scale, and where the days start from the left edge of the plot.
    static let axisLabelWidth: CGFloat = 54
    static let daysLeading: CGFloat = 64

    /// The height of a label of the scale and of the row of labels under the plot.
    static let axisLabelHeight: CGFloat = 16
    static let monthsHeight: CGFloat = 18

    /// The diameter of the dot of the selected day, inside its ring of 2 points.
    static let dotDiameter: CGFloat = 10

    /// The width of the box of a day, the space between it and its day, and its place under the top of the plot.
    static let boxWidth: CGFloat = 280
    static let boxGap: CGFloat = 14
    static let boxTop: CGFloat = 4

    /// The padding of a pop panel at its sides (`popPanel()`).
    static let boxPadding: CGFloat = 14

    /// The space between the parts of the card.
    static let spacing: CGFloat = 12

    /// The name of the coordinates of the card, in which the box is reported.
    static let space = "usdTrendChart"
}

/// What a test is told of the chart, which changes nothing in it.
struct UsdTrendChartProbe {
    /// The plot was worked out again.
    var plotEvaluated: () -> Void = {}

    /// A day was selected, or with nil dropped.
    var selected: (Int?) -> Void = { _ in }

    /// The box of the selected day was placed, at its frame in the card.
    var boxPlaced: (CGRect) -> Void = { _ in }
}

/// The card "Vývoj kurzu": day by day whether the dollars held are worth more than when they came. Under the title,
/// which the choice between the difference and the rate stands beside, are the legend, the plot, the months and, where
/// rates are missing, the line that says from which day the chart starts.
///
/// The pointer, a click and the arrow keys select a day, which a line, a dot and a box show over the plot. The plot
/// is a view of its own that is equal while its series is, and the selection is kept in the layer above it, so that
/// moving the pointer never works out the lines again. VoiceOver reads the whole chart in one sentence and, after it,
/// one adjustable element that steps through the days. All the words are the builder's (`UsdTrendChartBuilder`).
struct UsdTrendChart: View {
    let data: UsdTrendChartData
    @Binding var mode: UsdTrendMode
    var probe = UsdTrendChartProbe()

    /// Whether a drag that ends at `point` of the days, which are `size` large, keeps its day: it ends on them.
    nonisolated static func keepsDay(afterDragEndingAt point: CGPoint, in size: CGSize) -> Bool {
        (0...size.width).contains(point.x) && (0...size.height).contains(point.y)
    }

    var body: some View {
        let series = data.series(mode)
        Card(spacing: UsdTrendMetrics.spacing, label: UsdBalanceText.chartName) {
            header(series)
            legend(series.legend)
            ZStack(alignment: .topLeading) {
                UsdTrendPlot(series: series, probe: probe)
                    .equatable()
                UsdTrendSelectionLayer(data: data, mode: mode, probe: probe)
            }
            .frame(height: UsdTrendMetrics.plotHeight)
            // The box of a day can be taller than what is under the plot.
            .zIndex(1)
            UsdTrendMonths(months: data.months)
            if let line = data.missingRatesLine {
                Text(verbatim: line)
                    .font(Typography.callout)
                    .foregroundStyle(Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .coordinateSpace(.named(UsdTrendMetrics.space))
    }

    private func header(_ series: UsdTrendSeries) -> some View {
        HStack(alignment: .bottom, spacing: UsdTrendMetrics.spacing) {
            VStack(alignment: .leading, spacing: 2) {
                CardTitle(text: UsdBalanceText.chartName)
                Text(verbatim: series.heading)
                    .font(Typography.callout)
                    .foregroundStyle(Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SegmentedControl(
                UsdBalanceText.chartModeName, selection: $mode,
                segments: [
                    (value: UsdTrendMode.difference, title: UsdBalanceText.chartDifferenceTitle),
                    (value: UsdTrendMode.rate, title: UsdBalanceText.chartRateTitle),
                ]
            )
            .fixedSize()
        }
    }

    private func legend(_ items: [UsdTrendLegendItem]) -> some View {
        FlowLayout(spacing: 16, lineSpacing: 6) {
            ForEach(items, id: \.symbol) { item in
                HStack(spacing: 6) {
                    UsdTrendLegendSymbol(symbol: item.symbol)
                        .accessibilityHidden(true)
                    Text(verbatim: item.text)
                }
            }
        }
        .font(Typography.callout)
        .foregroundStyle(Palette.text2)
    }
}

/// The picture of a key of the legend.
private struct UsdTrendLegendSymbol: View {
    let symbol: UsdTrendLegendItem.Symbol

    var body: some View {
        switch symbol {
        case .line:
            Capsule()
                .fill(Palette.accent)
                .frame(width: 16, height: 3)
        case .reference:
            Capsule()
                .fill(Palette.text3)
                .frame(width: 16, height: 3)
        case .above:
            RoundedRectangle(cornerRadius: 3)
                .fill(Palette.green.opacity(0.22))
                .frame(width: 12, height: 12)
        case .below:
            RoundedRectangle(cornerRadius: 3)
                .fill(Palette.orange.opacity(0.28))
                .frame(width: 12, height: 12)
        case .payment:
            UsdTrendMark(isConversion: false)
                .padding(2)
        case .conversion:
            UsdTrendMark(isConversion: true)
                .padding(2)
        }
    }
}

/// The mark of a payment, a ring, or of a conversion, a filled dot with a ring that parts it from the line under it.
private struct UsdTrendMark: View {
    let isConversion: Bool

    /// The diameter of the dot inside its ring of 2 points.
    var diameter: CGFloat = 8

    var body: some View {
        Circle()
            .fill(isConversion ? Palette.text : Palette.bgCard)
            .frame(width: diameter, height: diameter)
            .background {
                Circle()
                    .fill(isConversion ? Palette.bgCard : Palette.accent)
                    .padding(-2)
            }
    }
}

/// A path in the unit coordinates of the builder, scaled to the room it is given.
private nonisolated struct UsdTrendUnitShape: Shape {
    let unit: Path

    func path(in rect: CGRect) -> Path {
        unit.applying(
            CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: rect.width, y: rect.height))
    }
}

/// The scale, the areas, the lines and the marks. It is equal while its series is, so that nothing that happens over it
/// works it out again. VoiceOver reads it as one picture, in the words of the series.
private struct UsdTrendPlot: View, Equatable {
    let series: UsdTrendSeries
    let probe: UsdTrendChartProbe

    nonisolated static func == (lhs: UsdTrendPlot, rhs: UsdTrendPlot) -> Bool {
        lhs.series == rhs.series
    }

    var body: some View {
        GeometryReader { proxy in
            let room = CGRect(
                x: UsdTrendMetrics.daysLeading, y: UsdTrendMetrics.scaleTop,
                width: max(0, proxy.size.width - UsdTrendMetrics.daysLeading), height: UsdTrendMetrics.scaleHeight)
            let _ = probe.plotEvaluated()
            ZStack(alignment: .topLeading) {
                ForEach(series.axis, id: \.y) { value in
                    axisLine(value, in: room)
                }
                layers(in: room)
                ForEach(series.line.lonePoints, id: \.self) { point in
                    dot(Palette.accent, at: point, in: room)
                }
                ForEach(series.reference.lonePoints, id: \.self) { point in
                    dot(Palette.text3, at: point, in: room)
                }
                ForEach(series.markers, id: \.day) { marker in
                    UsdTrendMark(isConversion: marker.isConversion)
                        .position(place(marker.point, in: room))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(series.description)
        .accessibilityAddTraits(.isImage)
    }

    @ViewBuilder
    private func axisLine(_ value: UsdTrendAxisValue, in room: CGRect) -> some View {
        let y = room.minY + value.y * room.height
        Text(verbatim: value.label)
            .font(Typography.subheadline)
            .monospacedDigit()
            .foregroundStyle(Palette.text3)
            .lineLimit(1)
            .frame(
                width: UsdTrendMetrics.axisLabelWidth, height: UsdTrendMetrics.axisLabelHeight, alignment: .trailing)
            .offset(y: y - UsdTrendMetrics.axisLabelHeight / 2)
        Rectangle()
            .fill(value.isZero ? Palette.sepStrong : Palette.fill)
            .frame(width: room.width, height: 1)
            .offset(x: room.minX, y: y)
    }

    private func layers(in room: CGRect) -> some View {
        ZStack {
            UsdTrendUnitShape(unit: series.above.path)
                .fill(Palette.green.opacity(0.18))
            UsdTrendUnitShape(unit: series.below.path)
                .fill(Palette.orange.opacity(0.2))
            UsdTrendUnitShape(unit: series.reference.path)
                .stroke(Palette.text3, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            UsdTrendUnitShape(unit: series.line.path)
                .stroke(Palette.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .frame(width: room.width, height: room.height)
        .offset(x: room.minX, y: room.minY)
    }

    /// A point that no line joins to another.
    private func dot(_ color: Color, at point: UsdTrendPoint, in room: CGRect) -> some View {
        Circle()
            .fill(color)
            .frame(width: 4, height: 4)
            .position(place(point, in: room))
    }

    private func place(_ point: UsdTrendPoint, in room: CGRect) -> CGPoint {
        CGPoint(x: room.minX + point.x * room.width, y: room.minY + point.y * room.height)
    }
}

/// What lies over the plot: the days, which the pointer, a click and the arrow keys select, and the line, the dot and
/// the box of the selected one. The focus coming with no day selected selects the last one. Escape, the pointer
/// leaving, a drag ending outside the days, the focus leaving and other data drop the day.
private struct UsdTrendSelectionLayer: View {
    let data: UsdTrendChartData
    let mode: UsdTrendMode
    let probe: UsdTrendChartProbe

    /// The selected day, as an index into the days of the chart.
    @State private var selected: Int?

    /// Whether the days have the focus of the keyboard, which a click gives them.
    @FocusState private var hasFocus: Bool

    private var last: Int {
        data.days.count - 1
    }

    /// The selected day, if it is one of those of the chart.
    private var shown: Int? {
        selected.flatMap { data.days.indices.contains($0) ? $0 : nil }
    }

    var body: some View {
        GeometryReader { proxy in
            let width = max(0, proxy.size.width - UsdTrendMetrics.daysLeading)
            ZStack(alignment: .topLeading) {
                days(width: width)
                    .padding(.leading, UsdTrendMetrics.daysLeading)
                if let shown {
                    selection(of: shown, width: width)
                }
            }
        }
        .onChange(of: selected) { probe.selected(selected) }
        .onChange(of: mode) { selected = nil }
        .onChange(of: data) { selected = nil }
    }

    private func days(width: CGFloat) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    selected = day(atX: location.x, width: width)
                case .ended:
                    selected = nil
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        hasFocus = true
                        selected = day(atX: value.location.x, width: width)
                    }
                    .onEnded { value in
                        // No end of a hover follows a drag that leaves the days.
                        let size = CGSize(width: width, height: UsdTrendMetrics.plotHeight)
                        if !UsdTrendChart.keepsDay(afterDragEndingAt: value.location, in: size) {
                            selected = nil
                        }
                    }
            )
            .focusable(interactions: .edit)
            .focused($hasFocus)
            .focusEffectDisabled()
            .onKeyPress(.leftArrow) {
                step(-1)
                return .handled
            }
            .onKeyPress(.rightArrow) {
                step(1)
                return .handled
            }
            .onKeyPress(.escape) {
                guard selected != nil else { return .ignored }
                selected = nil
                return .handled
            }
            .onChange(of: hasFocus) {
                if !hasFocus {
                    selected = nil
                } else if selected == nil {
                    // A click that brings the focus has chosen its day already, which stays.
                    selected = last
                }
            }
            .accessibilityRepresentation {
                // A slider needs a range that is not empty, also for a chart of one day.
                Slider(
                    value: Binding(
                        get: { Double(shown ?? last) },
                        set: { selected = min(max(Int($0.rounded()), 0), last) }),
                    in: 0...Double(max(1, last)), step: 1)
            }
            .accessibilityLabel(UsdBalanceText.chartDayName)
            .accessibilityValue(data.spokenValue(at: shown ?? last, mode: mode))
    }

    /// The day nearest to `x` points from the first day, of days that take `width` points.
    private func day(atX x: CGFloat, width: CGFloat) -> Int {
        guard width > 0 else { return 0 }
        return min(max(Int((x / width * CGFloat(last)).rounded()), 0), last)
    }

    /// Moves the selection by `delta` days, or selects the last day where none is selected.
    private func step(_ delta: Int) {
        selected = shown.map { min(max($0 + delta, 0), last) } ?? last
    }

    /// The line over the selected day, the dot on the line of the plot and the box of the day, beside the day on the
    /// side that has more room and inside the card. VoiceOver reads the day from the element of the days.
    private func selection(of index: Int, width: CGFloat) -> some View {
        // The mark of the day is where the plot draws it, also for a chart of one day.
        let x = data.days[index].ratePoint.x
        let place = UsdTrendMetrics.daysLeading + x * width
        let beside =
            x <= 0.5
            ? x * width + UsdTrendMetrics.boxGap
            : x * width - UsdTrendMetrics.boxGap - UsdTrendMetrics.boxWidth
        let leading = min(max(beside, 0), max(0, width - UsdTrendMetrics.boxWidth))
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(Palette.text4)
                .frame(width: 1, height: UsdTrendMetrics.plotHeight - 12)
                .offset(x: place - 0.5, y: 8)
            if let point = data.point(at: index, mode: mode) {
                Circle()
                    .fill(Palette.accent)
                    .frame(width: UsdTrendMetrics.dotDiameter, height: UsdTrendMetrics.dotDiameter)
                    .background {
                        Circle()
                            .fill(Palette.bgCard)
                            .padding(-2)
                    }
                    .position(x: place, y: UsdTrendMetrics.scaleTop + point.y * UsdTrendMetrics.scaleHeight)
            }
            UsdTrendBox(bubble: data.bubble(at: index))
                .onGeometryChange(
                    for: CGRect.self, of: { $0.frame(in: .named(UsdTrendMetrics.space)) },
                    action: { probe.boxPlaced($0) }
                )
                .offset(x: UsdTrendMetrics.daysLeading + leading, y: UsdTrendMetrics.boxTop)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The box of a day: the day, its figures, the sentence of a day without dollars and what happened on it.
private struct UsdTrendBox: View {
    let bubble: UsdTrendBubble

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: bubble.title)
                .font(Typography.bodyBold)
            VStack(spacing: 4) {
                ForEach(bubble.rows, id: \.label) { row in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(verbatim: row.label)
                            .foregroundStyle(Palette.text2)
                        Spacer(minLength: 0)
                        Text(verbatim: row.value)
                            .font(row.tone == nil ? Typography.bodySemibold : Typography.bodyBold)
                            .foregroundStyle(row.tone?.cellColor ?? Palette.text)
                    }
                    .lineLimit(1)
                }
            }
            .monospacedDigit()
            if let nothing = bubble.nothing {
                Text(verbatim: nothing)
                    .font(Typography.callout)
                    .foregroundStyle(Palette.text3)
            }
            if !bubble.events.isEmpty {
                Hairline()
                VStack(spacing: 4) {
                    ForEach(bubble.events, id: \.self) { event in
                        HStack(spacing: 8) {
                            UsdTrendMark(isConversion: event.isConversion, diameter: 6)
                                .padding(2)
                            Text(verbatim: event.text)
                                .foregroundStyle(Palette.text2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(verbatim: event.amount)
                                .font(Typography.calloutSemibold)
                                .fixedSize()
                        }
                    }
                }
                .font(Typography.callout)
                .monospacedDigit()
            }
        }
        .frame(width: UsdTrendMetrics.boxWidth - 2 * UsdTrendMetrics.boxPadding, alignment: .leading)
        .popPanel()
    }
}

/// The labels under the plot: the first day from its place on, the months around theirs and today up to its place,
/// leaving out the months the row has no room for. VoiceOver does not read them, as the sentence of the chart says the
/// days.
private struct UsdTrendMonths: View {
    let months: [UsdTrendMonthLabel]

    var body: some View {
        GeometryReader { proxy in
            let shown = UsdTrendMonthLabel.fitting(months, in: proxy.size.width, width: Self.width(of:))
            ZStack(alignment: .topLeading) {
                ForEach(shown, id: \.self) { month in
                    Text(verbatim: month.text)
                        .font(month.kind == .today ? Typography.callout.bold() : Typography.callout.weight(.medium))
                        .foregroundStyle(month.kind == .today ? Palette.accentText : Palette.text2)
                        .fixedSize()
                        .alignmentGuide(.leading) { size in
                            size.width * month.kind.anchor - month.x * proxy.size.width
                        }
                }
            }
        }
        .frame(height: UsdTrendMetrics.monthsHeight)
        .padding(.leading, UsdTrendMetrics.daysLeading)
        .accessibilityHidden(true)
    }

    /// The width of `text` in the callout font of the labels, in its medium weight.
    private static func width(of text: String) -> CGFloat {
        let size = NSFont.preferredFont(forTextStyle: .callout).pointSize
        return (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: .medium)]).width
    }
}
