import Foundation

extension OperationRegistry {
    func registerAdditionalOperations() {
        register("matrix", ["matrix"], .matrix) { .matrix(try MatrixInput.parse($0[0])) }
        register("mmul", ["left", "right"], .matrix) { try MatrixMultiplyOperation.execute(args: $0) }
        register("madd", ["left", "right"], .matrix) { args in
            let a = try MatrixInput.parse(args[0]), b = try MatrixInput.parse(args[1])
            guard a.count == b.count, a[0].count == b[0].count else { throw OperationError.matrixDimensionMismatch }
            return .matrix(zip(a, b).map { zip($0, $1).map(+) })
        }

        let constants: [String: Double] = [
            "tau": 2 * .pi, "sqrt2": sqrt(2), "sqrt3": sqrt(3), "ln2": log(2), "ln10": log(10),
            "euler_gamma": 0.5772156649015329, "electron_mass": 9.1093837015e-31,
            "elementary_charge": 1.602176634e-19, "gravitational_constant": 6.6743e-11,
            "proton_mass": 1.67262192369e-27, "neutron_mass": 1.67492749804e-27
        ]
        for (name, value) in constants { register(name, [], .constants) { _ in .number(value) } }
        let factors: [(String, String, Double)] = [
            ("inches", "meters", 0.0254), ("ounces", "grams", 28.349523125),
            ("pounds", "grams", 453.59237), ("quarts", "liters", 0.946352946),
            ("fluid_ounces", "milliliters", 29.5735295625), ("mph", "mps", 0.44704),
            ("square_feet", "square_meters", 0.09290304), ("acres", "square_meters", 4046.8564224)
        ]
        for (from, to, scale) in factors {
            register("\(from)_to_\(to)", [from], .conversions) { .number(try Calculation.number($0[0]) * scale) }
            register("\(to)_to_\(from)", [to], .conversions) { .number(try Calculation.number($0[0]) / scale) }
        }
        register("fahrenheit_to_kelvin", ["fahrenheit"], .conversions) {
            .number((try Calculation.number($0[0]) - 32) * 5 / 9 + 273.15)
        }
        register("kelvin_to_fahrenheit", ["kelvin"], .conversions) {
            let kelvin = try Calculation.number($0[0])
            guard kelvin >= 0 else { throw OperationError.invalidValue("Kelvin temperature cannot be negative") }
            return .number((kelvin - 273.15) * 9 / 5 + 32)
        }
        register("ln", ["x"], .advancedMath) { .number(log(try Calculation.number($0[0]))) }
        register("log10", ["x"], .advancedMath) { .number(log10(try Calculation.number($0[0]))) }
        register("remainder", ["a", "b"], .advancedMath) {
            let b = try Calculation.number($0[1])
            guard b != 0 else { throw OperationError.divisionByZero }
            return .number(try Calculation.number($0[0]).remainder(dividingBy: b))
        }
        register("complex", ["real", "imaginary"], .complexNumbers) {
            .complex(real: try Calculation.number($0[0]), imaginary: try Calculation.number($0[1]))
        }
        register("complex_power", ["real", "imaginary", "exponent"], .complexNumbers) {
            // The terminal uses polar coordinates for this named command.
            // Its general complex exponent operator is registered as cpower.
            let x = try Calculation.number($0[0]), y = try Calculation.number($0[1])
            let exponent = try Calculation.number($0[2])
            let size = pow(hypot(x, y), exponent), angle = atan2(y, x) * exponent
            return .complex(real: size * cos(angle), imaginary: size * sin(angle))
        }
        // These two spellings have distinct domain rules on the terminal.
        register("binomial", ["n", "k"], .numberTheory) { args in
            let n = try Calculation.integer(args[0]), k = try Calculation.integer(args[1])
            if n >= 0 && k > n { return .integer(0) }
            return try CombinationsOperation.execute(args: args)
        }
        register("polar_to_rect", ["magnitude", "phase"], .complexNumbers) { args in
            guard try Calculation.number(args[0]) >= 0 else { throw OperationError.invalidValue("Magnitude must be non-negative") }
            return try FromPolarOperation.execute(args: args)
        }
        let aliases = [
            "stdev": "std_dev", "cpow": "cpower",
            "complex_add": "cadd", "complex_subtract": "csub", "complex_multiply": "cmul",
            "complex_divide": "cdiv", "complex_conjugate": "conjugate", "complex_log": "clog",
            "complex_exp": "cexp", "complex_magnitude": "magnitude", "complex_phase": "phase",
            "rect_to_polar": "polar"
        ]
        for (alias, name) in aliases {
            if let original = getOperation(name: name) {
                register(alias, original.arguments, original.category, variadic: original.isVariadic, action: original.action)
            }
        }
        register("is_coprime", ["a", "b"], .numberTheory) {
            .boolean(try greatestCommonDivisor(Calculation.integer($0[0]), Calculation.integer($0[1])) == 1)
        }
        register("mod_power", ["base", "exponent", "modulus"], .numberTheory) {
            .integer(try ModularArithmetic.power(Calculation.integer($0[0]), Calculation.integer($0[1]), Calculation.integer($0[2])))
        }
        register("mod_inverse", ["a", "modulus"], .numberTheory) {
            .integer(try ModularArithmetic.inverse(Calculation.integer($0[0]), Calculation.integer($0[1])))
        }
        register("nth_prime", ["n"], .numberTheory) {
            let n = try Calculation.integer($0[0])
            guard (1...100_000).contains(n) else { throw OperationError.invalidValue("Enter a prime index from 1 to 100000") }
            let x = Double(max(n, 6))
            let limit = Int(ceil(x * (log(x) + log(log(x)))))
            var sieve = [Bool](repeating: true, count: limit + 1)
            var count = 0
            for p in 2...limit where sieve[p] {
                count += 1
                if count == n { return .integer(p) }
                if p <= limit / p {
                    for i in stride(from: p * p, through: limit, by: p) { sieve[i] = false }
                }
            }
            throw OperationError.executionError("Prime index is out of range")
        }
        ExtendedStatistics.register(in: self)
        Algebra.register(in: self)
        TableLibrary.shared.register(in: self)
    }
}

enum ModularArithmetic {
    static func inverse(_ base: Int, _ modulus: Int) throws -> Int {
        guard modulus.magnitude > 1, modulus != .min else { throw OperationError.invalidValue("No modular inverse") }
        let m = abs(modulus)
        var (a, b) = (m, base % m)
        if b < 0 { b += m }
        var (s, t) = (0, 1)
        while b != 0 {
            let q = a / b
            (a, b) = (b, a % b)
            (s, t) = (t, s - t * q)
        }
        guard a == 1 else { throw OperationError.invalidValue("The numbers must be coprime") }
        let positive = s < 0 ? s + m : s
        return modulus < 0 ? positive - m : positive
    }

    static func power(_ value: Int, _ exponent: Int, _ modulus: Int) throws -> Int {
        guard modulus > 0 else { throw OperationError.invalidValue("The modulus must be positive") }
        if modulus == 1 { return 0 }
        var base = exponent < 0 ? try inverse(value, modulus) : value % modulus
        if base < 0 { base += modulus }
        var power = exponent.magnitude
        var result = 1
        while power != 0 {
            if power & 1 == 1 { result = modulus.dividingFullWidth(result.multipliedFullWidth(by: base)).remainder }
            base = modulus.dividingFullWidth(base.multipliedFullWidth(by: base)).remainder
            power >>= 1
        }
        return result
    }
}
