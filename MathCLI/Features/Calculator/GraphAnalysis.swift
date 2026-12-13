import SwiftUI
import UniformTypeIdentifiers

struct GraphTable: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    let curve: GraphCurve
    let window: GraphWindow
    let visit: (GraphPoint) -> Void
    @State private var start = ""
    @State private var step = ""
    @State private var count = 21
    @State private var export: MathCLITextDocument?
    @State private var exporting = false
    @State private var issue: String?

    private var rows: [GraphRow] {
        guard let a = GraphInput.number(start), let d = GraphInput.number(step) else { return [] }
        return curve.table(start: a, step: d, count: count)
    }

    var body: some View {
        let values = rows
        List {
            Section {
                GraphNumberField(label: "Start", text: $start)
                GraphNumberField(label: "Step", text: $step)
                Stepper("\(count) rows", value: $count, in: 6...501, step: 5)
                if values.isEmpty { Text("Use a number for Start and a nonzero Step.").foregroundStyle(palette.quiet) }
            } header: {
                Text(curve.spec.definition).font(.system(.headline, design: .monospaced)).textCase(nil)
            }
            Section {
                ForEach(values) { row in
                    Button {
                        guard let p = row.point else { return }
                        visit(p)
                        dismiss()
                    } label: {
                        HStack(spacing: 8) {
                            if curve.spec.mode != .cartesian { cell(row.parameter) }
                            cell(row.point?.x ?? (curve.spec.mode == .cartesian ? row.parameter : nil))
                            cell(row.point?.y)
                        }
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(.primary)
                        .frame(minHeight: 44).fullControlArea()
                    }
                    .disabled(row.point == nil)
                    .accessibilityIdentifier("TableRow.\(row.id)")
                }
            } header: {
                HStack(spacing: 8) {
                    if curve.spec.mode != .cartesian { heading(curve.spec.mode.symbol) }
                    heading("x")
                    heading("y")
                }.textCase(nil)
            } footer: { Text("Tap a row to trace that point. A dash means the curve is undefined.") }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Table")
        .onAppear {
            if start.isEmpty && step.isEmpty {
                let range = curve.domain(window)
                start = GraphInput.literal(range.lowerBound)
                step = GraphInput.literal((range.upperBound - range.lowerBound) / 20)
            }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("CSV") {
                    export = MathCLITextDocument(text: GraphRow.csv(values))
                    exporting = true
                }.disabled(values.isEmpty).accessibilityLabel("Export table as CSV")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }.accessibilityIdentifier("GraphTableDone")
            }
        }
        .fileExporter(isPresented: $exporting, document: export, contentType: .commaSeparatedText,
                      defaultFilename: "Graph table.csv") { result in
            if case .failure(let error) = result { issue = error.localizedDescription }
            export = nil
        }
        .alert("Couldn’t export the table", isPresented: Binding(get: { issue != nil }, set: { _ in issue = nil })) {
            Button("OK") {}
        } message: { Text(issue ?? "") }
    }

    private func cell(_ value: Double?) -> some View {
        Text(value.map { GraphInk.number($0, digits: 9) } ?? "—")
            .lineLimit(1).minimumScaleFactor(0.55)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityLabel(value.map { String($0) } ?? "Undefined")
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(.headline, design: .monospaced)).foregroundStyle(palette.tint)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

private nonisolated struct FeaturesOfCurve: Sendable {
    var roots: [GraphPoint] = []
    var extrema: [GraphExtremum] = []
    var crossings: [[GraphPoint]] = []
}

private actor GraphAnalyzer {
    func analyze(_ line: GraphCurve, others: [GraphCurve], in window: GraphWindow) -> FeaturesOfCurve {
        guard line.spec.mode == .cartesian else { return FeaturesOfCurve() }
        return FeaturesOfCurve(roots: line.roots(in: window), extrema: line.extrema(in: window),
                               crossings: others.map { line.roots(in: window, other: $0) })
    }

    func integral(_ curve: GraphCurve, _ start: Double, _ end: Double) -> Double? { curve.integral(start, end) }
}

