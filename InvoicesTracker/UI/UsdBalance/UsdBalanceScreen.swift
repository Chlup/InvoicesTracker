import SwiftUI

/// The sizes of the page of Zůstatek v USD that its parts do not set themselves, in points.
private nonisolated enum UsdBalanceScreenMetrics {
    /// The widest the text of the card of the empty state is set: 60 em of its 13-point type.
    static let emptyTextWidth: CGFloat = 780

    /// The space above the line that says the screen could not be loaded, as the other screens set it.
    static let failureTop: CGFloat = 40
}

/// Zůstatek v USD: the dollars kept from paid invoices and whether the exchange rate still plays in their favour. From
/// the top: the result card (`UsdBalanceResultCard`), the chart of the development of the rate (`UsdTrendChart`), the
/// table of the invoices with dollars left and the table of the conversions to crowns (`UsdBalanceTables.swift`), and
/// the note on what the figures mean. A selection with no dollars and no conversion shows only the card that says
/// where to mark them, with a way to Faktury. The title and the line under it are the shell's, and so is the menu of
/// the screen's year in the toolbar. The texts are the builder's (`UsdBalanceBuilder`); a load that fails shows its
/// line in place of the page.
///
/// The model is the app's (`AppModel.usdBalanceModel`), so that the chosen year stays while other screens are shown.
/// The button of the result card opens the sheet that records a conversion (`UsdConversionSheet`), and "Odebrat…" of a
/// conversion asks the window for the dialog that removes it.
///
/// The screen has it load when it appears, when the model is replaced and whenever the screens load again
/// (`AppModel.reloadKey`). A click on the row of an invoice shows it in Faktury, in the year it was issued.
struct UsdBalanceScreen: View {
    let app: AppModel

    /// The sheet that records a conversion, while it is open. It goes with the screen.
    @State private var converting: UsdConversionSheetModel?

    var body: some View {
        let model = app.usdBalanceModel
        ScrollView {
            VStack(alignment: .leading, spacing: DesignMetrics.cardSpacing) {
                content(of: model)
            }
            .pagePadding()
        }
        .task(id: LoadKey(model: ObjectIdentifier(model), data: app.reloadKey)) {
            await model.load()
        }
        // The sheet and the dialog are of the data of one model.
        .onChange(of: ObjectIdentifier(model)) {
            converting = nil
        }
        .onDisappear {
            app.usdConversionRemoval = nil
        }
        .sheet(item: $converting) { sheet in
            UsdConversionSheet(
                model: sheet, timeZone: app.dependencies.timeZone(), today: app.today,
                cancel: { converting = nil },
                saved: { converting = nil }
            )
            .sheetChrome()
        }
    }

    /// Asks the window for the dialog that removes the conversion of `row`.
    private func askToRemove(_ row: UsdBalanceData.ConversionRow) {
        let model = app.usdBalanceModel
        guard let summary = model.removalSummary(of: row.id) else { return }
        app.usdConversionRemoval = UsdConversionRemovalRequest(
            summary: summary, remove: { await model.remove(summary.conversionID) })
    }

    /// The page of the data `model` shows, or the line that says it could not be loaded.
    @ViewBuilder
    private func content(of model: UsdBalanceModel) -> some View {
        if let data = model.data {
            switch data.state {
            case .empty(let title, let text):
                emptyCard(title: title, text: text)
            case .content:
                UsdBalanceResultCard(data: data) {
                    converting = app.usdBalanceModel.conversionSheet()
                }
                if let chart = data.chart {
                    @Bindable var model = model
                    UsdTrendChart(data: chart, mode: $model.chartMode)
                        // The box of a day can reach over the table under the card.
                        .zIndex(1)
                }
                if !data.invoices.isEmpty {
                    UsdInvoiceTable(data: data) { row in
                        app.openInvoice(row.id, year: row.issueYear)
                    }
                }
                if !data.conversions.isEmpty {
                    UsdConversionTable(data: data, remove: askToRemove)
                }
                Note(.info, text: data.note)
            }
        } else if let errorText = model.errorText {
            Text(verbatim: errorText)
                .font(Typography.body)
                .foregroundStyle(Palette.text2)
                .frame(maxWidth: .infinity)
                .padding(.top, UsdBalanceScreenMetrics.failureTop)
        }
    }

    /// The card of a selection with nothing to show, which says where to mark the dollars.
    private func emptyCard(title: String, text: String) -> some View {
        Card(label: UsdBalanceText.emptyName) {
            VStack(alignment: .leading, spacing: 4) {
                CardTitle(text: title)
                Text(verbatim: text)
                    .font(Typography.body)
                    .foregroundStyle(Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: UsdBalanceScreenMetrics.emptyTextWidth, alignment: .leading)
            }
            Button(UsdBalanceText.openInvoicesButton) {
                app.screen = .invoices
            }
            .buttonStyle(CapsuleButtonStyle(.secondary))
        }
    }

    /// What the screen loads again for: another model, or the screens loading again.
    private nonisolated struct LoadKey: Equatable {
        var model: ObjectIdentifier
        var data: ReloadKey
    }
}
