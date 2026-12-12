import Foundation

/// FastTwoSum keeps the low-order error of each addition. Tracking the
/// non-overlapping components lets a moving window remove an old sample
/// without losing the much smaller samples that were added after it.
struct SampleSum {
    private var parts: [Double] = []
    var total: Double { parts.reduce(0, +) }

    mutating func add(_ sample: Double) {
        var high = sample
        var used = 0
        for index in parts.indices {
            var low = parts[index]
            if abs(high) < abs(low) { swap(&high, &low) }
            let combined = high + low
            let residual = low - (combined - high)
            if residual != 0 {
                parts[used] = residual
                used += 1
            }
            high = combined
        }
        parts.removeLast(parts.count - used)
        if high != 0 { parts.append(high) }
    }

    static func sum(_ values: [Double]) -> Double {
        var accumulator = Self()
        for x in values { accumulator.add(x) }
        return accumulator.total
    }

    /// Scale by a power of two only if the sum could overflow before the
    /// division. Ordinary inputs keep their full precision, including zeros.
    static func scale(for values: [Double], count: Int) -> Double {
        let threshold = Double.greatestFiniteMagnitude / Double(count + 1)
        guard values.contains(where: { abs($0) > threshold }) else { return 1 }
        return Double(sign: .plus, exponent: Int.bitWidth - count.leadingZeroBitCount, significand: 1)
    }

    static func mean(_ values: [Double]) -> Double {
        let scale = scale(for: values, count: values.count)
        var accumulator = Self()
        for x in values { accumulator.add(x / scale) }
        return accumulator.total / Double(values.count) * scale
    }
}

enum ExtendedStatistics {
    static func register(in registry: OperationRegistry) {
        for name in ["percentile", "quartiles", "iqr", "skewness", "kurtosis", "zscore", "ttest",
                     "correlation", "covariance", "linear_regression"] {
            registry.register(name, ["values..."], .statistics, variadic: true) { args in
                let values = try args.map { try Calculation.number($0) }
                return try evaluate(name, values)
            }
        }
        for name in ["normal_pdf", "normal_cdf"] {
            registry.register(name, ["x", "mean", "std"], .statistics) { args in
                let values = try args.map { try Calculation.number($0) }
                let sd = values[2]
                guard sd > 0 else { throw OperationError.invalidValue("Standard deviation must be positive") }
                let z = (values[0] - values[1]) / sd
                if name == "normal_cdf" { return .number(0.5 * erfc(-z / sqrt(2))) }
                return .number(exp(-0.5 * z * z) / (sd * sqrt(2 * Double.pi)))
            }
        }
    }

    static func percentile(_ p: Double, sorted: [Double]) throws -> Double {
        guard (0...100).contains(p), !sorted.isEmpty else {
            throw OperationError.invalidValue("Supply a percentile from 0 to 100 and at least one value")
        }
        let position = p / 100 * Double(sorted.count - 1)
        let lo = Int(position), hi = min(lo + 1, sorted.count - 1)
        let weight = position - Double(lo)
        let range = sorted[hi] - sorted[lo]
        if range.isFinite { return sorted[lo] + range * weight }
        return sorted[lo] * (1 - weight) + sorted[hi] * weight
    }

