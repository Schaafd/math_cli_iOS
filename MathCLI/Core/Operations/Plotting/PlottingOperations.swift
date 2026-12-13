import Foundation

/// Stored alongside the calculation that produced it. Reopening history never
/// evaluates an old expression with new variables or a changed dataset.
struct PlotSnapshot: Codable {
    enum Kind: String, Codable { case line, scatter, bar, histogram, box, heatmap }
    struct Point: Codable, Identifiable {
        var id: Int
        let x: Double
        let y: Double
        var segment = 0
        var value: Double?
    }
    struct Fit: Codable {
        let slope: Double
        let intercept: Double
        let rSquared: Double

        func y(_ x: Double) -> Double { slope * x + intercept }

        var equation: String {
            let sign = intercept < 0 ? "−" : "+"
            return String(format: "y = %.5gx %@ %.5g   ·   R² = %.4g", slope, sign, abs(intercept), rSquared)
        }
    }

    let kind: Kind
    let title: String
    var points: [Point]
    var labels: [String] = []
    var detail = ""
    var fit: Fit?
    var binWidth: Double?
    var summary: String { detail.isEmpty ? title : "\(title) · \(detail)" }

    var valid: Bool {
        !points.isEmpty && points.count <= 10_000 && Set(points.map(\.id)).count == points.count &&
        points.allSatisfy { $0.x.isFinite && $0.y.isFinite && ($0.value?.isFinite ?? true) } &&
        (kind != .box || points.count == 5) &&
        (fit.map { line in
            line.slope.isFinite && line.intercept.isFinite && (0...1).contains(line.rSquared) &&
            points.allSatisfy { line.y($0.x).isFinite }
        } ?? true) &&
        (binWidth.map { $0.isFinite && $0 > 0 } ?? true)
    }

