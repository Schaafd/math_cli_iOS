import SwiftUI

enum MathCLITextFont: String, CaseIterable, Identifiable {
    case monospaced = "monospaced"
    case system = "system"
    case rounded = "rounded"
    case serif = "serif"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .monospaced: return "Monospaced"
        case .system: return "System"
        case .rounded: return "Rounded"
        case .serif: return "Serif"
        }
    }

    var design: Font.Design {
        switch self {
        case .monospaced: return .monospaced
        case .system: return .default
        case .rounded: return .rounded
        case .serif: return .serif
        }
    }
}

enum MathCLITextColor: String, CaseIterable, Identifiable {
    case theme = "theme"
    // Retain the original keys. The calculator always has a dark display.
    case black = "black"
    case white = "white"
    case charcoal = "charcoal"
    case navy = "navy"
    case cyan = "cyan"
    case green = "green"
    case amber = "amber"
    case pink = "pink"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .theme: return "Theme Matched"
        case .black: return "Silver"
        case .white: return "White"
        case .charcoal: return "Pearl"
        case .navy: return "Sky"
        case .cyan: return "Cyan"
        case .green: return "Green"
        case .amber: return "Amber"
        case .pink: return "Pink"
        }
    }

    var color: Color? {
        switch self {
        case .theme: nil
        case .black: Color(rgb: 0xBBD0D7)
        case .white: .white
        case .charcoal: Color(rgb: 0xF1EAD9)
        case .navy: Color(rgb: 0xB8D7FF)
        case .cyan: Color(rgb: 0x86EDFF)
        case .green: Color(rgb: 0x9DFFBD)
        case .amber: Color(rgb: 0xFFD683)
        case .pink: Color(rgb: 0xFFBEE2)
        }
    }
}

enum CalculatorInputPanel: String, CaseIterable, Identifiable {
    case commandBar = "command-bar"
    case calculator = "calculator"
    case scientific = "scientific"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .commandBar: return "Command Bar"
        case .calculator: return "Calculator"
        case .scientific: return "Scientific"
        }
    }

    var iconName: String {
        switch self {
        case .commandBar: return "rectangle.grid.1x2"
        case .calculator: return "plus.forwardslash.minus"
        case .scientific: return "function"
        }
    }
}

enum MathCLITheme: String, CaseIterable, Identifiable {
    case `default`, dark, light, ocean, forest, sunset, synthwave
    case highContrast = "high-contrast"
    case graphite, iris, ochre

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .default: "Tide · Auto"
        case .highContrast: "High Contrast"
        default: rawValue.capitalized
        }
    }
    var requiresPro: Bool { [.graphite, .iris, .ochre].contains(self) }
    var preferredColorScheme: ColorScheme? {
        switch self {
        case .dark, .synthwave, .highContrast, .graphite: .dark
        case .light, .ochre: .light
        default: nil
        }
    }
    func palette(_ scheme: ColorScheme) -> InstrumentPalette {
        let night = (preferredColorScheme ?? scheme) == .dark
        switch self {
        case .default: return InstrumentPalette(night: night)
        case .light: return InstrumentPalette(night: false, edge: 0x34495F, ink: 0x162E42, line: 0xBAE6FF, brand: 0x23597D, action: 0xA9DBFF, wash: 0xD7EDFB)
        case .dark: return InstrumentPalette(night: true, edge: 0x232C44, ink: 0x0E1421, line: 0xB1C6FF, action: 0xFFC078)
        case .ocean: return InstrumentPalette(night: night, edge: 0x143B61, ink: 0x081E34, line: 0x83D9FF, brand: 0x005798, action: 0x96DAFF, wash: 0xDBEFFF)
        case .forest: return InstrumentPalette(night: night, edge: 0x17412F, ink: 0x0B231E, line: 0xB0F1B2, brand: 0x226337, action: 0xD4EE75, wash: 0xE0F1DB)
        case .sunset: return InstrumentPalette(night: night, edge: 0x693437, ink: 0x321B2A, line: 0xFFCCAD, brand: 0x943C2D, action: 0xFFAA78, wash: 0xFFE1D5)
        case .synthwave: return InstrumentPalette(night: true, edge: 0x4D235F, ink: 0x170932, line: 0x8EF1FF, brand: 0x7C298B, action: 0xFF86DB)
        case .highContrast: return InstrumentPalette(night: true, edge: 0, ink: 0, line: 0xFFFFFF, brand: 0, action: 0xFFED48, contrast: true)
        case .graphite: return InstrumentPalette(night: true, edge: 0x303339, ink: 0x111315, line: 0xFAF2D2, brand: 0x363942, action: 0xF7D057)
        case .iris: return InstrumentPalette(night: night, edge: 0x493C8B, ink: 0x251A4B, line: 0xD9C7FF, brand: 0x513D9F, action: 0xDBBAFF, wash: 0xE8DEFE)
        case .ochre: return InstrumentPalette(night: false, edge: 0x633E28, ink: 0x2D221F, line: 0xFFD783, brand: 0x6B380C, action: 0xFFBE55, wash: 0xFFE7B9)
        }
    }
}