struct GraphAnalysis: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    let curve: GraphCurve
    let others: [GraphCurve]
    let window: GraphWindow
    let visit: (GraphPoint) -> Void
    let shade: (GraphArea) -> Void
    @State private var analyzer = GraphAnalyzer()
    @State private var report: FeaturesOfCurve?
    @State private var argument = "0"
    @State private var start = "-1"
    @State private var end = "1"
    @State private var integral: GraphArea?
    @State private var failed = false
    @State private var computing = false

    private var cartesian: Bool { curve.spec.mode == .cartesian }
    private var companions: [GraphCurve] { others.filter { $0.spec.mode == .cartesian } }

    var body: some View {
        List {
            Section {
                GraphNumberField(label: curve.spec.mode.symbol, text: $argument)
                if let t = GraphInput.number(argument), let p = curve.point(t) {
                    pointRow(p, title: cartesian ? "Value" : "Coordinates")
                    if cartesian {
                        LabeledContent("Slope  dy/dx", value: curve.slope(at: t).map { GraphInk.number($0, digits: 10) } ?? "Undefined")
                            .monospacedDigit()
                    }
                } else {
                    Text("No real value here.").foregroundStyle(palette.quiet)
                }
            } header: {
                Text(curve.spec.definition).font(.system(.headline, design: .monospaced)).textCase(nil)
            } footer: {
                Text(cartesian ? "Tap any point to trace it and see its tangent." : "Use \(curve.spec.mode.symbol) to locate a point. The table lists coordinates along the curve.")
            }
            if cartesian {
                if let report { landmarkSections(report) }
                else { ProgressView("Finding points") }
                integration
            } else {
                Section("Parameter range") {
                    LabeledContent("From", value: GraphInk.number(curve.spec.lower))
                    LabeledContent("To", value: GraphInk.number(curve.spec.upper))
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Analyze")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }.accessibilityIdentifier("GraphAnalysisDone")
            }
        }
        .task {
            let range = curve.domain(window)
            if !range.contains(0) {
                argument = GraphInput.literal((range.lowerBound + range.upperBound) / 2)
                start = GraphInput.literal(range.lowerBound)
                end = GraphInput.literal(range.upperBound)
            }
            report = await analyzer.analyze(curve, others: companions, in: window)
        }
    }

    @ViewBuilder private func landmarkSections(_ found: FeaturesOfCurve) -> some View {
        Section("Roots") {
            if found.roots.isEmpty { none }
            ForEach(found.roots.indices, id: \.self) { i in pointRow(found.roots[i], title: "Zero") }
        }
        ForEach(found.crossings.indices, id: \.self) { i in
            if companions.indices.contains(i) {
                Section {
                    if found.crossings[i].isEmpty { none }
                    ForEach(found.crossings[i].indices, id: \.self) { j in
                        pointRow(found.crossings[i][j], title: "Crossing")
                    }
                } header: { Text("Intersections with " + companions[i].spec.definition).textCase(nil) }
            }
        }
        Section {
            if found.extrema.isEmpty { none }
            ForEach(found.extrema.indices, id: \.self) { i in
                let item = found.extrema[i]
                pointRow(item.point, title: item.minimum ? "Minimum" : "Maximum")
            }
        } header: { Text("Turning points") } footer: {
            Text("Estimates use the current x range. Very close points and rapid oscillations can be missed. Zoom in to refine the search.")
        }
    }

    private var none: some View { Text("None found in this range").foregroundStyle(palette.quiet) }

    private func pointRow(_ point: GraphPoint, title: String) -> some View {
        Button { visit(point); dismiss() } label: {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(title).fixedSize()
                    Spacer(minLength: 4)
                    coordinate(point).fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) { Text(title); coordinate(point) }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .fullControlArea()
        }
    }

    private func coordinate(_ p: GraphPoint) -> some View {
        Text("(\(GraphInk.number(p.x)), \(GraphInk.number(p.y)))")
            .font(.system(.subheadline, design: .monospaced, weight: .medium))
            .multilineTextAlignment(.leading)
    }

    private var integration: some View {
        Section {
            GraphNumberField(label: "From", text: $start)
            GraphNumberField(label: "To", text: $end)
            Button("Calculate integral") {
                guard let l = GraphInput.number(start), let r = GraphInput.number(end) else { failed = true; return }
                computing = true
                Task {
                    let result = await analyzer.integral(curve, l, r)
                    computing = false
                    guard GraphInput.number(start) == l, GraphInput.number(end) == r else { return }
                    failed = result == nil
                    integral = result.map { GraphArea(id: curve.spec.id, start: l, end: r, value: $0) }
                }
            }.disabled(computing).accessibilityIdentifier("CalculateIntegral")
            if let integral {
                Button {
                    shade(integral)
                    dismiss()
                } label: {
                    Label("Shade  ∫ ≈ " + GraphInk.number(integral.value, digits: 10), systemImage: "chart.xyaxis.line")
                }.accessibilityIdentifier("ShadeIntegral")
            } else if failed {
                Text("No reliable integral for this range. Check the bounds and any discontinuities.")
            }
        } header: { Text("Signed area") } footer: {
            Text("Area below the x-axis counts as negative. Reversing the bounds changes the sign.")
        }
        .onChange(of: [start, end]) { _, _ in failed = false; integral = nil }
    }
}

