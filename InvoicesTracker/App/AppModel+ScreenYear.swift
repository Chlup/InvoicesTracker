import Foundation

/// The screens that choose a year of their own, Zůstatek v USD and Hodiny: the toolbar is about that year on them, not
/// about the year of the app.
extension AppModel {
    /// The year the toolbar is about on the screen shown when that screen chooses its own: on Zůstatek v USD the one
    /// chosen there, or the current year while all years are shown, and on Hodiny that of its month. Nil on the other
    /// screens, which show the year of the app.
    var ownScreenYear: Int? {
        switch screen {
        case .usdBalance: usdBalanceModel.selectedYear ?? today.year
        case .hours: hoursModel.month.year
        default: nil
        }
    }

    /// How `year` converts its income, as the model of the screen shown has read it: nil until it has, and on a screen
    /// without a year of its own.
    func ownScreenFXState(year: Int) -> YearFXState? {
        switch screen {
        case .usdBalance: usdBalanceModel.fxState(year: year)
        case .hours: hoursModel.fxState(year: year)
        default: nil
        }
    }

    /// Has the model of `screen` read again how its year converts its income, after a choice made in the rate menu.
    /// Does nothing for a screen without a year of its own.
    func reloadOwnScreenFX(of screen: Screen) async {
        switch screen {
        case .usdBalance: await usdBalanceModel.loadFXStates()
        case .hours: await hoursModel.loadFXState()
        default: break
        }
    }
}
