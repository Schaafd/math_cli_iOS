import SwiftUI
import StoreKit
import AppIntents

struct SettingsView: View {
    @Environment(CalculatorViewModel.self) private var model
    @Environment(ProStore.self) private var store
    @Environment(\.palette) private var palette
    @AppStorage("theme") private var theme = MathCLITheme.default.rawValue
    @AppStorage("calculatorTextFont") private var font = MathCLITextFont.rounded.rawValue
    @AppStorage("calculatorTextColor") private var color = MathCLITextColor.theme.rawValue
    @AppStorage("decimalPlaces") private var places = 10
    @AppStorage("enableHaptics") private var haptics = true
    @AppStorage("graphSnapSound") private var graphSnapSound = true
    @AppStorage("liquidGlass") private var liquidGlass = true
    @AppStorage("scienceDegrees") private var degrees = false
    @AppStorage("enableSuggestions") private var suggestions = true
    @AppStorage("historyLimit") private var historyLimit = 1000
    @AppStorage("calculatorPanelHeight") private var padHeight = 0.0
    @AppStorage("workspaceMode") private var mode = WorkspaceMode.automatic.rawValue
    @State private var confirm: Reset?

    private enum Reset: String, Identifiable {
        case values = "Clear notebook variables", functions = "Clear notebook functions", tape = "Clear unbookmarked history"
        var id: String { rawValue }
    }

