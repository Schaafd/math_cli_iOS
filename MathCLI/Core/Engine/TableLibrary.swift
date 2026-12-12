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
            return .string("\(table.data.count) rows × \(table.columns.count) columns\n" + table.columns.joined(separator: ", "))
        case "select_columns":
            guard !rest.isEmpty, Set(rest).count == rest.count else { throw OperationError.invalidValue("Choose distinct columns") }
            let indices = try rest.map(table.index)
            return .dataFrame(DataFrame(columns: rest, data: table.data.map { row in indices.map { row[$0] } }))
        case "missing_values":
            return .dataFrame(DataFrame(columns: ["Column", "Missing", "%"], data: table.columns.indices.map { index in
                let n = table.data.filter { $0[index] == nil }.count
                return [table.columns[index], String(n), OperationResult.format(100 * Double(n) / Double(max(1, table.data.count)))]
            }))
        case "unique_values":
            let i = try col(0)
            let counts = Dictionary(grouping: table.data.compactMap { $0[i] }, by: { $0 }).mapValues(\.count)
            return .dataFrame(DataFrame(columns: [table.columns[i], "Count"], data: counts.keys.sorted().map {
                [$0, String(counts[$0] ?? 0)]
            }))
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
            guard try arg(0, "pearson") == "pearson" else { throw OperationError.invalidValue("Use Pearson correlation on iPhone") }
            return .dataFrame(try table.correlations())
        case "detect_outliers":
            let values = try table.numbers(col(0)).sorted()
            let q1 = try ExtendedStatistics.percentile(25, sorted: values)
            let q3 = try ExtendedStatistics.percentile(75, sorted: values)
            let threshold = try Calculation.number(arg(1, "1.5"))
            guard threshold >= 0 else { throw OperationError.invalidValue("Use a non-negative threshold") }
            let d = (q3 - q1) * threshold
            return .array(values.filter { $0 < q1 - d || $0 > q3 + d })
        case "groupby", "crosstab", "pivot_table":
            let grouping = try col(name == "pivot_table" ? 1 : 0)
            let split: Int? = try name == "crosstab" ? col(1) : (name == "pivot_table" && rest.count > 2 ? col(2) : nil)
            let value: Int? = try name == "pivot_table" ? col(0) : nil
            let method = try arg(name == "groupby" ? 1 : 3, "mean")
            let keys = Set(table.data.compactMap { $0[grouping] }).sorted()
            let indices = table.numericColumns.filter { $0 != grouping }
            let fields = split.map { i in Set(table.data.compactMap { $0[i] }).sorted() }
                ?? (value.map { [table.columns[$0]] } ?? indices.map { table.columns[$0] })
            guard !fields.isEmpty, fields.count <= 64, fields.count * keys.count <= 100_000 else {
                throw OperationError.invalidValue("Check the number of categories or value columns")
            }
            let groups = Dictionary(grouping: table.data, by: { $0[grouping] })
            var rows = [[String?]]()
            for key in keys {
                var row: [String?] = [key]
                let group = groups[key] ?? []
                for (n, label) in fields.enumerated() {
                    let subset = split.map { i in group.filter { $0[i] == label } } ?? group
                    if name == "crosstab" {
                        row.append(String(subset.count))
                    } else {
                        let column = value ?? indices[n]
                        let numbers = try subset.compactMap { try $0[column].map { try Calculation.number($0) } }
                        row.append(try Self.aggregate(method, numbers))
                    }
                }
                rows.append(row)
            }
            return .dataFrame(DataFrame(columns: [table.columns[grouping]] + fields, data: rows))
        case "filter_data":
            let i = try col(0), op = try arg(1), target = try arg(2)
            guard ["==","!=",">",">=","<","<="].contains(op) else { throw OperationError.invalidValue("Unknown comparison") }
            let numeric = table.numericColumns.contains(i)
            let threshold = numeric ? try Calculation.number(target) : 0
            table.data = table.data.filter { row in
                guard let field = row[i] else { return false }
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
            table.columns.append(label)
            for j in table.data.indices { table.data[j].append(constant) }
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
            for i in table.columns.indices {
                var value: String? = method
                if ["mean", "median"].contains(method) {
                    guard table.numericColumns.contains(i) else { continue }
                    value = try Self.aggregate(method, table.numbers(i))
                }
                for j in table.data.indices where table.data[j][i] == nil { table.data[j][i] = value }
            }
            return try finish(1)
        case "normalize_data":
            let method = try arg(0, "minmax")
            guard ["minmax", "zscore"].contains(method) else { throw OperationError.invalidValue("Choose minmax or zscore") }
            for i in table.numericColumns {
                let numbers = try table.numbers(i)
                guard let lo = numbers.min(), let hi = numbers.max(), lo != hi else { continue }
                let mean = numbers.reduce(0, +) / Double(numbers.count)
                let sd = sqrt(numbers.reduce(0.0) { $0 + pow($1 - mean, 2) } / Double(numbers.count - 1))
                for j in table.data.indices {
                    if let raw = table.data[j][i], let x = Double(raw) {
                        table.data[j][i] = String(method == "minmax" ? (x - lo) / (hi - lo) : (x - mean) / sd)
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
            table.columns.append(table.columns[i] + "_binned")
            for j in table.data.indices {
                let bin = table.data[j][i].flatMap(Double.init).map { x -> String in
                    let t = hi == lo ? 0.5 : (x - lo) / (hi - lo)
                    return String(max(1, min(n, Int(ceil(t * Double(n))))))
                }
                table.data[j].append(bin)
            }
            try table.validate()
            return try finish(2)
        default: return nil
        }
    }

    private static func aggregate(_ function: String, _ values: [Double]) throws -> String? {
        if function == "count" { return String(values.count) }
        guard !values.isEmpty else { return nil }
        let result: Double
        switch function {
        case "sum": result = values.reduce(0, +)
        case "min": result = values.min() ?? 0
        case "max": result = values.max() ?? 0
        case "mean": result = values.reduce(0, +) / Double(values.count)
        case "std", "var":
            if values.count < 2 { return nil }
            let mean = values.reduce(0, +) / Double(values.count)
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

    func correlations() throws -> DataFrame {
        let indices = numericColumns
        guard !indices.isEmpty else { throw OperationError.invalidValue("No numeric columns") }
        let names = indices.map { columns[$0] }
        var rows = [[String?]]()
        for i in indices {
            var row: [String?] = [columns[i]]
            for j in indices {
                var a: [Double] = [], b: [Double] = []
                for r in data {
                    if let x = r[i].flatMap(Double.init), let y = r[j].flatMap(Double.init) {
                        a.append(x); b.append(y)
                    }
                }
                let result = try? ExtendedStatistics.evaluate("correlation", [Double(a.count)] + a + b)
                row.append(result?.description)
            }
            rows.append(row)
        }
        return DataFrame(columns: ["Column"] + names, data: rows)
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