    static func make(_ name: String, _ args: [String], engine: OperationExecutor) throws -> PlotSnapshot {
        guard let first = args.first else { throw OperationError.invalidValue("Supply a formula or data series") }
        let table = TableLibrary.shared.table(named: first)
        func column(_ position: Int) throws -> Int {
            guard let table, args.count > position else { throw OperationError.invalidValue("Choose a table column") }
            return try table.index(args[position])
        }
        func numbers(_ tokens: ArraySlice<String>) throws -> [Double] {
            try tokens.flatMap { try PlotHistOperation.parseDoubleArray($0, argumentName: "values") }
        }
        func indexed(_ values: [Double]) -> [Point] {
            values.enumerated().map { Point(id: $0.offset, x: Double($0.offset), y: $0.element) }
        }

        if name == "plot", Double(first) == nil, !first.hasPrefix("[") {
            guard args.count == 3 else { throw OperationError.invalidValue("Try plot sin -6 6") }
            let start = try Calculation.number(args[1]), end = try Calculation.number(args[2])
            guard end > start, (end - start).isFinite else { throw OperationError.invalidValue("Choose a larger end value") }
            let plain = ["sin", "cos", "tan", "log", "ln", "log10", "sqrt", "abs", "exp", "sinh", "cosh", "tanh"]
            let source = plain.contains(first) ? "\(first)(x)" : first
            let formula = try Formula.parse(source)
            var segment = 0
            var points = [Point]()
            for i in 0...240 {
                // For intervals crossing zero, weight the endpoints before
                // division to avoid losing precision near the origin.
                let x: Double
                if i == 0 { x = start }
                else if i == 240 { x = end }
                else if start < 0, end > 0, max(-start, end) <= Double.greatestFiniteMagnitude / 240 {
                    x = (start * Double(240 - i) + end * Double(i)) / 240
                } else {
                    x = start.addingProduct(end - start, Double(i) / 240)
                }
                if let y = try? engine.numeric(formula, bindings: ["x": x]) {
                    if let prior = points.last, prior.segment == segment, prior.y.sign != y.sign {
                        // A sign flip alone can be a genuine zero. A midpoint
                        // outside the bracket also catches off-grid poles.
                        let middle = prior.x + (x - prior.x) / 2
                        if let m = try? engine.numeric(formula, bindings: ["x": middle]) {
                            if m < min(y, prior.y) || m > max(y, prior.y) { segment += 1 }
                        } else { segment += 1 }
                    }
                    points.append(Point(id: i, x: x, y: y, segment: segment))
                } else { segment += 1 }
            }
            // Near pi/2 a finite-precision tangent may produce an enormous
            // finite sample right on a detected break. Drop only that sample.
            if points.count >= 3 {
                var excluded = Set<Int>()
                for i in 1..<(points.count - 1) {
                    let before = points[i - 1], after = points[i + 1]
                    if before.segment != after.segment && before.y.sign != after.y.sign &&
                        abs(points[i].y) > max(abs(before.y), abs(after.y)) * 1e8 {
                        excluded.insert(points[i].id)
                    }
                }
                points.removeAll { excluded.contains($0.id) }
            }
            guard points.count > 1 else { throw OperationError.invalidValue("No curve in this range. Check the formula and variables.") }
            return PlotSnapshot(kind: .line, title: source, points: points,
                                detail: "\(OperationResult.format(start)) to \(OperationResult.format(end))")
        }
        if name == "plot_heatmap" {
            guard args.count == 1 else { throw OperationError.invalidArgumentCount(expected: 1, got: args.count) }
            var labels: [String] = []
            var points: [Point] = []
            if let table {
                let grid = try table.correlations()
                labels = Array(grid.columns.dropFirst())
                for (row, cells) in grid.data.enumerated() {
                    for (col, cell) in cells.dropFirst().enumerated() {
                        if let n = cell.flatMap(Double.init) {
                            points.append(Point(id: points.count, x: Double(col), y: Double(row), value: n))
                        }
                    }
                }
            } else {
                let matrix = try MatrixInput.parse(first)
                guard matrix.count * matrix[0].count <= 4096 else { throw OperationError.invalidValue("Use a smaller heatmap") }
                for (row, cells) in matrix.enumerated() {
                    for (col, n) in cells.enumerated() {
                        points.append(Point(id: points.count, x: Double(col), y: Double(row), value: n))
                    }
                }
            }
            guard !points.isEmpty else { throw OperationError.invalidValue("Choose columns with varying numeric values") }
            return PlotSnapshot(kind: .heatmap, title: table == nil ? "Heatmap" : "Correlation", points: points, labels: labels)
        }
        if name == "plot_scatter" || (name == "plot_data" && table != nil) {
            let points: [Point]
            var title = "Scatter"
            if let table {
                guard args.count == 3 else { throw OperationError.invalidArgumentCount(expected: 3, got: args.count) }
                let i = try column(1), j = try column(2)
                points = table.data.enumerated().compactMap { k, row in
                    guard let x = row[i].flatMap(Double.init), let y = row[j].flatMap(Double.init),
                          x.isFinite, y.isFinite else { return nil }
                    return Point(id: k, x: x, y: y)
                }
                title = "\(table.columns[i]) vs \(table.columns[j])"
            } else {
                guard args.count == 2 else { throw OperationError.invalidArgumentCount(expected: 2, got: args.count) }
                let xs = try numbers(args[0...0]), ys = try numbers(args[1...1])
                guard xs.count == ys.count else { throw OperationError.invalidValue("The x and y lists need the same length") }
                points = xs.indices.map { Point(id: $0, x: xs[$0], y: ys[$0]) }
            }
            guard points.count >= 2 else { throw OperationError.invalidValue("Use at least two pairs for regression") }
            let pairs = [Double(points.count)] + points.map(\.x) + points.map(\.y)
            guard case .array(let values) = try ExtendedStatistics.evaluate("linear_regression", pairs).checked(),
                  values.count == 5 else { throw OperationError.invalidValue("Cannot fit a line to these points") }
            let fit = Fit(slope: values[0], intercept: values[1], rSquared: values[2] * values[2])
            return PlotSnapshot(kind: .scatter, title: title, points: points, detail: "\(points.count) points", fit: fit)
        }

        let histogram = name == "plot_hist"
        if table != nil && args.count > 3 { throw OperationError.invalidValue("Check the table and column in Library") }
        let values = try table.map { try $0.numbers(column(1)) } ?? numbers(args.dropFirst(histogram ? 1 : 0))
        guard let lo = values.min(), let hi = values.max(), (hi - lo).isFinite else {
            throw OperationError.invalidValue("Enter at least one finite measurement")
        }
        if histogram {
            let count = try Calculation.integer(table == nil ? first : (args.count > 2 ? args[2] : "10"))
            guard (1...1000).contains(count) else { throw OperationError.invalidValue("Use between 1 and 1000 bins") }
            if lo == hi {
                return PlotSnapshot(kind: .histogram, title: "Histogram", points: [Point(id: 0, x: lo, y: Double(values.count))],
                                    detail: "constant value \(OperationResult.format(lo))")
            }
            var bins = [Double](repeating: 0, count: count)
            for n in values {
                let t = (n - lo) / (hi - lo)
                bins[min(count - 1, Int(t * Double(count)))] += 1
            }
            let points = bins.indices.map { i in
                Point(id: i, x: lo + (hi - lo) * ((Double(i) + 0.5) / Double(count)), y: bins[i])
            }
            return PlotSnapshot(kind: .histogram, title: "Histogram", points: points, detail: "\(count) bins",
                                binWidth: (hi - lo) / Double(count))
        }
        if name == "plot_box" {
            let sorted = values.sorted()
            let q = try [0.0, 25, 50, 75, 100].map { try ExtendedStatistics.percentile($0, sorted: sorted) }
            let label = table != nil && args.count == 3 ? args[2] : "Box plot"
            return PlotSnapshot(kind: .box, title: label, points: indexed(q),
                                detail: "Median \(OperationResult.format(q[2]))")
        }
        let kind: Kind = name == "plot_bar" ? .bar : (name == "plot_data" ? .scatter : .line)
        return PlotSnapshot(kind: kind, title: kind.rawValue.capitalized, points: indexed(values), detail: "\(values.count) values")
    }
}