    var body: some View {
        Form {
            Section {
                NavigationLink { UpgradeView() } label: {
                    HStack(spacing: 13) {
                        MathMark().padding(10).frame(width: 54, height: 54)
                            .background(palette.screen, in: RoundedRectangle(cornerRadius: 14))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(store.access.pro ? "Math Zen Pro" : "Math Zen Free").font(.headline)
                            Text(store.statusLine).font(.subheadline).foregroundStyle(palette.quiet)
                        }
                    }
                    .padding(.vertical, 5)
                }
                .accessibilityIdentifier("ComparePlans")
            }
            Section {
                readoutSample
                NavigationLink {
                    ThemePicker()
                } label: {
                    LabeledContent("Theme", value: store.access.effectiveTheme(MathCLITheme(rawValue: theme) ?? .default).displayName)
                }
                .accessibilityIdentifier("Themes")
                Picker("Readout font", selection: $font) {
                    ForEach(MathCLITextFont.allCases) { item in
                        Text(item.displayName).font(.system(.body, design: item.design)).tag(item.rawValue)
                    }
                }
                if palette.contrast {
                    LabeledContent("Readout color", value: "White · High Contrast")
                } else {
                    Picker("Readout color", selection: $color) {
                        ForEach(MathCLITextColor.allCases) { item in Text(item.displayName).tag(item.rawValue) }
                    }
                    .accessibilityIdentifier("ReadoutColor")
                }
                Stepper("Decimal places  \(places)", value: $places, in: 0...15)
                    .accessibilityIdentifier("DecimalPlaces")
            } header: { Text("Appearance") } footer: {
                Text("Rounding changes only the display. Ans keeps the full value.")
                    .foregroundStyle(palette.quiet)
            }
            Section {
                Picker("Layout", selection: $mode) {
                    ForEach(WorkspaceMode.allCases) { item in Text(item.title).tag(item.rawValue) }
                }.accessibilityIdentifier("WorkspaceMode")
                if #available(iOS 26.0, *) {
                    Toggle("Liquid Glass controls", isOn: $liquidGlass)
                        .accessibilityIdentifier("LiquidGlass")
                }
                Toggle("Automatic keypad height", isOn: Binding(get: { padHeight == 0 }, set: { padHeight = $0 ? 0 : 360 }))
                if padHeight > 0 {
                    Slider(value: $padHeight, in: 302...560, step: 2) { Text("Keypad height") }
                        minimumValueLabel: { Image(systemName: "minus") } maximumValueLabel: { Image(systemName: "plus") }
                }
            } header: { Text("Workspace") } footer: {
                Text("Automatic fills the open Duo with the calculator. Tap Graph to work side by side. Duo keeps the keypad beside the display. Stacked puts it below. A fold always takes priority.")
                    .foregroundStyle(palette.quiet)
            }
            Section {
                Toggle("Suggest commands", isOn: $suggestions)
                Toggle("Haptic feedback", isOn: $haptics)
                Toggle("Graph snap sound", isOn: $graphSnapSound)
                    .accessibilityIdentifier("GraphSnapSound")
                Picker("Scientific keys", selection: $degrees) {
                    Text("Radians").tag(false)
                    Text("Degrees").tag(true)
                }
            } header: { Text("Calculator") } footer: {
                Text("Tap ƒx for scientific keys. Tap the layer name to cycle or the arrow to choose a layer. Degree keys insert explicit conversions. Typed functions and graphs use radians unless converted.")
                    .foregroundStyle(palette.quiet)
            }
            Section {
                NavigationLink { NotebookList() } label: { Label("Notebooks and files", systemImage: "folder") }
                Toggle("Keep all history", isOn: Binding(get: { historyLimit == 0 }, set: { historyLimit = $0 ? 0 : 1000 }))
                if historyLimit > 0 {
                    Stepper("Recent items  \(historyLimit)", value: $historyLimit, in: 100...5000, step: 100)
                }
                Menu {
                    ForEach([Reset.values, .functions, .tape]) { action in
                        Button(action.rawValue, role: .destructive) { confirm = action }
                    }
                } label: { Label("Clear notebook data", systemImage: "trash") }
            } header: { Text("Storage") } footer: {
                Text("The history limit applies to local notebooks when you calculate. Synced notebooks keep the full tape. Bookmarks are always kept.")
                    .foregroundStyle(palette.quiet)
            }
            Section {
                NavigationLink { SystemActionsView() } label: {
                    Label("Siri, Shortcuts and Spotlight", systemImage: "waveform")
                }
                .accessibilityIdentifier("SystemActions")
            }
            Section("About") {
                NavigationLink("Quick reference") { QuickReference() }
                LabeledContent("Commands", value: String(OperationRegistry.shared.count))
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")
            }
        }
        .navigationTitle("Settings")
        .confirmationDialog("Clear data in \(model.sessions.currentSession?.name ?? "this notebook")?",
                            isPresented: Binding(get: { confirm != nil }, set: { _ in confirm = nil }),
                            titleVisibility: .visible, presenting: confirm) { action in
            Button(action.rawValue, role: .destructive) {
                switch action {
                case .values: VariableStore.shared.clearSessionVariables()
                case .functions: FunctionRegistry.shared.clearSessionFunctions()
                case .tape: model.history.clearHistory()
                }
                if action != .tape { model.history.saveHistory() }
                model.sessions.showMemoryWarnings()
                model.resetForSession()
            }
        } message: { _ in Text(model.sessions.drive.connected ? "This also clears the selected data on connected devices." : "This can’t be undone. Other notebooks and shared variables are unaffected.") }
    }

    private var readoutSample: some View {
        let face = (MathCLITextFont(rawValue: font) ?? .rounded).design
        let sample = OperationResult.number(.pi).displayed(places: places)
        return HStack(spacing: 12) {
            Text("π ≈")
                .font(.system(.title3, design: .monospaced, weight: .medium))
                .foregroundStyle(palette.glow)
            Spacer(minLength: 0)
            Text(sample)
                .font(.system(.title, design: face, weight: .medium))
                .foregroundStyle(palette.readout(color))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.5)
        }
        .padding(.vertical, 9)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .listRowBackground(palette.screen)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sample readout of pi")
        .accessibilityValue(sample)
        .accessibilityIdentifier("ReadoutSample")
    }
}

private struct QuickReference: View {
    @Environment(\.palette) private var palette
    @Environment(CalculatorViewModel.self) private var model
    private let examples = [
        ("Arithmetic", "12 * (3 + 4)"), ("Previous answer", "ans / 2"),
        ("Variables", "radius = 12"), ("Power", "2^8"), ("Remainder", "17 % 5"),
        ("Pipeline", "add 3 4 | multiply 6"), ("Function", "def double x = multiply $x 2"),
        ("Radians", "sin(pi/2)"), ("Matrix", "det 2 1 2 3 4"),
        ("Graph", "plot 'x^2-4' -3 3"), ("Script in Files", "run budget.mathcli")
    ]
    var body: some View {
        List {
            Section {
                ForEach(examples, id: \.0) { item in
                    Button { model.use(item.1) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.0).foregroundStyle(palette.quiet)
                            Text(item.1).font(.system(.body, design: .monospaced))
                        }
                    }
                }
            } header: { Text("Tap an example to edit it") }
            Section {
                Text("Tap the keyboard to type a command. Tap the last expression to edit it, or the result to inspect, copy or bookmark it. AC clears the display and keeps your history.")
                Text("Put CSV, JSON and .mathcli files in the Math Zen folder in Files. Open a table directly from Library → Memory.")
            }
        }.navigationTitle("Quick reference")
    }
}

