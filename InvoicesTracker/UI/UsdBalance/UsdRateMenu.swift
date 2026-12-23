import SwiftUI

/// The menu of the rate capsule while Zůstatek v USD shows all years, in a popover under it: the heading, a row for
/// each listed year with its uniform rate and the switch Denní | Jednotný, and the note under them
/// (`UsdRateMenuModel`).
///
/// The menu stays open after a switch and shows the new state. The uniform side of a year without its uniform rate is
/// off, with the reason as its help. While a choice is being stored every switch waits, and one that could not be saved
/// is said under the rows.
struct UsdRateMenu: View {
    /// The width of the menu, in points.
    private static var width: CGFloat {
        360
    }

    @State private var menu: UsdRateMenuModel

    init(app: AppModel) {
        _menu = State(initialValue: UsdRateMenuModel(app: app))
    }

    var body: some View {
        let content = menu.content
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: content.heading)
                .font(Typography.calloutSemibold)
                .foregroundStyle(Palette.text2)
                .padding(EdgeInsets(top: 6, leading: 10, bottom: 4, trailing: 10))
            ForEach(content.rows) { row in
                rowView(row)
            }
            if let failure = menu.failure {
                SettingsFailureLine(text: failure)
                    .font(Typography.callout)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
            }
            Hairline()
                .padding(.top, 4)
            Text(verbatim: content.note)
                .font(Typography.callout)
                .foregroundStyle(Palette.text2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(EdgeInsets(top: 8, leading: 10, bottom: 4, trailing: 10))
        }
        .padding(6)
        .frame(width: Self.width, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Přepočet cizích měn")
    }

    /// The row of a year: the year over its uniform rate, and its switch. VoiceOver reads it as a group.
    private func rowView(_ row: UsdRateMenuRow) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: String(row.year))
                    .font(Typography.bodySemibold)
                    .foregroundStyle(Palette.text)
                Text(verbatim: row.detail)
                    .font(Typography.callout)
                    .monospacedDigit()
                    .foregroundStyle(Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            SegmentedControl(
                "Kurz roku \(row.year)", selection: selection(of: row),
                segments: [(IncomeFXMethod.cnbDaily, "Denní"), (IncomeFXMethod.uniform, "Jednotný")],
                disabled: row.canChooseUniform ? [] : [.uniform], help: [.uniform: "Jednotný kurz zatím není"]
            )
            .fixedSize()
            .disabled(menu.isChoosing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Přepočet v roce \(String(row.year))")
    }

    /// The side of the switch of `row` that is on; choosing a side chooses it for the year.
    private func selection(of row: UsdRateMenuRow) -> Binding<IncomeFXMethod> {
        Binding(
            get: { row.isUniform ? .uniform : .cnbDaily },
            set: { method in
                Task {
                    await menu.choose(method, year: row.year)
                }
            }
        )
    }
}
