import SwiftUI

/// The sizes of the page of Hodiny that its parts do not set themselves, in points.
nonisolated enum HoursScreenMetrics {
    /// The space above the line that says the screen could not be loaded, as the other screens set it.
    static let failureTop: CGFloat = 40

    /// The space between the row of months and the link back to the current month.
    static let monthRowSpacing: CGFloat = 12

    /// The least width of the calendar beside which the detail of the day and the list of deviations stand: the least
    /// at which every line of a day fits its cell at full size.
    static let calendarMinimumWidth: CGFloat = 560
}

/// Hodiny: how many hours of a month to bill and what they come to. From the top: the row of the months of the shown
/// year, with the link back to the current month while another one is shown, the result card (`HoursResultCard`), the
/// calendar of the month (`MonthCalendar`) with the detail of the open day (`HoursDayPanel`) and the list of deviations
/// (`HoursDeviationList`) in a column beside it, or under it where the calendar would be narrower than 560 points, and
/// the note on how the hours are counted.
/// The title and the line under it are the shell's. The texts are the builder's (`HoursBuilder`) and `HoursText`'s; a
/// load that fails shows its line in place of the page under the row of months, so that another month can be chosen.
///
/// The model is the app's (`AppModel.hoursModel`), so that the chosen month stays while other screens are shown, and
/// other data gets a new one: the screen reads it through the app whenever it is drawn, and has it load when it
/// appears, when the model is replaced, when another month is chosen and whenever the screens load again
/// (`AppModel.reloadKey`, which has today in it). Leaving the screen ends the editing of every field, so that a
/// half-typed text is not in its field when the person comes back, and saves what waits.
struct HoursScreen: View {
    let app: AppModel

    var body: some View {
        let model = app.hoursModel
        ScrollView {
            VStack(alignment: .leading, spacing: DesignMetrics.cardSpacing) {
                monthRow(of: model)
                content(of: model)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pagePadding()
        }
        // The reload key also has the screen drawn again when other data is opened, whose model it then reads.
        .task(id: LoadKey(model: ObjectIdentifier(model), data: app.reloadKey, month: model.month)) {
            await model.load()
        }
        .onDisappear {
            model.endDeviationEditing()
            model.endExtraHoursEditing()
            model.endRateEditing()
            Task { await model.saveNow() }
        }
    }

    /// The months of the shown year, and the link back to the current month while another one is shown.
    private func monthRow(of model: HoursModel) -> some View {
        let row = model.monthRow
        return HStack(spacing: HoursScreenMetrics.monthRowSpacing) {
            SegmentedControl(
                HoursText.months,
                selection: Binding(get: { row.selected }, set: { model.selectMonth($0) }),
                segments: row.months.map { (value: $0.value, title: $0.title) },
                accessibilityLabels: Dictionary(
                    uniqueKeysWithValues: row.months.map { ($0.value, $0.accessibilityLabel) }))
            if row.offersReturn {
                Button(HoursText.returnToCurrentMonth) {
                    model.returnToCurrentMonth()
                }
                .buttonStyle(TextLinkButtonStyle())
                .font(Typography.body)
                .accessibilityAddTraits(.isLink)
            }
        }
    }

    /// The page of the data `model` shows, or the line that says it could not be loaded.
    @ViewBuilder
    private func content(of model: HoursModel) -> some View {
        if let data = model.data {
            HoursResultCard(data: data, model: model)
            SidePanelLayout(
                sideWidth: DetailPanelMetrics.width, mainMinimumWidth: HoursScreenMetrics.calendarMinimumWidth,
                spacing: DesignMetrics.cardSpacing
            ) {
                MonthCalendar(data: data.calendar) { model.selectDay($0) }
                VStack(alignment: .leading, spacing: DesignMetrics.cardSpacing) {
                    if let day = data.day {
                        HoursDayPanel(day: day, model: model)
                    }
                    HoursDeviationList(data: data.deviations) { model.selectDay($0) }
                }
            }
            Note(.info, text: data.note)
        } else if let errorText = model.errorText {
            Text(verbatim: errorText)
                .font(Typography.body)
                .foregroundStyle(Palette.text2)
                .frame(maxWidth: .infinity)
                .padding(.top, HoursScreenMetrics.failureTop)
        }
    }

    /// What the screen loads again for: another model, the screens loading again, or another month.
    private nonisolated struct LoadKey: Equatable {
        var model: ObjectIdentifier
        var data: ReloadKey
        var month: YearMonth
    }
}
