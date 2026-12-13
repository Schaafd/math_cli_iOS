//
//  AdvancedMathOperations.swift
//  MathCLI
//
//  Advanced math operations (8 operations)
//

import Foundation

// MARK: - Ceil

struct CeilOperation: MathOperation {
    static var name: String = "ceil"
    static var arguments: [String] = ["x"]
    static var help: String = "Round up to nearest integer: ceil x"
    static var category: OperationCategory = .advancedMath

    static func execute(args: [Any]) throws -> OperationResult {
        let x = try parseDouble(args[0], argumentName: "x")
        return .number(ceil(x))
    }
}

// MARK: - Floor

struct FloorOperation: MathOperation {
    static var name: String = "floor"
    static var arguments: [String] = ["x"]
    static var help: String = "Round down to nearest integer: floor x"
    static var category: OperationCategory = .advancedMath

    static func execute(args: [Any]) throws -> OperationResult {
        let x = try parseDouble(args[0], argumentName: "x")
        return .number(floor(x))
    }
}

// MARK: - Round

struct RoundOperation: MathOperation {
    static var name: String = "round"
    static var arguments: [String] = ["x", "decimals"]
    static var help: String = "Round to n decimal places: round x [decimals]"
    static var category: OperationCategory = .advancedMath

    static func execute(args: [Any]) throws -> OperationResult {
        let x = try parseDouble(args[0], argumentName: "x")
        let decimals = args.count > 1 ? try parseInt(args[1], argumentName: "decimals") : 0

        // Scaling first can change which side of a tie the input is on
        // (2.675 * 100 becomes exactly 267.5), or overflow a finite value.
        // Round directly from the original binary value, as Python does.
        if decimals == 0 { return .number(x.rounded(.toNearestOrEven)) }
        if decimals > 323 || x == 0 { return .number(x) }
        if decimals < -308 { return .number(copysign(0, x)) }

        let text: String
        let magnitude = abs(x)
        if decimals > 0 {
            text = String(format: "%.*f", Int32(decimals), magnitude)
        } else {
            // Scientific notation rounds to a count of significant digits.
            // Count the integer digits without taking log10 near a power of ten.
            let whole = magnitude.rounded(.down)
            let digits = String(format: "%.0f", whole)
            let kept = digits.count + decimals
            if kept > 0 {
                text = String(format: "%.*e", Int32(kept - 1), magnitude)
            } else {
                // Only zero or the next power of ten can win. The exact tie
                // rounds to zero. Compare digits even when 5 × 10ⁿ isn't exact.
                let half = "5" + String(repeating: "0", count: -decimals - 1)
                let up = kept == 0 && (digits > half || (digits == half && magnitude > whole))
                text = up ? "1e\(-decimals)" : "0"
            }
        }
        guard let rounded = Double(text), rounded.isFinite else {
            throw OperationError.invalidValue("The rounded value exceeds the numeric range")
        }
        return .number(copysign(rounded, x))
    }
}

// MARK: - Truncate

struct TruncOperation: MathOperation {
    static var name: String = "trunc"
    static var arguments: [String] = ["x"]
    static var help: String = "Truncate to integer (remove decimal part): trunc x"
    static var category: OperationCategory = .advancedMath

    static func execute(args: [Any]) throws -> OperationResult {
        let x = try parseDouble(args[0], argumentName: "x")
        return .number(trunc(x))
    }
}

// MARK: - GCD (Greatest Common Divisor)

struct GcdOperation: MathOperation {
    static var name = "gcd"
    static var arguments = ["numbers..."]
    static var help = "Greatest common divisor: gcd 48 18 24"
    static var category = OperationCategory.advancedMath
    static var isVariadic = true

    static func execute(args: [Any]) throws -> OperationResult {
        guard let first = args.first else { throw OperationError.invalidArgumentCount(expected: 1, got: 0) }
        var result = try parseInt(first, argumentName: "number")
        for arg in args.dropFirst() {
            result = try greatestCommonDivisor(result, parseInt(arg, argumentName: "number"))
        }
        return .integer(try greatestCommonDivisor(result, 0))
    }
}

// MARK: - LCM (Least Common Multiple)

struct LcmOperation: MathOperation {
    static var name = "lcm"
    static var arguments = ["numbers..."]
    static var help = "Least common multiple: lcm 12 18 24"
    static var category = OperationCategory.advancedMath
    static var isVariadic = true

    static func execute(args: [Any]) throws -> OperationResult {
        guard !args.isEmpty else { throw OperationError.invalidArgumentCount(expected: 1, got: 0) }
        let numbers = try args.map { try parseInt($0, argumentName: "number") }
        if numbers.contains(0) { return .integer(0) }
        var result = 1
        for n in numbers {
            let gcd = try greatestCommonDivisor(result, n)
            let (lcm, overflow) = (result / gcd).multipliedReportingOverflow(by: n)
            guard !overflow, lcm != Int.min else { throw OperationError.invalidValue("LCM exceeds integer precision") }
            result = abs(lcm)
        }
        return .integer(result)
    }
}

// MARK: - Modulo

struct ModOperation: MathOperation {
    static var name: String = "mod"
    static var arguments: [String] = ["a", "b"]
    static var help: String = "Calculate modulo (remainder): mod a b"
    static var category: OperationCategory = .advancedMath

    static func execute(args: [Any]) throws -> OperationResult {
        let a = try parseDouble(args[0], argumentName: "a")
        let b = try parseDouble(args[1], argumentName: "b")

        guard b != 0 else {
            throw OperationError.divisionByZero
        }

        return .number(try Calculation.modulo(a, b))
    }
}

// MARK: - Exponential

struct ExpOperation: MathOperation {
    static var name: String = "exp"
    static var arguments: [String] = ["x"]
    static var help: String = "Calculate e^x (exponential): exp x"
    static var category: OperationCategory = .advancedMath

    static func execute(args: [Any]) throws -> OperationResult {
        let x = try parseDouble(args[0], argumentName: "x")
        return .number(exp(x))
    }
}

func greatestCommonDivisor(_ a: Int, _ b: Int) throws -> Int {
    var x = a.magnitude
    var y = b.magnitude
    while y != 0 { (x, y) = (y, x % y) }
    guard let gcd = Int(exactly: x) else { throw OperationError.invalidValue("GCD exceeds integer precision") }
    return gcd
}
