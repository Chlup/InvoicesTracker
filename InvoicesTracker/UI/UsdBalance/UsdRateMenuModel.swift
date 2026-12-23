import Foundation
import Observation

/// The model of the rate menu of Zůstatek v USD with all years (`UsdRateMenuBuilder`): a switch for each listed year,
/// which changes that year alone. The menu stays open and shows the new state.
@MainActor
@Observable
final class UsdRateMenuModel {
    /// What the menu says under its rows when the last choice could not be saved, or its payments could not be
    /// converted again, otherwise nil.
    private(set) var failure: String?

    /// Whether a choice is being stored: the switches of the menu wait for it.
    private(set) var isChoosing = false

    private let app: AppModel

    init(app: AppModel) {
        self.app = app
    }

    /// The heading, the rows of the listed years and the note.
    var content: UsdRateMenuContent {
        UsdRateMenuBuilder.content(states: app.usdBalanceModel.fxStates)
    }

    /// Chooses `method` for `year` and no other year: a later year that took its choice from `year` keeps the one it
    /// had (`AppModel.setFXMethod(_:year:keepingLaterYears:)`). Does nothing while another choice is being stored. What
    /// could not be done is said in `failure` until the next choice.
    func choose(_ method: IncomeFXMethod, year: Int) async {
        guard !isChoosing else { return }
        isChoosing = true
        defer { isChoosing = false }
        failure = nil
        let change = await app.setFXMethod(method, year: year, keepingLaterYears: true)
        if change.isStored {
            await app.usdBalanceModel.loadFXStates()
        }
        failure = change.failureText
    }
}
