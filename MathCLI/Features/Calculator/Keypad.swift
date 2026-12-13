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
    let safeArea: EdgeInsets
    let onSubmit: () -> Void
    let onType: () -> Void

    private var science: Bool { selectedPanel == CalculatorInputPanel.scientific.rawValue }
    private var extended: Bool { size.width >= 620 }
    private var workbench: Bool { split && size.height >= 558 && size.width >= 272 && !extended }
    private var showTray: Bool { !extended && !workbench && science && size.height >= 354 }
    private var functionRows: [[String]] {
        science ? [["asin", "acos", "atan", "!"], ["abs", "exp", ",", "^"]]
                : [["sin", "cos", "tan", "x²"], ["ln", "log", "^", "%"]]
    }
    private var keypadSize: CGFloat { min(size.width, extended ? 900 : 510) }
    private var space: CGFloat { min(13, max(5, round((size.height - 280) / 18 + 4))) }
    private var tight: Bool { size.height < 340 }
    private var pad: CGFloat { tight ? 6 : 11 }
    private var toolHeight: CGFloat { tight ? 44 : 48 }
    private var rowHeight: CGFloat {
        let rows: CGFloat = workbench ? 7 : 5
        let available = min(workbench ? 820 : 640, size.height) - 2 * pad - toolHeight
            - rows * space - (showTray ? 44 + space : 0)
        return min(94, max(44, floor(available / rows)))
    }

    private let keypad = [
        ["AC", "()", "delete", "÷"],
        ["7", "8", "9", "×"],
        ["4", "5", "6", "−"],
        ["1", "2", "3", "+"],
        ["±", "0", ".", "="]
    ]
    private let scientific = [
        ["sin", "cos", "tan"],
        ["ln", "log", "exp"],
        ["x²", "^", "!"],
        ["asin", "acos", "atan"],
        ["abs", "%", ","]
    ]

    var body: some View {
        let rim = UnevenRoundedRectangle(topLeadingRadius: split ? 26 : 30,
                                          bottomLeadingRadius: split ? 26 : 0,
                                          bottomTrailingRadius: 0, topTrailingRadius: split ? 0 : 30)
        ZStack {
            rim.fill(palette.deck)
                .overlay(rim.strokeBorder(.white.opacity(palette.night ? 0.11 : 0.68), lineWidth: 1))
                .padding(.trailing, -safeArea.trailing - 3)
                .padding(.bottom, split ? -safeArea.bottom : -safeArea.bottom - 8)
                .padding(.top, split ? -safeArea.top : 0)
                .padding(.leading, split ? 0 : -safeArea.leading - 3)
                .allowsHitTesting(false)
            if keypadSize < 236 {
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
            if showTray { scientificStrip.frame(height: 44) }
            if workbench {
                ForEach(functionRows.indices, id: \.self) { row in
                    HStack(spacing: space) {
                        ForEach(functionRows[row], id: \.self) { key in
                            keyButton(key, style: .function)
                        }
                    }
                    .frame(height: rowHeight)
                }
            }
            ForEach(keypad.indices, id: \.self) { row in
                HStack(spacing: space) {
                    if extended {
                        ForEach(scientific[row], id: \.self) { key in
                            keyButton(key, style: .function)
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

    private var tools: some View {
        HStack(spacing: 2) {
            if !extended {
                Button {
                    selectedPanel = (science ? CalculatorInputPanel.calculator : .scientific).rawValue
                } label: {
                    Text(workbench ? (science ? "1st" : "2nd") : (science ? "123" : "ƒx"))
                        .font(.system(.headline, design: .rounded).weight(.semibold))
                        .foregroundStyle(science ? palette.tint : palette.digit)
                        .frame(minWidth: 48, minHeight: 36)
                        .background(science ? palette.symbolKey : palette.utilityKey, in: Capsule())
                        .frame(minHeight: 44)
                        .fullControlArea()
                }
                .accessibilityLabel(workbench ? (science ? "First functions" : "Second functions") :
                                      (science ? "Standard keypad" : "Scientific keypad"))
                .accessibilityIdentifier("ToggleScience")
            }
            if science && !showTray && !extended && !workbench {
                scientificStrip
            } else {
                Spacer(minLength: 0)
                quickKey("ans", "Ans", label: "Previous answer")
                quickKey("π", "π", label: "Pi")
                if keypadSize >= 330 { quickKey("sqrt(", "√", label: "Square root") }
                if !workbench && !extended && keypadSize > 459 {
                    quickKey("^", "xʸ", label: "Raise to a power")
                }
                Spacer(minLength: 0)
            }
            Button { model.openCommands() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.grid.2x2").font(.body.weight(.semibold))
                    if keypadSize >= 320 && !typeSize.isAccessibilitySize && !(science && !showTray && !extended && !workbench) {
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
            if extended {
                Spacer(minLength: 0)
                Button(action: onType) {
                    Label("Type", systemImage: "keyboard").frame(minWidth: 44, minHeight: 44).fullControlArea()
                }
            }
        }
        .foregroundStyle(palette.tint)
        .buttonStyle(.plain)
        .frame(height: toolHeight)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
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
                ForEach(scientific.flatMap { $0 } + ["π", "√", "ans"], id: \.self) { key in
                    Button { model.press(token(for: key)) } label: {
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
            else { model.press(token(for: key)) }
        } label: {
            Group {
                if key == "delete" {
                    Image(systemName: "delete.left").font(.title2.weight(.medium))
                } else if let systemName = ["+": "plus", "−": "minus", "÷": "divide", "×": "multiply", "±": "plus.forwardslash.minus", "=": "equal"][key] {
                    Image(systemName: systemName)
                        .font(.system(key == "±" ? .title3 : .title2, weight: .semibold))
                } else {
                    Text(key)
                        .font(.system(style == .digit ? .title : .title3, design: .rounded,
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
        .accessibilityIdentifier(key == "=" ? "ExecuteButton" : "Key." + key)
    }

    private func token(for key: String) -> String {
        if key == "√" { return "sqrt(" }
        if ["sin", "cos", "tan", "asin", "acos", "atan", "ln", "log", "exp", "abs"].contains(key) {
            return key + "("
        }
        return key
    }

    private func label(for key: String) -> String {
        ["±": "Change sign", "×": "Multiply", "÷": "Divide", "−": "Subtract", "+": "Add",
         "AC": "Clear display", "()": "Parentheses", "delete": "Backspace", "π": "Pi",
         ".": "Decimal point", "^": "Power", "x²": "Square", "!": "Factorial",
         "%": "Divide by one hundred", "=": "Calculate", "√": "Square root",
         "ans": "Previous answer", ",": "Separate arguments"][key] ?? key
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
