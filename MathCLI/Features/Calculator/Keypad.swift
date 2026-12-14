import SwiftUI

struct CalculatorKeypad: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(CalculatorViewModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("pinnedCommands") private var pinnedCommands = ""
    @AppStorage("calculatorInputPanel") private var selectedPanel = CalculatorInputPanel.calculator.rawValue
    let size: CGSize
    let split: Bool
    var docked = false
    let safeArea: EdgeInsets
    let onSubmit: () -> Void
    let onType: () -> Void

    @AppStorage("scienceLayer") private var selectedLayer = ScientificLayer.primary.rawValue
    @AppStorage("scienceDegrees") private var degrees = false
    @State private var showMemory = false

    private var layer: ScientificLayer { ScientificLayer(rawValue: selectedLayer) ?? .primary }
    private var automatic: Bool { docked || size.width >= 620 || (split && size.height >= 558 && size.width >= 272) }
    private var science: Bool { automatic || selectedPanel == CalculatorInputPanel.scientific.rawValue }
    private var sideKeys: Bool { size.width >= 620 || (science && size.width >= 378 && size.height < 398) }
    private var twoRows: Bool { science && !sideKeys && size.width >= 272 && size.height >= 398 }
    private var strip: Bool { science && !sideKeys && !twoRows }
    private var keypadSize: CGFloat { min(size.width, sideKeys ? 900 : 510) }
    private var tight: Bool { size.height < 340 || (science && size.height < 440) }
    private var pad: CGFloat { tight ? 6 : 11 }
    private var toolHeight: CGFloat { tight ? 44 : 48 }
    private var rows: CGFloat { twoRows ? 7 : (strip ? 6 : 5) }
    private var available: CGFloat { min(twoRows ? 820 : 640, size.height) - 2 * pad - toolHeight }
    private var space: CGFloat {
        let ideal = round((size.height - 280) / 18 + 4)
        let horizontal: CGFloat = sideKeys ? (keypadSize - 36 - 265) / 6 : (keypadSize - 36 - 220) / 4
        return max(5, min(13, horizontal, ideal, floor((available - 44 * rows) / rows)))
    }
    private var rowHeight: CGFloat { min(94, max(44, floor(available / rows) - space)) }

    private let keypad = [
        ["AC", "()", "delete", "÷"],
        ["7", "8", "9", "×"],
        ["4", "5", "6", "−"],
        ["1", "2", "3", "+"],
        ["±", "0", ".", "="]
    ]
    var body: some View {
        // When the system controls occupy a side column, end the instrument
        // at that boundary, just like the graph. Never leave an apparent
        // extra column of blank keys underneath the status area.
        let sideBar = max(safeArea.leading, safeArea.trailing) >= 44 && min(safeArea.leading, safeArea.trailing) < 12
        let rim = UnevenRoundedRectangle(topLeadingRadius: split ? 26 : 30,
                                          bottomLeadingRadius: split ? 26 : 0,
                                          bottomTrailingRadius: 0, topTrailingRadius: split ? 0 : 30)
        ZStack {
            Group {
                if sideBar {
                    RoundedRectangle(cornerRadius: 26)
                        .fill(palette.deck)
                        .overlay(RoundedRectangle(cornerRadius: 26)
                            .strokeBorder(.white.opacity(palette.night ? 0.11 : 0.68), lineWidth: 1))
                        .padding(.horizontal, 4)
                        .padding(.bottom, -min(safeArea.bottom, 4))
                } else {
                    rim.fill(palette.deck)
                        .overlay(rim.strokeBorder(.white.opacity(palette.night ? 0.11 : 0.68), lineWidth: 1))
                        .padding(.trailing, -safeArea.trailing - 3)
                        .padding(.bottom, split ? -safeArea.bottom : -safeArea.bottom - 8)
                        .padding(.top, split ? -safeArea.top : 0)
                        .padding(.leading, split ? 0 : -safeArea.leading - 3)
                }
            }.allowsHitTesting(false)
            if keypadSize < 264 {
                narrowKeypad
            } else {
                ViewThatFits(in: .vertical) {
                    buttons
                    ScrollView { buttons }.scrollBounceBehavior(.basedOnSize)
                }
                .frame(maxWidth: keypadSize)
            }
        }
        .frame(width: size.width, height: size.height)
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: science)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: selectedLayer)
    }

    /// A sliver of a window near an active fold should still have usable
    /// digits. Keep arithmetic in one row where possible, never shrink targets.
    private var narrowKeypad: some View {
        let keys = ["AC", "()", "delete", "7", "8", "9", "4", "5", "6", "1", "2", "3",
                    "±", "0", ".", "÷", "×", "−", "+", "="]
        let columns = max(1, min(3, Int((keypadSize - 7) / 49)))
        return ScrollView {
            VStack(spacing: 6) {
                HStack {
                    Button { model.openCommands() } label: {
                        Image(systemName: "square.grid.2x2").frame(width: 44, height: 44).fullControlArea()
                    }
                    .accessibilityIdentifier("OpenLibrary")
                    .accessibilityLabel("Command library")
                    if columns > 1 { quickKey("ans", "Ans", label: "Previous answer") }
                }
                .foregroundStyle(palette.tint).buttonStyle(.plain)
                layerControls
                scientificStrip.frame(height: 46)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 44), spacing: 5), count: columns), spacing: 5) {
                    ForEach(keys, id: \.self) { key in
                        keyButton(key, style: .forKey(key))
                            .frame(height: 46)
                    }
                }
            }
            .padding(6)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var buttons: some View {
        VStack(spacing: space) {
            tools
            if strip { scientificStrip.frame(height: rowHeight) }
            if twoRows {
                VStack(spacing: space) {
                    ForEach(0..<2, id: \.self) { row in
                        HStack(spacing: space) {
                            ForEach(0..<5, id: \.self) { column in
                                keyButton(layer.keys[row * 5 + column], style: .function)
                            }
                        }
                        .frame(height: rowHeight)
                    }
                }
                .gesture(changeLayer)
            }
            ForEach(keypad.indices, id: \.self) { row in
                HStack(spacing: space) {
                    if sideKeys {
                        ForEach(0..<2, id: \.self) { column in
                            keyButton(layer.keys[row + 5 * column], style: .function)
                        }
                        Divider().frame(height: rowHeight * 0.65)
                    }
                    ForEach(keypad[row], id: \.self) { key in
                        keyButton(key, style: .forKey(key))
                    }
                }
                .frame(height: rowHeight)
            }
        }
        .padding(.horizontal, keypadSize < 330 ? 11 : (tight ? 14 : 18))
        .padding(.vertical, pad)
    }

    private func moveLayer(_ offset: Int) {
        selectedLayer = layer.advanced(by: offset).rawValue
    }

    private var changeLayer: some Gesture {
        DragGesture(minimumDistance: 24).onEnded { value in
            let delta = value.translation
            if abs(delta.width) > max(35, abs(delta.height) * 1.4) { moveLayer(delta.width < 0 ? 1 : -1) }
        }
    }

    private var layerControls: some View {
        HStack(spacing: 0) {
            Button { moveLayer(1) } label: {
                Text(layer.title)
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                    .lineLimit(1).minimumScaleFactor(0.68)
                    .contentTransition(.numericText())
                    .frame(width: keypadSize >= 330 ? 64 : 48, height: 44)
                    .fullControlArea()
            }
            .accessibilityLabel("Next function layer")
            .accessibilityValue(layer.name)
            .accessibilityHint("Cycle through layers, or use the arrow to choose one")
            .accessibilityIdentifier("NextLayer")
            Divider().frame(height: 19).overlay(palette.tint.opacity(0.32))
            Menu {
                Picker("Scientific layer", selection: $selectedLayer) {
                    ForEach(ScientificLayer.allCases) { item in
                        Text(item.name).tag(item.rawValue)
                    }
                }
                .pickerStyle(.inline)
                Divider()
                Button { model.sheet = .memory } label: { Label("Notebook memory", systemImage: "tray.full") }
            } label: {
                Image(systemName: "chevron.down").font(.subheadline.bold())
                    .frame(width: 44, height: 44).fullControlArea()
            }
            .menuIndicator(.hidden)
            .menuOrder(.fixed)
            .accessibilityLabel("Choose function layer")
            .accessibilityValue(layer.name)
            .accessibilityHint("Show all eight layers")
            .accessibilityIdentifier("LayerPicker")
        }
        .foregroundStyle(palette.tint)
        .buttonStyle(.plain)
        .controlGlass(dark: false, selected: true)
    }

    private var tools: some View {
        InstrumentControls {
            HStack(spacing: 2) {
                if !automatic {
                    Button {
                        selectedPanel = (science ? CalculatorInputPanel.calculator : .scientific).rawValue
                    } label: {
                        Text(science ? "123" : "ƒx")
                            .font(.system(.headline, design: .rounded, weight: .semibold))
                            .foregroundStyle(science ? palette.tint : palette.digit)
                            .frame(minWidth: 44, minHeight: 44)
                            .padding(.horizontal, keypadSize >= 330 ? 4 : 0)
                            .fullControlArea()
                    }
                    .controlGlass(dark: false, responsive: true, selected: science)
                    .accessibilityLabel(science ? "Standard keypad" : "Scientific keypad")
                    .accessibilityIdentifier("ToggleScience")
                }
                Spacer(minLength: 0)
                if science {
                    layerControls
                    Spacer(minLength: 0)
                    if layer == .memory && keypadSize >= 290 {
                        Button { showMemory = true } label: {
                            Text(model.sessions.currentSession?.calculatorMemory.map { "M " + OperationResult.format($0) } ?? "M —")
                                .font(.system(.caption, design: .monospaced, weight: .bold)).lineLimit(1)
                                .frame(minWidth: 44, minHeight: 44).fullControlArea()
                        }
                        .accessibilityLabel("Memory register")
                        .accessibilityValue(model.sessions.currentSession?.calculatorMemory.map { String($0) } ?? "Empty")
                        .alert("Notebook memory", isPresented: $showMemory) { Button("OK") {} } message: {
                            Text(model.sessions.currentSession?.calculatorMemory.map { String($0) } ?? "Empty. Use MS to store the current value.")
                        }
                    } else {
                        Button { degrees.toggle() } label: {
                            Text(degrees ? "DEG" : "RAD").font(.system(.footnote, design: .monospaced, weight: .bold))
                                .lineLimit(1).minimumScaleFactor(0.72)
                                .frame(width: 44, height: 44).fullControlArea()
                        }
                        .accessibilityIdentifier("AngleUnit")
                        .accessibilityLabel("Keypad angle unit")
                        .accessibilityValue(degrees ? "Degrees" : "Radians")
                        .accessibilityHint("Converts angles in new trigonometric key presses")
                    }
                    if keypadSize >= 352 && layer != .memory { quickKey("ans", "Ans", label: "Previous answer") }
                    if keypadSize >= 484 { quickKey(",", ",", label: "Separate arguments") }
                    Spacer(minLength: 0)
                } else {
                    quickKey("ans", "Ans", label: "Previous answer")
                    quickKey("π", "π", label: "Pi")
                    if keypadSize >= 330 { quickKey("sqrt(", "√", label: "Square root") }
                    if keypadSize > 459 { quickKey("^", "xʸ", label: "Raise to a power") }
                    Spacer(minLength: 0)
                }
                library
                if keypadSize >= 620 {
                    Spacer(minLength: 0)
                    Button(action: onType) {
                        Label("Type", systemImage: "keyboard").frame(minWidth: 44, minHeight: 44).fullControlArea()
                    }
                }
            }
        }
        .foregroundStyle(palette.tint)
        .buttonStyle(.plain)
        .frame(height: toolHeight)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private var library: some View {
            Button { model.openCommands() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.grid.2x2").font(.body.weight(.semibold))
                    if keypadSize >= (science ? 425 : 320) && !typeSize.isAccessibilitySize {
                        Text("Library").font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                .frame(minWidth: 44, minHeight: 44).fullControlArea()
            }
            .accessibilityLabel("Command library")
            .keyboardShortcut("k", modifiers: .command)
            .accessibilityIdentifier("OpenLibrary")
            .accessibilityHint("Touch and hold for pinned commands, memory and recipes")
            .contextMenu {
                let pins = CommandCompletion.pins(pinnedCommands)
                if !pins.isEmpty {
                    Section("Pinned") {
                        ForEach(pins) { command in
                            Button(command.name) {
                                model.use(CommandCompletion(model.input).inserting(command), type: true)
                            }
                        }
                    }
                }
                Button { model.sheet = .memory } label: { Label("Memory", systemImage: "tray.full") }
                Button { model.sheet = .recipes } label: { Label("Recipes", systemImage: "function") }
            }
    }

    private func quickKey(_ key: String, _ title: String, label: String) -> some View {
        Button { model.press(key) } label: {
            Text(title)
                .font(.system(key == "ans" ? .headline : .title3, design: .rounded, weight: .medium))
                .foregroundStyle(palette.quiet)
                .frame(minWidth: 44, minHeight: 44)
                .fullControlArea()
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier("Key." + key)
    }

    private var scientificStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 5) {
                ForEach(layer.keys, id: \.self) { key in
                    Button { perform(key) } label: {
                        Text(key)
                            .font(.system(.callout, design: .rounded, weight: .semibold))
                            .foregroundStyle(palette.tint)
                            .padding(.horizontal, 10)
                            .frame(minWidth: 46, minHeight: 44)
                            .background(palette.symbolKey, in: RoundedRectangle(cornerRadius: 13))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(label(for: key))
                    .accessibilityIdentifier("Science." + key)
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func keyButton(_ key: String, style: KeyRole) -> some View {
        Button {
            if key == "=" { onSubmit() }
            else { perform(key) }
        } label: {
            Group {
                if key == "delete" {
                    Image(systemName: "delete.left").font(.title2.weight(.medium))
                } else if let systemName = ["+": "plus", "−": "minus", "÷": "divide", "×": "multiply", "±": "plus.forwardslash.minus", "=": "equal"][key] {
                    Image(systemName: systemName)
                        .font(.system(key == "±" ? .title3 : .title2, weight: .semibold))
                } else {
                    Text(key == "^" ? "xʸ" : key)
                        .font(.system(style == .digit ? .title : (style == .function ? .body : .title3), design: .rounded,
                                      weight: style == .digit ? .medium : .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .fullControlArea()
        }
        .buttonStyle(CalculatorKeyStyle(role: style, palette: palette,
                                        radius: max(13, min(22, rowHeight * 0.31))))
        .accessibilityLabel(label(for: key))
        .accessibilityIdentifier(key == "=" ? "ExecuteButton" : (style == .function ? "Science." : "Key.") + key)
    }

    private func perform(_ key: String) {
        if ["MC", "MR", "M+", "M−", "MS"].contains(key) { model.memory(key) }
        else { model.press(ScientificLayer.token(key, degrees: degrees)) }
    }

    private func label(for key: String) -> String {
        ["±": "Change sign", "×": "Multiply", "÷": "Divide", "−": "Subtract", "+": "Add",
         "AC": "Clear display", "()": "Parentheses", "delete": "Backspace", "π": "Pi",
         ".": "Decimal point", "^": "Power", "x²": "Square", "!": "Factorial",
         "%": "Divide by one hundred", "=": "Calculate", "√": "Square root",
         "ans": "Previous answer", ",": "Separate arguments"][key] ?? ScientificLayer.label(key)
    }
}

private enum KeyRole {
    case digit, arithmetic, function, utility, equals
    static func forKey(_ key: String) -> Self {
        switch key {
        case "=": .equals
        case "÷", "×", "−", "+": .arithmetic
        case "AC", "()", "delete", "±": .utility
        default: .digit
        }
    }
}

private struct CalculatorKeyStyle: ButtonStyle {
    let role: KeyRole
    let palette: InstrumentPalette
    let radius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var face: Color {
        switch role {
        case .digit: palette.key
        case .utility: palette.utilityKey
        case .arithmetic: palette.symbolKey
        case .function: palette.utilityKey
        case .equals: palette.highlight
        }
    }
    private var foreground: Color {
        switch role {
        case .arithmetic, .function: palette.tint
        case .equals: Color(rgb: 0x192023)
        case .utility: palette.quiet
        default: palette.digit
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            .foregroundStyle(foreground)
            .background {
                shape.fill(face)
                    .overlay(shape.fill(LinearGradient(colors: [.white.opacity(palette.night ? 0.04 : 0.16), .clear],
                                                       startPoint: .top, endPoint: .bottom)))
                    .overlay(shape.strokeBorder(palette.contrast ? foreground : .white.opacity(palette.night ? 0.09 : 0.53),
                                                lineWidth: palette.contrast ? 1.6 : 0.8))
                    .overlay(shape.fill(.black.opacity(down ? 0.12 : 0)))
                    .shadow(color: palette.night ? .black.opacity(0.32) : Color(rgb: 0x133539).opacity(0.17),
                            radius: 0.45, y: down ? 0 : 1.5)
                    .shadow(color: .black.opacity(down ? 0 : 0.05), radius: 3, y: 2)
            }
            .offset(y: down && !reduceMotion ? 1.5 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.09), value: down)
    }
}