private struct ThemePicker: View {
    @Environment(CalculatorViewModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(ProStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @AppStorage("theme") private var selected = MathCLITheme.default.rawValue
    @State private var upgrade = false
    var body: some View {
        let actual = store.access.effectiveTheme(MathCLITheme(rawValue: selected) ?? .default)
        let columns = typeSize.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.adaptive(minimum: 145, maximum: 250), spacing: 16)]
        return ScrollView {
            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(MathCLITheme.allCases) { theme in
                    let finish = theme.palette(scheme)
                    let active = theme == actual
                    Button {
                        if store.access.allows(theme) { selected = theme.rawValue }
                        else { upgrade = true }
                    } label: {
                        VStack(alignment: .leading, spacing: 7) {
                            VStack(spacing: 0) {
                                HStack(alignment: .center) {
                                    MathMark().frame(width: 24, height: 24)
                                    Spacer()
                                    Text("42").font(.system(size: 30, weight: .medium, design: .rounded)).foregroundStyle(.white)
                                }
                                .padding(12).frame(height: 68)
                                .background(finish.screen)
                                HStack(spacing: 5) {
                                    ForEach([finish.key, finish.key, finish.symbolKey, finish.highlight].indices, id: \.self) { i in
                                        RoundedRectangle(cornerRadius: 8).fill([finish.key, finish.key, finish.symbolKey, finish.highlight][i])
                                            .frame(height: 26)
                                    }
                                }.padding(10).background(finish.deck)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 18))
                            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(active ? finish.tint : Color.secondary.opacity(0.2), lineWidth: active ? 3 : 1))
                            HStack {
                                Text(theme.displayName).font(.subheadline.weight(.medium))
                                Spacer(minLength: 3)
                                if active { Image(systemName: "checkmark.circle.fill").foregroundStyle(finish.tint) }
                                if !store.access.allows(theme) { LockLabel() }
                            }
                        }.environment(\.palette, finish)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(theme.displayName + (store.access.allows(theme) ? "" : " Pro, locked"))
                    .accessibilityAddTraits(active ? [.isSelected] : [])
                    .accessibilityIdentifier("Theme." + theme.rawValue)
                }
            }
            .padding(18)
        }
        .navigationTitle("Themes")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { model.sheet = nil }
                    .accessibilityIdentifier("CloseSheet")
            }
        }
        .navigationDestination(isPresented: $upgrade) { UpgradeView() }
    }
}

struct LockLabel: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "lock.fill").imageScale(.small)
            Text("Pro")
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.primary)
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(.secondary.opacity(0.12), in: Capsule())
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pro, locked")
    }
}

struct UpgradeView: View {
    @Environment(\.purchase) private var purchase
    @Environment(\.dismiss) private var dismiss
    @Environment(ProStore.self) private var store
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    var welcome = false

    private var headline: String {
        switch store.plan {
        case .lifetime: "Pro is yours"
        case .trial: "Your Pro trial"
        case .expired: "Your trial ended"
        case .free: "Math Zen Pro"
        }
    }

