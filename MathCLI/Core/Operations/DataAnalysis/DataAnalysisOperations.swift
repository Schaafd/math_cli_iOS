//
//  DataAnalysisOperations.swift
//  MathCLI
//
//  Inline operations. The same commands accept tables via TableLibrary.
//

import Foundation

// MARK: - Load Data

struct LoadDataOperation: MathOperation {
    static var name = "load_data"
    static var arguments = ["filepath"]
    static var help = "Inspect a CSV file and report row/column counts: load_data filepath"
    static var category = OperationCategory.dataAnalysis

    static func execute(args: [Any]) throws -> OperationResult {
        let parameters = args.map { String(describing: $0) }
        guard let result = try TableLibrary.shared.execute(name, parameters) else {
            throw OperationError.invalidValue("Choose a CSV or JSON file")
        }
        return result
    }
}

// MARK: - Describe Data

struct DescribeDataOperation: MathOperation {
    static var name = "describe_data"
    static var arguments = ["values..."]
    static var help = "Statistical summary of data: describe_data val1 val2 val3 ..."
    static var category = OperationCategory.dataAnalysis
    static var isVariadic = true

    static func execute(args: [Any]) throws -> OperationResult {
        var values: [Double] = []
        for arg in args {
            values.append(try parseDouble(arg, argumentName: "value"))
        }

        guard !values.isEmpty else {
            throw OperationError.invalidValue("No data provided")
        }

        let count = values.count
        let mean = SampleSum.mean(values)
        let sorted = values.sorted()
        let min = sorted.first!
        let max = sorted.last!

        let q1 = try ExtendedStatistics.percentile(25, sorted: sorted)
        let median = try ExtendedStatistics.percentile(50, sorted: sorted)
        let q3 = try ExtendedStatistics.percentile(75, sorted: sorted)

        let variance = values.map { pow($0 - mean, 2) }.reduce(0, +) / Double(count)
        let stdDev = sqrt(variance)

        let summary = """
        Count: \(count)
        Mean: \(mean)
        Std Dev: \(stdDev)
        Min: \(min)
        25%: \(q1)
        50% (Median): \(median)
        75%: \(q3)
        Max: \(max)
        """

        return .string(summary)
    }
}

// MARK: - Correlation Matrix

struct CorrelationMatrixOperation: MathOperation {
    static var name = "correlation_matrix"
    static var arguments = ["array1", "array2"]
    static var help = "Correlation between two arrays: correlation_matrix arr1 arr2"
    static var category = OperationCategory.dataAnalysis

    static func execute(args: [Any]) throws -> OperationResult {
        let arr1 = try parseDoubleArray(args[0], argumentName: "array1")
        let arr2 = try parseDoubleArray(args[1], argumentName: "array2")

        guard arr1.count == arr2.count else {
            throw OperationError.invalidValue("Arrays must have same length")
        }
        guard arr1.count >= 2 else {
            throw OperationError.invalidValue("Correlation requires at least 2 values")
        }

        let n = Double(arr1.count)
        let mean1 = arr1.reduce(0, +) / n
        let mean2 = arr2.reduce(0, +) / n

        var covariance: Double = 0
        var variance1: Double = 0
        var variance2: Double = 0

        for i in 0..<arr1.count {
            let diff1 = arr1[i] - mean1
            let diff2 = arr2[i] - mean2
            covariance += diff1 * diff2
            variance1 += diff1 * diff1
            variance2 += diff2 * diff2
        }

        let denominator = sqrt(variance1 * variance2)
        guard denominator > 0 else {
            throw OperationError.invalidValue("Correlation requires non-constant arrays")
        }

        let correlation = covariance / denominator
        return .number(correlation)
    }
}

// MARK: - Group By

struct GroupByOperation: MathOperation {
    static var name = "groupby"
    static var arguments = ["values...", "groups..."]
    static var help = "Sum a v1 value array: groupby val1 val2 ..."
    static var category = OperationCategory.dataAnalysis
    static var isVariadic = true

