import Foundation
import Accelerate

private func determinantUsingElimination(_ matrix: [[Double]]) throws -> Double {
    var m = matrix
    let n = m.count
    var determinant = 1.0

    for i in 0..<n {
        var pivotRow = i
        for row in (i + 1)..<n {
            if abs(m[row][i]) > abs(m[pivotRow][i]) {
                pivotRow = row
            }
        }

        guard m[pivotRow][i] != 0 else {
            return 0
        }

        if pivotRow != i {
            m.swapAt(i, pivotRow)
            determinant *= -1
        }

        let pivot = m[i][i]
        determinant *= pivot

        for row in (i + 1)..<n {
            let factor = m[row][i] / pivot
            for col in i..<n {
                m[row][col] -= factor * m[i][col]
            }
        }
    }

    return determinant
}

private func inverseUsingGaussJordan(_ matrix: [[Double]]) throws -> [[Double]] {
    let n = matrix.count
    var augmented = Array(repeating: Array(repeating: 0.0, count: 2 * n), count: n)

    for row in 0..<n {
        for col in 0..<n {
            augmented[row][col] = matrix[row][col]
        }
        augmented[row][n + row] = 1.0
    }

    for pivotIndex in 0..<n {
        var pivotRow = pivotIndex
        for row in pivotIndex..<n {
            if abs(augmented[row][pivotIndex]) > abs(augmented[pivotRow][pivotIndex]) {
                pivotRow = row
            }
        }

        guard augmented[pivotRow][pivotIndex] != 0 else {
            throw OperationError.singularMatrix
        }

        if pivotRow != pivotIndex {
            augmented.swapAt(pivotIndex, pivotRow)
        }

        let pivot = augmented[pivotIndex][pivotIndex]
        for col in 0..<(2 * n) {
            augmented[pivotIndex][col] /= pivot
        }

        for row in 0..<n where row != pivotIndex {
            let factor = augmented[row][pivotIndex]
            for col in 0..<(2 * n) {
                augmented[row][col] -= factor * augmented[pivotIndex][col]
            }
        }
    }

    return augmented.map { row in
        Array(row[n..<(2 * n)])
    }
}

// MARK: - Determinant

struct DetOperation: MathOperation {
    static var name = "det"
    static var arguments = ["matrix"]
    static var help = "Calculate matrix determinant: det matrix"
    static var category = OperationCategory.matrix

    static func execute(args: [Any]) throws -> OperationResult {
        let matrix = try MatrixInput.parse(args[0])

        let rows = matrix.count
        let cols = matrix[0].count

        guard rows == cols else {
            throw OperationError.invalidValue("Determinant requires square matrix")
        }

        return .number(try determinantUsingElimination(matrix))
    }
}

// MARK: - Transpose

struct TransposeOperation: MathOperation {
    static var name = "transpose"
    static var arguments = ["matrix"]
    static var help = "Transpose matrix: transpose matrix"
    static var category = OperationCategory.matrix

    static func execute(args: [Any]) throws -> OperationResult {
        let matrix = try MatrixInput.parse(args[0])

        let rows = matrix.count
        let cols = matrix[0].count

        var transposed = Array(repeating: Array(repeating: 0.0, count: rows), count: cols)

        for i in 0..<rows {
            for j in 0..<cols {
                transposed[j][i] = matrix[i][j]
            }
        }

        return .matrix(transposed)
    }
}

