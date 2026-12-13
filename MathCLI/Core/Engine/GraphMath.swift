import Foundation

nonisolated struct GraphWindow: Codable, Equatable, Sendable {
    var xMin: Double
    var xMax: Double
    var yMin: Double
    var yMax: Double

    static let initial = Self(xMin: -6, xMax: 6, yMin: -2, yMax: 2)
    var width: Double { xMax - xMin }
    var height: Double { yMax - yMin }
    var valid: Bool {
        [xMin, xMax, yMin, yMax].allSatisfy { $0.isFinite && abs($0) <= 1e12 } &&
        (1e-9...2e12).contains(width) && (1e-9...2e12).contains(height) &&
        width > max(xMin.ulp, xMax.ulp) * 4096 && height > max(yMin.ulp, yMax.ulp) * 4096
    }

    func zoom(by scale: Double, anchorX: Double = 0.5, anchorY: Double = 0.5) -> Self {
        guard scale > 0 && scale.isFinite else { return self }
        let dx = width - width / scale
        let dy = height - height / scale
        let next = Self(xMin: xMin + dx * anchorX, xMax: xMax - dx * (1 - anchorX),
                        yMin: yMin + dy * (1 - anchorY), yMax: yMax - dy * anchorY)
        return next.valid ? next : self
    }

    func shifted(x: Double, y: Double) -> Self {
        let next = Self(xMin: xMin + x, xMax: xMax + x, yMin: yMin + y, yMax: yMax + y)
        return next.valid ? next : self
    }

    /// Fit samples at equal scale when needed, so circles stay circular.
    func fit(_ points: [GraphPoint], bothAxes: Bool, aspect: Double) -> Self? {
        let ys = points.map(\.y).filter { $0.isFinite && abs($0) < 1e12 }.sorted()
        guard ys.count > 1 else { return nil }
        // A pole at a sampled x can dwarf the entire shape.
        let trim = bothAxes ? 0 : ys.count / 100
        let lo = ys[trim], hi = ys[ys.count - trim - 1]
        let midY = (hi + lo) / 2
        var halfHeight = max(hi == lo ? max(1, abs(hi) / 10) : (hi - lo) * 0.65, 1e-8)
        var left = xMin, right = xMax
        if bothAxes {
            let xs = points.map(\.x)
            guard let a = xs.min(), let b = xs.max(), aspect > 0 else { return nil }
            let midX = (a + b) / 2
            halfHeight = max(halfHeight, (b - a) * 0.63 / aspect)
            left = midX - halfHeight * aspect
            right = midX + halfHeight * aspect
        }
        let next = Self(xMin: left, xMax: right, yMin: midY - halfHeight, yMax: midY + halfHeight)
        return next.valid ? next : nil
    }

    static func ticks(from low: Double, to high: Double, target: Int) -> [Double] {
        let unit = (high - low) / Double(max(2, min(target, 32)))
        guard unit.isFinite, unit > 0 else { return [] }
        let base = pow(10, floor(log10(unit)))
        let factor = unit / base
        let step = (factor <= 1 ? 1 : factor <= 2 ? 2 : factor <= 5 ? 5 : 10) * base
        guard step > 0 && step.isFinite else { return [] }
        let first = ceil(low / step)
        return (0...40).compactMap { i in
            let val = (first + Double(i)) * step
            return val <= high && val.isFinite ? val : nil
        }
    }
}

nonisolated struct GraphPoint: Equatable, Sendable {
    var x: Double
    var y: Double
    var parameter: Double
    var segment = 0
}

nonisolated struct GraphExtremum: Sendable {
    let point: GraphPoint
    let minimum: Bool
}

