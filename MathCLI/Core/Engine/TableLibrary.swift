import Foundation

/// Tables stay in memory for the current run, just as in the terminal. A
/// transformation with an output name creates a copy instead of changing input.
final class TableLibrary {
    static let shared = TableLibrary()
    private var sessions: [UUID: [String: DataFrame]] = [:]
    private let fallback = UUID()

    private var key: UUID { VariableStore.shared.getCurrentSession() ?? fallback }
    var names: [String] { (sessions[key] ?? [:]).keys.sorted() }
    func table(named name: String) -> DataFrame? { sessions[key]?[name] }
    func removeSession(_ id: UUID) { sessions[id] = nil }

    func register(in registry: OperationRegistry) {
        for (name, arguments) in ["list_datasets": [], "crosstab": ["dataset", "row", "column"],
                                  "bin_data": ["dataset", "column", "bins"], "select_columns": ["dataset", "columns..."]] {
            let category: OperationCategory = ["list_datasets", "crosstab"].contains(name) ? .dataAnalysis : .dataTransform
            registry.register(name, arguments, category, variadic: true) { args in
                guard let result = try TableLibrary.shared.execute(name, args.map { String(describing: $0) }) else {
                    throw OperationError.invalidValue("Load a dataset first")
                }
                return result
            }
        }
    }

    func store(_ table: DataFrame, as name: String) throws {
        guard !name.isEmpty, name.count <= 128, table.columns.count <= 64, table.data.count <= 10_000,
              table.data.count * table.columns.count <= 100_000 else {
            throw OperationError.invalidValue("Use a named table of at most 100000 cells, 10000 rows and 64 columns")
        }
        try table.validate()
        sessions[key, default: [:]][name] = table
    }