protocol PlotOperationType: MathOperation {}

extension PlotOperationType {
    static var category: OperationCategory { .plotting }
    static var isVariadic: Bool { true }
    static func execute(args: [Any]) throws -> OperationResult {
        let tokens = args.map { arg -> String in
            if let array = arg as? [Double] { return OperationResult.array(array).argument }
            return String(describing: arg)
        }
        return .plot(try PlotSnapshot.make(name, tokens, engine: OperationExecutor()))
    }
}

struct PlotHistOperation: PlotOperationType {
    static let name = "plot_hist", help = "Group measurements into a histogram"
    static let arguments = ["bins", "values..."]
}
struct PlotBoxOperation: PlotOperationType {
    static let name = "plot_box", help = "Show the median, quartiles, minimum and maximum"
    static let arguments = ["values..."]
}
struct PlotScatterOperation: PlotOperationType {
    static let name = "plot_scatter", help = "Plot two columns or two lists of equal length"
    static let arguments = ["x", "y"]
}
struct PlotHeatmapOperation: PlotOperationType {
    static let name = "plot_heatmap", help = "Show a matrix or table correlations as a heatmap"
    static let arguments = ["dataset or matrix"]
}
struct PlotOperation: PlotOperationType {
    static let name = "plot", help = "Draw a function of x over a range"
    static let arguments = ["formula", "start", "end"]
}
struct PlotLineOperation: PlotOperationType {
    static let name = "plot_line", help = "Draw a line through consecutive values"
    static let arguments = ["values..."]
}
struct PlotBarOperation: PlotOperationType {
    static let name = "plot_bar", help = "Compare a series using bars"
    static let arguments = ["values..."]
}
struct PlotDataOperation: PlotOperationType {
    static let name = "plot_data", help = "Plot raw observations or two table columns"
    static let arguments = ["values..."]
}

