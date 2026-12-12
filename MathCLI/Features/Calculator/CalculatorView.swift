import SwiftUI
import UIKit

struct CalculatorView: View {
    @Environment(CalculatorViewModel.self) private var model
    @Environment(SessionManager.self) private var sessions
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("workspaceMode") private var mode = WorkspaceMode.automatic.rawValue
    @AppStorage("calculatorPanelHeight") private var padHeight = 0.0
    @AppStorage("enableSuggestions") private var suggestions = true
    @AppStorage("decimalPlaces") private var places = 10
    @AppStorage("calculatorTextFont") private var font = MathCLITextFont.rounded.rawValue
    @AppStorage("calculatorTextColor") private var color = MathCLITextColor.theme.rawValue
    @FocusState private var typing: Bool
    @State private var keyboardRequest: Task<Void, Never>?
    #if DEBUG
    var testDivisions: [CGRect]?
    #endif

    var body: some View {
        GeometryReader { proxy in
            let layout = layout(for: proxy)
            ZStack(alignment: .topLeading) {
                screen(size: layout.display.size, separateControls: typing && layout.controls.height > 0)
                    .frame(width: layout.display.width, height: layout.display.height)
                    .position(x: layout.display.midX, y: layout.display.midY)
                if layout.controls.height > 0 {
                    if typing {
                        commandAccessories
                            .frame(width: layout.controls.width, height: layout.controls.height)
                            .position(x: layout.controls.midX, y: layout.controls.midY)
                    } else {
                        CalculatorKeypad(size: layout.controls.size, split: layout.split, safeArea: proxy.safeAreaInsets,
                                         onSubmit: submit, onType: { typing = true })
                            .position(x: layout.controls.midX, y: layout.controls.midY)
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .background(palette.screen.ignoresSafeArea())
        .tint(palette.glow)
        .onChange(of: sessions.currentSession?.id) { _, _ in model.resetForSession() }
        .onChange(of: model.requestKeyboard) { _, _ in
            keyboardRequest?.cancel()
            keyboardRequest = Task {
                // Give the system sheet a chance to hand first responder back.
                try? await Task.sleep(for: .milliseconds(350))
                if !Task.isCancelled && model.sheet == nil { typing = true }
            }
        }
        .onChange(of: model.sheet?.id) { _, id in
            if id != nil { typing = false }
        }
        .task(id: model.input) {
            guard !model.input.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }
            model.refreshPreview()
        }
        .task(id: model.copied) {
            guard model.copied else { return }
            try? await Task.sleep(for: .seconds(1.3))
            if !Task.isCancelled { model.copied = false }
        }
        .onDisappear { keyboardRequest?.cancel() }
        .onChange(of: model.error) { _, error in
            if let error { UIAccessibility.post(notification: .announcement, argument: error) }
        }
        .onChange(of: model.success) { _, _ in
            if let text = model.last?.result { UIAccessibility.post(notification: .announcement, argument: String(text.prefix(200))) }
        }
    }

    private func layout(for proxy: GeometryProxy) -> WorkspaceGeometry {
        var folds = WorkspaceGeometry.divisions(in: proxy)
        #if DEBUG
        if let testDivisions { folds = testDivisions }
        #endif
        return WorkspaceGeometry.resolve(size: proxy.size, regular: sizeClass == .regular,
                                         mode: WorkspaceMode(rawValue: mode) ?? .automatic,
                                         typing: typing, divisions: folds, preferredHeight: padHeight)
    }

    private func screen(size: CGSize, separateControls: Bool) -> some View {
        let compact = size.height < 275
        let tiny = size.height < 174
        let inset: CGFloat = size.width < 335 ? 12 : 20
        let hideHeader = tiny && typing
        let showAccessories = typing && !separateControls && suggestions && size.height >= 245
        let latest = model.last
        let readout = model.input.isEmpty && !typing ? latest : nil
        let numeric = readout.flatMap { entry -> String? in
            guard let value = entry.value, value.scalar != nil else { return nil }
            return value.displayed(places: places)
        }
        return VStack(spacing: 0) {
            if !hideHeader { header(inset: inset).padding(.top, compact ? 0 : 4) }
            if !tiny {
                TapeView(latestOnDisplay: numeric != nil, typing: typing, inset: inset, places: places)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            } else {
                Spacer(minLength: 0)
            }
            if model.error != nil || (!tiny && (numeric != nil || model.preview != nil || model.copied)) {
                contextLine(number: numeric, latest: readout, compact: compact)
                    .padding(.horizontal, inset)
            }
            entryRow(number: numeric, latest: readout, compact: compact || typing)
                .padding(.horizontal, inset)
                .padding(.top, compact ? 0 : 3)
                .padding(.bottom, compact || typing ? 4 : 15)
            if showAccessories {
                commandAccessories.padding(.horizontal, inset).padding(.bottom, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
    }

    private func header(inset: CGFloat) -> some View {
        HStack(spacing: 8) {
            Button { model.sheet = .notebooks } label: {
                HStack(spacing: 9) {
                    MathMark().frame(width: 30, height: 28)
                    Text(sessions.currentSession?.name ?? "Math CLI")
                        .font(.system(.headline, design: .rounded, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .minimumScaleFactor(0.82)
                    Image(systemName: "chevron.down").font(.caption2.bold()).foregroundStyle(palette.glow)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Notebooks")
            .accessibilityValue(sessions.currentSession?.name ?? "")
            .accessibilityIdentifier("Notebooks")
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                Button { model.sheet = .history } label: {
                    Image(systemName: "clock.arrow.circlepath").frame(width: 44, height: 44)
                }
                .accessibilityLabel("History and bookmarks")
                .accessibilityIdentifier("History")
                Button { model.sheet = .settings } label: {
                    Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("Settings")
            }
            .font(.system(.body, weight: .medium))
            .background(.white.opacity(0.085), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.11)))
            .fixedSize()
        }
        .padding(.horizontal, inset)
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(height: 48)
    }

    @ViewBuilder
    private func contextLine(number: String?, latest: HistoryEntry?, compact: Bool) -> some View {
        if let error = model.error {
            Button { model.openCommands(model.input.split(separator: " ").first.map(String.init) ?? "") } label: {
                HStack(spacing: 7) {
                    Image(systemName: "exclamationmark.circle.fill")
                    Text(error).font(.callout.weight(.medium)).lineLimit(compact ? 1 : 3)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption)
                }
                .foregroundStyle(palette.error)
                .frame(minHeight: 36)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("CalculationError")
            .accessibilityHint("Open the command library")
        } else {
            HStack(spacing: 10) {
                if model.copied {
                    Label("Copied", systemImage: "checkmark").font(.footnote.weight(.semibold))
                }
                Spacer(minLength: 0)
                if let preview = model.preview {
                    Text("≈ " + preview.displayed(places: places))
                        .font(.system(.title3, design: .rounded, weight: .medium))
                        .monospacedDigit()
                        .accessibilityLabel("Preview " + preview.displayed(places: places))
                        .accessibilityIdentifier("Preview")
                } else if let latest, number != nil {
                    Button { model.use(latest.command) } label: {
                        Text(latest.command).font(.system(.body, design: .monospaced))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Edit " + latest.command)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(palette.glow)
        }
    }

    private func entryRow(number: String?, latest: HistoryEntry?, compact: Bool) -> some View {
        let long = model.input.count > 12
        let idle = model.input.isEmpty && !typing
        let placeholder = idle && latest != nil && number == nil ? "Calculate" : "0"
        let size: CGFloat = typing ? 25 : (compact ? 37 : (long ? 35 : 56))
        let face = (MathCLITextFont(rawValue: font) ?? .rounded).design
        return HStack(spacing: 9) {
            Button { typing.toggle() } label: {
                Image(systemName: typing ? "keyboard.chevron.compact.down" : "keyboard")
                    .font(.system(.title3, weight: .medium)).frame(width: 46, height: 46)
                    .background(.white.opacity(0.08), in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.13)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(typing ? "Show keypad" : "Type a command")
            .accessibilityIdentifier("Keyboard")
            ZStack(alignment: .trailing) {
                TextField("", text: Binding(get: { model.input }, set: { model.edit($0) }),
                          prompt: Text(typing ? "Expression or command" : "").foregroundColor(.white.opacity(0.68)))
                    .font(.system(size: typing && model.input.isEmpty ? 17 : size, weight: .medium, design: face))
                    .multilineTextAlignment(typing ? .leading : .trailing)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .keyboardType(.asciiCapable)
                    .submitLabel(.go)
                    .focused($typing)
                    .onSubmit(submit)
                    .foregroundStyle(palette.readout(color))
                    .accessibilityLabel("Expression or command")
                    .accessibilityIdentifier("CalculatorInput")
                if idle {
                    if let latest, let number {
                        Button { model.sheet = .detail(latest) } label: {
                            Text(number)
                                .font(.system(size: size, weight: .medium, design: face))
                                .contentTransition(.numericText())
                                .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: number)
                                .lineLimit(1)
                                .minimumScaleFactor(0.37)
                                .frame(minHeight: 44)
                                .foregroundStyle(palette.readout(color))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Result " + number)
                        .accessibilityIdentifier("LatestResult")
                        .contextMenu { EntryActions(entry: latest) }
                    } else {
                        Text(placeholder)
                            .font(.system(size: placeholder == "0" ? size : 22, weight: .medium, design: face))
                            .foregroundStyle(placeholder == "0" ? palette.readout(color) : .white.opacity(0.65))
                            .allowsHitTesting(false)
                    }
                }
            }
            .monospacedDigit()
            .frame(maxWidth: .infinity)
            .frame(height: compact ? 48 : 69)
            if typing {
                Button(action: submit) {
                    Image(systemName: "arrow.up").font(.headline.bold())
                        .frame(width: 44, height: 44)
                        .background(palette.highlight, in: Circle())
                        .foregroundStyle(Color(rgb: 0x182126))
                }
                .buttonStyle(.plain)
                .disabled(model.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(model.input.isEmpty ? 0.55 : 1)
                .accessibilityIdentifier("ExecuteButton")
                .accessibilityLabel("Calculate")
            }
        }
    }

    private func submit() {
        if !model.input.isEmpty {
            model.submit()
            if model.error == nil { typing = false }
        } else if model.last == nil && !typing {
            model.edit("0")
            model.submit()
        }
    }

    private var commandAccessories: some View {
        let text = model.input
        let results = text.isEmpty || text.contains(where: \.isWhitespace) ? [] :
            Array(OperationRegistry.shared.searchOperations(query: text).prefix(4).map(\.0))
        return ScrollView(.horizontal) {
            HStack(spacing: 8) {
                Button { model.openCommands() } label: {
                    Label("Library", systemImage: "square.grid.2x2").font(.subheadline.weight(.semibold))
                }.accessibilityIdentifier("OpenLibrary")
                ForEach(results, id: \.self) { suggestion in
                    Button(suggestion) { model.edit(suggestion + " ") }
                }
                ForEach(["ans", "$", "|", "(", ")", "=", ",", "[", "]", "^"], id: \.self) { symbol in
                    Button(symbol) { model.edit(text + symbol) }
                }
            }
            .buttonStyle(SuggestionStyle())
        }
        .scrollIndicators(.hidden)
        .frame(height: 44)
    }
}

private struct SuggestionStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .lineLimit(1)
            .font(.system(.callout, design: .monospaced, weight: .medium))
            .padding(.horizontal, 11).frame(minWidth: 44, minHeight: 44)
            .foregroundStyle(palette.glow)
            .background(.white.opacity(configuration.isPressed ? 0.2 : 0.09), in: RoundedRectangle(cornerRadius: 13))
    }
}

private struct TapeView: View {
    @Environment(CalculatorViewModel.self) private var model
    @Environment(\.palette) private var palette
    let latestOnDisplay: Bool
    let typing: Bool
    let inset: CGFloat
    let places: Int

    var body: some View {
        let entries = model.visible
        let rows = entries.dropFirst(latestOnDisplay ? 1 : 0)
        if entries.isEmpty && model.input.isEmpty && !typing {
            SineStarter {
                model.edit("plot sin -6 6")
                model.submit()
            }
            .padding(.vertical, 6)
            .frame(maxWidth: 640)
        } else if rows.count == 1, let entry = rows.first, case .plot(let graph) = entry.value {
            plot(entry, graph: graph).padding(.horizontal, inset).padding(.vertical, 6)
        } else if !rows.isEmpty {
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(rows.reversed()) { entry in
                            if case .plot(let graph) = entry.value {
                                plot(entry, graph: graph).frame(height: 142)
                            } else {
                                historyLine(entry)
                            }
                        }
                        Color.clear.frame(height: 1).id("End")
                    }
                    .padding(.horizontal, inset).padding(.top, 8)
                }
                .defaultScrollAnchor(.bottom)
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: rows.first?.id) { _, _ in scroll.scrollTo("End", anchor: .bottom) }
            }
        } else {
            Color.clear
        }
    }

    private func historyLine(_ entry: HistoryEntry) -> some View {
        let value = entry.value
        let displayed = value?.summary(places: places) ?? entry.result
        return Button { model.sheet = .detail(entry) } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    commandLabel(entry).fixedSize()
                    Spacer(minLength: 0)
                    Text(String(displayed.prefix(46))).fixedSize()
                        .font(.system(.title3, design: .rounded, weight: .medium)).monospacedDigit()
                }
                VStack(alignment: .trailing, spacing: 5) {
                    commandLabel(entry).frame(maxWidth: .infinity, alignment: .leading)
                    Text(String(displayed.prefix(160))).lineLimit(2)
                        .font(.system(.body, design: .rounded, weight: .medium)).monospacedDigit()
                }
            }
            .lineLimit(1)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(entry.command + ", result " + String(displayed.prefix(250)))
        .accessibilityIdentifier("TapeEntry")
        .contextMenu { EntryActions(entry: entry) }
    }

    private func commandLabel(_ entry: HistoryEntry) -> some View {
        HStack(spacing: 7) {
            if entry.isBookmarked { Image(systemName: "bookmark.fill").font(.caption).foregroundStyle(palette.highlight) }
            Text(String(entry.command.prefix(80))).font(.system(.subheadline, design: .monospaced))
        }
        .foregroundStyle(palette.glow)
    }

    private func plot(_ entry: HistoryEntry, graph: PlotSnapshot) -> some View {
        Button { model.sheet = .detail(entry) } label: {
            VStack(spacing: 5) {
                HStack {
                    commandLabel(entry)
                    Spacer()
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.footnote)
                }
                .lineLimit(1)
                ResultChart(graph: graph, miniature: true).allowsHitTesting(false)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Inspect " + graph.summary)
        .accessibilityIdentifier("InspectPlot")
        .contextMenu { EntryActions(entry: entry) }
    }
}

struct EntryActions: View {
    @Environment(CalculatorViewModel.self) private var model
    let entry: HistoryEntry
    var body: some View {
        Button { model.use(entry.command) } label: { Label("Edit calculation", systemImage: "pencil") }
        Button {
            UIPasteboard.general.string = entry.copyText
            model.copied = true
        } label: { Label("Copy result", systemImage: "doc.on.doc") }
        Button { model.history.toggleBookmark(entry) } label: {
            Label(entry.isBookmarked ? "Remove bookmark" : "Bookmark", systemImage: entry.isBookmarked ? "bookmark.slash" : "bookmark")
        }
        ShareLink(item: "\(entry.command)\n\(entry.copyText)")
    }
}
