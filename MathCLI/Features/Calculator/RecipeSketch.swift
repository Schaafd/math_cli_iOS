import SwiftUI

/// Small illustrations of the quantities in a guided calculation. Geometry
/// and fractions use the actual inputs. No value is inferred from pixels.
enum RecipeSketch: Equatable {
    case portion(Double, divisions: Int)
    case comparison(Double, Double)
    case triangle(Double, Double)
    case circle
    case cylinder(Double, Double)
    case segment(from: Double, to: Double, fraction: Double)
    case normalCurve(Double)
    case quadratic

    static func badge(for pack: RecipePack) -> Self {
        switch pack {
        case .essentials: .portion(0.25, divisions: 4)
        case .geometry: .triangle(4, 3)
        case .analysis: .normalCurve(1)
        case .motion: .quadratic
        }
    }

    /// Clamp only the number of tick marks. One share remains exactly 1 / n
    /// even when the count is too large to draw each boundary separately.
    static func split(_ count: Double) -> Self {
        let denominator = count.isFinite && count >= 1 ? count : 1
        return .portion(1 / denominator, divisions: denominator <= 16 ? Int(exactly: denominator) ?? 0 : 0)
    }
}

struct RecipeIllustration: View {
    @Environment(\.palette) private var palette
    let sketch: RecipeSketch
    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 96, size.height / 72)
            guard scale > 0 else { return }
            context.translateBy(x: (size.width - 96 * scale) / 2, y: (size.height - 72 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            let stroke = scale < 0.6 ? 4.0 : 2.4
            let ink = palette.glow, accent = palette.highlight
            func line(_ points: [CGPoint], _ color: Color, dashed: Bool = false) {
                guard points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return }
                var path = Path()
                path.addLines(points)
                context.stroke(path, with: .color(color), style: StrokeStyle(
                    lineWidth: stroke, lineCap: .round, lineJoin: .round, dash: dashed ? [3, 6] : []))
            }
            func dot(_ point: CGPoint, _ color: Color) {
                let r = stroke + 2.5
                context.fill(Path(ellipseIn: CGRect(x: point.x - r, y: point.y - r, width: 2*r, height: 2*r)),
                             with: .color(color))
            }
            let center = CGPoint(x: 48, y: 36)
            let circle = Path(ellipseIn: CGRect(x: 19, y: 7, width: 58, height: 58))
            switch sketch {
            case .portion(let share, let divisions):
                var slice = Path()
                slice.move(to: center)
                slice.addArc(center: center, radius: 29, startAngle: .degrees(-90),
                             endAngle: .degrees(-90 + share * 360), clockwise: false)
                slice.closeSubpath()
                context.fill(slice, with: .color(accent))
                context.stroke(circle, with: .color(ink), lineWidth: stroke)
                if divisions > 1 {
                    for i in 0..<divisions {
                        let a = Double(i) * 2 * .pi / Double(divisions)
                        line([center, CGPoint(x: 48 + 29 * sin(a), y: 36 - 29 * cos(a))], ink)
                    }
                }
            case .comparison(let a, let b):
                let scale = max(abs(a), abs(b))
                guard scale > 0 else { return }
                let low = min(0, a / scale, b / scale), high = max(0, a / scale, b / scale)
                func x(_ value: Double) -> Double { 9 + (value / scale - low) / (high - low) * 78 }
                line([CGPoint(x: x(0), y: 6), CGPoint(x: x(0), y: 66)], ink.opacity(0.55))
                for (n, value) in [a, b].enumerated() {
                    let bar = CGRect(x: min(x(0), x(value)), y: 14 + Double(n) * 25, width: abs(x(value) - x(0)), height: 16)
                    context.fill(Path(roundedRect: bar, cornerRadius: 4), with: .color(n == 0 ? ink : accent))
                }
            case .triangle(let dx, let dy):
                let length = max(abs(dx), abs(dy))
                guard length.isFinite else { return }
                let w = length == 0 ? 0 : dx / length * 56
                let h = length == 0 ? 0 : dy / length * 56
                let a = CGPoint(x: 48 - w/2, y: 36 + h/2), b = CGPoint(x: 48 + w/2, y: 36 - h/2)
                line([a, CGPoint(x: b.x, y: a.y), b], ink)
                if w > 18 && h > 18 {
                    line([CGPoint(x: b.x - 10, y: a.y), CGPoint(x: b.x - 10, y: a.y - 10),
                          CGPoint(x: b.x, y: a.y - 10)], ink.opacity(0.6))
                }
                line([a, b], accent)
                dot(a, accent)
                dot(b, accent)
            case .circle:
                context.fill(circle, with: .color(ink.opacity(0.14)))
                context.stroke(circle, with: .color(ink), lineWidth: stroke)
                line([center, CGPoint(x: 77, y: 36)], accent)
                dot(center, accent)
            case .cylinder(let radius, let height):
                let length = max(radius, height)
                guard length.isFinite && length > 0 else { return }
                let normalizedRadius = radius / length, normalizedHeight = height / length
                let fit = min(36 / normalizedRadius, 56 / (normalizedHeight + normalizedRadius / 2))
                let r = normalizedRadius * fit, h = normalizedHeight * fit
                for y in [36 - h/2, 36 + h/2] {
                    let rim = CGRect(x: 48 - r, y: y - r/4, width: 2*r, height: r/2)
                    context.stroke(Path(ellipseIn: rim), with: .color(ink), lineWidth: stroke)
                }
                for x in [48 - r, 48 + r] {
                    line([CGPoint(x: x, y: 36 - h/2), CGPoint(x: x, y: 36 + h/2)], ink)
                }
                line([CGPoint(x: 48, y: 36 - h/2), CGPoint(x: 48 + r, y: 36 - h/2)], accent)
            case .segment(let start, let end, let fraction):
                let scale = max(abs(start), abs(end), Double.leastNormalMagnitude)
                let a = CGPoint(x: 8, y: 36 - start / scale * 26), b = CGPoint(x: 88, y: 36 - end / scale * 26)
                line([CGPoint(x: 8, y: 36), CGPoint(x: 88, y: 36)], ink.opacity(0.35), dashed: true)
                line([a, b], ink)
                dot(a, ink)
                if (0...1).contains(fraction) {
                    let point = CGPoint(x: a.x + (b.x-a.x)*fraction, y: a.y + (b.y-a.y)*fraction)
                    line([point, CGPoint(x: point.x, y: 63)], accent.opacity(0.6), dashed: true)
                    dot(point, accent)
                }
            case .normalCurve(let score):
                func point(_ x: Double) -> CGPoint {
                    CGPoint(x: 48 + 12*x, y: 62 - 52 * exp(-x*x/2))
                }
                line([CGPoint(x: 6, y: 62), CGPoint(x: 90, y: 62)], ink.opacity(0.45))
                line((-42...42).map { point(Double($0) / 12) }, ink)
                if abs(score) <= 3.5 {
                    let mark = point(score)
                    line([mark, CGPoint(x: mark.x, y: 62)], accent, dashed: true)
                    dot(mark, accent)
                }
            case .quadratic:
                line([CGPoint(x: 8, y: 10), CGPoint(x: 8, y: 62), CGPoint(x: 88, y: 62)], ink.opacity(0.5))
                line((0...32).map { i -> CGPoint in
                    let x = Double(i)/32
                    return CGPoint(x: 8 + 80*x, y: 62 - 52*x*x)
                }, ink)
                dot(CGPoint(x: 88, y: 10), accent)
            }
        }
        .accessibilityHidden(true)
    }
}
