import SwiftUI

/// The sizes of the menu of templates, in points.
private nonisolated enum HoursTemplateMenuMetrics {
    /// The space between the title and the chevron on the button.
    static let buttonSpacing: CGFloat = 8

    /// The width of the menu.
    static let menuWidth: CGFloat = 320

    /// The tallest the list of the entries grows before it scrolls.
    static let listMaximumHeight: CGFloat = 340

    /// The space around the content of the menu.
    static let menuPadding: CGFloat = 6

    /// The space between the entries of the menu.
    static let itemSpacing: CGFloat = 2

    /// The width of the column of the check mark of an entry.
    static let checkWidth: CGFloat = 16

    /// The space between the parts of an entry.
    static let itemColumnSpacing: CGFloat = 8

    /// The space between the two lines of an entry.
    static let itemLineSpacing: CGFloat = 1
}

/// The button of the template of Hodiny: a capsule raised off the card with the title of the chosen entry, cut short
/// where there is no room for it, and a chevron. A click opens the menu of the entries under it; a choice closes the
/// menu and is handed to `choose`. VoiceOver reads the button as "Šablona faktury: Software development".
struct HoursTemplateMenu: View {
    let picker: HoursData.Picker
    let choose: @MainActor (WorkPayOption.ID) -> Void

    /// Whether the menu is open.
    @State private var menuShown = false

    var body: some View {
        Button {
            menuShown = true
        } label: {
            HStack(spacing: HoursTemplateMenuMetrics.buttonSpacing) {
                Text(verbatim: picker.title)
                    .truncationMode(.tail)
                Image(systemName: "chevron.down")
                    .font(Typography.subheadlineSemibold)
                    .foregroundStyle(Palette.text2)
            }
        }
        .buttonStyle(CapsuleButtonStyle(.onWindow, size: .small))
        .accessibilityLabel(HoursText.templateButtonName(picker.title))
        .popover(isPresented: $menuShown, arrowEdge: .bottom) {
            HoursTemplateList(options: picker.options) { id in
                menuShown = false
                choose(id)
            }
        }
    }
}

/// The entries of the menu of templates, in a popover: each with a check mark at the chosen one, its name in semibold
/// and the client under it in callout. The list scrolls where it is taller than 340 points. VoiceOver reads the menu
/// as a group under "Šablona faktury".
private struct HoursTemplateList: View {
    let options: [HoursData.PayOption]
    let choose: @MainActor (WorkPayOption.ID) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HoursTemplateMenuMetrics.itemSpacing) {
                ForEach(options) { option in
                    HoursTemplateItem(option: option) {
                        choose(option.id)
                    }
                }
            }
        }
        // As tall as the entries, up to the most the list grows to.
        .frame(maxHeight: HoursTemplateMenuMetrics.listMaximumHeight)
        .fixedSize(horizontal: false, vertical: true)
        .padding(HoursTemplateMenuMetrics.menuPadding)
        .frame(width: HoursTemplateMenuMetrics.menuWidth, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(HoursText.templateLabel)
    }
}

/// An entry of the menu of templates. The pointer over it highlights it. VoiceOver reads its name, then its client,
/// and whether it is chosen.
private struct HoursTemplateItem: View {
    let option: HoursData.PayOption
    let choose: () -> Void

    /// Whether the pointer is over the entry.
    @State private var hovered = false

    var body: some View {
        Button(action: choose) {
            HStack(alignment: .firstTextBaseline, spacing: HoursTemplateMenuMetrics.itemColumnSpacing) {
                Image(systemName: "checkmark")
                    .font(Typography.calloutSemibold)
                    .opacity(option.isSelected ? 1 : 0)
                    .frame(width: HoursTemplateMenuMetrics.checkWidth)
                VStack(alignment: .leading, spacing: HoursTemplateMenuMetrics.itemLineSpacing) {
                    Text(verbatim: option.title)
                        .font(Typography.bodySemibold)
                    Text(verbatim: option.subtitle)
                        .font(Typography.callout)
                        .foregroundStyle(Palette.text2)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Palette.text)
            .padding(EdgeInsets(top: 7, leading: 6, bottom: 8, trailing: 10))
            .contentShape(Rectangle())
            .background(
                hovered ? Palette.fillStrong : Color.clear,
                in: RoundedRectangle(cornerRadius: DesignMetrics.controlRadius))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(option.title)
        .accessibilityValue(option.subtitle)
        .accessibilityAddTraits(option.isSelected ? .isSelected : [])
    }
}
