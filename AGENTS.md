# AGENTS.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

InvoicesTracker is a macOS SwiftUI app that keeps a Czech sole trader's invoices and computes the year's income tax and social and health insurance. The UI is in Czech.

## Commands

Run these from the repository root.
- Every `xcodebuild` call takes `-skipMacroValidation` and `-derivedDataPath DerivedData`. `DerivedData/` is repo-local and gitignored.
- Test with the `InvoicesTracker` scheme, not `InvoicesTrackerTests`.

```bash
# All tests
xcodebuild test -project InvoicesTracker.xcodeproj -scheme InvoicesTracker -destination 'platform=macOS' \
  -derivedDataPath DerivedData -skipMacroValidation

# One suite, or one test: append to the command above (keep the parentheses; quote it in zsh)
#   -only-testing:InvoicesTrackerTests/ScreenTests
#   -only-testing:'InvoicesTrackerTests/ScreenTests/<testName>()'

# Debug build
xcodebuild build -project InvoicesTracker.xcodeproj -scheme InvoicesTracker -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath DerivedData -skipMacroValidation

# Release: a signed, notarized DMG of the checked-out commit in build/ (the working copy must be clean)
./Scripts/release.sh [--skip-tests]    # runs: bundle exec fastlane dmg [skip_tests:true]
# Release of a branch on GitHub, as the "Release" workflow makes it, from this Mac; only --deploy publishes
./Scripts/release-local.sh --version X --build N [--branch B] [--skip-tests] [--deploy --changelog TEXT]
bundle exec rake test                  # tests of the fastlane helpers, the release scripts and the workflow file
```

The "Release" workflow (`.github/workflows/release.yml`, started by hand) builds the DMG on GitHub and can publish it with the Sparkle update feed: see `fastlane/README.md`, "Release from GitHub".

`Scripts/release-local.sh` makes the same release from this Mac, for when no GitHub runner picks the job up: see
`fastlane/README.md`, "Release from this Mac". Claude Code's skill for it is `/release-local`.

`fastlane/README.md` documents the release prerequisites. `fastlane/.env` and `*.p8` hold the App Store Connect key:
- never read them (`.claude/settings.json` denies it);
- never search recursively in `fastlane/`.

### Full-suite results that are not regressions

- One expected failure in `WaitingHelperTests`.
- `AppWindowLayoutTests.aWheelOverTheClientTableScrollsItsRowsUpAndDownAndTheTableSideways` fails whenever the Mac's
  screen is locked. Check with `ioreg -n Root -d1 -a | grep -A1 CGSSessionScreenIsLocked`.
- `InvoiceListPerformanceTests` is load-sensitive. Re-run it alone before believing a failure.

## Architecture

