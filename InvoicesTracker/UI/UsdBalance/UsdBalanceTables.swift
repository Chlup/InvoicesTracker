import SwiftUI

/// The widths of the columns of the two tables of Zůstatek v USD, in points: the least width of each and its share of
/// the room beyond them (`TableColumnSharing`). They are those of the two grids of the prototype but for three, as at
/// the smallest window the prototype's columns cut "9 000,00 USD" short after the "z 10 000,00 ·" before it: the
/// dollar columns are 196 wide in place of 172 for the invoices and 160 for the conversions, and Odběratel gives up
/// room for that, 96 in place of 110.
nonisolated enum UsdTableColumns {
    /// The space between two columns.
    static let gap: CGFloat = 10

    /// The least widths and the shares of the columns of the table of the invoices: Číslo, Odběratel, Zaplaceno, the
    /// dollars left, the rate, and the three values in crowns. The dollars have room for a part and the whole it is of,
    /// each in the tens of thousands, so the name of the client is the one that gives way.
    static let invoices: [(minimum: CGFloat, fraction: CGFloat?)] = [
        (76, nil), (96, 1.4), (84, nil), (196, 1.5), (100, nil), (96, 1), (88, 1), (80, 0.9),
    ]

    /// The same for the table of the conversions: Datum, the dollars converted, the rate, the two values, the
    /// difference, the invoices and the link that removes the conversion.
    static let conversions: [(minimum: CGFloat, fraction: CGFloat?)] = [
        (84, nil), (196, 1.3), (70, nil), (88, 0.9), (96, 0.9), (76, 0.7), (140, 1.6), (60, nil),
    ]

    /// The extra space before the invoices of a conversion, which follow a figure aligned to the right.
    static let fromInset: CGFloat = 12

    /// The least width of a table of `columns`, with its gaps and margins. A narrower card scrolls the table sideways.
    static func minimumWidth(of columns: [(minimum: CGFloat, fraction: CGFloat?)]) -> CGFloat {
        columns.map(\.minimum).reduce(0, +) + room(around: columns.count)
    }

    /// The widths of `columns` in a table `width` points wide.
    static func widths(of columns: [(minimum: CGFloat, fraction: CGFloat?)], inTableOf width: CGFloat) -> [CGFloat] {
        TableColumnSharing.widths(
            minimums: columns.map(\.minimum), fractions: columns.map(\.fraction),
            room: width - room(around: columns.count))
    }

    /// The room that `count` columns leave to the gaps between them and the margins at the sides.
    private static func room(around count: Int) -> CGFloat {
        CGFloat(count - 1) * gap + 2 * DataTableMetrics.margin
    }
}

/// The table of the invoices with dollars left, the oldest payment first, which is the order they are converted in. A
/// row is a button that shows the invoice in Faktury; VoiceOver reads it with the label the builder gives it, so it
/// does not read the names of the columns.
struct UsdInvoiceTable: View {
    let data: UsdBalanceData

    /// A row was clicked, or pressed with VoiceOver.
    let open: (UsdBalanceData.InvoiceRow) -> Void

