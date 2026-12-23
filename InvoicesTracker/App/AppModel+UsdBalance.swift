import Foundation

/// The way to Zůstatek v USD from elsewhere in the app.
extension AppModel {
    /// Shows Zůstatek v USD with all years.
    func showUsdBalance() {
        usdBalanceModel.selectedYear = nil
        screen = .usdBalance
    }
}