The app target is Swift 6 with `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, so pure value types, enums and builders are declared `nonisolated`. The packages are SQLCipher and Sparkle (linked to the app target only). Both targets use file-system synchronized groups, so a new `.swift` file needs no project edit.

The code is layered, bottom to top:

- **Storage** (`Storage/`):
  - **Database.** `actor Database` runs on raw sqlite3 with SQLCipher (`SQLite/SQLiteConnection.swift`). Its `write {}` is a transaction. Repositories are `extension Database` in `Storage/Repositories/`.
  - **Schema.** `Schema.migrations` is versioned with `PRAGMA user_version`. A schema change is a new `Migration`, applied in one transaction. Databases and backups of older versions migrate when opened or restored; newer data is refused. Backups (`Storage/Backup/`) carry their schema version.
  - **Dollars kept.** Three tables keyed by the invoice: `usd_kept` marks one whose money is still in dollars, and
    `usd_conversion` with `usd_conversion_part` hold each conversion to crowns and what it took from every invoice.
    Nothing hangs on the `payment` row, which every save of an invoice replaces. `UsdBalanceCheck`
    (`Storage/Repositories/UsdBalanceRepository.swift`) keeps them in step with the payment, in the transaction of
    every save (`Invoice.store(in:)`) and deletion of an invoice: a payment that can hold no dollars
    (`Invoice.canHoldUSD`) loses the mark and the parts, parts dated before the payment go, a lower total shrinks the
    newest conversions, a wholly converted invoice with dollars again is marked again, and a conversion without parts
    is removed. The import summary names the invoices this changed (`UsdImportLines`).
  - **Hours.** Three tables of Hodiny (`Storage/Repositories/WorkHoursRepository.swift`). `work_day` has a row for
    each day whose hours differ from its regular ones, `work_extra` one for each month with further hours that belong
    to no day, and `work_pay` one for each month from which another client, template or hourly rate holds, until the
    next row. A month takes the newest row in it or before it (`WorkPayLookup`). The row of a month is written when a
    template is chosen or a rate typed there, and with the first deviation or further hours of a month that has no row
    in it or before it, when a rate is shown: that fixes the month's rate, so a later change of the template does not
    change it. A rate stored in another currency than the client has now counts as not entered.
  - **Files.** `Vault` owns the data folder in Application Support, plus an optional backup folder outside the Mac. The folder holds:
    - `InvoicesTracker.sqlite`;
    - `InvoicesTracker.keys`, the wrapped key (`Storage/Keys/`: Secure Enclave, recovery code);
    - `Backups/`.
  - **Settings.** App settings are JSON rows in the database's `app_settings` table. UserDefaults holds only the idle-lock mirror and Sparkle's own state, such as the daily-check switch, the last check time and skipped versions, because the updater starts before the data are unlocked.
- **Domain** (`Domain/`), models and values:
  - money is `Int64` haléře, or whole Kč where the name says so;
  - dates are `CivilDate`, which has no time zone;
  - displayed numbers and dates go through `CzechFormat`, which adds the Czech no-break spaces.
- **TaxEngine** (`TaxEngine/`), pure:
  - `YearInput` holds receipts, months of activity, deductions, family and planned advances. `TaxEngine.compute(_:asOf:)` turns it into a `TaxResult`: tax, social, health, the balance per authority and the marginal levy.
  - The rules of each year are in `TaxRules+Years.swift`.
  - Call the engine through `AppModel.compute(_:asOf:)`, which validates the input first.
  - Minimum insurance counts the active months through the as-of month.
- **Prediction** (`Prediction/`), pure. It predicts a year's whole income client by client, and feeds the predicted
  payments to the engine as synthetic receipts, computed as of 31 Dec. `AppModel.predictionOutcome(year:)` loads it,
  always from today's data and never from the reporting cutoff (`asOf`).
- **Hours** (`Hours/`), pure. The working hours of a month (`WorkHours`, `WorkMonthSummary`): whole hours only, a
  working day is Monday to Friday and has 8 h, public holidays included, and a day holds 0 to 24 h. To bill are the
  regular hours of the month with the deviations of its days and its further hours (0 to 999). `WorkPayLookup` finds
  the template and rate of a month, `MonthInvoice` what the invoices with a DUZP in the month say about its hours
  (`HourLines` tells which units mean hours), and `HoursPrefill` is what the editor takes. The hours and rates entered
  in Hodiny change nothing in the taxes, Odhad odvodů, Rozpočet or Přehled; its rate capsule sets how the year
  converts, as on every screen. Hodiny never saves or issues an invoice by itself and downloads no rates.
- **UsdBalance** (`UsdBalance/`), pure. The dollars kept from paid invoices: `UsdLedger`, with its holdings and the
  conversions, which take from the oldest payments first; `UsdRates`, the ČNB rate of a day, with the newest one
  standing in for the days after it; `UsdValuation`, the rate the income of a payment is counted by, which the dollars
  are compared with, except that a provisional payment, whose income stands on a stand-in rate, is compared with the
  ČNB rate of its own day (`UsdValuation.baseline`); and `UsdTrend`, the daily series of the dollars held.
  `UsdBalanceRepository` reads the ledger and records and removes conversions. `AppModel` holds one `usdBalanceModel`,
  whose year is the screen's own: it starts at all years, is not stored and leaves the year of the app alone. The
  yearly ČNB files it lacks are asked for by the rules of `RateYearFetches`, which the prediction shares.
- **Budget** (`Budget/`), pure. `BudgetSplit` divides a monthly net income into Náklady, Útrata, Úspory and Investice,
  each held by a share or a fixed amount of whole Kč. The choices are `AppSettings.budget` (`BudgetSettings`), and
  `AppModel` holds one `budgetModel`, as it holds `simulatorModel`. `AppModel.averageNetIncome()`
  (`AppModel+NetIncome.swift`) is the average net income that Přehled and Rozpočet share, and
  `AppModel.budgetInvoices()` (`AppModel+Budget.swift`) loads the invoices the screen draws on.
- **Feature services**, used by the models:
  - `ExchangeRates/`: ČNB daily rates, and the GFŘ uniform rate of a year. `PreliminaryUniformRates` computes a
    preliminary uniform rate from the ČNB month-end rates (§ 38 odst. 7 ZDP). It is stored with origin `computed`
    and its `computed_months`, and a year whose rows are all computed counts as having no GFŘ rate;
  - `Import/`: Fakturoid import of CSV exports and ISDOC invoices. The ISDOC sets what an invoice prints, the CSV
    sets its status, payment, language and payment method, and each file is applied only when it changed since its
    last import;
  - `Invoices/`: numbering, PDF and the QR payment code;
  - `Search/`.
- **Updates** (`Updates/`). Sparkle 2 updates the app from the feed
  `https://github.com/Chlup/InvoicesTracker/releases/latest/download/appcast.xml`:
  - the feed URL must keep working for every installed version, so it never moves, and only the release workflow
    and `Scripts/release-local.sh` publish releases;
  - the public key (`SUPublicEDKey`) is committed. The appcast and every archive must be signed with its private half,
    which is never committed (`SURequireSignedFeed`, `SUVerifyUpdateBeforeExtraction`);
  - Sparkle's keys are in the partial `InvoicesTracker-Info.plist` at the repository root. It also declares the
    `.isdoc` file type that the Import screen accepts (`UTImportedTypeDeclarations`,
    `info.chlup.InvoicesTracker.isdoc`). Xcode merges it with the generated Info.plist, and it stays outside the
    synchronized `InvoicesTracker/` folder so that it is not copied into the app. The sandbox exception for Sparkle's
    installer is in `InvoicesTracker.entitlements`;
  - `AppUpdater` starts Sparkle's updater once at launch, never under the test host, and is its delegate. It is the only
    code that imports Sparkle. An `UpdatesModel` mirrors an `AppUpdating` (the tests use `FakeUpdater`), and the person
    reaches it in two places:
    - "Zkontrolovat aktualizace…" in the app menu: `TaxesTrackerApp` gives `AppUpdater.model` to `AppCommands` directly,
      so the item works whether or not the data folder could be made;
    - the card "Aktualizace" in Nastavení › Aplikace, which reads `AppModel.updates` (nil under the test host). The
      prototype predates the updates and has no such card, so the card is made like Kurzy beside it;
  - Debug builds refuse the updater's daily check in the background (`UpdateCheckPolicy`). A check the person asks for
    runs in every build;
  - Debug and Release builds share the bundle identifier, so they share Sparkle's state in UserDefaults:
    - a Debug build's refused daily check counts as that day's check for the installed copy;
    - turning "Kontrolovat automaticky" off in a Debug build turns it off for the installed copy;
    - a version skipped in a Debug build's update window is skipped by the installed copy too;
    - a check started in a Debug build can offer to replace that Debug build with the release;
  - the start line goes to the `Updates` log category. A failed update cycle goes through `AppModel.log` (category
    `App`, domain and code only).