nonisolated extension GraphCurve {
    func domain(_ window: GraphWindow) -> ClosedRange<Double> {
        spec.mode == .cartesian ? window.xMin...window.xMax : spec.lower...spec.upper
    }

    /// Keep undefined values and high-curvature jumps in separate paths.
    /// Testing the midpoint distinguishes a steep straight line from a pole.
    func samples(in window: GraphWindow, count: Int) -> [GraphPoint] {
        guard window.valid else { return [] }
        let range = domain(window)
        let steps = max(32, min(4096, count))
        let step = (range.upperBound - range.lowerBound) / Double(steps)
        var points = [GraphPoint]()
        points.reserveCapacity(steps + 1)
        var segment = 0
        for i in 0...steps {
            if i.isMultiple(of: 64), Task.isCancelled { return [] }
            let t = i == steps ? range.upperBound : range.lowerBound.addingProduct(Double(i), step)
            guard var p = point(t) else { segment += 1; continue }
            if let last = points.last, last.segment == segment {
                let yJump = abs(p.y - last.y) / window.height
                let xJump = abs(p.x - last.x) / window.width
                if (last.y > window.yMax && p.y > window.yMax) ||
                   (last.y < window.yMin && p.y < window.yMin) {
                    segment += 1
                } else if max(xJump, yJump) > 0.065 {
                    if let mid = point((last.parameter + p.parameter) / 2) {
                        let dx = abs((last.x + p.x) / 2 - mid.x) / window.width
                        let dy = abs((last.y + p.y) / 2 - mid.y) / window.height
                        if max(dx, dy) > 0.025 { segment += 1 }
                    } else { segment += 1 }
                }
            }
            p.segment = segment
            points.append(p)
        }
        return points
    }

    /// Numerical derivative. Reject a corner or discontinuity when the
    /// one-sided slopes disagree after reducing the step.
    func slope(at x: Double) -> Double? {
        guard spec.mode == .cartesian, let center = point(x)?.y else { return nil }
        let h = max(1, abs(x)) * 1e-6
        guard let left = point(x - h)?.y, let right = point(x + h)?.y else { return nil }
        let a = (center - left) / h, b = (right - center) / h
        let slope = (a + b) * 0.5
        guard slope.isFinite, abs(a - b) < 1e-4 * max(1, abs(a), abs(b)) else { return nil }
        return slope
    }

    private func extremum(from a: Double, to b: Double, value: (Double) -> Double?) -> Double? {
        var lo = a, hi = b
        for _ in 0..<60 {
            let d = (hi - lo) / 3
            let u = lo + d, v = hi - d
            guard let left = value(u), let right = value(v) else { return nil }
            if left < right { hi = v } else { lo = u }
        }
        return (lo + hi) * 0.5
    }

    func roots(in window: GraphWindow, other: GraphCurve? = nil) -> [GraphPoint] {
        guard window.valid && spec.mode == .cartesian && (other == nil || other?.spec.mode == .cartesian) else { return [] }
        func difference(_ x: Double) -> Double? {
            guard let y = point(x)?.y else { return nil }
            guard let other else { return y }
            guard let z = other.point(x)?.y, (y - z).isFinite else { return nil }
            return y - z
        }
        let n = 768
        let step = window.width / Double(n)
        let grid = (0...n).map { window.xMin + Double($0) * step }
        let values = grid.map(difference)
        var results: [GraphPoint] = []
        func record(_ x: Double, scale: Double) {
            guard let residual = difference(x), abs(residual) <= max(1e-13, scale * 1e-7),
                  let hit = point(x), !results.contains(where: { abs(x - $0.x) < step * 1e-5 }) else { return }
            results.append(hit)
        }
        for i in 0...n {
            if Task.isCancelled || results.count >= 64 { break }
            guard let v = values[i] else { continue }
            let x = grid[i]
            if v == 0 {
                // An interval of coincident curves has no isolated crossing.
                if (i == 0 || values[i - 1] != 0) && (i == n || values[i + 1] != 0) { record(x, scale: 1) }
                continue
            }
            guard i < n, let next = values[i+1] else { continue }
            if next.sign != v.sign && next != 0 {
                var left = x, right = grid[i + 1]
                for _ in 0..<60 {
                    let mid = (left + right) / 2
                    guard let m = difference(mid) else { break }
                    if m == 0 { left = mid; right = mid; break }
                    if v.sign == m.sign { left = mid } else { right = mid }
                }
                // A vertical asymptote may change sign but never approaches 0.
                record((left + right) / 2, scale: min(abs(v), abs(next)))
            } else if i > 0, let last = values[i-1], last.sign == v.sign && v.sign == next.sign,
                      abs(v) < abs(last), abs(v) <= abs(next),
                      let root = extremum(from: grid[i-1], to: grid[i+1], value: { difference($0).map(abs) }) {
                record(root, scale: abs(v))
            }
        }
        return results
    }

    func extrema(in window: GraphWindow) -> [GraphExtremum] {
        guard window.valid, spec.mode == .cartesian else { return [] }
        let n = 768, step = window.width / 768
        let points = (0...n).map { point(window.xMin + step * Double($0)) }
        var results: [GraphExtremum] = []
        for i in 1..<n {
            if Task.isCancelled || results.count >= 64 { break }
            guard let p = points[i-1], let q = points[i], let r = points[i+1] else { continue }
            let minimum = q.y < p.y && q.y <= r.y
            let maximum = q.y > p.y && q.y >= r.y
            guard minimum || maximum,
                  let x = extremum(from: p.x, to: r.x, value: { point($0).map { minimum ? $0.y : -$0.y } }),
                  let hit = point(x), let left = point(x - step / 500)?.y, let right = point(x + step / 500)?.y,
                  abs(left - right) <= 0.05 * max(1, abs(hit.y)), abs(hit.y) <= 100 * max(1, abs(q.y)),
                  minimum ? (hit.y <= left && hit.y <= right) : (hit.y >= left && hit.y >= right) else { continue }
            results.append(GraphExtremum(point: hit, minimum: minimum))
        }
        return results
    }

    /// Adaptive Simpson quadrature with strict depth and work caps. Do not
    /// fabricate a finite integral across a pole or an undefined interval.
    func integral(_ start: Double, _ end: Double) -> Double? {
        guard spec.mode == .cartesian, start.isFinite, end.isFinite, abs(end - start) <= 2e12 else { return nil }
        if start == end { return 0 }
        if end < start { return integral(end, start).map { -$0 } }
        var remaining = 32_768
        func refine(_ l: Double, _ r: Double, _ a: Double, _ b: Double, _ c: Double,
                    _ tolerance: Double, _ depth: Int) -> Double? {
            remaining -= 1
            let m = (l + r) / 2
            guard remaining >= 0, !Task.isCancelled,
                  let u = point((l + m) / 2)?.y, let v = point((m + r) / 2)?.y else { return nil }
            let coarse = (r - l) / 6 * (a + 4 * b + c)
            let fine = (r - l) / 12 * (a + 4 * u + 2 * b + 4 * v + c)
            let error = (fine - coarse) / 15
            guard fine.isFinite, error.isFinite else { return nil }
            if abs(error) <= tolerance + 1e-11 * abs(fine) { return fine + error }
            guard depth < 22, let first = refine(l, m, a, u, b, tolerance / 2, depth + 1),
                  let second = refine(m, r, b, v, c, tolerance / 2, depth + 1) else { return nil }
            return first + second
        }
        var result = 0.0
        // Seed several panels to avoid aliasing a complete periodic cycle.
        for i in 0..<17 {
            let left = start + (end - start) * Double(i) / 17
            let right = i == 16 ? end : start + (end - start) * Double(i + 1) / 17
            guard let a = point(left)?.y, let b = point((left + right) / 2)?.y, let c = point(right)?.y,
                  let term = refine(left, right, a, b, c, 1e-11, 0) else { return nil }
            result += term
        }
        return result.isFinite ? result : nil
    }
}
