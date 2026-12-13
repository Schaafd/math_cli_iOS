import SwiftUI

enum GraphInk {
    static func color(_ index: Int, night: Bool = true) -> Color {
        let values = night ? [0x72F4D3, 0xFFAD61, 0xBCA3FF, 0x6DC8FF, 0xFF88AB, 0xD3EF6D]
                           : [0x006559, 0x923800, 0x6535AA, 0x005B91, 0x9E1646, 0x496305]
        return Color(rgb: values[values.indices.contains(index) ? index : 0])
    }

    static func number(_ n: Double, digits: Int = 7) -> String {
        if n == 0 { return "0" }
        return String(format: "%.*g", Int32(digits), n).replacingOccurrences(of: "-", with: "−")
    }
}

nonisolated struct GraphLine: Identifiable, Sendable {
    let curve: GraphCurve
    var points: [GraphPoint]
    var id: UUID { curve.spec.id }
}

/// A cancellable sampling pass. Old gestures never queue work on the UI thread.
actor GraphSampler {
    func draw(_ curves: [GraphCurve], window: GraphWindow, count: Int) -> [GraphLine] {
        var paths: [GraphLine] = []
        for curve in curves {
            if Task.isCancelled { return [] }
            let resolution = curve.spec.mode == .cartesian ? count : max(900, 2 * count)
            paths.append(GraphLine(curve: curve, points: curve.samples(in: window, count: resolution)))
        }
        return paths
    }
}

nonisolated struct GraphArea: Equatable, Sendable {
    let id: UUID
    let start: Double
    let end: Double
    let value: Double
}

/// Shared by the interactive canvas, live editor preview and PNG export.
/// Map before drawing and clip extreme samples to keep poles out of Core Graphics.
struct GraphPaper: View {
    let window: GraphWindow
    let lines: [GraphLine]
    var selected: UUID?
    var trace: GraphPoint?
    var area: GraphArea?
    var grid = true
    var labels = true
    var contrast = false
    var patterned = false

    var body: some View {
        Canvas { context, size in
            guard size.width > 0 && size.height > 0 && window.valid else { return }
            let frame = CGRect(origin: .zero, size: size)
            context.clip(to: Path(frame))
            let mapping = Mapping(window: window, size: size)
            background(&context, mapping)
            for line in lines {
                if let area, area.id == line.id { fillIntegral(&context, mapping, line, area) }
                curve(&context, mapping, line)
            }
            if let trace, let active = lines.first(where: { $0.id == selected }) {
                marker(&context, mapping, trace, active)
            }
        }
        .clipped()
    }

    private struct Mapping {
        let window: GraphWindow
        let size: CGSize
        func x(_ value: Double) -> CGFloat {
            min(4, max(-3, (value - window.xMin) / window.width)) * size.width
        }
        func y(_ value: Double) -> CGFloat {
            min(4, max(-3, (window.yMax - value) / window.height)) * size.height
        }
        func point(_ p: GraphPoint) -> CGPoint { CGPoint(x: x(p.x), y: y(p.y)) }
    }