- **App** (`App/`):
  - `AppModel` is `@MainActor @Observable`, split across `AppModel+*.swift`. It holds:
    - the unlocked database and the selected screen;
    - `asOf`, the reporting cutoff (`AsOfState`): the selected year and the day the screens compute as of, which is
      the end of the current month for the current year and the end of any other year, never `today`;
    - `today`;
    - the app-wide state.
  - `AppModel.hoursModel` is the one model of Hodiny (`UI/Hours/HoursModel.swift`). It holds its own month and year,
    which are not stored and leave the year of the app alone, follows the current month until another one is picked,
    and saves what is typed a moment after the last key, on leaving the field, the day or the screen, and before a
    quit. Other data gets a new model.
  - The buttons of Hodiny that create or fill an invoice open the editor with the hours (`EditorRequest` with a
    `HoursPrefill`, `startNewInvoice`, `fillDraft`); "Otevřít fakturu" and "Otevřít koncept" only open the invoice. A
    new invoice can be started in every month that has hours to bill and a rate, also beside the invoices it already
    has ("Vytvořit novou fakturu"). It takes the template or the client, all the hours of the month, also those that
    are on another invoice, the rate and DUZP on the last day of the month. A draft gets the hours and the rate into
    its first line in hours, and counts as changed unless it already has those hours and that rate. The rate is written
    only into an invoice in the currency it was entered in.
  - `AppModel.setFXMethod(_:year:keepingLaterYears:)` chooses how a year converts its income. A year without settings
    of its own takes the choices of an earlier one; `keepingLaterYears` stores the next year's settings with the
    choice, so that only `year` changes.
  - `AppModel.updateComputedUniformRates()` (`AppModel+ComputedUniformRates.swift`) keeps the computed uniform rates
    current for the current and the previous year. It runs on open, on a new day, after new ČNB rates and after typed
    rates are removed. It re-converts the payments of a year set to the uniform rate, and shows the banner only when a
    computed rate changed and the year converts at it.
  - `AppDependencies` injects the clock, time zone, network and system services, so tests run at a fixed day.