    var body: some View {
        UsdTableCard(name: UsdBalanceText.invoicesName, columns: UsdTableColumns.invoices) {
            TableSummaryRow(
                count: data.invoicesTitle, category: "", label: UsdBalanceText.invoicesSummaryName
            ) {
                Text(verbatim: UsdBalanceText.invoicesHint)
                    .font(Typography.callout)
                    .foregroundStyle(Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } rows: { widths in
            HStack(spacing: UsdTableColumns.gap) {
                ForEach(Array(data.invoiceColumns.enumerated()), id: \.offset) { index, title in
                    Text(verbatim: title)
                        .tableHeaderStyle()
                        .frame(width: widths[index], alignment: index < 3 ? .leading : .trailing)
                }
            }
            .padding(.horizontal, DataTableMetrics.margin)
            .accessibilityHidden(true)
            ForEach(data.invoices) { row in
                Button {
                    open(row)
                } label: {
                    cells(of: row, widths: widths)
                }
                .buttonStyle(TableRowButtonStyle())
                .accessibilityLabel(Text(verbatim: row.accessibilityLabel))
            }
        }
    }

    private func cells(of row: UsdBalanceData.InvoiceRow, widths: [CGFloat]) -> some View {
        HStack(spacing: UsdTableColumns.gap) {
            UsdCell(row.number, font: Typography.bodySemibold, width: widths[0], alignment: .leading)
            UsdCell(row.clientName, width: widths[1], alignment: .leading)
            UsdCell(row.paidOn, width: widths[2], alignment: .leading)
            UsdPartCell(partOf: row.partOf, amount: row.left, width: widths[3])
            UsdCell(row.rate, color: Palette.text2, width: widths[4])
            UsdCell(row.base, width: widths[5])
            UsdCell(row.today, width: widths[6])
            UsdCell(row.difference, font: Typography.bodySemibold, color: row.tone.cellColor, width: widths[7])
        }
        .usdTableRow()
    }
}

/// The table of the conversions to crowns, the newest first, with what they were worth in all above it. With a year
/// selected a row shows only what the conversion took from the payments of that year. "Odebrat…" at the end of a row
/// removes the whole conversion.
struct UsdConversionTable: View {
    let data: UsdBalanceData

    /// "Odebrat…" of a row was pressed.
    let remove: (UsdBalanceData.ConversionRow) -> Void

    var body: some View {
        UsdTableCard(name: UsdBalanceText.conversionsName, columns: UsdTableColumns.conversions) {
            TableSummaryRow(
                count: data.conversionsTitle, category: "", label: UsdBalanceText.conversionsSummaryName
            ) {
                SummaryFigure(label: UsdBalanceText.conversionTotalLabel, value: data.conversionTotal)
                SummaryFigure(
                    label: UsdBalanceText.conversionDifferenceLabel, value: data.conversionDifference,
                    valueColor: data.conversionDifferenceTone.cellColor)
            }
        } rows: { widths in
            HStack(spacing: UsdTableColumns.gap) {
                ForEach(Array(data.conversionColumns.enumerated()), id: \.offset) { index, title in
                    let isLast = index == data.conversionColumns.count - 1
                    Text(verbatim: title)
                        .tableHeaderStyle()
                        .padding(.leading, isLast ? UsdTableColumns.fromInset : 0)
                        .frame(width: widths[index], alignment: index == 0 || isLast ? .leading : .trailing)
                }
                Color.clear
                    .frame(width: widths[data.conversionColumns.count], height: 1)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, DataTableMetrics.margin)
            ForEach(data.conversions) { row in
                HStack(spacing: UsdTableColumns.gap) {
                    // The texts are read together, and the button on its own.
                    cells(of: row, widths: widths)
                        .accessibilityElement(children: .combine)
                    Button(UsdBalanceText.removeButton) {
                        remove(row)
                    }
                    .calloutLink(.destructive, isLink: false)
                    .accessibilityLabel(Text(verbatim: row.removeAccessibilityLabel))
                    .frame(width: widths[widths.count - 1], alignment: .trailing)
                }
                .usdTableRow()
            }
        }
    }

    private func cells(of row: UsdBalanceData.ConversionRow, widths: [CGFloat]) -> some View {
        HStack(spacing: UsdTableColumns.gap) {
            UsdCell(row.date, width: widths[0], alignment: .leading)
            UsdPartCell(partOf: row.partOf, amount: row.amount, width: widths[1])
            UsdCell(row.rate, color: Palette.text2, width: widths[2])
            UsdCell(row.value, width: widths[3])
            UsdCell(row.base, width: widths[4])
            UsdCell(row.difference, font: Typography.bodySemibold, color: row.tone.cellColor, width: widths[5])
            Text(verbatim: row.from)
                .font(Typography.body)
                .foregroundStyle(Palette.text2)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(row.from)
                .padding(.leading, UsdTableColumns.fromInset)
                .frame(width: widths[6], alignment: .leading)
        }
    }
}

/// A table of Zůstatek v USD in a card of its own: its summary row, and under it the names of the columns and the rows,
/// which are as wide as the card or as the least width of the table, whichever is more, and scroll sideways. VoiceOver
/// reads the card as a group under `name`.
private struct UsdTableCard<Summary: View, Rows: View>: View {
    let name: String
    let columns: [(minimum: CGFloat, fraction: CGFloat?)]
    @ViewBuilder let summary: Summary

    /// The names of the columns and the rows, in columns of the widths given.
    @ViewBuilder let rows: ([CGFloat]) -> Rows

    /// The width of the card.
    @State private var visibleWidth: CGFloat = 0

    var body: some View {
        let width = max(visibleWidth, UsdTableColumns.minimumWidth(of: columns))
        VStack(spacing: 0) {
            summary
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    rows(UsdTableColumns.widths(of: columns, inTableOf: width))
                }
                .frame(width: width, alignment: .leading)
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { width in
                visibleWidth = width
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: DesignMetrics.cardRadius))
        .card()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }
}

/// A cell with one line of text with digits of one width, aligned to the right unless told otherwise.
private struct UsdCell: View {
    let text: String
    let font: Font
    let color: Color
    let width: CGFloat
    let alignment: Alignment

    init(
        _ text: String, font: Font = Typography.body, color: Color = Palette.text, width: CGFloat,
        alignment: Alignment = .trailing
    ) {
        self.text = text
        self.font = font
        self.color = color
        self.width = width
        self.alignment = alignment
    }

    var body: some View {
        Text(verbatim: text)
            .font(font)
            .foregroundStyle(color)
            .monospacedDigit()
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(width: width, alignment: alignment)
    }
}

/// An amount of dollars in semibold text, with the whole it is a part of before it in small grey text where it is only
/// a part.
private struct UsdPartCell: View {
    let partOf: String?
    let amount: String
    let width: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let partOf {
                Text(verbatim: partOf)
                    .font(Typography.callout)
                    .foregroundStyle(Palette.text3)
            }
            Text(verbatim: amount)
                .font(Typography.bodySemibold)
                .foregroundStyle(Palette.text)
                .layoutPriority(1)
        }
        .monospacedDigit()
        .lineLimit(1)
        .frame(width: width, alignment: .trailing)
    }
}

private extension View {
    /// The look of a row of a table of Zůstatek v USD: its margins and height, under a hairline.
    func usdTableRow() -> some View {
        padding(.horizontal, DataTableMetrics.margin)
            .frame(height: DataTableMetrics.rowHeight)
            .overlay(alignment: .top) {
                Hairline()
            }
            .contentShape(Rectangle())
    }
}