    static func execute(args: [Any]) throws -> OperationResult {
        var values: [Double] = []
        for arg in args {
            values.append(try parseDouble(arg, argumentName: "value"))
        }

        guard !values.isEmpty else {
            throw OperationError.invalidValue("No data provided")
        }

        return .number(values.reduce(0, +))
    }
}

// MARK: - Detect Outliers

struct DetectOutliersOperation: MathOperation {
    static var name = "detect_outliers"
    static var arguments = ["values..."]
    static var help = "Detect outliers using IQR method: detect_outliers val1 val2 val3 ..."
    static var category = OperationCategory.dataAnalysis
    static var isVariadic = true

    static func execute(args: [Any]) throws -> OperationResult {
        var values: [Double] = []
        for arg in args {
            values.append(try parseDouble(arg, argumentName: "value"))
        }

        guard values.count >= 4 else {
            throw OperationError.invalidValue("Need at least 4 values")
        }

        let sorted = values.sorted()
        let q1 = try ExtendedStatistics.percentile(25, sorted: sorted)
        let q3 = try ExtendedStatistics.percentile(75, sorted: sorted)
        let iqr = q3 - q1

        let lowerBound = q1 - 1.5 * iqr
        let upperBound = q3 + 1.5 * iqr

        let outliers = values.filter { $0 < lowerBound || $0 > upperBound }

        return .array(outliers)
    }
}

private extension Calculation {
    /// TableLibrary resolves loaded dataset names before inline operations.
    /// A first word here is an unknown table unless it is an inline marker.
    static func requireInlineData(_ args: [Any]) throws {
        guard let first = args.first else { throw OperationError.invalidValue("Supply a dataset or at least one sample") }
        guard null(first) || (try? number(first)) != nil || ["true", "false"].contains(String(describing: first).lowercased()) else {
            throw OperationError.invalidValue("Load the dataset before using this command")
        }
    }
}

// MARK: - Missing Values

struct MissingValuesOperation: MathOperation {
    static var name = "missing_values"
    static var arguments = ["values..."]
    static var help = "Count null values: missing_values val1 val2 val3 ..."
    static var category = OperationCategory.dataAnalysis
    static var isVariadic = true

    static func execute(args: [Any]) throws -> OperationResult {
        try Calculation.requireInlineData(args)
        let missing = args.lazy.filter(Calculation.null).count
        return .integer(missing)
    }
}

// MARK: - Pivot Table

struct PivotTableOperation: MathOperation {
    static var name = "pivot_table"
    static var arguments = ["values..."]
    static var help = "Summarize a v1 value array as a pivot total: pivot_table val1 val2 val3 ..."
    static var category = OperationCategory.dataAnalysis
    static var isVariadic = true

    static func execute(args: [Any]) throws -> OperationResult {
        var values: [Double] = []
        for arg in args {
            values.append(try parseDouble(arg, argumentName: "value"))
        }

        guard !values.isEmpty else {
            throw OperationError.invalidValue("No data provided")
        }

        return .number(values.reduce(0, +))
    }
}

// MARK: - Rolling Mean

struct RollingMeanOperation: MathOperation {
    static var name = "rolling_mean"
    static var arguments = ["window_size", "values..."]
    static var help = "Calculate rolling mean: rolling_mean window val1 val2 val3 ..."
    static var category = OperationCategory.dataAnalysis
    static var isVariadic = true

