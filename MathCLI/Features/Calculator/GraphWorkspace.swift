import SwiftUI
import SwiftData
import UIKit

private enum GraphRoute: Identifiable {
    case editor(CurveSpec), table, analysis, window, share, equations([SharedCalculation]), pro
    var id: String {
        switch self {
        case .editor(let curve): curve.id.uuidString
        case .table: "table"
        case .analysis: "analysis"
        case .window: "window"
        case .share: "share"
        case .equations: "equations"
        case .pro: "pro"
        }
    }
}

private struct GraphRequest: Equatable {
    let curves: [CurveSpec]
    let a: Double
    let b: Double
    let window: GraphWindow
    let width: Int
    let values: Data?
    let definitions: Data?
}

struct GraphWorkspace: View {
    @Environment(CalculatorViewModel.self) private var model
    @Environment(ProStore.self) private var store
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityDifferentiateWithoutColor) private var patterns
    @Environment(\.accessibilityReduceMotion) private var still
    let session: Session
    let docked: Bool
    let toggleWidth: (() -> Void)?
    @State private var draft: GraphDraft
    @State private var route: GraphRoute?
    @State private var sampler = GraphSampler()
    @State private var lines: [GraphLine] = []
    @State private var errors: [UUID: String] = [:]
    @State private var removed: CurveSpec?
    @State private var area: GraphArea?
    @State private var traceValue: Double?
    @State private var canvasSize = CGSize(width: 360, height: 340)
    @State private var message: String?
    @State private var originalDamaged: Bool
    @State private var askReset = false

    init(session: Session, docked: Bool = false, toggleWidth: (() -> Void)? = nil) {
        self.session = session
        self.docked = docked
        self.toggleWidth = toggleWidth
        let saved = session.graphDraft.flatMap(GraphDraft.decode)
        _draft = State(initialValue: saved ?? GraphDraft())
        _originalDamaged = State(initialValue: session.graphDraft != nil && saved == nil)
    }

    private var pro: Bool { store.access.pro }
    private var active: [GraphLine] {
        // A new sample may still be running after an edit or visibility change.
        let visible = draft.curves.filter { $0.visible && draft.allows($0, pro: pro) }
        return lines.filter { visible.contains($0.curve.spec) }
    }
    private var selected: GraphLine? { active.first { $0.id == draft.selected } ?? active.first }
    private var trace: GraphPoint? { traceValue.flatMap { selected?.curve.point($0) } }
    private var aspect: Double { max(0.05, canvasSize.width / max(1, canvasSize.height)) }
    // A Drive reconciliation can switch or remove the current notebook
    // while the sheet is still animating away. Check identity before fields.
    private var attached: Bool {
        model.sessions.currentSession === session && session.modelContext != nil &&
            !session.isDeleted && session.syncDeleted != true
    }
    private var request: GraphRequest {
        GraphRequest(curves: draft.curves.filter { $0.visible && draft.allows($0, pro: pro) },
                     a: draft.a, b: draft.b, window: draft.window, width: Int(canvasSize.width),
                     values: attached ? session.namedValuesData : nil,
                     definitions: attached ? session.definitionsData : nil)
    }

    var body: some View {
        let input = request
        GeometryReader { proxy in
            let panes = layout(proxy)
            ZStack(alignment: .topLeading) {
                plot
                    .frame(width: panes.display.width, height: panes.display.height)
                    .position(x: panes.display.midX, y: panes.display.midY)
                if !panes.controls.isEmpty {
                    deck(size: panes.controls.size)
                        .frame(width: panes.controls.width, height: panes.controls.height)
                        .position(x: panes.controls.midX, y: panes.controls.midY)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .background(palette.screen)
        .task(id: input) { await draw(input) }
        .task(id: draft) {
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled { save() }
        }
        .task(id: message) {
            guard message != nil else { return }
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { message = nil }
        }
        .onChange(of: phase) { _, value in if value != .active { save() } }
        .onChange(of: attached) { _, active in if !active { model.graphing = false } }
        .onChange(of: selected?.id) { _, _ in clearInspection() }
        .onChange(of: pro) { _, value in if !value { route = nil; clearInspection() } }
        .onDisappear(perform: save)
        .sheet(item: $route) { panel in
            NavigationStack { content(for: panel).navigationBarTitleDisplayMode(.inline) }
                .tint(palette.tint)
                .environment(\.palette, palette)
                .presentationDragIndicator(.visible)
                .preferredColorScheme(palette.night ? .dark : .light)
        }
        .confirmationDialog("Remove this curve?", isPresented: Binding(
            get: { removed != nil }, set: { if !$0 { removed = nil } }),
                            titleVisibility: .visible, presenting: removed) { spec in
            Button("Remove curve", role: .destructive) {
                draft.curves.removeAll { $0.id == spec.id }
                if draft.selected == spec.id { draft.selected = nil }
                clearInspection()
            }
        } message: { Text($0.definition) }
        .alert("Replace the unreadable graph?", isPresented: $askReset) {
            Button("Replace graph", role: .destructive) { originalDamaged = false; save() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The saved graph could not be opened. Replace it with the current equations? Your calculator history stays intact.") }
    }

    private func layout(_ proxy: GeometryProxy) -> (display: CGRect, controls: CGRect) {
        let size = proxy.size, w = size.width, h = size.height
        // When docked the parent has already excluded the hinge. A software
        // keyboard can temporarily leave room only for the interactive graph.
        if docked, h < 393, w < 568 { return (CGRect(origin: .zero, size: size), .zero) }
        let folds = docked ? [] : WorkspaceGeometry.divisions(in: proxy)
        if !folds.isEmpty {
            let split = WorkspaceGeometry.resolve(size: size, regular: false, mode: .automatic, typing: false, divisions: folds)
            return (split.display, split.controls)
        }
        if w >= 710 || (w >= 568 && w > h * 1.2) {
            let right = min(415, max(276, round(w * 0.385)))
            return (CGRect(x: 0, y: 0, width: w - right, height: h),
                    CGRect(x: w - right, y: 0, width: right, height: h))
        }
        // The docked pane uses a single menu of examples, leaving more
        // vertical room to read and trace the graph.
        let compact = docked && draft.curves.count == 1 && !typeSize.isAccessibilitySize
        let desired = compact ? max(215, h * 0.34) : max(205, h * 0.40)
        let lower = min(max(0, h - 175), min(typeSize.isAccessibilitySize ? 395 : 345, desired))
        return (CGRect(x: 0, y: 0, width: w, height: h - lower),
                CGRect(x: 0, y: h - lower, width: w, height: lower))
    }

    private func draw(_ input: GraphRequest) async {
        var prepared: [GraphCurve] = [], problems: [UUID: String] = [:]
        for spec in input.curves {
            do { prepared.append(try GraphCurve(spec, a: input.a, b: input.b, engine: model.engine)) }
            catch { problems[spec.id] = error.localizedDescription }
        }
        let paths = await sampler.draw(prepared, window: input.window, count: max(360, min(1536, input.width * 2)))
        // SwiftUI cancels the previous task whenever the frozen request
        // changes. Never re-read a SwiftData row after the sampling await.
        guard !Task.isCancelled else { return }
        for path in paths where path.points.isEmpty { problems[path.id] = "No real values here. Try another range." }
        errors = problems
        lines = paths
    }

    private func save() {
        guard !originalDamaged, attached else { return }
        guard let data = try? JSONEncoder().encode(draft) else { message = "Couldn’t save these equations."; return }
        if session.graphDraft != data {
            session.graphDraft = data
            if !model.history.saveHistory() { message = "Couldn’t save the graph." }
        }
    }

    @ViewBuilder
    private func content(for panel: GraphRoute) -> some View {
        switch panel {
        case .editor(let spec):
            CurveEditor(spec: spec, isNew: !draft.curves.contains { $0.id == spec.id }, draft: draft,
                        notebookInput: model.input) { update in
                guard draft.upsert(update, pro: pro) else { return false }
                clearInspection()
                if update.mode != .cartesian, let curve = try? GraphCurve(update, a: draft.a, b: draft.b),
                   let fitted = draft.window.fit(curve.samples(in: draft.window, count: 900), bothAxes: true, aspect: aspect) {
                    draft.applyBounds(fitted, aspect: aspect)
                }
                return true
            }
        case .table:
            if let selected {
                GraphTable(curve: selected.curve, window: draft.window, visit: visit)
            } else { unavailable }
        case .analysis:
            if let selected {
                GraphAnalysis(curve: selected.curve, others: active.filter { $0.id != selected.id }.map(\.curve),
                              window: draft.window, visit: visit) { region in
                    area = region
                    traceValue = nil
                    if region.start < draft.window.xMin || region.end > draft.window.xMax {
                        var adjusted = draft.window
                        adjusted.xMin = min(region.start, region.end, draft.window.xMin)
                        adjusted.xMax = max(region.start, region.end, draft.window.xMax)
                        draft.applyBounds(adjusted, aspect: aspect)
                    }
                }
            } else { unavailable }
        case .window:
            GraphBounds(window: Binding(get: { draft.window }, set: { draft.applyBounds($0, aspect: aspect) }),
                        grid: $draft.grid, labels: $draft.labels, aspect: aspect)
        case .share:
            GraphExport(lines: active, draft: draft, trace: trace, area: area, selected: selected?.id, aspect: aspect)
        case .equations(let rows):
            ShareStudio(rows: rows, startWithLaTeX: true)
                .toolbar { ToolbarItem(placement: .confirmationAction) {
                    SheetDone { route = nil }.accessibilityIdentifier("CloseEquations")
                } }
        case .pro:
            UpgradeView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { route = nil } } }
        }
    }

    private var unavailable: some View {
        ContentUnavailableView("Choose a visible curve", systemImage: "chart.xyaxis.line")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { route = nil } } }
    }

    private var plot: some View {
        VStack(spacing: 0) {
            plotHeader.padding(.horizontal, 12).padding(.vertical, 5)
            ZStack(alignment: .top) {
                GraphSurface(window: $draft.window, traceValue: $traceValue, area: $area, lines: active,
                             selected: selected, grid: draft.grid, labels: draft.labels)
                    // The panel slides as one unit. Drawing an independent
                    // spring between the cover's coordinates and this canvas
                    // can leave a stale plot over Trace while unfolding.
                    .transaction { $0.animation = nil }
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                        guard size.width > 0, size.height > 0 else { return }
                        canvasSize = size
                        draft.resizeCanvas(aspect: size.width / size.height)
                    }
                if let message {
                    Text(message).font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
                        .padding(10).controlGlass(radius: 16).padding(8)
                        .allowsHitTesting(false)
                } else if traceValue != nil || area != nil {
                    inspection.padding(.horizontal, 10).padding(.top, 4)
                } else if active.isEmpty && !errors.isEmpty {
                    Text("Check the marked equations").font(.subheadline.weight(.medium))
                        .padding(12).controlGlass().padding(8).allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .contentShape(Rectangle())
            plotTools.padding(.horizontal, 12).padding(.vertical, 8)
        }
        .foregroundStyle(.white)
        .tint(palette.glow)
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .background(palette.screen)
    }

    private var plotHeader: some View {
        InstrumentControls {
            HStack(spacing: 8) {
                if let toggleWidth {
                    control(docked ? "arrow.up.left.and.arrow.down.right" : "rectangle.split.2x1",
                            docked ? "Expand graph" : "Show calculator beside graph",
                            docked ? "ExpandGraph" : "DockGraph", action: toggleWidth)
                        .controlGlass(responsive: true)
                } else {
                    MathMark().frame(width: 28, height: 25)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Graph").font(.system(.headline, design: .rounded, weight: .bold))
                    Text(attached ? session.name : "").font(.caption).foregroundStyle(palette.glow)
                }.lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    control("square.and.arrow.up", "Share graph", "GraphShare") { route = .share }
                        .disabled(active.isEmpty)
                    Menu {
                        Button { pin() } label: { Label("Save curve to history", systemImage: "clock.badge.checkmark") }
                            .disabled(selected?.points.isEmpty != false)
                        Button {
                            // Freeze only plotted, visible curves. A hidden or
                            // Pro-locked definition must not join the export.
                            let rows = active.flatMap { $0.curve.spec.equations }
                                .map { SharedCalculation(expression: $0) }
                            if !rows.isEmpty { route = .equations(rows) }
                        } label: { Label("Format equations in LaTeX", systemImage: "textformat.superscript") }
                        .disabled(active.isEmpty)
                        .accessibilityIdentifier("FormatCurves")
                        Button { squareScale() } label: { Label("Equal axis scale", systemImage: "square") }
                        Toggle("Grid", isOn: $draft.grid)
                        Toggle("Axis labels", isOn: $draft.labels)
                        Button { route = .window } label: { Label("Set bounds", systemImage: "slider.horizontal.3") }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 44).fullControlArea()
                    }
                    .accessibilityLabel("Graph options")
                    .accessibilityIdentifier("GraphOptions")
                }
                .controlGlass()
                control("xmark", "Close graph", "CloseGraph") { save(); model.graphing = false }
                    .controlGlass(responsive: true)
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    private func control(_ symbol: String, _ label: String, _ id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.semibold))
                .frame(width: 44, height: 44).fullControlArea()
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    private var plotTools: some View {
        InstrumentControls {
            HStack(spacing: 6) {
                Button {
                    guard let line = selected else { return }
                    if traceValue == nil {
                        area = nil
                        let domain = line.curve.domain(draft.window)
                        let mid = (domain.lowerBound + domain.upperBound) / 2
                        traceValue = line.curve.point(mid) == nil ? line.points.min { abs($0.parameter - mid) < abs($1.parameter - mid) }?.parameter : mid
                    } else { clearInspection() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "scope")
                        if canvasSize.width >= 340 { Text("Trace").font(.subheadline.weight(.semibold)).lineLimit(1) }
                    }
                    .padding(.horizontal, canvasSize.width >= 340 ? 14 : 0)
                    .frame(minWidth: 44, minHeight: 44).fullControlArea()
                }
                .controlGlass(responsive: true, selected: traceValue != nil)
                .accessibilityIdentifier("GraphTrace").accessibilityLabel("Trace curve")
                .accessibilityAddTraits(traceValue == nil ? [] : .isSelected)
                .disabled(selected == nil)
                Spacer(minLength: 0)
                control("viewfinder", "Fit visible curves", "GraphFit") { fit() }
                    .controlGlass(responsive: true)
                HStack(spacing: 0) {
                    control("minus", "Zoom out", "GraphZoomOut") { zoom(0.5) }
                    control("plus", "Zoom in", "GraphZoomIn") { zoom(2) }
                    control("arrow.counterclockwise", "Reset graph window", "GraphReset") {
                        if active.contains(where: { $0.curve.spec.mode != .cartesian }) { fit() }
                        else { draft.applyBounds(.initial, aspect: aspect) }
                        clearInspection()
                    }
                }.controlGlass()
            }
        }
    }

    private var inspection: some View {
        HStack(spacing: 2) {
            if let traceValue {
                control("chevron.left", "Previous point", "TracePrevious") { advance(traceValue, -1) }
                VStack(spacing: 3) {
                    if let trace {
                        Text("x \(GraphInk.number(trace.x))   y \(GraphInk.number(trace.y))")
                            .font(.system(.subheadline, design: .monospaced, weight: .semibold))
                        if let line = selected {
                            if line.curve.spec.mode != .cartesian {
                                Text("\(line.curve.spec.mode.symbol)  \(GraphInk.number(traceValue))")
                                    .foregroundStyle(palette.glow)
                            } else if let slope = line.curve.slope(at: trace.x) {
                                Text("dy/dx  " + GraphInk.number(slope)).foregroundStyle(palette.glow)
                            }
                        }
                    } else { Text("Undefined at " + GraphInk.number(traceValue)) }
                }
                .font(.system(.caption, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.65)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine).accessibilityIdentifier("TraceReadout")
                control("chevron.right", "Next point", "TraceNext") { advance(traceValue, 1) }
            } else if let area {
                Text("∫  \(GraphInk.number(area.start)) → \(GraphInk.number(area.end))  ≈ \(GraphInk.number(area.value))")
                    .font(.system(.subheadline, design: .monospaced, weight: .medium))
                    .lineLimit(1).minimumScaleFactor(0.7).padding(.leading, 12)
                Spacer(minLength: 0)
                control("xmark", "Clear shaded area", "ClearArea") { clearInspection() }
            }
        }
        .padding(.vertical, 3).controlGlass(radius: 18)
    }

    private func advance(_ t: Double, _ direction: Double) {
        guard let selected else { return }
        let domain = selected.curve.domain(draft.window)
        let next = t + direction * (domain.upperBound - domain.lowerBound) / 200
        traceValue = min(domain.upperBound, max(domain.lowerBound, next))
    }

    private func clearInspection() { traceValue = nil; area = nil }

    private func visit(_ point: GraphPoint) {
        area = nil
        traceValue = point.parameter
        let box = draft.window
        if point.x < box.xMin || point.x > box.xMax || point.y < box.yMin || point.y > box.yMax {
            draft.window = box.shifted(x: point.x - (box.xMax + box.xMin) / 2, y: point.y - (box.yMax + box.yMin) / 2)
        }
    }

    private func zoom(_ scale: Double) {
        let w = draft.window
        let x = trace.map { ($0.x - w.xMin) / w.width } ?? 0.5
        let y = trace.map { (w.yMax - $0.y) / w.height } ?? 0.5
        draft.window = w.zoom(by: scale, anchorX: min(1, max(0, x)), anchorY: min(1, max(0, y)))
    }

    private func squareScale() {
        let w = draft.window
        let mid = (w.yMax + w.yMin) / 2
        let half = w.width / max(aspect, 0.05) / 2
        let new = GraphWindow(xMin: w.xMin, xMax: w.xMax, yMin: mid - half, yMax: mid + half)
        draft.applyBounds(new, aspect: aspect)
    }

    private func fit() {
        // Cartesian samples already cover the visible x range. Including
        // them in the horizontal fit would expand it with every tap.
        let bounded = active.filter { $0.curve.spec.mode != .cartesian }
        let points = (bounded.isEmpty ? active : bounded).flatMap(\.points)
        guard let w = draft.window.fit(points, bothAxes: !bounded.isEmpty, aspect: aspect) else {
            message = "No curve to fit. Try a wider range."; return
        }
        draft.applyBounds(w, aspect: aspect)
    }

    private func pin() {
        guard let selected, let plot = selected.curve.snapshot(selected.points) else { return }
        let value = OperationResult.plot(plot)
        model.history.addEntry(command: selected.curve.spec.definition, result: value.description, value: value)
        message = "Curve saved to history"
    }

    private func deck(size: CGSize) -> some View {
        let exampleMenu = draft.curves.count < 2 && (docked || size.height < 290)
        return VStack(spacing: 0) {
            InstrumentControls {
                HStack(spacing: 8) {
                    tool("tablecells", "Table", "GraphTable") { route = .table }.disabled(selected == nil)
                    tool("function", "Analyze", "GraphAnalysis") { route = .analysis }.disabled(selected == nil)
                    tool("slider.horizontal.3", "Window", "GraphWindow") { route = .window }
                }
            }
            .padding(.vertical, 8)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Equations").font(.system(.headline, design: .rounded, weight: .bold))
                        Spacer(minLength: 2)
                        if exampleMenu {
                            Menu {
                                exampleButtons
                            } label: {
                                HStack(spacing: 4) {
                                    if size.width > 376 && typeSize <= .xLarge { Text("Examples") }
                                    Image(systemName: "chart.xyaxis.line")
                                }
                                .font(.subheadline.weight(.semibold))
                                .frame(minWidth: 44, minHeight: 44).fullControlArea()
                            }
                            .menuOrder(.fixed)
                            .accessibilityLabel("Try a curve")
                            .accessibilityIdentifier("CurveExamples")
                        }
                        Button {
                            let spec = CurveSpec(expression: "", color: draft.nextColor)
                            route = draft.allows(spec, pro: pro) ? .editor(spec) : .pro
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "plus")
                                Text("Add").fontWeight(.semibold)
                            }
                            .font(.subheadline)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44).fullControlArea()
                        }
                        .buttonStyle(.plain).foregroundStyle(palette.tint)
                        .controlGlass(dark: false, responsive: true, selected: true)
                        .accessibilityLabel("Add curve")
                        .accessibilityIdentifier("AddCurve")
                        .disabled(draft.curves.count >= GraphDraft.limit)
                    }
                    if originalDamaged {
                        Button("Your saved graph couldn’t open. Replace it with this graph?") { askReset = true }
                            .font(.subheadline).foregroundStyle(palette.tint)
                    }
                    ForEach(Array(draft.curves.enumerated()), id: \.element.id) { index, spec in
                        curveRow(spec, index: index)
                    }
                    let parameters = active.reduce(into: Set<String>()) { $0.formUnion($1.curve.parameters) }
                    if parameters.contains("a") { slider("a", value: $draft.a, original: 1) }
                    if parameters.contains("b") { slider("b", value: $draft.b, original: 0) }
                    if draft.curves.count < 2 && !exampleMenu {
                        examples
                    } else if draft.curves.count < GraphDraft.limit && !draft.allows(CurveSpec(expression: ""), pro: pro) {
                        Button { route = .pro } label: {
                            Label("Six curves, polar and parametric with Pro", systemImage: "plus.circle")
                                .frame(minHeight: 44).fullControlArea()
                        }.font(.footnote.weight(.medium)).foregroundStyle(palette.tint)
                    }
                }
                .padding(.top, 8).padding(.bottom, 20)
            }.scrollBounceBehavior(.basedOnSize)
        }
        .padding(.horizontal, 12)
        .tint(palette.tint)
        .foregroundStyle(palette.digit)
        .background(palette.deck, in: RoundedRectangle(cornerRadius: 26))
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(4)
    }

    private func tool(_ icon: String, _ title: String, _ id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.body.weight(.semibold))
                Text(title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(palette.tint)
            .frame(maxWidth: .infinity, minHeight: 48).fullControlArea()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        .controlGlass(dark: false, responsive: true, radius: 16)
    }

    private func curveRow(_ spec: CurveSpec, index: Int) -> some View {
        let allowed = draft.allows(spec, pro: pro)
        let focused = selected?.id == spec.id
        let ink = GraphInk.color(spec.color, night: palette.night)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                Button {
                    guard allowed else { route = .pro; return }
                    if let position = draft.curves.firstIndex(where: { $0.id == spec.id }) {
                        draft.curves[position].visible.toggle()
                        if !spec.visible { draft.selected = spec.id }
                    }
                } label: {
                    Image(systemName: !allowed ? "lock.fill" : (spec.visible ? "eye.fill" : "eye.slash"))
                        .foregroundStyle(spec.visible && allowed ? ink : palette.quiet)
                        .frame(width: 44, height: 52).fullControlArea()
                }
                .accessibilityLabel(!allowed ? "Pro curve" : (spec.visible ? "Hide curve \(index+1)" : "Show curve \(index+1)"))
                .accessibilityIdentifier("Visible.\(index+1)")
                Button {
                    guard allowed else { route = .pro; return }
                    if !spec.visible, let position = draft.curves.firstIndex(where: { $0.id == spec.id }) {
                        draft.curves[position].visible = true
                    }
                    draft.selected = spec.id
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(index + 1)   \(spec.mode.rawValue.uppercased())")
                            .font(.system(.caption2, design: .monospaced, weight: .bold))
                            .foregroundStyle(allowed ? ink : palette.quiet)
                        Text(EquationFormat.pretty.equation(spec.definition))
                            .font(.system(.body, design: .monospaced, weight: .medium))
                            .lineLimit(2).minimumScaleFactor(0.75).multilineTextAlignment(.leading)
                    }
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).fullControlArea()
                }
                .accessibilityIdentifier("Curve.\(index+1)")
                .accessibilityAddTraits(focused ? .isSelected : [])
                Button { route = allowed ? .editor(spec) : .pro } label: {
                    Image(systemName: "pencil").font(.body.weight(.medium))
                        .frame(width: 44, height: 48).fullControlArea()
                }
                .accessibilityIdentifier("EditCurve.\(index+1)")
                .accessibilityLabel("Edit curve \(index+1)")
                Menu {
                    Button { UIPasteboard.general.string = spec.definition } label: {
                        Label("Copy equation", systemImage: "doc.on.doc")
                    }
                    if allowed {
                        Button {
                            var new = spec
                            new.id = UUID()
                            new.color = draft.nextColor
                            route = draft.allows(new, pro: pro) ? .editor(new) : .pro
                        } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                            .disabled(draft.curves.count >= GraphDraft.limit)
                    }
                    Button(role: .destructive) { removed = spec } label: { Label("Remove", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 48).fullControlArea()
                }
                .accessibilityLabel("More actions for curve \(index+1)")
            }
            if let issue = errors[spec.id] {
                Label(issue, systemImage: "exclamationmark.circle").font(.footnote)
                    .foregroundStyle(palette.quiet).padding(.horizontal, 12).padding(.bottom, 10)
            }
        }
        .buttonStyle(.plain)
        .background(palette.key, in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(focused ? ink : palette.quiet.opacity(0.19), lineWidth: focused ? 1.7 : 1))
    }

    private func slider(_ name: String, value: Binding<Double>, original: Double) -> some View {
        HStack(spacing: 12) {
            Text(name + " = " + GraphInk.number(value.wrappedValue, digits: 4))
                .font(.system(.footnote, design: .monospaced, weight: .medium))
                .frame(minWidth: 72, alignment: .leading)
            Slider(value: value, in: -10...10, step: 0.05) { Text("Parameter " + name) }
                .accessibilityIdentifier("Coefficient." + name)
                .onChange(of: value.wrappedValue) { _, _ in area = nil }
            control("arrow.counterclockwise", "Reset " + name, "Reset." + name) { value.wrappedValue = original }
                .foregroundStyle(palette.tint)
        }
    }

    private var examples: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Try a curve").font(.subheadline.weight(.medium)).foregroundStyle(palette.quiet)
            ScrollView(.horizontal) {
                HStack(spacing: 8) { exampleButtons }
            }.scrollIndicators(.hidden)
        }
    }

    @ViewBuilder private var exampleButtons: some View {
        example("Line", "a*x+b", .cartesian)
        example("Parabola", "x^2-1", .cartesian)
        example("Wave", "a*cos(x+b)", .cartesian)
        example("Rose", "3*cos(5θ)", .polar)
        example("Orbit", "3*cos(t)", .parametric, "2*sin(t)")
    }

    private func example(_ name: String, _ expression: String, _ kind: CurveMode, _ other: String = "") -> some View {
        let spec = CurveSpec(expression: expression, mode: kind, secondary: other, color: draft.nextColor)
        return Button {
            route = draft.allows(spec, pro: pro) ? .editor(spec) : .pro
        } label: {
            HStack(spacing: 5) {
                Image(systemName: kind == .cartesian || pro ? "plus" : "lock.fill").font(.caption.weight(.medium))
                Text(name).font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(palette.tint)
            .padding(.horizontal, 13).frame(minHeight: 44)
            .background(palette.symbolKey, in: Capsule()).fullControlArea()
        }
        .buttonStyle(.plain)
    }
}

