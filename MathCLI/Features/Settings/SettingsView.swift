import SwiftUI
import StoreKit

struct SettingsView: View {
    @Environment(CalculatorViewModel.self) private var model
    @Environment(ProStore.self) private var store
    @Environment(\.palette) private var palette
    @AppStorage("theme") private var theme = MathCLITheme.default.rawValue
    @AppStorage("calculatorTextFont") private var font = MathCLITextFont.rounded.rawValue
    @AppStorage("calculatorTextColor") private var color = MathCLITextColor.theme.rawValue
    @AppStorage("decimalPlaces") private var places = 10
    @AppStorage("enableHaptics") private var haptics = true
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
                            Text(store.access.pro ? "Math CLI Pro" : "Math CLI Free").font(.headline)
                            Text(store.access.pro ? "One-time purchase" : "Compare Free and Pro").font(.subheadline).foregroundStyle(palette.quiet)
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
                Toggle("Automatic keypad height", isOn: Binding(get: { padHeight == 0 }, set: { padHeight = $0 ? 0 : 360 }))
                if padHeight > 0 {
                    Slider(value: $padHeight, in: 302...560, step: 2) { Text("Keypad height") }
                        minimumValueLabel: { Image(systemName: "minus") } maximumValueLabel: { Image(systemName: "plus") }
                }
            } header: { Text("Workspace") } footer: {
                Text("Automatic adapts to your window. Duo puts the keypad beside your work when space allows. On a partially open iPhone Duo the fold sets the split.")
                    .foregroundStyle(palette.quiet)
            }
            Section {
                Toggle("Suggest commands", isOn: $suggestions)
                Toggle("Haptic feedback", isOn: $haptics)
            } header: { Text("Calculator") } footer: {
                Text("Trigonometric functions use radians.")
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
                Text("Put CSV, JSON and .mathcli files in the Math CLI folder in Files. Open a table directly from Library → Memory.")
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
    @Environment(ProStore.self) private var store
    @Environment(\.palette) private var palette
    private let extras = [
        ("square.stack.3d.up", "10 more guided calculators", "Geometry, data analysis and motion with editable inputs."),
        ("function", "Unlimited saved recipes", "Keep your own reusable formulas with named fields."),
        ("swatchpalette", "Three exclusive themes", "Graphite, Iris and Ochre.")
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                VStack(alignment: .leading, spacing: 12) {
                    MathMark().frame(width: 46, height: 38)
                    Text(store.access.pro ? "Pro is active" : "Math CLI Pro")
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .accessibilityIdentifier("PlanHeading")
                    Text("One purchase. No subscription.")
                        .font(.headline).foregroundStyle(palette.glow)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(.white)
                .background(palette.screen, in: RoundedRectangle(cornerRadius: 26))
                VStack(alignment: .leading, spacing: 6) {
                    Text("Included free").font(.headline)
                    Text("All \(OperationRegistry.shared.count) commands, graphs, notebooks, variables, functions, file exchange and Duo. Eight themes, the Everyday pack and three saved recipes.")
                        .foregroundStyle(.primary.opacity(0.72))
                }
                Divider()
                Text("Pro adds").font(.headline)
                ForEach(extras, id: \.0) { row in
                    HStack(alignment: .top, spacing: 15) {
                        Image(systemName: row.0).font(.title3).foregroundStyle(palette.tint).frame(width: 30)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.1).font(.body.weight(.semibold))
                            Text(row.2).foregroundStyle(.primary.opacity(0.72)).font(.subheadline)
                        }
                    }
                }
                if !store.access.pro {
                    VStack(spacing: 12) {
                        if store.loading { ProgressView("Checking price") }
                        else if let product = store.product {
                            Button {
                                Task { await store.purchase { try await purchase($0) } }
                            } label: {
                                Text("Unlock Pro · \(product.displayPrice)")
                                    .frame(maxWidth: .infinity).padding(.vertical, 7)
                            }
                            .font(.headline)
                            .buttonStyle(.borderedProminent)
                            .tint(palette.tint)
                            .foregroundStyle(palette.night ? .black : .white)
                            .accessibilityIdentifier("PurchasePro")
                        }
                        if let message = store.message {
                            Text(message).multilineTextAlignment(.center).font(.footnote).foregroundStyle(.primary.opacity(0.72))
                        }
                        if store.product == nil && !store.loading {
                            Button("Retry App Store") { Task { await store.loadProduct() } }.frame(minHeight: 44)
                        }
                        if store.busy { ProgressView() }
                        Button("Restore Purchases") { Task { await store.restore() } }
                            .frame(minHeight: 44).accessibilityIdentifier("Restore")
                    }.disabled(store.busy).frame(maxWidth: .infinity)
                }
            }
            .padding(18).frame(maxWidth: 580)
        }
        .navigationTitle(store.access.pro ? "Your plan" : "Free and Pro")
        .task { await store.loadProduct() }
    }
}