    func execute(_ name: String, _ args: [String]) throws -> OperationResult? {
        if name == "list_datasets" {
            guard args.isEmpty else { throw OperationError.invalidArgumentCount(expected: 0, got: args.count) }
            return .string(names.isEmpty ? "No datasets loaded" : names.joined(separator: ", "))
        }
        guard let first = args.first else { return nil }
        if name == "load_data" {
            guard args.count <= 3 else { throw OperationError.invalidArgumentCount(expected: 3, got: args.count) }
            let url = try WorkspaceFiles.resolve(first)
            let label = args.count > 2 ? args[2] : url.deletingPathExtension().lastPathComponent
            let format = args.count > 1 ? args[1] : url.pathExtension
            let table = try DataFrame.read(WorkspaceFiles.read(url), format: format)
            try store(table, as: label)
            return .string("Loaded \(table.data.count) rows × \(table.columns.count) columns as \(label)")
        }
        guard var table = table(named: first) else { return nil }
        let rest = Array(args.dropFirst())
        let lengths: [String: ClosedRange<Int>] = [
            "data_info": 0...0, "save_data": 1...2, "select_columns": 1...64, "missing_values": 0...0,
            "unique_values": 1...1, "aggregate_data": 1...1, "describe_data": 0...0, "correlation_matrix": 0...1,
            "detect_outliers": 1...2, "groupby": 1...2, "crosstab": 2...2, "pivot_table": 2...4,
            "filter_data": 3...4, "sort_data": 1...3, "rename_column": 2...3, "add_column": 2...3,
            "sample_data": 1...2, "drop_nulls": 0...1, "fill_nulls": 1...2, "normalize_data": 0...2, "bin_data": 2...3
        ]
        if let expected = lengths[name], !expected.contains(rest.count) {
            throw OperationError.invalidValue("Check arguments for \(name) in the Library")
        }
        func arg(_ index: Int, _ fallback: String? = nil) throws -> String {
            if index < rest.count { return rest[index] }
            if let fallback { return fallback }
            throw OperationError.invalidValue("Missing argument for \(name)")
        }
        func col(_ index: Int) throws -> Int { try table.index(arg(index)) }
        func finish(_ position: Int) throws -> OperationResult {
            if position < rest.count { try store(table, as: rest[position]) }
            return .dataFrame(table)
        }
        switch name {
        case "save_data":
            let url = try WorkspaceFiles.resolve(arg(0))
            let data = try table.write(format: arg(1, url.pathExtension))
            try data.write(to: url, options: .atomic)
            return .string("Saved \(table.data.count) rows to \(url.lastPathComponent)")
        case "data_info":
            let numeric = Set(table.numericColumns)
            let rows: [[String?]] = table.columns.indices.map { index in
                let missing = table.data.filter { $0[index] == nil }.count
                return [table.columns[index], numeric.contains(index) ? "Number" : "Text",
                        String(table.data.count), String(missing)]
            }
            return .dataFrame(DataFrame(columns: ["Column", "Type", "Rows", "Missing"], data: rows))
        case "select_columns":
            guard !rest.isEmpty, Set(rest).count == rest.count else { throw OperationError.invalidValue("Choose distinct columns") }
            let indices = try rest.map { try table.index($0) }
            return .dataFrame(DataFrame(columns: rest, data: table.data.map { row in indices.map { row[$0] } }))
        case "missing_values":
            let missing = table.columns.indices.map { index in
                (index, table.data.filter { $0[index] == nil }.count)
            }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
            let rows: [[String?]] = missing.map { i, n in
                [table.columns[i], String(n), OperationResult.format(100 * Double(n) / Double(table.data.count))]
            }
            return .dataFrame(DataFrame(columns: ["Column", "Missing", "%"], data: rows))
        case "unique_values":
            let i = try col(0)
            let counts = Dictionary(grouping: table.data.compactMap { $0[i] }, by: { $0 }).mapValues(\.count)
            let values = counts.sorted { a, b in a.value == b.value ? a.key < b.key : a.value > b.value }
            let report: [String: Any] = ["n_unique": counts.count,
                                         "top_values": Dictionary(uniqueKeysWithValues: values.prefix(10).map { ($0.key, $0.value) })]
            return .report(try TerminalDocument.json(report))
        case "aggregate_data", "describe_data":
            let columns = table.numericColumns
            let functions = name == "describe_data" ? ["count", "mean", "std", "min", "25%", "50%", "75%", "max"] : [try arg(0)]
            guard !columns.isEmpty else { throw OperationError.invalidValue("Choose a table with numeric columns") }
            var rows = [[String?]]()
            for function in functions {
                let numbers = try columns.map { try Self.aggregate(function, table.numbers($0)) }
                rows.append([function] + numbers)
            }
            return .dataFrame(DataFrame(columns: ["Statistic"] + columns.map { table.columns[$0] }, data: rows))
        case "correlation_matrix":
            return .dataFrame(try table.correlations(method: arg(0, "pearson")))
        case "detect_outliers":
            let input = try table.numbers(col(0))
            let values = input.sorted()
            let q1 = try ExtendedStatistics.percentile(25, sorted: values)
            let q3 = try ExtendedStatistics.percentile(75, sorted: values)
            let threshold = try Calculation.number(arg(1, "1.5"))
            guard threshold >= 0 else { throw OperationError.invalidValue("Use a non-negative threshold") }
            let d = (q3 - q1) * threshold
            let outliers = input.filter { $0 < q1 - d || $0 > q3 + d }
            let report: [String: Any] = ["n_outliers": outliers.count,
                                         "outlier_percentage": 100 * Double(outliers.count) / Double(values.count),
                                         "lower_bound": q1 - d, "upper_bound": q3 + d,
                                         "outlier_values": Array(outliers.prefix(20))]
            return .report(try TerminalDocument.json(report))
        case "groupby", "crosstab", "pivot_table":
            let grouping = try col(name == "pivot_table" ? 1 : 0)
            let split: Int? = try name == "crosstab" ? col(1) : (name == "pivot_table" && rest.count > 2 ? col(2) : nil)
            let value: Int? = try name == "pivot_table" ? col(0) : nil
            let method = try arg(name == "groupby" ? 1 : 3, "mean")
            let numeric = Set(table.numericColumns)
            let source = table.data.filter { row in
                row[grouping] != nil && (split.map { row[$0] != nil } ?? true)
            }
            func categories(_ column: Int) -> [String] {
                let labels = Set(source.compactMap { $0[column] })
                guard numeric.contains(column) else { return labels.sorted() }
                // A table stores cell text for display. Numeric groups still
                // need to follow numeric order on both axes (1, 2, 10).
                return labels.sorted { a, b in
                    if let x = Double(a), let y = Double(b), x != y { return x < y }
                    return a < b
                }
            }
            let keys = categories(grouping)
            let allowText = name == "groupby" && ["min", "max", "count"].contains(method)
            let indices = table.columns.indices.filter { $0 != grouping && (allowText || numeric.contains($0)) }
            let fields = split.map(categories)
                ?? (value.map { [table.columns[$0]] } ?? indices.map { table.columns[$0] })
            guard !fields.isEmpty, fields.count < 64, (fields.count + 1) * keys.count <= 100_000 else {
                throw OperationError.invalidValue("Check the number of categories or value columns")
            }
            let groups = Dictionary(grouping: source, by: { $0[grouping] })
            var rows = [[String?]]()
            for key in keys {
                var row: [String?] = [key]
                let group = groups[key] ?? []
                let cells = split.map { i in Dictionary(grouping: group, by: { $0[i] }) }
                for (n, label) in fields.enumerated() {
                    let subset = cells.map { $0[label] ?? [] } ?? group
                    if name == "crosstab" {
                        row.append(String(subset.count))
                    } else if subset.isEmpty {
                        // No row has this pair, distinct from a group whose
                        // observations are all missing (its sum is zero).
                        row.append(nil)
                    } else {
                        let column = value ?? indices[n]
                        let fields = subset.compactMap { $0[column] }
                        if method == "count" { row.append(String(fields.count)) }
                        else if allowText && !numeric.contains(column) {
                            row.append(method == "min" ? fields.min() : fields.max())
                        } else {
                            row.append(try Self.aggregate(method, fields.map { try Calculation.number($0) }))
                        }
                    }
                }
                if name != "pivot_table" || row.dropFirst().contains(where: { $0 != nil }) {
                    rows.append(row)
                }
            }
            let headers = [table.columns[grouping]] + fields
            if name == "pivot_table" {
                let keep = headers.indices.filter { i in i == 0 || rows.contains { $0[i] != nil } }
                return .dataFrame(DataFrame(columns: keep.map { headers[$0] },
                                            data: rows.map { row in keep.map { row[$0] } }))
            }
            return .dataFrame(DataFrame(columns: headers, data: rows))
        case "filter_data":
            let i = try col(0), op = try arg(1), target = try arg(2)
            guard ["==","!=",">",">=","<","<="].contains(op) else { throw OperationError.invalidValue("Unknown comparison") }
            let numeric = table.numericColumns.contains(i)
            let threshold = numeric ? try Calculation.number(target) : 0
            table.data = table.data.filter { row in
                guard let field = row[i] else { return op == "!=" }
                let lower = numeric ? (Double(field) ?? 0) < threshold : field < target
                let equal = numeric ? Double(field) == threshold : field == target
                switch op {
                case "==": return equal
                case "!=": return !equal
                case ">": return !lower && !equal
                case ">=": return !lower
                case "<=": return lower || equal
                default: return lower
                }
            }
            return try finish(3)
        case "sort_data":
            let i = try col(0), direction = try arg(1, "true").lowercased()
            guard ["false","no","0","true","yes","1"].contains(direction) else { throw OperationError.invalidValue("Use true or false") }
            let up = ["true","yes","1"].contains(direction)
            let numeric = table.numericColumns.contains(i)
            table.data.sort { a,b in
                guard let lhs = a[i] else { return false }
                guard let rhs = b[i] else { return true }
                if numeric, let x = Double(lhs), let y = Double(rhs) { return up ? x < y : x > y }
                return up ? lhs < rhs : lhs > rhs
            }
            return try finish(2)
        case "rename_column":
            let i = try col(0)
            table.columns[i] = try arg(1)
            try table.validate()
            return try finish(2)
        case "add_column":
            let label = try arg(0), constant = try arg(1)
            if let i = table.columns.firstIndex(of: label) {
                for j in table.data.indices { table.data[j][i] = constant }
            } else {
                table.columns.append(label)
                for j in table.data.indices { table.data[j].append(constant) }
            }
            try table.validate()
            return try finish(2)
        case "sample_data":
            let n = try Calculation.integer(arg(0))
            guard n > 0 && n <= table.data.count else { throw OperationError.invalidValue("Check the sample size") }
            table.data = Array(table.data.shuffled().prefix(n))
            return try finish(1)
        case "drop_nulls":
            table.data.removeAll { $0.contains(nil) }
            return try finish(0)
        case "fill_nulls":
            let method = try arg(0)
            let numeric = Set(table.numericColumns)
            for i in table.columns.indices {
                var value: String? = method
                if ["mean", "median"].contains(method) {
                    guard numeric.contains(i) else { continue }
                    value = try Self.aggregate(method, table.numbers(i))
                } else if method == "mode" {
                    let groups = Dictionary(grouping: table.data.compactMap { $0[i] }, by: { $0 }).mapValues(\.count)
                    let maximum = groups.values.max()
                    let modes = groups.keys.filter { groups[$0] == maximum }
                    value = modes.min { a, b in
                        if numeric.contains(i), let x = Double(a), let y = Double(b) { return x < y }
                        return a < b
                    }
                }
                for j in table.data.indices where table.data[j][i] == nil { table.data[j][i] = value }
            }
            return try finish(1)
        case "normalize_data":
            let method = try arg(0, "minmax")
            guard ["minmax", "zscore"].contains(method) else { throw OperationError.invalidValue("Choose minmax or zscore") }
            let indices = table.numericColumns
            guard !indices.isEmpty else { throw OperationError.invalidValue("Choose a table with numeric columns") }
            for i in indices {
                let numbers = try table.numbers(i)
                guard let lo = numbers.min(), let hi = numbers.max(), lo != hi else { continue }
                let mean = SampleSum.mean(numbers)
                let sd = sqrt(numbers.reduce(0.0) { $0 + pow($1 - mean, 2) } / Double(numbers.count - 1))
                for j in table.data.indices {
                    if let raw = table.data[j][i], let x = Double(raw) {
                        let value = method == "minmax" ? (x - lo) / (hi - lo) : (x - mean) / sd
                        guard value.isFinite else { throw OperationError.invalidValue("Use a smaller data range") }
                        table.data[j][i] = String(value)
                    }
                }
            }
            return try finish(1)
        case "bin_data":
            let i = try col(0), n = try Calculation.integer(arg(1))
            let values = try table.numbers(i)
            guard let lo = values.min(), let hi = values.max(), (1...1000).contains(n), (hi - lo).isFinite else {
                throw OperationError.invalidValue("Use a numeric column and 1 to 1000 bins")
            }
            let label = table.columns[i] + "_binned"
            let existing = table.columns.firstIndex(of: label)
            if existing == nil { table.columns.append(label) }
            for j in table.data.indices {
                let bin = table.data[j][i].flatMap(Double.init).map { x -> String in
                    let t = hi == lo ? 0.5 : (x - lo) / (hi - lo)
                    return String(max(1, min(n, Int(ceil(t * Double(n))))))
                }
                if let existing { table.data[j][existing] = bin }
                else { table.data[j].append(bin) }
            }
            try table.validate()
            return try finish(2)
        default: return nil
        }
    }

