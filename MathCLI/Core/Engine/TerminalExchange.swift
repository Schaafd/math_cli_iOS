import Foundation

/// Wire format used by the Python CLI's export_session command and named
/// session files. This layer has no SwiftData, UIKit or StoreKit dependency.
struct TerminalDocument {
    struct Line {
        var command: String
        var value: OperationResult
        var timestamp: Date
        var bookmarked = false
        var bookmarkName: String?
    }

    var name: String
    var values: [String: OperationResult]
    var definitions: [String: UserFunction]
    var history: [Line]?
    static let limit = 32 * 1024 * 1024
    private static let type = "__math_cli_type__"
    private typealias Object = [String: Any]

    static func current() -> Self {
        var functions: [String: UserFunction] = [:]
        for fn in FunctionRegistry.shared.getAllFunctions() { functions[fn.name] = fn }
        return Self(name: "Math Zen", values: VariableStore.shared.getAllVariables(), definitions: functions)
    }

    private static func checked(_ data: Data) throws -> Any {
        guard data.count <= limit else { throw OperationError.importError("Choose a JSON file under 32 MB") }
        let result = try JSONSerialization.jsonObject(with: data)
        var nodes = 0
        func walk(_ value: Any, _ level: Int) throws {
            nodes += 1
            guard level <= 32, nodes <= 1_000_000 else { throw OperationError.importError("JSON is too large or deeply nested") }
            if let dict = value as? Object {
                for element in dict.values { try walk(element, level + 1) }
            } else if let array = value as? [Any] {
                for element in array { try walk(element, level + 1) }
            }
        }
        try walk(result, 0)
        return result
    }

    static func json(_ value: Any) throws -> Data {
        guard JSONSerialization.isValidJSONObject(value) else { throw OperationError.invalidValue("Choose finite, JSON-compatible values") }
        let data = try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        guard data.count <= limit else { throw OperationError.invalidValue("Export a smaller notebook or fewer values") }
        return data
    }

    private static func real(_ raw: Any?) throws -> Double {
        guard let raw, let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else {
            throw OperationError.importError("Expected a finite number")
        }
        return n.doubleValue
    }