- **UI** (`UI/<Screen>/`):
  - **Per screen:** a `<Name>Screen` view; a `@MainActor @Observable final class <Name>Model`; and a pure `<Name>Builder` that turns loaded data into `<Name>Data`, which carries every displayed text.
  - **Loading.** Screens load in `.task(id: app.reloadKey)` and publish only the newest load. Odhad odvodů and Přehled also reload when `today` changes.
  - **Writes.** A write calls `await app.didWrite()`, which changes `reloadKey` and schedules backups.
  - **Where things live.** Navigation is `Screen` plus `UI/Root/` (sidebar, toolbar, root view); shared layouts and parts are in `UI/Shared/`.

`Resources/Localizable.xcstrings` (source language cs) gets its entries from the Xcode build. Feature work does not edit it by hand.

## Tests

Swift Testing, with sentence-style test names. Conventions that are easy to miss:

- **App-model suites** are `@Suite(.settlesBackups) @MainActor`. `.settlesBackups` waits for the backups a test's writes start, so no temporary folder is left behind.
- **Window tests** host real windows (`withAppWindow`, `AppWindowSize.minimum` / `.large`), check layout through the accessibility tree, and are `.serialized`. A test that types into a field, or checks focus, runs inside `whileTypingAlone`.
- **Pointer tests.** A test that moves the pointer by hand (`movePointer(to:in:)`) opens its window with
  `ignoringTheRealPointer: true` (`TestWindow`). SwiftUI follows the pointer only while the window says it is inside,
  so the test would otherwise pass or fail by where the person's own pointer is.
- **No-break spaces** are spelled `\u{00A0}` in expectations.
- **Golden tests** pin the engine (`TaxEngine*Tests`) and the prediction (`PredictionGoldenTests`, `PredictionSample`) to the haléř. Their figures come from an independent calculation, so a mismatch is a finding, not an expectation to update.

## Style

- Lines wrap at 120 columns.
- Almost every type and function has a doc comment that describes its behaviour in full sentences. New code does the same.

## UI design system

Every screen follows one design system. New and changed UI follows these rules.

The detailed reference is the "Reference – V2" page of the design canvas "InvoicesTracker", a private claude.ai
artifact of the repository's owner. Claude sessions find it by that name with the Artifact tool's `list` action and
read it with the `read` action, passing a file's `path`. Two files there apply:

- `project/DesignSystemV2.dc.html`, the design system board: tokens, type, components, screen layouts and glossary.
- `project/PrototypV2.dc.html`, the clickable prototype of every screen and dialog. Its markup and script hold every
  displayed text and how each number is formatted. Its calculations are a mock-up: the app's numbers come from
  `TaxEngine` and `Prediction`.

The canvas's other pages are older explorations and do not apply. Where the canvas and this section disagree, ask the
user before building.