    private static func aggregate(_ function: String, _ values: [Double]) throws -> String? {
        if function == "count" { return String(values.count) }
        if values.isEmpty { return function == "sum" ? "0" : nil }
        let result: Double
        switch function {
        case "sum": result = SampleSum.sum(values)
        case "min": result = values.min() ?? 0
        case "max": result = values.max() ?? 0
        case "mean": result = SampleSum.mean(values)
        case "std", "var":
            if values.count < 2 { return nil }
            let mean = SampleSum.mean(values)
            let variance = values.reduce(0) { $0 + pow($1 - mean, 2) } / Double(values.count - 1)
            result = function == "var" ? variance : sqrt(variance)
        case "25%","75%","50%","median":
            result = try ExtendedStatistics.percentile(function == "25%" ? 25 : (function == "75%" ? 75 : 50),
                                                       sorted: values.sorted())
        default: throw OperationError.invalidValue("Unknown aggregation \(function)")
        }
        guard result.isFinite else { throw OperationError.invalidValue("The aggregate must be finite") }
        return OperationResult.format(result)
    }
}

extension DataFrame {
    func validate() throws {
        guard !columns.isEmpty, columns.count <= 64, Set(columns).count == columns.count,
              columns.allSatisfy({ !$0.isEmpty }), data.count <= 10_000, data.count * columns.count <= 100_000,
              data.allSatisfy({ $0.count == columns.count }) else {
            throw OperationError.importError("Use unique column names and equal row lengths, up to 100000 cells")
        }
    }

