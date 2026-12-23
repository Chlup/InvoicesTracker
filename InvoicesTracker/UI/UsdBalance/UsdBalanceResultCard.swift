import SwiftUI

/// The sizes of the result card of Zůstatek v USD that the shared parts do not set themselves, in points.
private nonisolated enum UsdResultMetrics {
    /// The widest the sentence under the key figure is set: 34 em of its 13-point type.
    static let sentenceWidth: CGFloat = 442

    /// The space between the heading of the comparison and its rows.
    static let comparisonGap: CGFloat = 6
}

extension UsdRateTone {
    /// The colour of a figure in the calculation of the comparison: green for a better rate, the orange of attention
    /// for a worse one, and the colour of text, which is nil, for the same.
    var billValueTone: BillValueTone? {
        switch self {
        case .better: .positive
        case .worse: .attention
        case .same: nil
        }
    }

    /// The colour of the text of a cell of the tables.
    var cellColor: Color {
        billValueTone?.color ?? Palette.text
    }
}

/// The card that opens Zůstatek v USD: the dollars held as the key figure with the sentence on which invoices they are
/// from, and beside it, or under it where the card is narrow, the calculation of today's value against the value when
/// the money came, with the pill that says which way the rate has moved. Where a rate it needs is missing, a line says
/// so in its place, and with no dollars held there is neither.
///
/// While there are dollars to convert, in any year, the button that records a conversion stands under the sentence.
///
/// VoiceOver reads the card as a group and the comparison as a group under its heading in it.
struct UsdBalanceResultCard: View {
    let data: UsdBalanceData

    /// "Zapsat směnu na Kč…" was pressed.
    let convert: () -> Void

    var body: some View {
        ResultCard(label: UsdBalanceText.resultName) {
            KeyFigureView(
                KeyFigureData(eyebrow: data.figureLabel, figure: data.figure, sentence: data.sentence),
                sentenceMaximumWidth: UsdResultMetrics.sentenceWidth)
            if data.canConvert {
                Button(UsdBalanceText.convertButton, action: convert)
                    .buttonStyle(CapsuleButtonStyle(.primary))
            }
        } trailing: {
            if let comparison = data.comparison {
                comparisonView(comparison)
            } else if let unavailable = data.comparisonUnavailable {
                Text(verbatim: unavailable)
                    .font(Typography.body)
                    .foregroundStyle(Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func comparisonView(_ comparison: UsdBalanceData.Comparison) -> some View {
        VStack(alignment: .leading, spacing: UsdResultMetrics.comparisonGap) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DesignMetrics.innerSpacing) {
                    heading(comparison)
                    Spacer(minLength: DesignMetrics.innerSpacing)
                    pill(comparison)
                }
                VStack(alignment: .leading, spacing: UsdResultMetrics.comparisonGap) {
                    heading(comparison)
                    pill(comparison)
                }
            }
            BillRows(rows: rows(of: comparison))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(comparison.heading)
    }

    private func heading(_ comparison: UsdBalanceData.Comparison) -> some View {
        Text(verbatim: comparison.heading)
            .font(Typography.bodySemibold)
            .foregroundStyle(Palette.text)
    }

    private func pill(_ comparison: UsdBalanceData.Comparison) -> some View {
        Pill(comparison.pill, tone: comparison.pillTone)
    }

    /// The two values, the second taken from the first, and the difference they lead to.
    private func rows(of comparison: UsdBalanceData.Comparison) -> [BillRow] {
        var rows = comparison.rows.map { line in
            BillRow(
                label: line.label, value: line.value, note: line.note,
                sign: BillSign(rawValue: line.sign) ?? .blank, valueStyle: .semibold)
        }
        rows.append(
            BillRow(
                label: comparison.differenceLabel, value: comparison.difference, note: comparison.note,
                sign: .equals, style: .total, share: comparison.percent.isEmpty ? nil : comparison.percent,
                valueTone: comparison.tone.billValueTone))
        return rows
    }
}