extension Color {
    init(rgb: Int) {
        self.init(.sRGB, red: Double(rgb >> 16 & 255) / 255,
                  green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

/// Each finish has a dark readout, a light or dark key bed, and one action
/// color. The same inks appear on plots, paper, and accessory controls.
struct InstrumentPalette {
    let night: Bool
    var edge = 0x10494E
    var ink = 0x072D35
    var line = 0x80F2D3
    var brand = 0x00645E
    var action = 0xFF994C
    var wash = 0xC6EBE4
    var contrast = false
    var top: Color { Color(rgb: edge) }
    var base: Color { Color(rgb: ink) }
    var glow: Color { Color(rgb: line) }
    var highlight: Color { Color(rgb: action) }
    var tint: Color { night ? glow : Color(rgb: brand) }
    var onTint: Color { night ? .black : .white }
    var deck: Color { contrast ? .black : (night ? Color(rgb: 0x101D22) : Color(rgb: 0xE8EEED)) }
    var key: Color { contrast ? .black : (night ? Color(rgb: 0x26363C) : Color(rgb: 0xFDFEFE)) }
    var symbolKey: Color { night ? glow.opacity(0.18) : Color(rgb: wash) }
    var utilityKey: Color { contrast ? .black : (night ? Color(rgb: 0x32464D) : Color(rgb: 0xD6E1E2)) }
    var digit: Color { night ? .white : Color(rgb: 0x122F35) }
    // An explicit foreground keeps subtitles legible inside tinted buttons.
    // A hierarchical secondary style would fade the tint itself.
    var quiet: Color { contrast ? .white : (night ? Color(rgb: 0xC6D8D8) : Color(rgb: 0x3E5B60)) }
    var error: Color { contrast ? .yellow : Color(rgb: 0xFFD4B9) }
    var screen: LinearGradient {
        LinearGradient(colors: [top, base], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    func readout(_ choice: String) -> Color {
        if contrast { return .white }
        if let custom = MathCLITextColor(rawValue: choice)?.color { return custom }
        // Carry a little of the selected theme into the white digits.
        func channel(_ shift: Int) -> Double { 0.84 + 0.16 * Double((line >> shift) & 255) / 255 }
        return Color(.sRGB, red: channel(16), green: channel(8), blue: channel(0))
    }
}

private struct InstrumentKey: EnvironmentKey {
    static let defaultValue = InstrumentPalette(night: false)
}

extension EnvironmentValues {
    var palette: InstrumentPalette {
        get { self[InstrumentKey.self] }
        set { self[InstrumentKey.self] = newValue }
    }
}

/// Keep the confirmation mark legible over every page, including transparent
/// equations. Use one opaque circle instead of a second, system glass layer.
struct SheetDone: ToolbarContent {
    @Environment(\.palette) private var palette
    let identifier: String
    let action: () -> Void

    var body: some ToolbarContent {
        if #available(iOS 26, macOS 26, *) {
            item.sharedBackgroundVisibility(.hidden)
        } else {
            item
        }
    }

    private var item: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) {
            Button(action: action) {
                Label("Done", systemImage: "checkmark")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(palette.deck)
                    .frame(width: 44, height: 44)
                    .background(palette.digit, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(identifier)
        }
    }
}

/// The two strokes echo the sigma and prompt on the app icon.
struct MathMark: View {
    @Environment(\.palette) private var palette
    var body: some View {
        Canvas { context, size in
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * size.width, y: y * size.height) }
            let pen = StrokeStyle(lineWidth: size.height * 0.128, lineCap: .round, lineJoin: .round)
            var path = Path()
            path.move(to: point(0.60, 0.17))
            path.addLine(to: point(0.11, 0.17))
            path.addLine(to: point(0.39, 0.49))
            path.addLine(to: point(0.11, 0.83))
            path.addLine(to: point(0.48, 0.83))
            context.stroke(path, with: .color(palette.glow), style: pen)
            var cursor = Path()
            cursor.move(to: point(0.71, 0.83))
            cursor.addLine(to: point(0.92, 0.83))
            context.stroke(cursor, with: .color(palette.highlight), style: pen)
        }
        .aspectRatio(1.12, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

extension View {
    /// A plain button with a framed SF Symbol can otherwise expose just the
    /// glyph bounds to touch, Switch Control and VoiceOver. Apply to its label
    /// after layout so touch and accessibility share the same full rectangle.
    func fullControlArea() -> some View {
        contentShape([.interaction, .accessibility], Rectangle())
    }
}
