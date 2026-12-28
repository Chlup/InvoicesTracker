import SwiftUI

/// The sizes of the calendar of Hodiny that the shared parts do not set themselves, in points.
private nonisolated enum MonthCalendarMetrics {
    /// The days of a week.
    static let daysInWeek = 7

    /// The space between two cells, across and down.
    static let gap: CGFloat = 6

    /// The height of the cell of a day.
    static let cellHeight: CGFloat = 68

    /// The space between the heading of the card and the days.
    static let headingGap: CGFloat = 14

    /// The space over, beside and under the content of a cell. Beside it is narrow, as the hours and the deviation of a
    /// day stand on one line also where the calendar is at its narrowest.
    static let cellTop: CGFloat = 7
    static let cellSide: CGFloat = 7
    static let cellBottom: CGFloat = 8

    /// The least space between the two parts of a line of a cell.
    static let cellGap: CGFloat = 2

    /// The space beside and over the text of a deviation in its capsule.
    static let deviationSide: CGFloat = 5
    static let deviationTop: CGFloat = 1

    /// How far the text of a cell is scaled down before it is cut, where its line is narrower than it.
    static let minimumTextScale: CGFloat = 0.65

    /// The least height of the line of the hours, that of a pill.
    static let hoursLineHeight: CGFloat = 20

    /// The space under the names of the days of the week.
    static let weekdayBottom: CGFloat = 2

    /// The width of the line around the cell of the open day.
    static let selectedLine: CGFloat = 2
}

/// The calendar of a month: a card with the month as its title, the days of the week in seven columns of one width and
/// under them a cell for each day, the weeks starting on Monday. A cell says the day, whether it is today or a holiday,
/// the hours of the day and its deviation. A working day is raised off the card by a line around it, a day of a weekend
/// stands on the inset ground, and the open day is tinted and framed in the accent. A click hands the day to `select`.
///
/// VoiceOver reads the card as a group, and each day as one button that is selected while its detail is open.
struct MonthCalendar: View {
    let data: HoursData.Calendar
    let select: (CivilDate) -> Void

    var body: some View {
        Card(
            title: data.heading, subtitle: data.hint, spacing: MonthCalendarMetrics.headingGap,
            label: HoursText.calendarName
        ) {
            VStack(spacing: MonthCalendarMetrics.gap) {
                week(data.weekdays) { name in
                    Text(verbatim: name)
                        .font(Typography.calloutSemibold)
                        .foregroundStyle(Palette.text2)
                        .padding(.horizontal, MonthCalendarMetrics.cellSide)
                        .padding(.bottom, MonthCalendarMetrics.weekdayBottom)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(weeks.indices, id: \.self) { index in
                    week(weeks[index]) { cell in
                        if let cell {
                            DayButton(cell: cell) { select(cell.day) }
                        } else {
                            Color.clear
                                .frame(height: MonthCalendarMetrics.cellHeight)
                        }
                    }
                }
            }
        }
    }

    /// The days in weeks of seven places, with nil where a place has no day of the month.
    private var weeks: [[HoursData.DayCell?]] {
        var places = [HoursData.DayCell?](repeating: nil, count: data.leadingBlanks) + data.days.map { Optional($0) }
        let rest = places.count % MonthCalendarMetrics.daysInWeek
        if rest > 0 {
            places += [HoursData.DayCell?](repeating: nil, count: MonthCalendarMetrics.daysInWeek - rest)
        }
        return stride(from: 0, to: places.count, by: MonthCalendarMetrics.daysInWeek).map {
            Array(places[$0..<$0 + MonthCalendarMetrics.daysInWeek])
        }
    }

    /// A row of seven columns of one width, with `content` in each for the value of its place.
    private func week<Value, Content: View>(
        _ values: [Value], @ViewBuilder content: @escaping (Value) -> Content
    ) -> some View {
        HStack(spacing: MonthCalendarMetrics.gap) {
            ForEach(values.indices, id: \.self) { index in
                content(values[index])
                    .frame(minWidth: 0, maxWidth: .infinity)
            }
        }
    }
}

/// The cell of one day of the calendar, a button.
private struct DayButton: View {
    let cell: HoursData.DayCell
    let action: () -> Void

    var body: some View {
        if let help = cell.help {
            button.help(help)
        } else {
            button
        }
    }

    private var button: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: MonthCalendarMetrics.cellGap) {
                    Text(verbatim: cell.number)
                        .font(Typography.bodySemibold)
                        .foregroundStyle(cell.isWorkingDay ? Palette.text : Palette.text3)
                    Spacer(minLength: 0)
                    if let tag = cell.tag {
                        Text(verbatim: tag)
                            .font(cell.tagIsToday ? Typography.subheadlineSemibold : Typography.subheadline)
                            .foregroundStyle(cell.tagIsToday ? Palette.accentText : Palette.text3)
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: MonthCalendarMetrics.cellGap) {
                    Text(verbatim: cell.hours ?? "")
                        .font(cell.deviation == nil ? Typography.body : Typography.bodySemibold)
                        .foregroundStyle(cell.deviation == nil ? Palette.text3 : Palette.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let deviation = cell.deviation {
                        capsule(deviation)
                    }
                }
                .frame(minHeight: MonthCalendarMetrics.hoursLineHeight)
            }
            .lineLimit(1)
            .minimumScaleFactor(MonthCalendarMetrics.minimumTextScale)
            .monospacedDigit()
            .padding(.top, MonthCalendarMetrics.cellTop)
            .padding(.horizontal, MonthCalendarMetrics.cellSide)
            .padding(.bottom, MonthCalendarMetrics.cellBottom)
            .frame(maxWidth: .infinity)
            .frame(height: MonthCalendarMetrics.cellHeight)
            .background { ground }
            .contentShape([.interaction, .focusEffect], RoundedRectangle(cornerRadius: DesignMetrics.panelRadius))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(cell.accessibilityLabel)
        .accessibilityAddTraits(cell.isSelected ? .isSelected : [])
    }

    /// The deviation of the day in a capsule, narrower than a pill, in the colours of one: green for overtime and
    /// orange for hours not worked.
    private func capsule(_ deviation: HoursData.DayDeviation) -> some View {
        let tone = deviation.isOvertime ? PillTone.paid : PillTone.review
        return Text(verbatim: deviation.text)
            .font(Typography.subheadlineSemibold)
            .foregroundStyle(tone.foreground)
            .fixedSize()
            .padding(.horizontal, MonthCalendarMetrics.deviationSide)
            .padding(.vertical, MonthCalendarMetrics.deviationTop)
            .background(tone.background, in: Capsule())
    }

    /// What the cell stands on: the tint of the accent and its line while the day is open, otherwise the card with a
    /// line around a working day, and the inset ground for a day of a weekend.
    @ViewBuilder
    private var ground: some View {
        let shape = RoundedRectangle(cornerRadius: DesignMetrics.panelRadius)
        if cell.isSelected {
            shape.fill(Palette.accentTint)
            shape.strokeBorder(Palette.accent, lineWidth: MonthCalendarMetrics.selectedLine)
        } else if cell.isWorkingDay {
            shape.fill(Palette.bgCard)
            shape.strokeBorder(Palette.sep)
        } else {
            shape.fill(Palette.bgInset)
        }
    }
}
