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

    /// A periodic function can return the same value at every pixel and
    /// even at every midpoint. Check a few intervals off the regular grid.
    /// If the chord repeatedly misses the curve, use a finer grid that
    /// doesn't line up with the original one. Keep work bounded per frame.
    private func resolution(in window: GraphWindow, count: Int) -> Int {
        let n = max(32, min(4096, count))
        let range = domain(window)
        let step = (range.upperBound - range.lowerBound) / Double(n)
        let fraction = (3 - sqrt(5.0)) / 2
        func misses(_ a: Double, _ v: Double, _ b: Double, span: Double) -> Bool {
            let error = abs(a.addingProduct(b - a, fraction) - v)
            // Near a smooth peak the endpoints can be almost equal. Ignore
            // differences too small for either the visible or numeric scale.
            let scale = min(span, max(abs(a), abs(v), abs(b)))
            return error > max(abs(b - a) * 0.3, 0.0005 * scale, 32 * max(a.ulp, v.ulp, b.ulp))
        }
        var mismatches = 0
        for i in 0..<12 {
            let t = range.lowerBound.addingProduct(Double((2 * i + 1) * n / 24), step)
            guard let a = point(t), let b = point(t + step),
                  let v = point(t.addingProduct(step, fraction)) else { continue }
            if misses(a.y, v.y, b.y, span: window.height) ||
                (spec.mode != .cartesian && misses(a.x, v.x, b.x, span: window.width)) {
                mismatches += 1
                // 4n+1 is coprime to n. Use the largest prime below the
                // 4096 limit for larger plots, avoiding the same grid.
                if mismatches == 2 { return n == 4093 ? 4096 : min(4093, n * 4 + 1) }
            }
        }
        return n
    }

    /// Keep undefined values and high-curvature jumps in separate paths.
    /// Testing the midpoint distinguishes a steep straight line from a pole.
    func samples(in window: GraphWindow, count: Int) -> [GraphPoint] {
        guard window.valid else { return [] }
        let range = domain(window)
        let steps = resolution(in: window, count: count)
        let step = (range.upperBound - range.lowerBound) / Double(steps)
        var points = [GraphPoint]()
        points.reserveCapacity(steps + 1)
        var segment = 0
        for i in 0...steps {
            if i.isMultiple(of: 64), Task.isCancelled { return [] }
            let t = i == steps ? range.upperBound : range.lowerBound.addingProduct(Double(i), step)
            guard var p = point(t) else { segment += 1; continue }
            if let last = points.last, last.segment == segment {
                if (last.y > window.yMax && p.y > window.yMax) ||
                   (last.y < window.yMin && p.y < window.yMin) ||
                   crossesJump(from: last, to: p, in: window) {
                    segment += 1
                }
            }
            p.segment = segment
            points.append(p)
        }
        return points
    }

    /// A step can be much smaller than the window. At a jump, almost all
    /// of the change remains on one side even as we narrow the interval.
    /// A steep line or continuous corner settles as the interval shrinks.
    private func crossesJump(from first: GraphPoint, to last: GraphPoint, in window: GraphWindow) -> Bool {
        func distance(_ a: GraphPoint, _ b: GraphPoint) -> Double {
            let dy = abs(a.y - b.y) / window.height
            return spec.mode == .cartesian ? dy : max(dy, abs(a.x - b.x) / window.width)
        }
        let jump = distance(first, last)
        guard jump > 0.002 else { return false }
        guard jump.isFinite else { return true }
        var left = first, right = last, span = jump
        for i in 0..<3 {
            guard let mid = point(left.parameter + (right.parameter - left.parameter) / 2) else { return true }
            if i == 0 {
                let dx = abs((left.x + right.x) / 2 - mid.x) / window.width
                let dy = abs((left.y + right.y) / 2 - mid.y) / window.height
                if max(dx, dy) <= min(jump * 0.35, 0.025) { return false }
            }
            let before = distance(left, mid), after = distance(mid, right)
            // A crest between two nearly equal samples can be much taller
            // than the end-to-end change. Test convergence against its span.
            if i == 0 { span = max(span, before, after) }
            if max(before, after) < 0.65 * span { return false }
            if before > after { right = mid } else { left = mid }
        }
        return true
    }

    /// Numerical derivative. Reject a corner or discontinuity when the
    /// one-sided slopes disagree after reducing the step.
    func slope(at x: Double) -> Double? {
        guard spec.mode == .cartesian, let center = point(x)?.y else { return nil }
        // A fixed step can vanish when adding a small increment to a large
        // offset. Use a representable step and the actual sample distances.
        var h = max(2e-5, 128 * x.ulp, min(0.125, 4096 * center.ulp))
        func estimate(_ step: Double) -> Double? {
            let far = x + step, near = x + step / 2
            guard near != x, far != near,
                  let a = point(far)?.y, let b = point(near)?.y else { return nil }
            let outer = (a - center) / (far - x)
            let inner = (b - center) / (near - x)
            // Extrapolate each side independently. A curved function can
            // have a perfectly defined slope even at a very sharp minimum.
            return inner + (inner - outer) * (near - x) / (far - near)
        }
        for _ in 0..<7 {
            if let a = estimate(-h), let b = estimate(h) {
                let slope = a * 0.5 + b * 0.5
                if slope.isFinite, abs(a - b) <= 1e-5 * max(1e-8, abs(a), abs(b)) {
                    return slope
                }
            }
            h /= 4
        }
        return nil
    }

    private func extremum(from a: Double, to b: Double, value: (Double) -> Double?) -> Double? {
        var lo = a, hi = b
        for _ in 0..<100 {
            let d = (hi - lo) / 3
            let u = lo + d, v = hi - d
            if u == lo || v == hi { break }
            guard let left = value(u), let right = value(v) else { return nil }
            if left == right { lo = u; hi = v }
            else if left < right { hi = v }
            else { lo = u }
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
        let n = max(resolution(in: window, count: 768), other?.resolution(in: window, count: 768) ?? 0)
        let step = window.width / Double(n)
        let grid = (0...n).map { $0 == n ? window.xMax : window.xMin.addingProduct(Double($0), step) }
        let values = grid.map(difference)
        var results: [GraphPoint] = []
        func record(_ x: Double, scale: Double) {
            guard let residual = difference(x), let hit = point(x),
                  !results.contains(where: { abs(x - $0.x) < step * 1e-5 }) else { return }
            if residual != 0 {
                // A trig zero can land exactly on a sample, with a residual
                // from encoding π. Compare to the surrounding interval and
                // require that a few ulps of x account for that residual.
                // A small positive minimum or a step jump fails this test.
                guard abs(residual) <= scale * 1e-8 else { return }
                let h = min(step / 4, 8 * max(1, abs(x)) * Double.ulpOfOne)
                let nearby = [x - h, x + h].compactMap(difference)
                guard nearby.contains(where: { abs($0 - residual) >= abs(residual) && abs($0) < scale * 0.001 })
                else { return }
            }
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
            if i == 0 || i == n, let neighbor = values[i == 0 ? 1 : n-1] {
                record(x, scale: abs(neighbor))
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
                record((left + right) / 2, scale: max(abs(v), abs(next)))
            } else if i > 0, let last = values[i-1], last.sign == v.sign && v.sign == next.sign,
                      abs(v) < abs(last), abs(v) <= abs(next),
                      let root = extremum(from: grid[i-1], to: grid[i+1], value: { difference($0).map(abs) }) {
                record(root, scale: min(abs(last), abs(next)))
            }
        }
        return results
    }

    func extrema(in window: GraphWindow) -> [GraphExtremum] {
        guard window.valid, spec.mode == .cartesian else { return [] }
        let n = resolution(in: window, count: 768)
        let step = window.width / Double(n)
        let points = (0...n).map { point(window.xMin + step * Double($0)) }
        var results: [GraphExtremum] = []
        for i in 1..<n {
            if Task.isCancelled || results.count >= 64 { break }
            guard let p = points[i-1], let q = points[i], let r = points[i+1] else { continue }
            let minimum = q.y < p.y && q.y <= r.y
            let maximum = q.y > p.y && q.y >= r.y
            guard minimum || maximum,
                  let x = extremum(from: p.x, to: r.x, value: { point($0).map { minimum ? $0.y : -$0.y } }),
                  let hit = point(x) else { continue }
            // Require a measurable turn on *both* sides. One flat neighbor
            // can be a step, or two samples straddling a real vertex. Test
            // the refined value against the bracket to distinguish them.
            let sides = minimum ? min(p.y, r.y) - hit.y : hit.y - max(p.y, r.y)
            guard sides > 8 * max(p.y.ulp, hit.y.ulp, r.y.ulp),
                  let left = point(x - step / 500)?.y, let right = point(x + step / 500)?.y,
                  abs(left - right) <= 0.05 * max(1, abs(hit.y)), abs(hit.y) <= 100 * max(1, abs(q.y)),
                  minimum ? (hit.y <= left && hit.y <= right) : (hit.y >= left && hit.y >= right) else { continue }
            results.append(GraphExtremum(point: hit, minimum: minimum))
        }
        return results
    }

    // Positive nodes and weights for the embedded Gauss 7 / Kronrod 15
    // quadrature rule. The two estimates share evaluations. Unlike sampling
    // on one fixed grid, they won't both miss every crest of a periodic wave.
    // Standard coefficients: https://www.netlib.org/quadpack/dqk15.f
    private static let nodes: [(x: Double, gauss: Double, kronrod: Double)] = [
        (0.9914553711208126, 0,                  0.02293532201052922),
        (0.9491079123427585, 0.1294849661688697, 0.06309209262997855),
        (0.8648644233597691, 0,                  0.1047900103222502),
        (0.7415311855993945, 0.2797053914892767, 0.1406532597155259),
        (0.5860872354676911, 0,                  0.1690047266392679),
        (0.4058451513773972, 0.3818300505051189, 0.1903505780647854),
        (0.2077849550078985, 0,                  0.2044329400752989)
    ]

    // The open pair can miss a corner very close to an endpoint. Also
    // compare a seven-point Gauss-Lobatto rule that includes both ends.
    // The two positive interior nodes are the roots of P'6.
    // https://mathworld.wolfram.com/LobattoQuadrature.html
    private static let lobatto: [(x: Double, weight: Double)] = [
        (0.8302238962785669, 0.27682604736156595),
        (0.4688487934707142, 0.4317453812098626)
    ]

    /// Fail closed when samples are undefined or convergence is uncertain.
    /// Never report an estimate after exceeding the depth or work budget.
    func integral(_ start: Double, _ end: Double) -> Double? {
        guard spec.mode == .cartesian, start.isFinite, end.isFinite, abs(end - start) <= 2e12,
              point(start) != nil, point(end) != nil else { return nil }
        if start == end { return 0 }
        if end < start { return integral(end, start).map { -$0 } }
        var remaining = 4096
        func integrate(_ l: Double, _ r: Double, _ tolerance: Double, _ depth: Int) -> Double? {
            remaining -= 1
            let half = (r - l) / 2, mid = l + half
            guard remaining >= 0, !Task.isCancelled, mid > l, mid < r,
                  let center = point(mid)?.y else { return nil }
            var coarse = 0.4179591836734694 * center
            var fine = 0.2094821410847278 * center
            for node in Self.nodes {
                let offset = half * node.x
                guard let a = point(mid - offset)?.y, let b = point(mid + offset)?.y else { return nil }
                coarse += (a + b) * node.gauss
                fine += (a + b) * node.kronrod
            }
            guard let first = point(l)?.y, let last = point(r)?.y else { return nil }
            var closed = (first + last) / 21 + center * (256.0 / 525.0)
            for node in Self.lobatto {
                let offset = half * node.x
                guard let a = point(mid - offset)?.y, let b = point(mid + offset)?.y else { return nil }
                closed += (a + b) * node.weight
            }
            let value = fine * half
            let error = max(abs(fine - coarse), abs(fine - closed)) * half
            guard value.isFinite, error.isFinite else { return nil }
            if error <= tolerance + 1e-11 * abs(value) { return value }
            // Square roots and corners converge more slowly near a single
            // point. Bound the total extra absolute error by 4096 × 5e-14
            // rather than halving the allowance below numerical precision.
            let next = max(5e-14, tolerance / 2)
            guard depth < 42, let left = integrate(l, mid, next, depth + 1),
                  let right = integrate(mid, r, next, depth + 1) else { return nil }
            return left + right
        }
        var sum = 0.0
        for i in 0..<8 {
            let l = start + (end - start) * Double(i) / 8
            let r = i == 7 ? end : start + (end - start) * Double(i + 1) / 8
            guard let value = integrate(l, r, 1e-12, 0) else { return nil }
            sum += value
        }
        return sum.isFinite ? sum : nil
    }
}
