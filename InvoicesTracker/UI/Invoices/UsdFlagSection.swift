import SwiftUI

/// The sizes of the section "Zůstává v USD" that the shared parts do not set themselves, in points.
private nonisolated enum UsdFlagMetrics {
    /// The height of the bar of how much of the payment stays in dollars, and the space under it.
    static let barHeight: CGFloat = 6
    static let barGap: CGFloat = 2

    /// The space between the rows of the panel of the conversions.
    static let rowGap: CGFloat = 6
}

/// "Zůstává v USD" in the detail of an invoice whose money can be held in dollars: the box that says whether it is
/// kept, with the dollars left beside it; after a conversion, the panel with a bar of what stays and what was
/// converted; today's value against the value when the money came; a line on what the box does; and the way to Zůstatek
/// v USD.
///
/// The box shows what is stored and only asks for the change: it moves once the detail says so. The texts are the
/// builder's (`UsdFlagBuilder`). VoiceOver reads the section as a group under its name, and does not read the bar,
/// whose figures are written beside it.
struct UsdFlagSection: View {
    let usd: UsdFlagDetail

    /// The box was pressed, with what it should be now.
    let setKept: (Bool) -> Void

    /// "Otevřít Zůstatek v USD".
    let showBalance: () -> Void

    var body: some View {
        DetailSection(label: "Zůstává v USD") {
            box
            if let converted = usd.converted {
                panel(converted)
            }
            if let difference = usd.difference {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(verbatim: difference.label)
                        .font(Typography.body)
                        .foregroundStyle(Palette.text2)
                    Spacer(minLength: 0)
                    Text(verbatim: difference.value)
                        .font(Typography.bodySemibold)
                        .foregroundStyle(difference.tone.cellColor)
                        .monospacedDigit()
                        .fixedSize()
                }
                .accessibilityElement(children: .combine)
            }
            if let hint = usd.hint {
                Text(verbatim: hint)
                    .font(Typography.callout)
                    .foregroundStyle(Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Otevřít Zůstatek v USD", action: showBalance)
                .calloutLink()
        }
    }

    /// The checkbox with its name, and the dollars of the invoice in the balance at the trailing end.
    private var box: some View {
        HStack(spacing: 8) {
            Toggle(isOn: Binding(get: { usd.isChecked }, set: { setKept($0) })) {
                Text("Zůstává v USD")
                    .font(Typography.bodySemibold)
                    .foregroundStyle(usd.isEnabled ? Palette.text : Palette.text3)
            }
            .toggleStyle(.checkbox)
            .disabled(!usd.isEnabled)
            Spacer(minLength: 0)
            if let left = usd.left {
                Text(verbatim: left)
                    .font(Typography.bodyBold)
                    .foregroundStyle(Palette.text)
                    .monospacedDigit()
                    .fixedSize()
            }
        }
    }

    /// The bar of the share that stays in dollars, the total converted and, when there are more conversions, each one
    /// with its day.
    private func panel(_ converted: UsdFlagDetail.Converted) -> some View {
        VStack(spacing: UsdFlagMetrics.rowGap) {
            bar(converted.leftShare)
            row(converted.heading, converted.total)
                .font(Typography.bodySemibold)
                .foregroundStyle(Palette.text)
            ForEach(converted.rows) { conversion in
                row(conversion.date, conversion.amount)
                    .font(Typography.callout)
                    .foregroundStyle(Palette.text2)
            }
        }
        .monospacedDigit()
        .insetPanel(horizontal: 12, vertical: 10)
    }

    /// A bar filled from the leading end with `share`, a number from 0 to 1: how much of the payment stays in dollars.
    private func bar(_ share: Double) -> some View {
        Capsule()
            .fill(Palette.sepStrong)
            .overlay(alignment: .leading) {
                GeometryReader { room in
                    Capsule()
                        .fill(Palette.accent)
                        .frame(width: room.size.width * share)
                }
            }
            .clipShape(Capsule())
            .frame(height: UsdFlagMetrics.barHeight)
            .padding(.bottom, UsdFlagMetrics.barGap)
            .accessibilityHidden(true)
    }

    /// A row of the panel: `name` and, at the trailing end, `value`, read as one.
    private func row(_ name: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Text(verbatim: name)
            Spacer(minLength: 0)
            Text(verbatim: value)
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
    }
}