- **Screen types.** Each screen is one of three, or a tool laid out like one of them:
  - **List with detail** (Faktury, Odběratelé): one row above the table card (the filters on Faktury, the add button on
    Odběratelé); the table card, with a summary row on top (count and totals); a detail panel on the right, 340
    wide (`DetailPanelMetrics.width`). A click on a row opens the detail; a second click or ✕ closes it.
  - **Report** (Výpočet, Odhad odvodů, Simulátor):
    - a result card: the key figure on the left and the levy bar on the right, with any further figures in a
      full-width row under a hairline;
    - cards with side facts (Výpočet: Mezní odvod and Hranice roku; Odhad odvodů: Příjmy);
    - a note on what the numbers are based on;
    - "Rozpis výpočtu", with the bill cards in two columns.

    The Simulátor keeps its inputs on the left and one result card on the right, in a column 360 wide: the key
    figure, the levy bar, the net income and the marginal levy one under the other. Its "Rozpis výpočtu" runs
    under both.
  - **Dashboard** (Přehled), which starts with the same result card as the reports.

  Přehled's Příjmy and Odhad za celý rok and Odhad odvodů's Příjmy start with a calculation in bill rows (příjmy −
  odvody = čistý příjem ÷ months), with the heavy line above Čistý příjem and a hairline above Odvody
  (`BuilderText.netIncomeRows`); the estimate cards have "Jak odvody zaplatíte" beside it
  (`PredictionCalculationView`); below them the chart (Přehled) or the composition of the income (Odhad odvodů).

  Rozpočet is a tool like the Simulátor, laid out as a report: the source row (where the net income comes from); the
  result card, with the key figure and one split bar of all the parts; the "Rozdělení" card, with a row for each
  category that has a share slider, or a read-only rail where the category is held by a fixed amount or is the
  remainder; and a note (`UI/Budget/`: `BudgetSourceRow`, `BudgetSplitCard`).

  Hodiny (`UI/Hours/`) is a tool laid out as a report: the row of the months of the shown year with the link back to
  the current month; the result card, with the hours to bill as the key figure, beside it the pay with the menu of
  templates, the field of the rate and the buttons of the invoice, and under a hairline three tiles and the field
  "Další hodiny"; the calendar of the month (`MonthCalendar`), with the detail of the open day (`HoursDayPanel`) and the
  list of deviations (`HoursDeviationList`) in a column 340 wide beside it, or under it where the calendar would be
  narrower than 560 points; and a note. Its texts are those of `HoursBuilder` and `HoursText`. Like Zůstatek v USD it
  has its own year menu in the toolbar, and its rate capsule follows that year. It has no notice of a preliminary
  uniform rate, as its only converted amount is marked "≈".

  Zůstatek v USD (`UI/UsdBalance/`) is laid out as a report: the result card, with the dollars held as the key figure
  and today's value against the value when the money came; the chart "Vývoj kurzu"; a table of the invoices with
  dollars left and one of the conversions to crowns; and a note. With nothing to show it is one card that leads to
  Faktury. A sheet records a conversion and a dialog inside the window removes one. In the toolbar it has its own year
  menu, which has "Vše", and its rate capsule follows that year. With all years the capsule sums them up and its menu
  has a Denní | Jednotný switch for each year, which changes that year alone and stays open (`UsdRateMenu`). Each
  shown year that converts at a preliminary uniform rate has its own notice. The chart is drawn with its own paths, not
  with Swift Charts: the builder works out every line, area and gap, and moving the pointer redraws only the selection
  layer over the plot.

  The detail of an invoice whose money can be held in dollars has the section "Zůstává v USD" (`UsdFlagSection`,
  `UsdFlagBuilder`) between Platba and Dopad na odvody, whose box saves at once. The dialogs that delete an invoice or
  remove its payment, and "Upravit platbu", say what would be lost of its dollars.

  A screen's title is its sidebar label, except Import, whose title reads "Import faktur". The toolbar has no control
  for the day (the year menus of Zůstatek v USD and Hodiny are about their own year): the current year counts money
  received through today and invoices issued through the end of the month, and another year is shown as a whole. The
  sidebar shows the app version under Nastavení.

  Every sheet is on the bg-card background with the dialog chrome (`sheetChrome()` on the root view of its content)
  and ends in the 32-point capsules of a dialog. The sheets that the prototype draws as dialogs are read by VoiceOver
  under their titles (`dialogNamed(_:)`). The sections, asides and groups of a screen are named as the prototype
  names them (its `aria-label`); `ContainerNamesTests` lists them.
