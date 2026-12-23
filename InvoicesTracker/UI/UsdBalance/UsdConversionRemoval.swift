import SwiftUI

// MARK: - What the dialog says

/// What the dialog that removes a conversion says about it, and the banner once it is removed.
nonisolated struct UsdRemovalSummary: Sendable, Equatable {
    /// What one invoice gets back.
    struct Line: Sendable, Equatable, Identifiable {
        /// The id of the invoice.
        var id: Int64
        var label: String
        var amount: String
    }

    var conversionID: Int64
    var title: String
    var subtitle: String

    /// Which invoices are marked again and which get nothing back into the balance.
    var text: String
    var lines: [Line]
    var banner: String
}

/// The texts of the removal of a conversion, and how what it says is worked out. The removal is always of the whole
/// conversion, whichever year the screen shows.
nonisolated enum UsdRemovalBuilder {
    static let warning = "Jen pro opravu omylu."
    static let cancelButton = "Zrušit"
    static let removeButton = "Odebrat směnu"
    static let failed = "Směnu se nepodařilo odebrat."

    /// What the removal of the conversion `id` of `ledger` says, or nil when the ledger has no such conversion.
    static func summary(of id: Int64, ledger: UsdLedger, rates: UsdRates) -> UsdRemovalSummary? {
        guard let conversion = ledger.conversions.first(where: { $0.id == id }) else { return nil }
        let taken = conversion.parts.compactMap { part in
            ledger.holdings.first { $0.invoiceID == part.invoiceID }.map { (holding: $0, minor: part.amountMinor) }
        }
        let markedAgain = taken.filter(\.holding.isWhollyConverted).map(\.holding.number)
        let unchecked = taken.filter { !$0.holding.isWhollyConverted && !$0.holding.isKept }.map(\.holding.number)
        let someReturn = unchecked.count < taken.count
        let date = CzechFormat.date(conversion.date)
        let amount = UsdBalanceText.usd(conversion.amountMinor)
        let rate = rates.rate(on: conversion.date)
        let written =
            rate.map { UsdBalanceText.rate($0.rate.perUnit, isApproximate: $0.isStandIn) } ?? UsdBalanceText.missing

        var sentences: [String] = []
        if markedAgain.count == 1 {
            sentences.append("Faktura \(markedAgain[0]) bude mít zase zaškrtnuté Zůstává v USD.")
        } else if !markedAgain.isEmpty {
            sentences.append(
                "Faktury \(markedAgain.joined(separator: ", ")) budou mít zase zaškrtnuté Zůstává v USD.")
        } else if someReturn {
            sentences.append("Dolary se vrátí do zůstatku.")
        }
        if unchecked.count == 1 {
            sentences.append(
                "Faktura \(unchecked[0]) nemá zaškrtnuté Zůstává v USD, takže se z ní do zůstatku nic nevrátí.")
        } else if !unchecked.isEmpty {
            sentences.append(
                "Faktury \(unchecked.joined(separator: ", ")) nemají zaškrtnuté Zůstává v USD, takže se z nich do "
                    + "zůstatku nic nevrátí.")
        }

        return UsdRemovalSummary(
            conversionID: id,
            title: "Odebrat směnu z \(date)?",
            subtitle: "\(amount) · kurz ČNB \(written)",
            text: sentences.joined(separator: " "),
            lines: taken.map {
                UsdRemovalSummary.Line(
                    id: $0.holding.invoiceID, label: "Vrátí se k faktuře \($0.holding.number)",
                    amount: UsdBalanceText.usd($0.minor))
            },
            banner: "Směna \(amount) z \(date) je odebraná."
                + (someReturn ? " Dolary jsou zpátky v zůstatku." : ""))
    }
}

/// A conversion whose removal the window asks to confirm (`AppModel.usdConversionRemoval`): what the dialog says, and
/// what removes the conversion.
struct UsdConversionRemovalRequest: Identifiable {
    let summary: UsdRemovalSummary

    /// Removes the conversion: true when it was removed.
    let remove: () async -> Bool

    var id: Int64 {
        summary.conversionID
    }
}

// MARK: - The dialog

/// The sizes of the dialog that removes a conversion, in points.
private nonisolated enum UsdRemovalMetrics {
    /// The space above and under a line of an invoice.
    static let linePadding: CGFloat = 6

    /// The most lines the dialog shows at once; more of them scroll, so that the dialog stays no taller than the
    /// window.
    static let shownLines = 8

    /// The height of the lines when they scroll.
    static let scrolledHeight: CGFloat = 232
}

/// The dialog "Odebrat směnu z …?" inside the window (`windowDialog(item:title:content:)`), which VoiceOver names by
/// that title: the red note that it is only for a mistake with what it does, what each invoice gets back, and the red
/// "Odebrat směnu". No number is typed to confirm. Esc is Zrušit, as it is in every dialog of the window.
struct UsdConversionRemovalDialog: View {
    let summary: UsdRemovalSummary

    /// Removes the conversion: true when it was removed.
    let remove: () async -> Bool

    /// Zrušit.
    let cancel: () -> Void

    /// The conversion was removed.
    let removed: () -> Void

    @State private var failure: String?
    @State private var isRemoving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(title: summary.title, subtitle: summary.subtitle, isHeading: false)
            Note(.error, icon: .warning, title: UsdRemovalBuilder.warning, text: summary.text)
            lines
            if let failure {
                Text(verbatim: failure)
                    .font(Typography.body)
                    .foregroundStyle(Palette.redText)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            HStack(spacing: 8) {
                Spacer()
                Button(UsdRemovalBuilder.cancelButton, action: cancel)
                    .buttonStyle(CapsuleButtonStyle(.secondary))
                Button(UsdRemovalBuilder.removeButton, action: confirm)
                    .buttonStyle(CapsuleButtonStyle(.destructiveConfirm))
                    .disabled(isRemoving)
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder
    private var lines: some View {
        let list = VStack(spacing: 0) {
            ForEach(summary.lines) { line in
                HStack(spacing: DesignMetrics.innerSpacing) {
                    Text(verbatim: line.label)
                        .font(Typography.body)
                    Spacer(minLength: 0)
                    Text(verbatim: line.amount)
                        .font(Typography.bodySemibold)
                }
                .foregroundStyle(Palette.text)
                .monospacedDigit()
                .padding(.vertical, UsdRemovalMetrics.linePadding)
                .accessibilityElement(children: .contain)
            }
        }
        Group {
            if summary.lines.count > UsdRemovalMetrics.shownLines {
                ScrollView {
                    list
                }
                .frame(height: UsdRemovalMetrics.scrolledHeight)
            } else {
                list
            }
        }
        .insetPanel(horizontal: 12, vertical: 4)
    }

    private func confirm() {
        guard !isRemoving else { return }
        failure = nil
        isRemoving = true
        Task {
            if await remove() {
                removed()
            } else {
                failure = UsdRemovalBuilder.failed
                isRemoving = false
            }
        }
    }
}