    private func background(_ context: inout GraphicsContext, _ m: Mapping) {
        let w = m.size.width, h = m.size.height
        let x0 = m.x(0), y0 = m.y(0)
        let xs = GraphWindow.ticks(from: window.xMin, to: window.xMax, target: max(3, Int(w / 55)))
        let ys = GraphWindow.ticks(from: window.yMin, to: window.yMax, target: max(3, Int(h / 48)))
        var major = Path(), minor = Path(), axes = Path()
        func vertical(_ path: inout Path, _ x: CGFloat) {
            path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: h))
        }
        func horizontal(_ path: inout Path, _ y: CGFloat) {
            path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: w, y: y))
        }
        if grid {
            for t in xs { vertical(&major, m.x(t)) }
            for t in ys { horizontal(&major, m.y(t)) }
            if xs.count > 1 {
                let d = (xs[1] - xs[0]) / 4
                for t in [xs[0] - 4 * d] + xs { for i in 1...3 { vertical(&minor, m.x(t + Double(i) * d)) } }
            }
            if ys.count > 1 {
                let d = (ys[1] - ys[0]) / 4
                for t in [ys[0] - 4 * d] + ys { for i in 1...3 { horizontal(&minor, m.y(t + Double(i) * d)) } }
            }
            context.stroke(minor, with: .color(.white.opacity(contrast ? 0.11 : 0.045)), lineWidth: 0.65)
            context.stroke(major, with: .color(.white.opacity(contrast ? 0.32 : 0.135)), lineWidth: 0.9)
        }
        vertical(&axes, x0)
        horizontal(&axes, y0)
        context.stroke(axes, with: .color(.white.opacity(contrast ? 0.96 : 0.48)), lineWidth: 1)
        guard labels else { return }
        let color = Color.white.opacity(contrast ? 1 : 0.83)
        let font = Font.system(size: contrast ? 13 : 11, weight: .medium, design: .monospaced)
        let xBand = min(max(13, x0), w - 16)
        let yBand = min(max(13, y0 + 14), h - 12)
        var lastRight = 0.0
        for t in xs {
            let x = m.x(t)
            let label = GraphInk.number(t, digits: 6)
            let half = Double(label.count) * 3.7
            guard x - half >= lastRight + 4 && x + half < w - 3 else { continue }
            let offset = t == 0 ? -11.0 : 0
            context.draw(Text(label).font(font).foregroundColor(color),
                         at: CGPoint(x: x + offset, y: yBand))
            lastRight = x + half
        }
        for t in ys where t != 0 {
            let y = m.y(t)
            guard y > 11 && y < h - 11 && abs(y - yBand) > 13 else { continue }
            let label = GraphInk.number(t, digits: 6)
            let position = max(Double(label.count) * 7.4 + 6, xBand - 7)
            context.draw(Text(label).font(font).foregroundColor(color),
                         at: CGPoint(x: position, y: y), anchor: .trailing)
        }
    }

    private func curve(_ context: inout GraphicsContext, _ m: Mapping, _ line: GraphLine) {
        var path = Path()
        var segment: Int?
        for p in line.points {
            let xy = m.point(p)
            if segment != p.segment { path.move(to: xy) }
            else { path.addLine(to: xy) }
            segment = p.segment
        }
        let focused = selected == line.id
        let color = GraphInk.color(line.curve.spec.color)
        let patterns: [[CGFloat]] = [[], [9, 5], [2, 5], [12, 5, 2, 5], [4, 6], [16, 7]]
        let index = line.curve.spec.color
        let dash = patterned && patterns.indices.contains(index) ? patterns[index] : []
        if focused && !contrast {
            context.stroke(path, with: .color(color.opacity(0.1)), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round, dash: dash))
        }
        let weight: CGFloat = contrast ? 3.5 : (focused ? 2.8 : 2.2)
        context.stroke(path, with: .color(color),
                       style: StrokeStyle(lineWidth: weight, lineCap: .round, lineJoin: .round, dash: dash))
    }

    private func fillIntegral(_ context: inout GraphicsContext, _ m: Mapping, _ line: GraphLine, _ area: GraphArea) {
        let left = max(window.xMin, min(area.start, area.end))
        let right = min(window.xMax, max(area.start, area.end))
        guard left < right else { return }
        let base = m.y(0)
        var fill = Path()
        fill.move(to: CGPoint(x: m.x(left), y: base))
        if let p = line.curve.point(left) { fill.addLine(to: m.point(p)) }
        for p in line.points where p.x > left && p.x < right { fill.addLine(to: m.point(p)) }
        if let p = line.curve.point(right) { fill.addLine(to: m.point(p)) }
        fill.addLine(to: CGPoint(x: m.x(right), y: base))
        fill.closeSubpath()
        context.fill(fill, with: .color(GraphInk.color(line.curve.spec.color).opacity(0.23)))
    }

    private func marker(_ context: inout GraphicsContext, _ m: Mapping, _ p: GraphPoint, _ line: GraphLine) {
        let cursor = m.point(p)
        let color = GraphInk.color(line.curve.spec.color)
        var cross = Path()
        cross.move(to: CGPoint(x: 0, y: cursor.y)); cross.addLine(to: CGPoint(x: m.size.width, y: cursor.y))
        cross.move(to: CGPoint(x: cursor.x, y: 0)); cross.addLine(to: CGPoint(x: cursor.x, y: m.size.height))
        context.stroke(cross, with: .color(.white.opacity(0.67)), style: StrokeStyle(lineWidth: 1, dash: [4, 5]))
        if let slope = line.curve.slope(at: p.x) {
            var tangent = Path()
            let delta = min(window.width * 0.18, window.height * 0.27 / max(abs(slope), 1e-12))
            tangent.move(to: CGPoint(x: m.x(p.x - delta), y: m.y(p.y - delta * slope)))
            tangent.addLine(to: CGPoint(x: m.x(p.x + delta), y: m.y(p.y + delta * slope)))
            context.stroke(tangent, with: .color(.white), style: StrokeStyle(lineWidth: 1.6, dash: [7, 4]))
        }
        let dot = CGRect(x: cursor.x - 5.5, y: cursor.y - 5.5, width: 11, height: 11)
        context.fill(Path(ellipseIn: dot.insetBy(dx: -7, dy: -7)), with: .color(color.opacity(0.24)))
        context.fill(Path(ellipseIn: dot), with: .color(color))
        context.stroke(Path(ellipseIn: dot), with: .color(.white), lineWidth: 2)
    }
}