- **Colour.**
  - Views use only the colour tokens from the asset catalog (`Palette`), never literal colours:
    - text;
    - backgrounds;
    - separators;
    - accent;
    - green, orange and red, each with text and tint variants;
    - tax, social and health.
  - Rozpočet adds no tokens. Its categories use existing ones: Útrata `Palette.green`, Úspory `Palette.greenText`,
    Investice `Palette.accent`, Náklady `Palette.text2` and DPH `Palette.text4`. The levies keep the authorities'
    colours.
  - Exempt: the printed pages (the invoice PDF and the recovery-code page) and the appearance thumbnails of
    Nastavení › Aplikace, which draw a light and a dark window on purpose.
  - Each status colour has one meaning: blue is action and information, green is paid and your money, orange is an
    estimate or attention, and red is overdue or an error.
  - On Hodiny, green also marks overtime and orange hours not worked.
  - On Zůstatek v USD and in "Zůstává v USD", green also says that the rate is higher than when the money came, and
    orange that it is lower. A lower rate is no error, so it is never red.
- **Type.** Only the macOS text styles: largeTitle 26, title 22, title2 17, title3 15, headline 13, body 13, callout 12
  and subheadline 11, taken from `Typography`. The one exception is the display size (44, bold, rounded) for a screen's
  key figure. No other `.font(.system(size:))`.
- **Shape and spacing.**
  - Radii: card 16, panel 10, control 6, and a capsule for pills and every filled button.
  - A 4-point grid: cards are padded 20, sit 16 apart, and use 12 inside.
  - A page is padded 24 on the leading side and 16 on the trailing side and above, and 24 below (`pagePadding`),
    measured from the edge of the sidebar and from under the toolbar.