    func index(_ name: String) throws -> Int {
        guard let i = columns.firstIndex(of: name) else { throw OperationError.invalidValue("No column named \(name)") }
        return i
    }

    var numericColumns: [Int] {
        columns.indices.filter { i in
            let nonempty = data.compactMap { $0[i] }
            return !nonempty.isEmpty && nonempty.allSatisfy { Double($0)?.isFinite == true }
        }
    }

    func numbers(_ i: Int) throws -> [Double] {
        try data.compactMap { try $0[i].map { try Calculation.number($0, columns[i]) } }
    }

    func correlations(method: String = "pearson") throws -> DataFrame {
        let indices = numericColumns
        guard !indices.isEmpty else { throw OperationError.invalidValue("No numeric columns") }
        guard ["pearson", "spearman", "kendall"].contains(method) else {
            throw OperationError.invalidValue("Choose pearson, spearman or kendall")
        }
        let names = indices.map { columns[$0] }
        let numbers = indices.map { i in data.map { $0[i].flatMap(Double.init) } }
        var rows = Array(repeating: [String?](repeating: nil, count: names.count + 1), count: names.count)
        for i in names.indices {
            rows[i][0] = names[i]
            for j in i..<names.count {
                var x: [Double] = [], y: [Double] = []
                for k in data.indices {
                    if let a = numbers[i][k], let b = numbers[j][k] { x.append(a); y.append(b) }
                }
                guard x.count >= 2 else { continue }
                let result: String?
                if method == "kendall" {
                    result = Self.kendall(x, y).map { OperationResult.format($0) }
                } else {
                    if method == "spearman" { x = Self.ranks(x); y = Self.ranks(y) }
                    result = try? ExtendedStatistics.evaluate("correlation", [Double(x.count)] + x + y).description
                }
                rows[i][j + 1] = result
                rows[j][i + 1] = result
            }
        }
        let header = names.contains("Column") ? "Variable" : "Column"
        return DataFrame(columns: [header] + names, data: rows)
    }

