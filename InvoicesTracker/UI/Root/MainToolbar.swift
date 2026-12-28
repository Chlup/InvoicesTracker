import SwiftUI

/// The toolbar of the window, the same on every screen but for the year menu and the rate capsule of Zůstatek v USD
/// and Hodiny, which follow the year chosen there: the back arrow while the invoice editor is shown, the year menu,
/// the rate capsule with how the year converts its income in other currencies (`RateCapsule`), and Nová faktura, which
/// is in the accent of the design (`Palette.accent`) whatever accent the system has. The toolbar itself stays native.
///
/// There is no control for the day the screens report as of. The current year is reported through the last day of the
/// current month automatically (`AsOfState`), and the year menu is the only choice: a year that is over is shown as a
/// whole, and the current year returns to the automatic day. Zůstatek v USD and Hodiny choose a year of their own in
/// the same place, which leaves the year of the app alone.
struct MainToolbar: ToolbarContent {
    let model: AppModel

    var body: some ToolbarContent {
        if model.showsEditorBackArrow {
            ToolbarItem(placement: .navigation) {
                Button {
                    model.leaveEditor()
                } label: {
                    Label("Zpět na faktury", systemImage: "chevron.left")
                }
                .help("Zpět na faktury")
            }
        }
        if model.screen == .usdBalance {
            if !model.usdBalanceModel.years.isEmpty {
                ToolbarItemGroup(placement: .primaryAction) {
                    usdYearMenu
                }
            }
        } else if model.screen == .hours {
            ToolbarItemGroup(placement: .primaryAction) {
                yearMenu(model.hoursModel.years, selection: hoursYearSelection)
            }
        } else {
            ToolbarItemGroup(placement: .primaryAction) {
                yearMenu(model.years, selection: yearSelection)
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            RateCapsule(model: model)
            Button {
                model.editorRequest = .chooser
            } label: {
                Label("Nová faktura", systemImage: "plus")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.borderedProminent)
            .tint(Palette.accent)
        }
    }

    // MARK: The year

    /// "2026 ⌄": `years`, newest first, with a check mark at the one of `selection`.
    private func yearMenu(_ years: [Int], selection: Binding<Int>) -> some View {
        Menu {
            Picker("Rok", selection: selection) {
                ForEach(years, id: \.self) { year in
                    Text(verbatim: String(year))
                        .tag(year)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Text(verbatim: String(selection.wrappedValue))
                .fontWeight(.semibold)
        }
        .accessibilityLabel("Rok \(String(selection.wrappedValue))")
    }

    private var yearSelection: Binding<Int> {
        Binding(get: { model.asOf.year }, set: { model.selectYear($0) })
    }

    /// The year of the month of Hodiny, the screen's own choice.
    private var hoursYearSelection: Binding<Int> {
        Binding(get: { model.hoursModel.month.year }, set: { model.hoursModel.selectYear($0) })
    }

    /// The year of Zůstatek v USD in the place of the year menu: "Vše" and the years in which dollars came, newest
    /// first. It is the screen's own choice and leaves the year of the app alone.
    private var usdYearMenu: some View {
        let selected = model.usdBalanceModel.selectedYear
        return Menu {
            Picker("Rok", selection: usdYearSelection) {
                Text(verbatim: UsdBalanceText.allYears)
                    .tag(Int?.none)
                ForEach(model.usdBalanceModel.years, id: \.self) { year in
                    Text(verbatim: String(year))
                        .tag(Int?.some(year))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Text(verbatim: selected.map { String($0) } ?? UsdBalanceText.allYears)
                .fontWeight(.semibold)
        }
        .accessibilityLabel(UsdBalanceText.yearMenuName(selected))
    }

    private var usdYearSelection: Binding<Int?> {
        Binding(get: { model.usdBalanceModel.selectedYear }, set: { model.usdBalanceModel.selectedYear = $0 })
    }
}