    private var caption: String {
        switch store.plan {
        case .lifetime: "Lifetime access"
        case .trial(let end): "Ends " + end.formatted(.dateTime.month(.abbreviated).day().hour().minute())
        case .expired: "Your work is still here."
        case .free: store.canStartTrial ? "7 days free" : "One purchase. No subscription."
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 8) {
            MathMark().frame(width: 38, height: 34)
            Text(headline)
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
                .accessibilityIdentifier("PlanHeading")
            Text(caption).font(.headline).foregroundStyle(palette.glow)
                .background {
                    // Preserve contrast when a long localized date reaches
                    // the decorative curve in a narrow window.
                    palette.screen.padding(-3).blur(radius: 3)
                }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .background(alignment: .trailing) {
            if !typeSize.isAccessibilitySize && !palette.contrast {
                Canvas { canvas, size in
                    let scale = min(size.height, size.width * 0.53) * 0.57
                    for ring in 0...7 {
                        var path = Path()
                        for i in 0...420 {
                            let t = Double(i) / 420 * 2 * Double.pi
                            let r = (0.54 + 0.4 * cos(5 * t)) * scale * (1 - 0.055 * Double(ring))
                            let a = t + 0.042 * Double(ring)
                            let p = CGPoint(x: size.width * 0.85 + r * cos(a), y: size.height * 0.45 + r * sin(a))
                            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                        }
                        canvas.stroke(path, with: .color(ring == 0 ? palette.highlight : palette.glow.opacity(0.65)),
                                      lineWidth: ring == 0 ? 1.8 : 1)
                    }
                }
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0.58), .init(color: .black, location: 0.88)],
                                     startPoint: .leading, endPoint: .trailing))
                .accessibilityHidden(true)
            }
        }
        .background(palette.screen)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func perk(_ icon: String, _ title: String, _ body: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title3.weight(.medium)).foregroundStyle(palette.tint)
                .frame(width: 32, height: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.semibold))
                Text(body).font(.subheadline).foregroundStyle(.primary.opacity(0.78))
            }
        }
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                hero
                perk("chart.xyaxis.line", "Graph up to six curves", "Add polar and parametric equations to your plots.")
                perk("square.stack.3d.up", "Ten guided calculators", "Geometry, data analysis and motion.")
                perk("function", "Unlimited recipes and three themes", "Save more formulas. Choose Graphite, Iris or Ochre.")
                if store.plan != .lifetime {
                    Divider()
                    disclosure
                    actions
                }
                if welcome {
                    Button(store.access.pro ? "Start calculating" : "Continue free") { dismiss() }
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityIdentifier("ContinueFree")
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Always free").font(.headline)
                    Text("All \(OperationRegistry.shared.count) commands, the scientific keypad, two Cartesian curves, analysis, notebooks, syncing and sharing. Keep eight themes, Everyday calculators and three recipe slots.")
                    Text("Saved recipes and notebooks stay accessible even after a trial ends.")
                }
                .font(.subheadline).foregroundStyle(.primary.opacity(0.76))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: 580)
        }
        .navigationTitle(welcome ? "Welcome" : (store.access.pro ? "Your plan" : "Free and Pro"))
        .task {
            if !store.checked { await store.refresh() }
            await store.loadProduct()
        }
    }

    @ViewBuilder private var disclosure: some View {
        if store.plan == .expired {
            Text("Continue with Free or unlock all Pro features for life. No subscription.").font(.subheadline)
        } else if let price = store.product?.displayPrice, store.canStartTrial || store.endDate != nil {
            Text("No automatic charge. When the trial ends, the Pro tools above lock. Keep them for \(price) once, or stay on Free.")
                .font(.subheadline)
                .accessibilityIdentifier("TrialTerms")
        } else if store.endDate != nil {
            Text("No automatic charge. At the end of your trial the Pro tools above lock.").font(.subheadline)
        }
    }

    private var actions: some View {
        VStack(spacing: 8) {
            if store.loading && store.product == nil { ProgressView("Checking the App Store") }
            if store.canStartTrial {
                Button {
                    Task { await store.startTrial { try await purchase($0) } }
                } label: {
                    Text("Start 7-day trial").font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 38)
                }
                .instrumentAction()
                .tint(palette.tint)
                .foregroundStyle(palette.night ? .black : .white)
                .accessibilityIdentifier("StartTrial")
            }
            if let product = store.product {
                let label = "Unlock Pro · \(product.displayPrice) once"
                if store.canStartTrial {
                    Button(label, action: buy).font(.body.weight(.semibold))
                        .frame(minHeight: 44).accessibilityIdentifier("PurchasePro")
                } else {
                    Button(action: buy) {
                        Text(label).font(.headline).frame(maxWidth: .infinity, minHeight: 38)
                    }
                    .instrumentAction().tint(palette.tint).foregroundStyle(palette.night ? .black : .white)
                    .accessibilityIdentifier("PurchasePro")
                }
            }
            if let message = store.message {
                Text(message).multilineTextAlignment(.center).font(.footnote).foregroundStyle(.primary.opacity(0.76))
            }
            if !store.loading && (store.product == nil || (store.plan == .free && store.trialProduct == nil)) {
                Button(store.product == nil ? "Retry App Store" : "Trial unavailable · Retry") {
                    Task { await store.loadProduct() }
                }.frame(minHeight: 44)
            }
            if store.busy { ProgressView() }
            Button("Restore Purchases") { Task { await store.restore() } }
                .font(.subheadline.weight(.medium)).frame(minHeight: 44).accessibilityIdentifier("Restore")
        }
        .disabled(store.busy || !store.checked).frame(maxWidth: .infinity)
    }

    private func buy() { Task { await store.purchase { try await purchase($0) } } }
}

