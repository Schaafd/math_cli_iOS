import SwiftUI
import SwiftData
import AuthenticationServices
import Combine
import AppIntents
import CoreSpotlight

@main
struct MathCLIApp: App {
    var body: some Scene {
        WindowGroup {
            StorageRoot()
                .defaultAppStorage(WorkspaceDefaults.current)
        }
    }
}

/// A failed disk migration must never silently replace a notebook library
/// with an empty in-memory store.
private struct StorageRoot: View {
    @State private var model: CalculatorViewModel?
    @State private var container: ModelContainer?
    @State private var failed = false
    @State private var temporary = false
    @State private var store = ProStore()
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var textSize

    // SKTestSession must own the first StoreKit connection in hosted unit
    // tests. An app-level listener could otherwise consume test updates or
    // cache the production storefront before the local fixture loads.
    private var unitTestHost: Bool { WorkspaceDefaults.hostingTests }

    private var preferredSize: DynamicTypeSize {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-UITestMode"), args.contains("-UITestLarge") { return .accessibility4 }
        #endif
        return textSize
    }

    var body: some View {
        Group {
            if let container, let model {
                ContentView()
                    .modelContainer(container)
                    .environment(\.dynamicTypeSize, preferredSize)
                    .environment(model)
                    .environment(model.sessions)
                    .environment(store)
                    .onReceive(NotificationCenter.default.publisher(for: ASAuthorizationAppleIDProvider.credentialRevokedNotification)) { _ in
                        if !unitTestHost { model.sessions.drive.signOut() }
                    }
                    .task(id: phase == .active && model.sessions.drive.connected) {
                        if !temporary && phase == .active && !unitTestHost {
                            await model.sessions.drive.watch()
                        }
                    }
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if temporary {
                            Text("Temporary notebook · Export before closing")
                                .font(.caption.bold()).frame(maxWidth: .infinity).padding(6)
                                .background(.orange, in: Rectangle()).foregroundStyle(.black)
                        }
                    }
            } else if failed {
                ContentUnavailableView {
                    Label("Can’t open notebooks", systemImage: "externaldrive.badge.exclamationmark")
                } description: {
                    Text("Your saved notebooks haven’t been replaced. Check available storage, then try again.")
                } actions: {
                    Button("Try Again") { open(inMemory: false) }.buttonStyle(.borderedProminent)
                    Button("Use a Temporary Notebook") { open(inMemory: true) }
                }
            } else {
                ProgressView("Opening notebooks")
                    .task {
                        #if DEBUG
                        if WorkspaceDefaults.testingUI || unitTestHost {
                            open(inMemory: true, testing: true)
                            return
                        }
                        #endif
                        open(inMemory: false)
                    }
            }
        }
        .task { if !unitTestHost { await store.listen() } }
        .onContinueUserActivity(CSSearchableItemActionType, perform: CatalogSpotlight.open)
        .task {
            guard !unitTestHost, !WorkspaceDefaults.testingUI else { return }
            MathAppShortcuts.updateAppShortcutParameters()
            try? await CatalogSpotlight.update()
        }
        .task { if !unitTestHost { await store.refresh() } }
        .task(id: store.endDate) { if !unitTestHost { await store.watchExpiry() } }
        .onChange(of: phase) { _, newPhase in
            if newPhase == .active {
                if !unitTestHost { Task { await store.refresh() } }
            } else { model?.history.saveHistory() }
        }
    }

    private func open(inMemory: Bool, testing: Bool = false) {
        do {
            let config = ModelConfiguration(isStoredInMemoryOnly: inMemory)
            let data = try ModelContainer(for: Session.self, HistoryEntry.self, configurations: config)
            let sessions = SessionManager(modelContext: data.mainContext)
            #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            if WorkspaceDefaults.testingUI, let index = arguments.firstIndex(of: "-UITestDiscovery"),
               arguments.indices.contains(index + 1) {
                let activity = NSUserActivity(activityType: CSSearchableItemActionType)
                activity.userInfo = [CSSearchableItemActivityIdentifier: MathDiscovery.prefix + arguments[index + 1]]
                CatalogSpotlight.open(activity)
            }
            #endif
            sessions.drive.available = !inMemory || testing
            model = CalculatorViewModel(sessions: sessions)
            container = data
            temporary = inMemory && !testing
            failed = false
        } catch {
            failed = true
        }
    }
}