/// LAPACK expects columns in contiguous memory. Requesting right eigenvectors
/// gives the same column convention as NumPy, including nonsymmetric matrices.
private func eigenSystem(_ arg: Any, vectors: Bool) throws -> OperationResult {
    let matrix = try MatrixInput.parse(arg)
    let size = matrix.count
    guard matrix[0].count == size else { throw OperationError.matrixDimensionMismatch }
    var a = (0..<size).flatMap { column in matrix.map { $0[column] } }
    var re = [Double](repeating: 0, count: size)
    var im = re
    var left = [0.0]
    var right = [Double](repeating: 0, count: vectors ? size * size : 1)
    var n = Int32(size), lda = n, ldvl: Int32 = 1, ldvr = vectors ? n : 1
    var lwork = 8 * n
    var work = [Double](repeating: 0, count: Int(lwork))
    var info: Int32 = 0
    var no: Int8 = 78
    var mode: Int8 = vectors ? 86 : 78
    dgeev_(&no, &mode, &n, &a, &lda, &re, &im, &left, &ldvl, &right, &ldvr, &work, &lwork, &info)
    guard info == 0 else { throw OperationError.executionError("The eigensolver did not converge") }
    guard im.allSatisfy({ $0 == 0 }) else {
        throw OperationError.invalidValue("This matrix has complex eigenvalues. Use a real eigensystem.")
    }
    guard vectors else { return .array(re) }
    var rows = matrix
    for row in 0..<size {
        for col in 0..<size { rows[row][col] = right[col * size + row] }
    }
    return .matrix(rows)
}

struct EigenvaluesOperation: MathOperation {
    static var name = "eigenvalues"
    static var arguments = ["matrix"]
    static var help = "Find the real eigenvalues of a square matrix"
    static var category = OperationCategory.matrix
    static func execute(args: [Any]) throws -> OperationResult { try eigenSystem(args[0], vectors: false) }
}

struct EigenvectorsOperation: MathOperation {
    static var name = "eigenvectors"
    static var arguments = ["matrix"]
    static var help = "Find real eigenvectors in columns, ordered like eigenvalues"
    static var category = OperationCategory.matrix
    static func execute(args: [Any]) throws -> OperationResult { try eigenSystem(args[0], vectors: true) }
}

// MARK: - Trace

struct TraceOperation: MathOperation {
    static var name = "trace"
    static var arguments = ["matrix"]
    static var help = "Calculate matrix trace (sum of diagonal): trace matrix"
    static var category = OperationCategory.matrix

    static func execute(args: [Any]) throws -> OperationResult {
        let matrix = try MatrixInput.parse(args[0])

        let n = min(matrix.count, matrix[0].count)
        var trace: Double = 0

        for i in 0..<n {
            trace += matrix[i][i]
        }

        return .number(trace)
    }
}

// MARK: - Rank (simplified)

struct RankOperation: MathOperation {
    static var name = "rank"
    static var arguments = ["matrix"]
    static var help = "Calculate matrix rank: rank matrix"
    static var category = OperationCategory.matrix

    static func execute(args: [Any]) throws -> OperationResult {
        let matrix = try MatrixInput.parse(args[0])

        // Simplified rank calculation using row reduction
        var m = matrix
        let rows = m.count
        let cols = m[0].count
        var rank = 0

        let scale = matrix.flatMap { $0 }.map(abs).max() ?? 0
        let tolerance = scale * Double(max(rows, cols)) * Double.ulpOfOne
        for col in 0..<cols where rank < rows {
            var pivot = rank
            for row in (rank + 1)..<rows where abs(m[row][col]) > abs(m[pivot][col]) {
                pivot = row
            }
            guard abs(m[pivot][col]) > tolerance else { continue }
            m.swapAt(rank, pivot)
            for row in (rank + 1)..<rows {
                let factor = m[row][col] / m[rank][col]
                for c in col..<cols { m[row][c] -= factor * m[rank][c] }
            }
            rank += 1
        }
        return .integer(rank)
    }
}

// MARK: - Inverse

struct InverseOperation: MathOperation {
    static var name = "inverse"
    static var arguments = ["matrix"]
    static var help = "Calculate matrix inverse: inverse matrix"
    static var category = OperationCategory.matrix

    static func execute(args: [Any]) throws -> OperationResult {
        let matrix = try MatrixInput.parse(args[0])

        let n = matrix.count
        guard n == matrix[0].count else {
            throw OperationError.invalidValue("Inverse requires square matrix")
        }

        return .matrix(try inverseUsingGaussJordan(matrix))
    }
}

// MARK: - Matrix Multiply