    private static func ranks(_ samples: [Double]) -> [Double] {
        let order = samples.indices.sorted { samples[$0] < samples[$1] }
        var result = samples, start = 0
        while start < order.count {
            var end = start + 1
            while end < order.count, samples[order[start]] == samples[order[end]] { end += 1 }
            let rank = Double(start + end + 1) / 2
            for i in start..<end { result[order[i]] = rank }
            start = end
        }
        return result
    }

    /// Tau-b uses a Fenwick tree for concordant and discordant pairs.
    /// Equal x values enter together, so tied observations never count as a pair.
    private static func kendall(_ x: [Double], _ y: [Double]) -> Double? {
        let order = x.indices.sorted { x[$0] < x[$1] }
        let ranks = Dictionary(uniqueKeysWithValues: Set(y).sorted().enumerated().map { ($0.element, $0.offset + 1) })
        var counts = [Int](repeating: 0, count: ranks.count + 1)
        func prefix(_ rank: Int) -> Int {
            var i = rank, n = 0
            while i > 0 { n += counts[i]; i -= i & -i }
            return n
        }
        var start = 0, score = 0, totalX = 0
        while start < order.count {
            var end = start + 1
            while end < order.count, x[order[start]] == x[order[end]] { end += 1 }
            for i in start..<end {
                guard let rank = ranks[y[order[i]]] else { return nil }
                score += prefix(rank - 1) - (start - prefix(rank))
            }
            totalX += start * (end - start)
            for i in start..<end {
                guard var rank = ranks[y[order[i]]] else { return nil }
                while rank < counts.count { counts[rank] += 1; rank += rank & -rank }
            }
            start = end
        }
        let tiedY = Dictionary(grouping: y, by: { $0 }).values.reduce(0) { $0 + $1.count * ($1.count - 1) / 2 }
        let totalY = y.count * (y.count - 1) / 2 - tiedY
        guard totalX > 0, totalY > 0 else { return nil }
        return Double(score) / sqrt(Double(totalX) * Double(totalY))
    }
}

