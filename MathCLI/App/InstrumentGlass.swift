import SwiftUI

/// Glass belongs to controls floating above the work. Numerals, plots,
/// equations and history keep opaque, high-contrast reading surfaces.
struct InstrumentControls<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.palette) private var palette
    @AppStorage("liquidGlass") private var enabled = true
    private let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    @ViewBuilder var body: some View {
        if #available(iOS 26, macOS 26, *), enabled, !solid, !palette.contrast {
            GlassEffectContainer(spacing: 4) { content }
        } else {
            content
        }
    }
}

private struct ControlMaterial: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.palette) private var palette
    @AppStorage("liquidGlass") private var enabled = true
    let dark: Bool
    let responsive: Bool
    let selected: Bool
    let radius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let strong = palette.contrast || contrast == .increased
        let ink = dark ? Color.white : palette.digit
        let fill = dark ? palette.base : palette.key
        if #available(iOS 26, macOS 26, *), enabled, !solid, !strong {
            let tint = selected ? palette.glow.opacity(0.24) : (dark ? palette.base.opacity(0.72) : nil)
            content
                // Keep a dark backing under small white titles when the
                // lens samples bright iPad window chrome.
                .background {
                    if dark {
                        shape.inset(by: 1).fill(Color.black.opacity(selected ? 0.16 : 0.30))
                    }
                }
                .glassEffect(.regular.tint(tint).interactive(responsive && !still), in: shape)
                .environment(\.colorScheme, dark || palette.night ? .dark : .light)
        } else {
            content
                .background {
                    shape.fill(fill)
                        .overlay(shape.fill((selected ? palette.glow : ink).opacity(selected ? 0.2 : 0.065)))
                        .overlay(shape.strokeBorder(ink.opacity(strong ? 0.95 : 0.19), lineWidth: strong ? 1.5 : 0.8))
                }
        }
    }
}

private struct InstrumentAction: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.palette) private var palette
    @AppStorage("liquidGlass") private var enabled = true
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26, macOS 26, *), enabled, !solid, !palette.contrast {
            content.buttonStyle(.glassProminent)
        } else {
            content.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
        }
    }
}

extension View {
    func controlGlass(dark: Bool = true, responsive: Bool = false,
                      selected: Bool = false, radius: CGFloat = 100) -> some View {
        modifier(ControlMaterial(dark: dark, responsive: responsive, selected: selected, radius: radius))
    }

    func instrumentAction() -> some View { modifier(InstrumentAction()) }
}