    static func execute(args: [Any]) throws -> OperationResult {
        guard args.count >= 2 else {
            throw OperationError.invalidArgumentCount(expected: 2, got: args.count)
        }

        let window = try parseInt(args[0], argumentName: "window_size")
        var values: [Double] = []

        for i in 1..<args.count {
            values.append(try parseDouble(args[i], argumentName: "value"))
        }

        guard window > 0 && window <= values.count else {
            throw OperationError.invalidValue("Invalid window size")
        }

        let scale = SampleSum.scale(for: values, count: window)
        var sum = SampleSum()
        var means: [Double] = []
        means.reserveCapacity(values.count - window + 1)
        for (i, value) in values.enumerated() {
            if i >= window { sum.add(-values[i - window] / scale) }
            sum.add(value / scale)
            if i >= window - 1 { means.append(sum.total / Double(window) * scale) }
        }
        return .array(means)
    }
}

// MARK: - Time Series Analysis (Simplified)

struct TimeSeriesAnalysisOperation: MathOperation {
    static var name = "time_series_analysis"
    static var arguments = ["values..."]
    static var help = "Time series trend: time_series_analysis val1 val2 val3 ..."
    static var category = OperationCategory.dataAnalysis
    static var isVariadic = true

    static func execute(args: [Any]) throws -> OperationResult {
        var values: [Double] = []
        for arg in args {
            values.append(try parseDouble(arg, argumentName: "value"))
        }

        guard values.count >= 2 else {
            throw OperationError.invalidValue("Need at least 2 values")
        }

        // Calculate linear trend
        let center = Double(values.count - 1) / 2
        let mean = SampleSum.mean(values)
        var cross = SampleSum()
        var squares = SampleSum()
        for (i, y) in values.enumerated() {
            let x = Double(i) - center
            cross.add(x * (y - mean))
            squares.add(x * x)
        }
        let slope = cross.total / squares.total
        let intercept = mean - slope * center
        guard slope.isFinite, intercept.isFinite else {
            throw OperationError.invalidValue("Trend exceeds the supported numeric range")
        }
        let sign = intercept < 0 ? "-" : "+"
        return .string("Trend: y = \(slope)x \(sign) \(abs(intercept))")
    }
}

// MARK: - Data Info

struct DataInfoOperation: MathOperation {
    static var name = "data_info"
    static var arguments = ["values..."]
    static var help = "Data information summary: data_info val1 val2 val3 ..."
    static var category = OperationCategory.dataAnalysis
    static var isVariadic = true

    static func execute(args: [Any]) throws -> OperationResult {
        try Calculation.requireInlineData(args)
        let count = args.count
        var numericCount = 0

        for arg in args {
            if let _ = try? parseDouble(arg, argumentName: "value") {
                numericCount += 1
            }
        }

        return .string("Total: \(count), Numeric: \(numericCount), Non-numeric: \(count - numericCount)")
    }
}

// MARK: - Save Data

struct SaveDataOperation: MathOperation {
    static var name = "save_data"
    static var arguments = ["filepath", "values..."]
    static var help = "Save data to CSV: save_data filepath val1 val2 val3 ..."
    static var category = OperationCategory.dataAnalysis
    static var isVariadic = true

    static func execute(args: [Any]) throws -> OperationResult {
        guard args.count >= 2 else {
            throw OperationError.invalidArgumentCount(expected: 2, got: args.count)
        }

        let filepath = args[0] as? String ?? String(describing: args[0])
        var values: [String] = []

        for i in 1..<args.count {
            values.append(String(describing: args[i]))
        }

        let csv = values.joined(separator: ",")
        try csv.write(to: WorkspaceFiles.resolve(filepath), atomically: true, encoding: .utf8)

        return .string("Data saved to \(filepath)")
    }
}

// MARK: - Unique Values

struct UniqueValuesOperation: MathOperation {
    static var name = "unique_values"
    static var arguments = ["values..."]
    static var help = "Get unique values: unique_values val1 val2 val3 ..."
    static var category = OperationCategory.dataAnalysis
    static var isVariadic = true

    static func execute(args: [Any]) throws -> OperationResult {
        var values: [Double] = []
        for arg in args {
            values.append(try parseDouble(arg, argumentName: "value"))
        }

        let unique = Array(Set(values)).sorted()
        return .array(unique)
    }
}