private struct GraphSurface: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityDifferentiateWithoutColor) private var patterns
    @Binding var window: GraphWindow
    @Binding var traceValue: Double?
    @Binding var area: GraphArea?
    let lines: [GraphLine]
    let selected: GraphLine?
    let grid: Bool
    let labels: Bool
    @State private var dragStart: GraphWindow?
    @State private var pinchStart: GraphWindow?
    @GestureState private var dragging = false
    @GestureState private var pinching = false

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let trace = traceValue.flatMap { selected?.curve.point($0) }
            GraphPaper(window: window, lines: lines, selected: selected?.id, trace: trace, area: area,
                       grid: grid, labels: labels, contrast: palette.contrast, patterned: patterns)
                .contentShape(Rectangle())
                .gesture(drag(size))
                .simultaneousGesture(pinch)
                .onTapGesture(coordinateSpace: .local) { p in inspect(p, size: size) }
                .onChange(of: dragging) { _, active in if !active { dragStart = nil } }
                .onChange(of: pinching) { _, active in if !active { pinchStart = nil; dragStart = nil } }
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier("GraphCanvas")
                .accessibilityLabel(selected?.curve.spec.definition ?? "Graph")
                .accessibilityValue(trace.map { "x \(GraphInk.number($0.x)), y \(GraphInk.number($0.y))" }
                    ?? "x from \(GraphInk.number(window.xMin)) to \(GraphInk.number(window.xMax)), \(lines.count) curves")
                .accessibilityHint("Swipe up or down to trace, or open Table for exact values.")
                .accessibilityAdjustableAction { direction in
                    guard let line = selected else { return }
                    let range = line.curve.domain(window)
                    let step = (range.upperBound - range.lowerBound) / 100
                    let origin = traceValue ?? (range.upperBound + range.lowerBound) / 2
                    traceValue = min(range.upperBound, max(range.lowerBound, origin + (direction == .increment ? step : -step)))
                    area = nil
                }
        }
    }

    private func drag(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 5)
            .updating($dragging) { _, value, _ in value = true }
            .onChanged { value in
                guard !pinching, pinchStart == nil, size.width > 0, size.height > 0 else { return }
                if traceValue != nil { inspect(value.location, size: size); return }
                let start = dragStart ?? window
                dragStart = start
                window = start.shifted(x: -value.translation.width / size.width * start.width,
                                       y: value.translation.height / size.height * start.height)
            }
            .onEnded { _ in dragStart = nil }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .updating($pinching) { _, value, _ in value = true }
            .onChanged { value in
                let start = pinchStart ?? window
                pinchStart = start
                window = start.zoom(by: value.magnification, anchorX: value.startAnchor.x, anchorY: value.startAnchor.y)
            }
            .onEnded { _ in pinchStart = nil; dragStart = nil }
    }

    private func inspect(_ point: CGPoint, size: CGSize) {
        guard let line = selected, size.width > 0, size.height > 0 else { return }
        let u = min(1, max(0, point.x / size.width))
        let v = min(1, max(0, point.y / size.height))
        area = nil
        if line.curve.spec.mode == .cartesian {
            traceValue = window.xMin + u * window.width
        } else {
            func distance(_ p: GraphPoint) -> Double {
                let dx = ((p.x - window.xMin) / window.width - u) * size.width
                let dy = ((window.yMax - p.y) / window.height - v) * size.height
                return hypot(dx, dy)
            }
            traceValue = line.points.min { distance($0) < distance($1) }?.parameter
        }
    }
}