    static func value(_ raw: Any) throws -> OperationResult {
        if let text = raw as? String { return .string(text) }
        if let n = raw as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return .boolean(n.boolValue) }
            let floating = CFNumberIsFloatType(n as CFNumber)
            if !floating {
                guard let exact = Int(n.stringValue) else { throw OperationError.importError("Integer exceeds iPhone precision") }
                return .integer(exact)
            }
            return .number(try real(n))
        }
        if let values = raw as? [Any] {
            if let numbers = try? values.map({ try real($0) }) { return .array(numbers) }
            if let rows = raw as? [[Any]], let matrix = try? rows.map({ try $0.map { try real($0) } }),
               let valid = try? MatrixInput.parse(matrix) { return .matrix(valid) }
        }
        if let dict = raw as? Object {
            if let tag = dict[type] as? String {
                switch tag {
                case "complex": return .complex(real: try real(dict["real"]), imaginary: try real(dict["imag"]))
                case "numpy.ndarray":
                    guard let data = dict["data"] else { throw OperationError.importError("Missing array data") }
                    return try value(data)
                case "numpy.scalar", "display":
                    guard let scalar = dict["value"] else { throw OperationError.importError("Missing scalar value") }
                    return try value(scalar)
                case "tuple", "set":
                    guard let list = dict["items"] as? [Any] else { throw OperationError.importError("Missing collection") }
                    return try value(list)
                case "mapping":
                    guard let pairs = dict["items"] as? [[Any]], pairs.allSatisfy({ $0.count == 2 }) else {
                        throw OperationError.importError("Invalid mapping")
                    }
                    var integers: [Int: Int] = [:]
                    for pair in pairs {
                        guard case .integer(let key) = try value(pair[0]), case .integer(let count) = try value(pair[1]) else {
                            return .report(try json(dict))
                        }
                        guard integers[key] == nil else { throw OperationError.importError("Duplicate mapping key") }
                        integers[key] = count
                    }
                    return .integerMapping(integers)
                case "pandas.DataFrame", "pandas.Series":
                    return .dataFrame(try terminalTable(dict))
                default:
                    throw OperationError.importError("Unsupported terminal value of type \(tag)")
                }
            }
            if let numbers = try? dict.mapValues({ try real($0) }) { return .dictionary(numbers) }
        }
        if raw is NSNull { return .void }
        // Mixed-type reports can still be read and re-exported without
        // pretending they are a numeric array or evaluating them as commands.
        return .report(try json(raw))
    }

    private static func terminalTable(_ fields: Object) throws -> DataFrame {
        let columns: [String], rows: [[Any]]
        if fields[type] as? String == "pandas.Series", let series = fields["data"] as? [Any] {
            columns = [fields["name"] as? String ?? "Value"]
            rows = series.map { [$0] }
        } else if fields[type] as? String == "pandas.DataFrame", let names = fields["columns"] as? [Any],
                  let contents = fields["data"] as? [[Any]] {
            columns = try names.map { try value($0).argument }
            rows = contents
        } else { throw OperationError.importError("Unrecognized table") }
        guard !columns.isEmpty, columns.count <= 64, rows.count <= 10_000, rows.count * columns.count <= 100_000,
              rows.allSatisfy({ $0.count == columns.count }) else {
            throw OperationError.importError("Table size or row length is invalid")
        }
        let index = (fields["index"] as? [Any]) ?? Array(rows.indices)
        guard rows.count == index.count else { throw OperationError.importError("Table index length is invalid") }
        let showIndex = index.enumerated().contains { ($0.element as? Int) != $0.offset }
        var indexName = "Index"
        while columns.contains(indexName) { indexName += "_" }
        let cells = try rows.enumerated().map { i, row in
            let values = try row.map { cell -> String? in
                if cell is NSNull { return nil }
                if let fields = cell as? Object, fields[type] as? String == "float" { return nil }
                return try value(cell).argument
            }
            return showIndex ? [try value(index[i]).argument] + values : values
        }
        let table = DataFrame(columns: (showIndex ? [indexName] : []) + columns, data: cells,
                              terminalSource: try json(fields))
        try table.validate()
        return table
    }

    static func object(_ result: OperationResult) throws -> Any {
        switch try result.checked() {
        case .integer(let n): return n
        case .number(let n): return n
        case .boolean(let flag): return flag
        case .string(let string): return string
        case .complex(let r, let i): return [type: "complex", "real": r, "imag": i] as Object
        case .array(let values): return values
        case .matrix(let rows):
            return [type: "numpy.ndarray", "dtype": "float64", "data": rows] as Object
        case .dictionary(let items): return items
        case .integerMapping(let items):
            let pairs = items.keys.sorted().map { [$0, items[$0] ?? 0] }
            return [type: "mapping", "items": pairs] as Object
        case .dataFrame(let frame):
            if let backup = frame.terminalSource, let fields = try checked(backup) as? Object {
                let original = try terminalTable(fields)
                if original.columns == frame.columns && original.data == frame.data { return fields }
            }
            let numeric = Set(frame.numericColumns)
            let rows = frame.data.map { row in
                row.enumerated().map { index, cell -> Any in
                    guard let cell else { return NSNull() }
                    if numeric.contains(index), let n = Double(cell), n.isFinite { return n }
                    return cell
                }
            }
            return [type: "pandas.DataFrame", "columns": frame.columns, "index": Array(frame.data.indices), "data": rows] as Object
        case .plot(let graph): return [type: "display", "value": graph.summary]
        case .report(let data): return try checked(data)
        case .void: return NSNull()
        }
    }

    private static func functions(_ raw: Any) throws -> [String: UserFunction] {
        var pairs: [(String, Object)] = []
        if let dict = raw as? [String: Object] {
            pairs = dict.map { ($0.key, $0.value) }
        } else if let rows = raw as? [Object] {
            // Original iOS exports used a list and embedded the function name.
            pairs = try rows.map { row in
                guard let name = row["name"] as? String else { throw OperationError.importError("Missing function name") }
                return (name, row)
            }
        } else { throw OperationError.importError("Expected calculator functions") }
        guard pairs.count <= 1024 else { throw OperationError.importError("Too many functions") }
        var output: [String: UserFunction] = [:]
        for (name, fields) in pairs {
            guard let body = fields["body"] as? String, let args = (fields["parameters"] ?? [String]()) as? [String],
                  output[name] == nil, OperationRegistry.shared.getOperation(name: name) == nil else {
                throw OperationError.importError("Invalid or duplicate function \(name)")
            }
            let fn = UserFunction(name: name, parameters: args, body: body,
                                  help: (fields["description"] ?? fields["help"]) as? String)
            try CommandText.validate(fn)
            output[name] = fn
        }
        return output
    }

    private static func variables(_ raw: Any, legacy: Bool = false) throws -> [String: OperationResult] {
        guard let dict = raw as? Object, dict.count <= 4096 else { throw OperationError.importError("Expected a dictionary of variables") }
        var output: [String: OperationResult] = [:]
        for (key, item) in dict {
            if legacy && key == "$" { continue }
            guard CommandText.valid(key) || key == "ans" else { throw OperationError.importError("Invalid variable name") }
            if legacy, let text = item as? String { output[key] = .legacy(text) }
            else { output[key] = try value(item).checked() }
        }
        return output
    }

    static func readVariables(_ data: Data) throws -> [String: OperationResult] { try variables(checked(data)) }
    static func readFunctions(_ data: Data) throws -> [String: UserFunction] { try functions(checked(data)) }

    static func decode(_ data: Data) throws -> Self {
        guard let root = try checked(data) as? Object else { throw OperationError.importError("Expected a calculator session") }
        let named = root["workspace"] as? Object
        let content = named ?? root
        let rows = root["history"] ?? root["commands"]
        guard content["variables"] != nil || content["functions"] != nil || rows != nil,
              root["name"] == nil || root["name"] is String else {
            throw OperationError.importError("This file contains no calculator session")
        }
        if let version = root["version"] as? String, version != "1.0" {
            throw OperationError.importError("Unsupported session version \(version)")
        }
        var vars = try variables(content["variables"] ?? Object(), legacy: content["functions"] is [Object])
        let defs = try functions(content["functions"] ?? Object())
        if let answer = content["answer"] {
            vars["ans"] = answer is NSNull ? nil : try value(answer).checked()
        }
        var history: [Line]?
        if let rows {
            guard let records = rows as? [Object], records.count <= 100_000 else {
                throw OperationError.importError("Expected a list of calculations")
            }
            let iso = ISO8601DateFormatter()
            let fractions = ISO8601DateFormatter()
            fractions.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let local = DateFormatter()
            local.locale = Locale(identifier: "en_US_POSIX")
            local.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSSSS"
            let fallback = Date().addingTimeInterval(-Double(records.count))
            var lines: [Line] = []
            for (i, entry) in records.enumerated() {
                guard let command = entry["command"] as? String, let raw = entry["result"],
                      command.utf8.count <= 65_536, entry["timestamp"] == nil || entry["timestamp"] is String else {
                    throw OperationError.importError("Invalid history row \(i + 1)")
                }
                let stamp = entry["timestamp"] as? String ?? ""
                var date = fractions.date(from: stamp) ?? iso.date(from: stamp) ?? local.date(from: stamp)
                if date == nil && stamp.count == 19 { date = local.date(from: stamp + ".000000") }
                let result: OperationResult
                if let blob = entry["ios_plot"] {
                    let graph = try JSONDecoder().decode(PlotSnapshot.self, from: json(blob))
                    result = try OperationResult.plot(graph).checked()
                } else { result = try value(raw) }
                lines.append(Line(command: command, value: result,
                                  timestamp: date ?? fallback.addingTimeInterval(Double(i)),
                                  bookmarked: entry["bookmarked"] as? Bool ?? false,
                                  bookmarkName: entry["bookmark_name"] as? String))
            }
            if root["bookmarks"] != nil && root["total_entries"] != nil { lines.reverse() }
            history = lines
            if vars["ans"] == nil, content["answer"] == nil { vars["ans"] = lines.last?.value }
        }
        return Self(name: root["name"] as? String ?? "Imported", values: vars, definitions: defs, history: history)
    }

    var functionObject: [String: Any] {
        definitions.mapValues { fn -> Object in
            var object: Object = ["parameters": fn.parameters, "body": fn.body]
            if let help = fn.help { object["description"] = help }
            return object
        }
    }

    func encoded() throws -> Data {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var result: Object = ["version": "1.0", "exported_at": iso.string(from: Date()), "name": name,
                              "variables": try values.mapValues { try Self.object($0) }, "functions": functionObject]
        if let history {
            result["history"] = try history.map { line -> Object in
                var item: Object = ["command": line.command, "result": try Self.object(line.value),
                                    "timestamp": iso.string(from: line.timestamp)]
                if line.bookmarked { item["bookmarked"] = true }
                if let title = line.bookmarkName { item["bookmark_name"] = title }
                if case .plot(let chart) = line.value {
                    item["ios_plot"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(chart))
                }
                return item
            }
        }
        return try Self.json(result)
    }
}
