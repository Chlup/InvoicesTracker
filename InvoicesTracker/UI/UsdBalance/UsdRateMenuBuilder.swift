import Foundation

/// One year of the rate menu of Zůstatek v USD with all years: the year, what its uniform rate is, and its switch.
nonisolated struct UsdRateMenuRow: Equatable, Sendable, Identifiable {
    var year: Int

    /// "jednotný = 21,84 Kč", "jednotný ≈ 21,35 Kč, předběžný" for a rate the app computed, or "jednotný kurz zatím
    /// není".
    var detail: String

    /// Whether the year converts at its uniform rate now (`YearFXState.effective`): the side of the switch that is on.
    var isUniform: Bool

    /// Whether the year has its uniform rate (`UniformAvailability.isReady`), so that it can be chosen.
    var canChooseUniform: Bool

    var id: Int {
        year
    }
}

/// The rate menu of Zůstatek v USD with all years: a heading, a row for each listed year and a note under them.
nonisolated struct UsdRateMenuContent: Equatable, Sendable {
    var heading: String

    /// One row for each year, the newest first.
    var rows: [UsdRateMenuRow]

    var note: String
}

/// The texts of the rate capsule and of its menu while Zůstatek v USD shows all years, in Czech. Each year remembers
/// its own choice, so the capsule sums them up and the menu has a switch for each of them. A year counts as the method
/// it converts by now (`YearFXState.effective`), not as the one chosen for it.
nonisolated enum UsdRateMenuBuilder {
    /// The capsule over the years of `states`: "Denní kurz" when all convert at the daily rates, "Jednotný kurz" when
    /// all convert at their uniform rates, with "· předběžný" when the app computed one of them, and otherwise "Kurz
    /// podle roku". A uniform year tints it blue, and a computed rate orange.
    static func capsule(states: [YearFXState]) -> RateCapsuleContent {
        let uniform = states.filter { $0.effective == .uniform }
        let isComputed = states.contains { $0.usesComputedRate }
        let title: String
        if uniform.isEmpty {
            title = "Denní kurz"
        } else if uniform.count == states.count {
            title = isComputed ? "Jednotný kurz · předběžný" : "Jednotný kurz"
        } else {
            title = "Kurz podle roku"
        }
        let tone: RateCapsuleTone = uniform.isEmpty ? .daily : isComputed ? .preliminary : .uniform
        return RateCapsuleContent(
            title: title, accessibilityLabel: "Přepočet cizích měn: " + title.lowercased(), tone: tone)
    }

    /// The menu of the years of `states`, the newest first.
    static func content(states: [YearFXState]) -> UsdRateMenuContent {
        UsdRateMenuContent(
            heading: "Kurz, kterým se počítá příjem z plateb",
            rows: states.sorted { $0.year > $1.year }.map { row(of: $0) },
            note: "Volba platí pro celou aplikaci a každý rok si ji pamatuje zvlášť. Tady určuje, s čím se dnešní kurz"
                + " porovnává.")
    }

    // MARK: Helpers

    /// The row of the year of `state`.
    private static func row(of state: YearFXState) -> UsdRateMenuRow {
        UsdRateMenuRow(
            year: state.year, detail: detail(of: state.uniform), isUniform: state.effective == .uniform,
            canChooseUniform: state.uniform.isReady)
    }

    /// The uniform rate of one dollar, or that there is none yet.
    private static func detail(of uniform: UniformAvailability) -> String {
        guard case .ready(let usd, _, _, _, let computedMonths) = uniform, let usd else {
            return "jednotný kurz zatím není"
        }
        let isComputed = computedMonths != nil
        let rate = CzechFormat.rate(usd, fractionDigits: 2) + "\u{00A0}Kč"
        return isComputed ? "jednotný ≈ \(rate), předběžný" : "jednotný = \(rate)"
    }
}
