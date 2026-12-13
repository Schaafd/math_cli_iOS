import SwiftUI
import Charts

/// A consistent reference grid for the starter curve and the empty tape.
struct InstrumentGrid: Shape {
    func path(in rect: CGRect) -> Path {
        var dots = Path()
        guard !rect.isEmpty, !rect.isInfinite, rect.width.isFinite, rect.height.isFinite else { return dots }
        let center = rect.minY + rect.height * 0.54
        let columns = Int(min(rect.width / 32, 256)), rows = Int(min(rect.height / 32, 256))
        for i in -columns...columns {
            for j in -rows...rows {
                let dot = CGRect(x: rect.midX + CGFloat(i) * 16, y: center + CGFloat(j) * 16,
                                 width: 1.4, height: 1.4)
                dots.addEllipse(in: dot)
            }
        }
        return dots
    }
}

/// The opening curve is a working example. Its axis, trace and sample use
/// the same interval as the command shown once the example is selected.
struct SineStarter: View {
    @Environment(\.palette) private var palette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            GeometryReader { proxy in
                let w = proxy.size.width
                let h = proxy.size.height
                let amplitude = min(148, w * 0.225, h * 0.30)
                let t = (Double.pi / 2 + 6) / 12
                Canvas { canvas, size in
                    let mid = h * 0.54
                    let grid = InstrumentGrid().path(in: CGRect(origin: .zero, size: size))
                    canvas.fill(grid, with: .color(palette.glow.opacity(0.24)))
                    var axes = Path()
                    axes.move(to: CGPoint(x: 0, y: mid)); axes.addLine(to: CGPoint(x: w, y: mid))
                    axes.move(to: CGPoint(x: w / 2, y: 0)); axes.addLine(to: CGPoint(x: w / 2, y: h))
                    canvas.stroke(axes, with: .color(palette.glow.opacity(0.14)), lineWidth: 1)
                    var curve = Path()
                    for i in 0...240 {
                        let x = Double(i) / 240
                        let p = CGPoint(x: x * w, y: mid - sin(12 * x - 6) * amplitude)
                        if i == 0 { curve.move(to: p) } else { curve.addLine(to: p) }
                    }
                    var fill = curve
                    fill.addLine(to: CGPoint(x: w, y: h)); fill.addLine(to: CGPoint(x: 0, y: h))
                    fill.closeSubpath()
                    canvas.fill(fill, with: .linearGradient(Gradient(colors: [palette.glow.opacity(0.20), .clear]),
                                                           startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
                    canvas.stroke(curve, with: .color(palette.glow.opacity(0.12)), lineWidth: 6)
                    canvas.stroke(curve, with: .color(palette.glow), style: StrokeStyle(lineWidth: 2.1, lineCap: .round))
                    let mark = CGRect(x: t * w - 4.5, y: mid - amplitude - 4.5, width: 9, height: 9)
                    canvas.fill(Path(ellipseIn: mark.insetBy(dx: -6, dy: -6)), with: .color(palette.highlight.opacity(0.21)))
                    canvas.fill(Path(ellipseIn: mark), with: .color(palette.highlight))
                }
                .mask(LinearGradient(stops: [
                    .init(color: .clear, location: 0), .init(color: .white, location: 0.15),
                    .init(color: .white, location: 0.85), .init(color: .clear, location: 1)
                ], startPoint: .leading, endPoint: .trailing))
                HStack(spacing: 5) {
                    Text("sin(x)").font(.system(.subheadline, design: .monospaced, weight: .semibold))
                        .foregroundStyle(.white)
                    Image(systemName: "arrow.up.right").font(.caption.weight(.semibold))
                }
                .foregroundStyle(palette.glow)
                .padding(.horizontal, 10).frame(height: 32)
                .background(palette.base, in: Capsule())
                .overlay(Capsule().strokeBorder(palette.glow.opacity(0.35)))
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .position(x: min(w - 55, w * t + 69), y: max(17, h * 0.54 - amplitude))
            }
            .fullControlArea()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Try a plot of sine from minus six to six")
        .accessibilityIdentifier("PlotExample")
    }
}

struct ResultChart: View {
    let graph: PlotSnapshot
    var miniature = false
    var inspection: Binding<Int>? = nil
    @AppStorage("decimalPlaces") private var places = 10
    @Environment(\.palette) private var palette
    @State private var cursor: Double?
    @State private var row: Double?

