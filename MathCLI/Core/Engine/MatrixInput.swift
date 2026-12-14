import Foundation

/// Accept JSON matrices and the CLI's dimension-prefixed row-major arguments.
enum MatrixInput {
    static let limit = 256

    static func parse(_ value: Any) throws -> [[Double]] {
        let rows: [[Double]]
        if let matrix = value as? [[Double]] {
            rows = matrix
        } else if let string = value as? String,
                  let matrix = try? JSONDecoder().decode([[Double]].self, from: Data(string.utf8)) {
            rows = matrix
        } else { throw OperationError.invalidValue("Use nested rows, such as [[1,2],[3,4]]") }
        guard let width = rows.first?.count, width > 0, rows.count <= limit, width <= limit,
              rows.allSatisfy({ $0.count == width && $0.allSatisfy(\.isFinite) })
        else { throw OperationError.matrixDimensionMismatch }
        return rows
    }

    private static func size(_ text: String) throws -> Int {
        let n = try Calculation.integer(text, "matrix dimension")
        guard (1...limit).contains(n) else { throw OperationError.invalidValue("Use 1 to \(limit) rows and columns") }
        return n
    }

    private static func read(_ tokens: inout ArraySlice<String>, square: Bool = false,
                             dimensions: (Int, Int)? = nil) throws -> [[Double]] {
        guard let first = tokens.first else { throw OperationError.matrixDimensionMismatch }
        if first.hasPrefix("[") {
            tokens.removeFirst()
            return try parse(first)
        }
        let rows: Int, columns: Int
        if let dimensions {
            (rows, columns) = dimensions
        } else {
            rows = try size(tokens.removeFirst())
            if square { columns = rows }
            else {
                guard !tokens.isEmpty else { throw OperationError.matrixDimensionMismatch }
                columns = try size(tokens.removeFirst())
            }
        }
        guard tokens.count >= rows * columns else { throw OperationError.matrixDimensionMismatch }
        var matrix = [[Double]]()
        for _ in 0..<rows {
            matrix.append(try tokens.prefix(columns).map { try Calculation.number($0) })
            tokens.removeFirst(columns)
        }
        return matrix
    }

    private static let constructors = ["identity", "zeros", "ones", "diagonal"]

    /// Keep dimension prefixes and the second operand of madd identical in
    /// calculations and exports. The formatter also needs the original
    /// spellings, including any trailing zeroes lost on conversion to Double.
    private static func operands<T>(_ name: String, _ args: [String],
                                    transform: ([[Double]], ArraySlice<String>) -> T) throws -> [T] {
        var tokens = args[...]
        let square = ["det", "inverse", "trace", "eigenvectors", "eigenvalues"].contains(name)
        let a = try read(&tokens, square: square)
        var input = [transform(a, args[..<tokens.startIndex])]
        if ["matrix_multiply", "mmul", "madd"].contains(name) {
            let start = tokens.startIndex
            let b = try read(&tokens, dimensions: name == "madd" ? (a.count, a[0].count) : nil)
            input.append(transform(b, args[start..<tokens.startIndex]))
        }
        guard tokens.isEmpty else { throw OperationError.matrixDimensionMismatch }
        return input
    }

    static func forDisplay(_ name: String, _ args: [String]) throws -> [String] {
        if constructors.contains(name) { return args }
        // A saved expression may refer to named matrices. Never substitute
        // their current contents or try to read a variable as a row count.
        let count = ["matrix_multiply", "mmul", "madd"].contains(name) ? 2 : 1
        if args.count == count, args.allSatisfy({ token in
            token.hasPrefix("[") || token.hasPrefix("$") || CommandText.valid(token) || token == "ans"
        }) { return args }
        return try operands(name, args) { matrix, tokens in
            if let first = tokens.first, first.hasPrefix("[") { return first }
            let width = matrix[0].count
            var source = tokens.suffix(matrix.count * width)
            let rows = matrix.map { _ in
                defer { source.removeFirst(width) }
                return "[" + source.prefix(width).joined(separator: ",") + "]"
            }
            return "[" + rows.joined(separator: ",") + "]"
        }
    }

    static func invoke(_ op: CalculatorOperation, _ args: [String]) throws -> OperationResult {
        if constructors.contains(op.name) {
            if op.name == "diagonal", args.count == 1, let list = args.first, list.hasPrefix("[") {
                return try op.execute(args: DiagonalOperation.parseDoubleArray(list, argumentName: "diagonal"))
            }
            return try op.execute(args: args)
        }
        let input = try operands(op.name, args) { matrix, _ in matrix }
        return try op.execute(args: input)
    }
}
