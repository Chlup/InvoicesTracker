import SwiftUI

/// The sizes of the list of deviations that the shared parts do not set themselves, in points.
private nonisolated enum HoursDeviationMetrics {
    /// The space between the heading of the card and the rows.
    static let headingBottom: CGFloat = 10

    /// The space between the heading and the count.
    static let headingGap: CGFloat = 12

    /// The space under the text of a list with no rows.
    static let emptyBottom: CGFloat = 18

    /// The height of a row.
    static let rowHeight: CGFloat = 40

    /// The width of the column of the days.
    static let dayWidth: CGFloat = 84

    /// The space between the columns of a row.
    static let columnGap: CGFloat = 8
}

/// The days of the month with a deviation, as a card: the heading with their count, and under it a row for each day,
/// from edge to edge under hairlines, with the day, its kind and its hours. The row of the open day is tinted with the
/// accent. A click hands the day to `select`. A month without deviations says so in place of the rows.
///
/// VoiceOver reads the card as a group and each row as a button that is selected while its day is open.
struct HoursDeviationList: View {
    let data: HoursData.Deviations
    let select: (CivilDate) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading
                .padding(.horizontal, DesignMetrics.cardPadding)
                .padding(.top, DesignMetrics.cardPadding)
                .padding(.bottom, HoursDeviationMetrics.headingBottom)
            if let emptyText = data.emptyText {
                Text(verbatim: emptyText)
                    .font(Typography.body)
                    .foregroundStyle(Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, DesignMetrics.cardPadding)
                    .padding(.bottom, HoursDeviationMetrics.emptyBottom)
            }
            ForEach(data.rows) { row in
                button(row)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipShape(RoundedRectangle(cornerRadius: DesignMetrics.cardRadius))
        .card()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(HoursText.deviationList)
    }

    private var heading: some View {
        HStack(alignment: .firstTextBaseline, spacing: HoursDeviationMetrics.headingGap) {
            CardTitle(text: HoursText.deviationList)
            Spacer(minLength: 0)
            if let count = data.count {
                Text(verbatim: count)
                    .font(Typography.callout)
                    .foregroundStyle(Palette.text2)
                    .monospacedDigit()
                    .fixedSize()
            }
        }
    }

    private func button(_ row: HoursData.DeviationRow) -> some View {
        Button {
            select(row.day)
        } label: {
            HStack(spacing: HoursDeviationMetrics.columnGap) {
                Text(verbatim: row.dayText)
                    .font(Typography.bodySemibold)
                    .foregroundStyle(Palette.text)
                    .frame(width: HoursDeviationMetrics.dayWidth, alignment: .leading)
                Text(verbatim: row.kind)
                    .font(Typography.body)
                    .foregroundStyle(Palette.text2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: row.hoursText)
                    .font(Typography.bodySemibold)
                    .foregroundStyle(row.isOvertime ? Palette.greenText : Palette.orangeText)
            }
            .lineLimit(1)
            .monospacedDigit()
            .padding(.horizontal, DesignMetrics.cardPadding)
            .frame(height: HoursDeviationMetrics.rowHeight)
            .background(row.isSelected ? Palette.accentTint : Color.clear)
            .overlay(alignment: .top) { Hairline() }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(row.isSelected ? .isSelected : [])
    }
}