- **Components.** Use the shared view for each job (in `UI/Shared/`):
  - card (`Card`, with its title `CardTitle`);
  - section heading: the title of a section of a page that stands outside any card, such as "Rozpis výpočtu" over the
    bill cards (`SectionHeading`);
  - key figure (`KeyFigureView`), with an optional pill beside its eyebrow, after it on the same line
    (`KeyFigureView(eyebrowPill:)`), such as the orange "odhad" of Rozpočet;
  - levy bar: one bar split into three solid parts in the authorities' colours, each as wide as its levy; short names
    and amounts under it. The advances and what is left to pay appear only in the popover on hover or focus;
  - figure tile: label, figure and note. Tiles sit next to each other with one gap and are never stretched into
    columns across the card. Its tone colours a figure that says which way it goes: green for one that adds, orange for
    one that takes away and tertiary text for none (`FigureTileTone`);
  - table: a 32-point header and 40-point rows with one line of text each; further details belong in the detail panel.
    Its summary row (`TableSummaryRow`) is read as "Souhrn" unless `label` names it otherwise, and a figure of it
    (`SummaryFigure`) can take a `valueColor`;
  - detail panel: 340 wide, with the title, a pill and ✕ at the top, a row of 28-point actions, and its parts under
    hairlines (`DetailPanel`, `DetailSection`);
  - inset panel: the bg-inset ground with the panel radius, for what a card sets apart without raising it
    (`insetPanel(horizontal:vertical:)`);
  - pop panel: the bg-card ground with the panel radius, raised off the chart, for the box that follows the pointer
    along a chart (`popPanel()`);
  - hairline: the 1-point separator between the parts of a card (`Hairline`; `isStrong` for the one above the
    result of a bill);
  - hatching: the 3-point stripes that mark an estimate in a bar or a chart (`Hatching`, `HatchedFill`);
  - month calendar: seven columns of one width, a button for each day, 68 high with the panel radius and 6 apart; a
    working day has a line around it, a day of a weekend the inset ground and the open day the accent tint with a
    2-point accent frame. The deviation stands in a capsule narrower than a pill, so that it fits beside the hours
    (`MonthCalendar`, in `UI/Hours/`);
  - hour stepper: a field of whole hours with its text centred, the unit "h" and a round − and + beside it, 28 high in
    a card and 32 in the detail of a day. A click anywhere in the box of the field focuses it. A field belongs to one
    month or day, and `HoursModel.fieldText(_:current:type:)` reads and writes its text (`HourStepperField`, in
    `UI/Hours/`);
  - pill (`PillTone.neutral` is the plain grey one);
  - note (`Note`, with the tones `.info`, `.attention`, `.success` and `.error`);
  - preliminary-rate notice: one orange line under the banner of the screens a computed uniform rate affects
    (`PreliminaryRateNotice`, `Screen.showsPreliminaryRateNotice`), never closable;
  - bill row (calculation): a sign, the label with an optional share, period and note, the value; the rule above each
    row (`BillRow`, `BillRows`), used by Rozpis výpočtu and the calculation cards.
    `BillRow.valueTone` colours a value that says which way a figure has moved;
  - segmented control: a fill track with the selected segment on bg-card (`SegmentedControl`), for the few choices
    of a screen, such as the scope of Faktury, the grouping of the charts and the tabs of Nastavení. It can be
    `disabled` with a `help` text that says why;
  - share slider: a slider for a share of a whole, with a read-only rail for a share that is not set by hand
    (`ShareSlider`, `ShareRail`, in `ShareSlider.swift`);
  - split bar: one bar divided into any parts, as in Rozpočet, each as wide as its share, with a popover on hover
    or focus (`SplitBarView`, in `SplitBar.swift`). It shares the popover panel and metrics with the levy bar
    (`LevyPopoverPanel`, `LevyBarMetrics`);
  - adaptive columns: equal columns that fill the width, as many as fit, such as cards side by side or the legend of
    the split bar (`AdaptiveColumns`). The rows are as far apart as the columns unless `rowSpacing` gives them a gap
    of their own, as the rows of that legend have;
  - filter chip: the accent when selected, bg-card otherwise, 28 tall (`FilterChip`);
  - buttons: 32 for page and toolbar actions, 28 inside cards, segments and filters. A link is text in
    accent-text (`TextLinkButtonStyle`, `calloutLink()` in the callout size), and a destructive entry point is a
    red-text link ("Odebrat platbu…", "Odebrat dítě");
  - link role: a link is read as a link (`.accessibilityAddTraits(.isLink)`, which `calloutLink()` adds by itself and a
    bare `TextLinkButtonStyle` needs by hand), while "Odebrat platbu…" and "Odebrat dítě" stay buttons.

  Selection always uses the accent.
- **Words.** Use these terms: Odvody (daň + sociální + zdravotní), Zálohy, Zbývá zaplatit, Doplatek / Přeplatek,
  Čistý příjem, Mezní odvod, Odhad, Zůstává v USD (money of an invoice that is still in dollars), Směna na Kč (a
  recorded conversion of those dollars). Authorities get their full names in rows (Daň z příjmů, Sociální pojištění,
  Zdravotní pojištění) and short ones in inline splits.
- **Numbers.**
  - Whole Kč in summaries, charts and tooltips; haléře only on invoice amounts and in bills.
  - Percentages have one decimal. The levy share of income stands right next to a levy total.
  - A card never shows the same number twice.
  - "≈" marks only a lone estimate among actual values: an unpaid invoice, or a conversion at the issue rate. It is
    never used inside an area already marked as an estimate.
  - One exception: a preliminary uniform rate, one the app computed (origin `computed`, "předběžný"), is written
    with "≈" before it in the rate pills and the rate rows (menu, Přehled, Faktury summary, payment detail, the
    notice, the Rok and Kurzy rows), also inside the notice and the card that mark it. The cells of the month-end
    table, and a comparison of the computed rate with another one, are written without it. Every other rate is
    written with "=".
- **Invoices.** A paid invoice is not edited, only its payment ("Upravit platbu"). Removing a payment is possible but
  deliberately hard: the person types the invoice number to confirm, and the invoice can then be edited again.
