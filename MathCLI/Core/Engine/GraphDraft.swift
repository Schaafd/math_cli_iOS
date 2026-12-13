import Foundation

nonisolated struct GraphDraft: Equatable, Codable, Sendable {
    static let limit = 6
    var curves = [CurveSpec(expression: "sin(x)")]
    var window = GraphWindow.initial
    var selected: UUID?
    var a = 1.0
    var b = 0.0
    var grid = true
    var labels = true
    var equalAxes: Bool?

    mutating func applyBounds(_ next: GraphWindow, aspect: Double) {
        guard next.valid else { return }
        window = next
        equalAxes = abs(next.width / next.height - aspect) < 1e-8 ? true : nil
    }

    /// Keep a unit on x as long as a unit on y after a fold or rotation.
    /// Preserve the short span so repeated rotations don't zoom out.
    mutating func resizeCanvas(aspect: Double) {
        guard equalAxes == true, aspect.isFinite, aspect > 0,
              abs(window.width / window.height - aspect) >= 1e-8 else { return }
        let radius = min(window.width, window.height) / 2
        let dx = radius * max(aspect, 1), dy = radius * max(1 / aspect, 1)
        let x = (window.xMin + window.xMax) / 2, y = (window.yMin + window.yMax) / 2
        let next = GraphWindow(xMin: x - dx, xMax: x + dx, yMin: y - dy, yMax: y + dy)
        if next.valid { window = next }
    }

    static func decode(_ data: Data) -> Self? {
        guard data.count <= 100_000, let draft = try? JSONDecoder().decode(Self.self, from: data),
              draft.curves.count <= limit, Set(draft.curves.map(\.id)).count == draft.curves.count,
              draft.curves.allSatisfy(\.valid), draft.window.valid,
              (-10...10).contains(draft.a), (-10...10).contains(draft.b) else { return nil }
        return draft
    }

    var nextColor: Int {
        (0..<Self.limit).first { i in !curves.contains { $0.color == i } } ?? 0
    }

    /// Expiration affects rendering and editing, never ownership of existing
    /// equations. The first two Cartesian entries remain usable in Free.
    func allows(_ spec: CurveSpec, pro: Bool) -> Bool {
        let existing = curves.contains { $0.id == spec.id }
        guard existing || curves.count < Self.limit else { return false }
        if pro { return true }
        guard spec.mode == .cartesian else { return false }
        let included = curves.filter { $0.mode == .cartesian }
        return included.count < 2 || included.prefix(2).contains { $0.id == spec.id }
    }

    mutating func upsert(_ spec: CurveSpec, pro: Bool) -> Bool {
        guard spec.valid, allows(spec, pro: pro) else { return false }
        if let index = curves.firstIndex(where: { $0.id == spec.id }) { curves[index] = spec }
        else { curves.append(spec) }
        selected = spec.id
        return true
    }
}

nonisolated struct GraphRow: Identifiable, Sendable {
    let id: Int
    let parameter: Double
    let point: GraphPoint?

    /// Header and numeric fields only. Preserve gaps as empty cells.
    static func csv(_ rows: [Self]) -> String {
        "parameter,x,y\r\n" + rows.map { row in
            guard let p = row.point else { return "\(row.parameter),,\r\n" }
            return "\(row.parameter),\(p.x),\(p.y)\r\n"
        }.joined()
    }
}

extension GraphCurve {
    nonisolated func table(start: Double, step: Double, count: Int) -> [GraphRow] {
        guard start.isFinite && step.isFinite && step != 0 && (1...1000).contains(count) else { return [] }
        return (0..<count).compactMap { i in
            let t = start.addingProduct(step, Double(i))
            return t.isFinite ? GraphRow(id: i, parameter: t, point: point(t)) : nil
        }
    }

    @MainActor
    func snapshot(_ samples: [GraphPoint]) -> PlotSnapshot? {
        let points = samples.enumerated().map { i, p in
            PlotSnapshot.Point(id: i, x: p.x, y: p.y, segment: p.segment)
        }
        let graph = PlotSnapshot(kind: .line, title: spec.definition, points: points,
                                 detail: "\(spec.mode.rawValue) · \(points.count) samples")
        return graph.valid && points.count >= 2 ? graph : nil
    }
}