    private var ink: Color { miniature || inspection != nil ? palette.glow : palette.tint }
    private var chosen: PlotSnapshot.Point? {
        if let inspection {
            let index = inspection.wrappedValue
            return graph.points.indices.contains(index) ? graph.points[index] : nil
        }
        guard let cursor, let index = graph.nearestIndex(x: cursor, row: row) else { return nil }
        return graph.points[index]
    }

    private func selectPoint() {
        guard let inspection, let cursor, let index = graph.nearestIndex(x: cursor, row: row),
              index != inspection.wrappedValue else { return }
        inspection.wrappedValue = index
    }

    var body: some View {
        if graph.valid {
            if miniature {
                condensedPlot.chartLegend(.hidden)
                    .accessibilityLabel(graph.summary)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    labeledPlot
                        .chartXSelection(value: $cursor)
                        .chartYSelection(value: $row)
                        .chartLegend(.hidden)
                        .onChange(of: cursor) { _, _ in selectPoint() }
                        .onChange(of: row) { _, _ in selectPoint() }
                    if inspection == nil {
                        if let point = chosen {
                            Text(graph.caption(point, places: places)).monospacedDigit().foregroundStyle(palette.tint)
                        } else {
                            Text(graph.kind == .box ? "Minimum, quartiles, median and maximum" : "Touch the plot to inspect a value")
                                .foregroundStyle(palette.quiet)
                        }
                    }
                }
                .font(.footnote)
            }
        }
    }

    /// A ruler at the bottom of the tape gives curves a domain, including
    /// after reopening a plot from history. Keep tiny charts uncluttered.
    @ViewBuilder
    private var condensedPlot: some View {
        if graph.kind == .line, let lo = graph.points.map(\.x).min(), let hi = graph.points.map(\.x).max(),
           hi > lo, (hi - lo).isFinite {
            GeometryReader { area in
                let labeled = area.size.height >= 116 && area.size.width >= 242
                let middle = lo + (hi - lo) / 2
                plot
                    .chartXScale(domain: lo...hi, range: .plotDimension(padding: labeled ? 12 : 1))
                    .chartXAxis {
                        AxisMarks(values: [lo, middle, hi]) { value in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                                .foregroundStyle(ink.opacity(0.24))
                            if labeled {
                                AxisValueLabel {
                                    if let n = value.as(Double.self) {
                                        Text(String(format: "%.4g", n))
                                            .font(.system(.caption, design: .monospaced))
                                            .foregroundStyle(ink.opacity(0.9))
                                    }
                                }
                            }
                        }
                    }
                    .chartYAxis(.hidden)
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
            }
        } else {
            plot.chartXAxis(.hidden).chartYAxis(.hidden)
        }
    }

    @ViewBuilder
    private var labeledPlot: some View {
        if graph.kind == .heatmap {
            plot
                .chartXAxis {
                    AxisMarks(values: ticks(graph.points.map(\.x))) { value in
                        AxisValueLabel { if let n = value.as(Double.self) { Text(graph.axisLabel(n)) } }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: ticks(graph.points.map { -$0.y })) { value in
                        AxisValueLabel { if let n = value.as(Double.self) { Text(graph.axisLabel(-n)) } }
                    }
                }
        } else if graph.kind == .line,
                  let lo = graph.points.map(\.x).min(), let hi = graph.points.map(\.x).max(), hi > lo, (hi - lo).isFinite {
            let step = (hi - lo) / 4
            plot.chartXScale(domain: lo...hi)
                .chartXAxis {
                    AxisMarks(values: (0...4).map { lo + Double($0) * step }) {
                        AxisGridLine()
                        AxisValueLabel()
                    }
                }
        } else if graph.kind == .box {
            plot.chartYAxis(.hidden)
        } else { plot }
    }

    private func ticks(_ coordinates: [Double]) -> [Double] {
        let unique = Set(coordinates).sorted()
        let step = max(1, (unique.count + 4) / 5)
        return stride(from: 0, to: unique.count, by: step).map { unique[$0] }
    }