    static func evaluate(_ name: String, _ values: [Double]) throws -> OperationResult {
        guard let first = values.first else { throw OperationError.invalidValue("Enter a data series") }
        switch name {
        case "percentile":
            return .number(try percentile(first, sorted: values.dropFirst().sorted()))
        case "quartiles", "iqr":
            guard values.count >= 4 else { throw OperationError.invalidValue("Use at least four values") }
            let sorted = values.sorted()
            let q = try [25.0, 50, 75].map { try percentile($0, sorted: sorted) }
            return name == "iqr" ? .number(q[2] - q[0]) : .array(q)
        case "skewness", "kurtosis":
            let order = name == "skewness" ? 3 : 4
            guard values.count >= order else { throw OperationError.invalidValue("Use at least \(order) values") }
            let n = Double(values.count), mean = values.reduce(0, +) / Double(values.count)
            let deviation = sqrt(values.reduce(0) { $0 + pow($1 - mean, 2) } / n)
            guard deviation > 0 else { throw OperationError.invalidValue("Values must vary") }
            let moment = values.reduce(0.0) { $0 + pow(($1 - mean) / deviation, Double(order)) } / n
            return .number(moment - (order == 4 ? 3.0 : 0))
        case "zscore", "ttest":
            let sample = values.dropFirst()
            let n = Double(sample.count)
            guard n >= 2 else { throw OperationError.invalidValue("Supply a reference value and two or more measurements") }
            let mean = sample.reduce(0, +) / n
            let sd = sqrt(sample.reduce(0) { $0 + pow($1 - mean, 2) } / (n - 1))
            guard sd > 0 else { throw OperationError.invalidValue("The sample must vary") }
            let z = (first - mean) / sd
            if name == "zscore" { return .number(z) }
            let t = -z * sqrt(n)
            return .array([t, try probability(t: t, degrees: n - 1)])
        default:
            guard let count = Int(exactly: first), count >= 2, count <= (values.count - 1) / 2,
                  values.count == count * 2 + 1 else {
                throw OperationError.invalidValue("Start with the number of pairs, followed by all x and all y values")
            }
            let x = values.dropFirst().prefix(count), y = values.suffix(count), n = Double(count)
            let mx = x.reduce(0, +) / n, my = y.reduce(0, +) / n
            var xx = 0.0, yy = 0.0, xy = 0.0
            for (a, b) in zip(x, y) {
                xx += (a - mx) * (a - mx)
                yy += (b - my) * (b - my)
                xy += (a - mx) * (b - my)
            }
            if name == "covariance" { return .number(xy / (n - 1)) }
            guard xx > 0 && yy > 0 else { throw OperationError.invalidValue("Both series must vary") }
            let r = max(-1, min(1, xy / sqrt(xx * yy)))
            if name == "correlation" { return .number(r) }
            let slope = xy / xx, intercept = my - slope * mx
            if count == 2 { return .array([slope, intercept, r, 0, 0]) }
            let degrees = n - 2
            let t = r * sqrt(degrees / ((1 - r + 1e-20) * (1 + r + 1e-20)))
            let error = sqrt(max(0, (1 - r * r) * yy / xx / degrees))
            return .array([slope, intercept, r, try probability(t: t, degrees: degrees), error])
        }
    }

    // Two-tailed Student probability I_x(df/2, 1/2). Evaluate the continued
    // fraction on its fast-converging side using the beta reflection identity.
    private static func probability(t: Double, degrees: Double) throws -> Double {
        let x = degrees / (degrees + t * t)
        if x == 0 || x == 1 { return x }
        let a = degrees / 2, b = 0.5
        let factor = exp(lgamma(a + b) - lgamma(a) - lgamma(b) + a * log(x) + b * log1p(-x))
        if x < (a + 1) / (a + b + 2) { return try factor * fraction(x, a, b) / a }
        return try 1 - factor * fraction(1 - x, b, a) / b
    }

    private static func fraction(_ x: Double, _ a: Double, _ b: Double) throws -> Double {
        func nonzero(_ value: Double) -> Double { abs(value) < 1e-280 ? 1e-280 : value }
        var c = 1.0
        var d = 1 / nonzero(1 - (a + b) * x / (a + 1))
        var h = d
        for i in 1...256 {
            let m = Double(i), j = 2 * m
            let even = m * (b - m) * x / ((a + j - 1) * (a + j))
            let odd = -(a + m) * (a + b + m) * x / ((a + j) * (a + j + 1))
            var change = 1.0
            for coefficient in [even, odd] {
                d = 1 / nonzero(1 + coefficient * d)
                c = nonzero(1 + coefficient / c)
                change = d * c
                h *= change
            }
            if abs(change - 1) < 1e-14 { return h }
        }
        throw OperationError.executionError("The probability did not converge")
    }
}