private struct SystemActionsView: View {
    @Environment(\.palette) private var palette
    @State private var example = 0
    @State private var refreshing = false
    @State private var status: String?

    private var exampleCard: some View {
        let phrase = QuickMath.spokenExamples[example]
        let answer = (try? QuickMath.answer(phrase)) ?? "—"
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Ask Siri", systemImage: "waveform").font(.headline)
                Spacer()
                Text("\(example + 1) of \(QuickMath.spokenExamples.count)").font(.subheadline.monospacedDigit())
            }.foregroundStyle(palette.glow)
            Text("“Calculate with Math Zen”").font(.title3.bold()).fixedSize(horizontal: false, vertical: true)
            Label("“\(phrase)”", systemImage: "arrow.turn.down.right")
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack { exampleAnswer(answer); Spacer(minLength: 12); nextExample }
                VStack(alignment: .leading, spacing: 10) { exampleAnswer(answer); nextExample }
            }
        }
        .foregroundStyle(.white)
        .padding(20)
        .accessibilityElement(children: .contain)
        .listRowInsets(EdgeInsets())
        .listRowBackground(palette.screen)
    }

    private func exampleAnswer(_ answer: String) -> some View {
        Text(answer)
            .font(.system(.largeTitle, design: .rounded, weight: .semibold))
            .monospacedDigit().fixedSize()
            .accessibilityLabel("Result \(answer)")
            .accessibilityIdentifier("SiriExampleAnswer")
    }

    private var nextExample: some View {
        Button {
            example = (example + 1) % QuickMath.spokenExamples.count
        } label: {
            HStack(spacing: 6) {
                Text("Next example")
                Image(systemName: "arrow.right")
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14).frame(minHeight: 44)
            .controlGlass(responsive: true)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("NextSiriExample")
    }

    var body: some View {
        List {
            Section {
                exampleCard
                Text("Say “Open graphs in Math Zen” to continue your last graph.")
                ShortcutsLink()
            } footer: {
                Text("Add an action to a shortcut, then use it from the Home Screen, the share sheet or a supported Action button. Calculations use a blank workspace and leave your notebook alone.")
            }
            Section {
                Label("Calculate an Expression", systemImage: "plus.forwardslash.minus")
                Label("Open Graphing Calculator", systemImage: "chart.xyaxis.line")
                Label("Open Scientific Calculator", systemImage: "function")
                Label("Look Up a Math Command", systemImage: "book")
                Label("Format an Equation", systemImage: "textformat.superscript")
            } header: { Text("Available actions") }
            Section {
                Text("Search for “Graphing calculator” or a command like “Mean”. Tap a result to see its example and arguments.")
                Button("Refresh command index") {
                    refreshing = true
                    Task {
                        defer { refreshing = false }
                        do {
                            try await CatalogSpotlight.update(force: true)
                            if let count = try await CatalogSpotlight.indexedCount() {
                                status = count == MathDiscovery.cards.count
                                    ? "Spotlight found all \(count) commands and tools."
                                    : "Spotlight is updating the catalog. Check Search in system settings if results don’t appear."
                            } else {
                                status = "Spotlight indexing is unavailable on this device."
                            }
                        } catch { status = "Couldn’t refresh Spotlight. Try again later." }
                    }
                }.disabled(refreshing)
                if let status { Text(status).font(.footnote).foregroundStyle(.secondary) }
            } header: { Text("Spotlight") } footer: {
                Text("Math Zen indexes its built-in commands and tools. Your calculations, notebooks and history stay out of search.")
            }
        }
        .navigationTitle("System actions")
    }
}