    private func displayY(_ point: PlotSnapshot.Point) -> Double {
        switch graph.kind {
        case .box: return 0
        case .heatmap: return -point.y
        default: return point.y
        }
    }

    private var plot: some View {
        Chart {
            if miniature, graph.kind == .line,
               graph.points.contains(where: { $0.y < 0 }), graph.points.contains(where: { $0.y > 0 }) {
                RuleMark(y: .value("Zero", 0.0)).foregroundStyle(ink.opacity(0.2))
            }
            if let line = graph.fit,
               let lo = graph.points.map(\.x).min(), let hi = graph.points.map(\.x).max() {
                ForEach([lo, hi], id: \.self) { x in
                    LineMark(x: .value("x", x), y: .value("Fitted value", line.y(x)))
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 3]))
                        .foregroundStyle(palette.highlight)
                }
            }
            if graph.kind == .box {
                if graph.points.count == 5 {
                    let p = graph.points
                    RuleMark(xStart: .value("Minimum", p[0].y), xEnd: .value("Maximum", p[4].y), y: .value("Series", 0))
                        .foregroundStyle(ink)
                    RectangleMark(xStart: .value("Q1", p[1].y), xEnd: .value("Q3", p[3].y),
                                  yStart: .value("Bottom", -0.2), yEnd: .value("Top", 0.2))
                        .foregroundStyle(ink.opacity(0.68))
                    ForEach([p[0], p[2], p[4]]) { dot in
                        RuleMark(x: .value("Value", dot.y), yStart: .value("Bottom", -0.21), yEnd: .value("Top", 0.21))
                            .foregroundStyle(dot.id == 2 ? palette.highlight : ink)
                            .lineStyle(StrokeStyle(lineWidth: dot.id == 2 ? 3 : 1))
                    }
                }
            } else if graph.kind == .heatmap {
                let extent = max(0.00001, graph.points.compactMap(\.value).map { abs($0) }.max() ?? 1)
                ForEach(graph.points) { dot in
                    let n = dot.value ?? 0
                    RectangleMark(xStart: .value("X", dot.x - 0.5), xEnd: .value("X", dot.x + 0.5),
                                  yStart: .value("Y", -dot.y - 0.5), yEnd: .value("Y", -dot.y + 0.5))
                        .foregroundStyle((n < 0 ? palette.highlight : ink).opacity(0.12 + 0.88 * abs(n) / extent))
                }
            } else {
                ForEach(graph.points) { point in
                    switch graph.kind {
                    case .line:
                        LineMark(x: .value("x", point.x), y: .value("y", point.y), series: .value("Interval", point.segment))
                            .foregroundStyle(ink)
                            .lineStyle(StrokeStyle(lineWidth: 2.25, lineCap: .round, lineJoin: .round))
                    case .scatter:
                        PointMark(x: .value("x", point.x), y: .value("y", point.y))
                            .foregroundStyle(ink)
                            .symbolSize(miniature ? 18 : 34)
                    case .histogram:
                        if let width = graph.binWidth {
                            RectangleMark(xStart: .value("From", point.x - width / 2), xEnd: .value("To", point.x + width / 2),
                                          yStart: .value("Baseline", 0), yEnd: .value("Count", point.y))
                                .foregroundStyle(ink.opacity(point.id.isMultiple(of: 2) ? 1 : 0.8))
                        } else {
                            BarMark(x: .value("x", point.x), y: .value("Count", point.y)).foregroundStyle(ink)
                        }
                    default:
                        BarMark(x: .value("x", point.x), y: .value("y", point.y))
                            .foregroundStyle(ink.gradient)
                            .cornerRadius(3)
                    }
                }
            }
            if !miniature, let point = chosen {
                let x = graph.kind == .box ? point.y : point.x
                RuleMark(x: .value("Selected", x))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3])).foregroundStyle(.secondary)
                PointMark(x: .value("Selected", x), y: .value("Reading", displayY(point)))
                    .foregroundStyle(palette.highlight).symbolSize(56)
            }
        }
    }
}