struct MatrixMultiplyOperation: MathOperation {
    static var name = "matrix_multiply"
    static var arguments = ["matrix1", "matrix2"]
    static var help = "Multiply matrices: matrix_multiply matrix1 matrix2"
    static var category = OperationCategory.matrix

    static func execute(args: [Any]) throws -> OperationResult {
        let matrix1 = try MatrixInput.parse(args[0])
        let matrix2 = try MatrixInput.parse(args[1])

        let m = matrix1.count
        let n = matrix1[0].count
        let p = matrix2[0].count

        guard n == matrix2.count else {
            throw OperationError.matrixDimensionMismatch
        }

        var result = Array(repeating: Array(repeating: 0.0, count: p), count: m)

        for i in 0..<m {
            for j in 0..<p {
                for k in 0..<n {
                    result[i][j] += matrix1[i][k] * matrix2[k][j]
                }
            }
        }

        return .matrix(result)
    }
}

// MARK: - Identity Matrix

struct IdentityOperation: MathOperation {
    static var name = "identity"
    static var arguments = ["n"]
    static var help = "Create identity matrix: identity n"
    static var category = OperationCategory.matrix

    static func execute(args: [Any]) throws -> OperationResult {
        let n = try parseInt(args[0], argumentName: "n")

        guard n > 0, n <= MatrixInput.limit else {
            throw OperationError.invalidValue("Matrix size must be positive")
        }

        var matrix = Array(repeating: Array(repeating: 0.0, count: n), count: n)

        for i in 0..<n {
            matrix[i][i] = 1.0
        }

        return .matrix(matrix)
    }
}

// MARK: - Zeros Matrix

struct ZerosOperation: MathOperation {
    static var name = "zeros"
    static var arguments = ["rows", "cols"]
    static var help = "Create zero matrix: zeros rows cols"
    static var category = OperationCategory.matrix

    static func execute(args: [Any]) throws -> OperationResult {
        let rows = try parseInt(args[0], argumentName: "rows")
        let cols = try parseInt(args[1], argumentName: "cols")

        guard (1...MatrixInput.limit).contains(rows), (1...MatrixInput.limit).contains(cols) else {
            throw OperationError.invalidValue("Matrix dimensions must be positive")
        }

        let matrix = Array(repeating: Array(repeating: 0.0, count: cols), count: rows)
        return .matrix(matrix)
    }
}

// MARK: - Ones Matrix

struct OnesOperation: MathOperation {
    static var name = "ones"
    static var arguments = ["rows", "cols"]
    static var help = "Create matrix of ones: ones rows cols"
    static var category = OperationCategory.matrix

    static func execute(args: [Any]) throws -> OperationResult {
        let rows = try parseInt(args[0], argumentName: "rows")
        let cols = try parseInt(args[1], argumentName: "cols")

        guard (1...MatrixInput.limit).contains(rows), (1...MatrixInput.limit).contains(cols) else {
            throw OperationError.invalidValue("Matrix dimensions must be positive")
        }

        let matrix = Array(repeating: Array(repeating: 1.0, count: cols), count: rows)
        return .matrix(matrix)
    }
}

// MARK: - Diagonal Matrix

struct DiagonalOperation: MathOperation {
    static var name = "diagonal"
    static var arguments = ["values..."]
    static var help = "Create diagonal matrix: diagonal value1 value2 ..."
    static var category = OperationCategory.matrix
    static var isVariadic = true

    static func execute(args: [Any]) throws -> OperationResult {
        var values: [Double] = []

        for arg in args {
            let value = try parseDouble(arg, argumentName: "value")
            values.append(value)
        }

        guard !values.isEmpty else {
            throw OperationError.invalidValue("Diagonal requires at least one value")
        }

        let n = values.count
        guard n <= MatrixInput.limit else { throw OperationError.invalidValue("Too many diagonal values") }
        var matrix = Array(repeating: Array(repeating: 0.0, count: n), count: n)

        for i in 0..<n {
            matrix[i][i] = values[i]
        }

        return .matrix(matrix)
    }
}