struct GraphExport: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityDifferentiateWithoutColor) private var patterns
    let lines: [GraphLine]
    let draft: GraphDraft
    let trace: GraphPoint?
    let area: GraphArea?
    let selected: UUID?
    let aspect: Double
    @State private var picture: CGImage?
    @State private var failed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let picture {
                    let preview = Image(decorative: picture, scale: 2)
                    preview.resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 22))
                    ShareLink(item: PaperImage(image: picture), preview: SharePreview("Math Zen graph", image: preview)) {
                        Label("Share PNG", systemImage: "square.and.arrow.up")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .instrumentAction()
                    .accessibilityIdentifier("ShareGraphImage")
                } else if failed {
                    Text("Couldn’t create this image. Try again with a smaller graph.")
                } else { ProgressView("Drawing graph") }
                Text("Only visible equations, their graph and the current selection are included. Check any private values before sharing.")
                    .font(.footnote).foregroundStyle(palette.quiet)
            }
            .padding(18).frame(maxWidth: 650)
        }
        .navigationTitle("Share graph")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("GraphExportDone") }
        }
        .task {
            let renderer = ImageRenderer(content: artwork)
            renderer.scale = 2.5
            renderer.isOpaque = true
            picture = renderer.cgImage
            failed = picture == nil
        }
    }

    private var artwork: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                MathMark().frame(width: 30, height: 28)
                Text("MATH ZEN").font(.system(size: 14, weight: .bold, design: .monospaced)).tracking(3)
                Spacer()
                if let trace {
                    Text("(\(GraphInk.number(trace.x)), \(GraphInk.number(trace.y)))")
                } else if let area {
                    Text("∫ \(GraphInk.number(area.start)) → \(GraphInk.number(area.end)) ≈ \(GraphInk.number(area.value))")
                }
            }
            GraphPaper(window: draft.window, lines: lines, selected: selected, trace: trace, area: area,
                       grid: draft.grid, labels: draft.labels, contrast: palette.contrast, patterned: patterns)
                .frame(width: 610, height: min(1250, max(190, 610 / max(0.1, aspect))))
            ForEach(lines) { line in
                HStack(alignment: .top, spacing: 9) {
                    Circle().fill(GraphInk.color(line.curve.spec.color)).frame(width: 12, height: 12).padding(.top, 5)
                    Text(EquationFormat.pretty.equation(line.curve.spec.definition))
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
            }
            if lines.contains(where: { !$0.curve.parameters.isEmpty }) {
                Text("a = \(GraphInk.number(draft.a))    b = \(GraphInk.number(draft.b))").foregroundStyle(palette.glow)
            }
        }
        .font(.system(size: 17, weight: .medium, design: .monospaced))
        .foregroundStyle(.white)
        .frame(width: 610, alignment: .leading)
        .padding(29)
        .background(palette.screen)
        .environment(\.palette, palette)
    }
}