struct ContentView: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(CalculatorViewModel.self) private var model
    @Environment(ProStore.self) private var store
    @AppStorage("theme") private var selectedTheme = MathCLITheme.default.rawValue
    @AppStorage("enableHaptics") private var haptics = true
    @AppStorage("sawProWelcome") private var sawWelcome = false
    @AppStorage("calculatorInputPanel") private var panel = CalculatorInputPanel.calculator.rawValue
    @State private var welcome = false
    @State private var openedFromShortcut = false
    private let router = CalculationRouter.shared

    // Wait for any existing editor or share sheet to finish. A Spotlight
    // selection should never discard a draft that's still being edited.
    private func openRequestedTool() {
        guard model.sheet == nil, !model.graphing, !welcome,
              let destination = router.take(router.pending) else { return }
        openedFromShortcut = true
        model.dismissKeyboard &+= 1
        switch destination {
        case .graph: model.graphing = true
        case .scientific: panel = CalculatorInputPanel.scientific.rawValue
        case .library(let name): model.sheet = .reference(name)
        }
    }

    private var theme: MathCLITheme {
        store.access.effectiveTheme(MathCLITheme(rawValue: selectedTheme) ?? .default)
    }

    private var palette: InstrumentPalette {
        contrast == .increased ? MathCLITheme.highContrast.palette(.dark) : theme.palette(scheme)
    }

    var body: some View {
        @Bindable var model = model
        @Bindable var history = model.history
        CalculatorView()
            .onChange(of: router.pending, initial: true) { _, request in
                if request?.destination == .graph && model.graphing { _ = router.take(request) }
                else { openRequestedTool() }
            }
            .fullScreenCover(isPresented: $model.graphing, onDismiss: openRequestedTool) {
                if let session = model.sessions.currentSession {
                    GraphWorkspace(session: session)
                        .environment(\.palette, palette)
                        .preferredColorScheme(contrast == .increased ? .dark : theme.preferredColorScheme)
                }
            }
            .task(id: store.checked) {
                // Show an optional offer only when both real products have
                // loaded. Never interrupt a calculation or block offline use.
                guard store.checked, !sawWelcome, !WorkspaceDefaults.hostingTests, !WorkspaceDefaults.testingUI else { return }
                if store.plan != .free { sawWelcome = true; return }
                await store.loadProduct()
                guard !Task.isCancelled, !openedFromShortcut, store.canStartTrial, model.sheet == nil, !model.graphing,
                      model.input.isEmpty, model.keyPress == 0, model.success == 0 else { return }
                welcome = true
            }
            .sheet(isPresented: $welcome, onDismiss: openRequestedTool) {
                NavigationStack {
                    UpgradeView(welcome: true)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button { welcome = false } label: { Image(systemName: "xmark") }
                                    .accessibilityLabel("Close")
                            }
                        }
                }
                .onAppear { sawWelcome = true }
                .environment(\.palette, palette)
                .tint(palette.tint)
                .preferredColorScheme(contrast == .increased ? .dark : theme.preferredColorScheme)
                .presentationDragIndicator(.visible)
            }
            .sheet(item: $model.sheet, onDismiss: openRequestedTool) { destination in
                NavigationStack {
                    Group {
                        switch destination {
                        case .notebooks: NotebookList()
                        case .history: HistoryView()
                        case .settings: SettingsView()
                        case .commands: OperationBrowserView()
                        case .reference(let name): OperationBrowserView(reference: name)
                        case .memory: MemoryView().navigationTitle("Memory")
                        case .recipes: RecipesView().navigationTitle("Recipes")
                        case .pro: UpgradeView()
                        case .detail(let id): CalculationRoute(id: id)
                        case .share(let rows): ShareStudio(rows: rows)
                        }
                    }
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { model.sheet = nil }
                                .accessibilityIdentifier("CloseSheet")
                        }
                    }
                }
                .environment(\.palette, palette)
                .tint(palette.tint)
                .presentationDragIndicator(.visible)
                .preferredColorScheme(contrast == .increased ? .dark : theme.preferredColorScheme)
            }
            .alert("Notebook storage", isPresented: Binding(
                get: { history.saveError != nil }, set: { if !$0 { history.saveError = nil } })) {
                Button("OK", role: .cancel) { history.saveError = nil }
            } message: { Text(history.saveError ?? "") }
            .sensoryFeedback(.selection, trigger: model.keyPress) { _, _ in haptics }
            .sensoryFeedback(.impact(weight: .medium), trigger: model.success) { _, _ in haptics }
            .sensoryFeedback(.error, trigger: model.failure) { _, _ in haptics }
            .environment(\.palette, palette)
            .preferredColorScheme(contrast == .increased ? .dark : theme.preferredColorScheme)
    }
}