extension PlotSnapshot {
    /// The cursor uses chart coordinates. A box plot places the value on
    /// the horizontal axis. Heatmaps invert y so the first row stays on top.
    func nearestIndex(x: Double, row: Double?) -> Int? {
        if kind == .box { return points.indices.min { abs(points[$0].y - x) < abs(points[$1].y - x) } }
        if let row, kind == .heatmap || kind == .scatter {
            var width = 1.0, height = 1.0
            if kind == .scatter, let first = points.first {
                var x0 = first.x, x1 = first.x, y0 = first.y, y1 = first.y
                for point in points {
                    x0 = min(x0, point.x)
                    x1 = max(x1, point.x)
                    y0 = min(y0, point.y)
                    y1 = max(y1, point.y)
                }
                width = x1 > x0 ? x1 - x0 : 1
                height = y1 > y0 ? y1 - y0 : 1
            }
            let y = kind == .heatmap ? -row : row
            func distance(_ index: Int) -> Double {
                let point = points[index]
                return hypot((point.x - x) / width, (point.y - y) / height)
            }
            return points.indices.min { distance($0) < distance($1) }
        }
        return points.indices.min { abs(points[$0].x - x) < abs(points[$1].x - x) }
    }

    /// Only numeric values and fixed headers go into the CSV. Labels and
    /// formulas supplied by the user are displayed separately.
    var samplesCSV: String {
        var rows: [String]
        switch kind {
        case .heatmap:
            rows = ["row,column,value"]
            rows += points.map { p in "\(p.y + 1),\(p.x + 1),\(p.value.map { String($0) } ?? "")" }
        case .box:
            rows = ["statistic,value"]
            let titles = ["minimum", "q1", "median", "q3", "maximum"]
            rows += zip(titles, points).map { "\($0),\($1.y)" }
        case .histogram:
            if let width = binWidth {
                rows = ["lower,upper,count"]
                rows += points.map { p in "\(p.x - width / 2),\(p.x + width / 2),\(p.y)" }
            } else {
                rows = ["value,count"]
                rows += points.map { "\($0.x),\($0.y)" }
            }
        case .line:
            rows = ["x,y,interval"]
            rows += points.map { "\($0.x),\($0.y),\($0.segment)" }
        case .scatter, .bar:
            rows = ["x,y"]
            rows += points.map { "\($0.x),\($0.y)" }
        }
        return rows.joined(separator: "\r\n") + "\r\n"
    }

    func axisLabel(_ n: Double) -> String {
        if let index = Int(exactly: n), labels.indices.contains(index) { return labels[index] }
        return OperationResult.format(n + 1)
    }

    func caption(_ point: PlotSnapshot.Point, places: Int? = 10) -> String {
        func number(_ n: Double) -> String {
            let result = OperationResult.number(n)
            return places.map { result.displayed(places: $0) } ?? result.argument
        }
        if kind == .box {
            let labels = ["Minimum", "Q1", "Median", "Q3", "Maximum"]
            let label = labels.indices.contains(point.id) ? labels[point.id] : "Value"
            return label + "  " + number(point.y)
        }
        if let value = point.value {
            return "\(axisLabel(point.y)) × \(axisLabel(point.x))   \(number(value))"
        }
        if kind == .histogram, let width = binWidth {
            let upper = point.id == points.last?.id ? "]" : ")"
            let left = point.x - width / 2, right = point.x + width / 2
            let a = number(left), b = number(right)
            // Low display precision must not turn a bin into [1, 1).
            let range = a == b ? "\(left), \(right)" : "\(a), \(b)"
            return "[\(range)\(upper)   ·   \(number(point.y))"
        }
        return "x  \(number(point.x))     y  \(number(point.y))"
    }
}