extension DataFrame {
    static func read(_ data: Data, format: String) throws -> DataFrame {
        let result: DataFrame
        switch format.lowercased() {
        case "json":
            guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]], rows.count <= 10000 else {
                throw OperationError.importError("Use a JSON array of records")
            }
            let fields = Set(rows.flatMap { $0.keys }).sorted()
            guard fields.count <= 64, rows.count * fields.count <= 100_000 else { throw OperationError.importError("Too many columns or rows") }
            let parsed = try rows.map { row in
                try fields.map { key -> String? in
                    guard let cell = row[key], !(cell is NSNull) else { return nil }
                    if let text = cell as? String { return text }
                    if let number = cell as? NSNumber {
                        return CFGetTypeID(number) == CFBooleanGetTypeID() ? String(number.boolValue) : number.stringValue
                    }
                    throw OperationError.importError("Use plain text, numbers, booleans or null in a table")
                }
            }
            result = DataFrame(columns: fields, data: parsed)
        case "csv", "":
            guard var text = String(data: data, encoding: .utf8) else { throw OperationError.importError("Use UTF-8 CSV") }
            if text.first == "\u{feff}" { text.removeFirst() }
            var rows: [[String?]] = [], row: [String?] = []
            var field = "", quoted = false, afterQuote = false
            func endField() throws {
                guard row.count < 64 else { throw OperationError.importError("Use at most 64 columns") }
                row.append(field.isEmpty || (!rows.isEmpty && Calculation.null(field)) ? nil : field)
                field = ""
                afterQuote = false
            }
            func endRow() throws {
                if row.isEmpty && field.isEmpty && !afterQuote { return }
                try endField()
                guard rows.count <= 10_000, rows.count * row.count <= 100_000 else {
                    throw OperationError.importError("Too many rows or cells")
                }
                rows.append(row)
                row = []
            }
            for c in text {
                if quoted {
                    if c == "\"" { quoted = false; afterQuote = true }
                    else { field.append(c) }
                } else if c == "\"" && (afterQuote || field.isEmpty) {
                    if afterQuote { field.append(c) }
                    quoted = true
                    afterQuote = false
                } else if c == "," { try endField() }
                else if c.isNewline { try endRow() }
                else if afterQuote || c == "\"" { throw OperationError.importError("Unexpected quote in CSV") }
                else { field.append(c) }
            }
            guard !quoted else { throw OperationError.importError("Unclosed quote in CSV") }
            try endRow()
            guard let header = rows.first else { throw OperationError.importError("Missing CSV header") }
            result = DataFrame(columns: header.map { $0 ?? "" }, data: Array(rows.dropFirst()))
        default: throw OperationError.invalidValue("Choose CSV or JSON")
        }
        try result.validate()
        return result
    }

    func write(format: String) throws -> Data {
        try validate()
        switch format.lowercased() {
        case "json":
            let numeric = Set(numericColumns)
            let rows = data.map { row -> [String: Any] in
                var record = [String: Any]()
                for (i, field) in columns.enumerated() {
                    if let raw = row[i] {
                        if numeric.contains(i), let number = Double(raw) { record[field] = number }
                        else { record[field] = raw }
                    } else { record[field] = NSNull() }
                }
                return record
            }
            return try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys])
        case "csv", "":
            func line(_ row: [String?]) -> String {
                row.map { field in
                    guard let text = field else { return "" }
                    if text.contains(where: { $0 == "\"" || $0 == "," || $0.isNewline }) {
                        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                    }
                    return text
                }.joined(separator: ",")
            }
            return Data(([line(columns)] + data.map(line)).joined(separator: "\n").utf8)
        default: throw OperationError.invalidValue("Choose CSV or JSON")
        }
    }
}
