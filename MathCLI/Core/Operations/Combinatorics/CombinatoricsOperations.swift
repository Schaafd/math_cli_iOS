//
//  CombinatoricsOperations.swift
//  MathCLI
//
//  Combinatorics operations (10 operations)
//

import Foundation

// MARK: - Combinations

struct CombinationsOperation: MathOperation {
    static var name = "combinations"
    static var arguments = ["n", "r"]
    static var help = "Calculate combinations (nCr): combinations n r"
    static var category = OperationCategory.combinatorics

    static func execute(args: [Any]) throws -> OperationResult {
        let n = try parseInt(args[0], argumentName: "n")
        let r = try parseInt(args[1], argumentName: "r")

        guard n >= 0 && r >= 0 else {
            throw OperationError.invalidValue("n and r must be non-negative")
        }
        guard r <= n else {
            throw OperationError.invalidValue("r cannot be greater than n")
        }

        var result = 1
        for i in 0..<min(r, n - r) {
            let divisor = try greatestCommonDivisor(n - i, i + 1)
            let reduced = result / ((i + 1) / divisor)
            let (product, overflow) = reduced.multipliedReportingOverflow(by: (n - i) / divisor)
            guard !overflow else { throw OperationError.invalidValue("Combination exceeds integer precision") }
            result = product
        }
        return .integer(result)
    }
}

// MARK: - Permutations

struct PermutationsOperation: MathOperation {
    static var name = "permutations"
    static var arguments = ["n", "r"]
    static var help = "Calculate permutations (nPr): permutations n r"
    static var category = OperationCategory.combinatorics

    static func execute(args: [Any]) throws -> OperationResult {
        let n = try parseInt(args[0], argumentName: "n")
        let r = try parseInt(args[1], argumentName: "r")

        guard n >= 0 && r >= 0 else {
            throw OperationError.invalidValue("n and r must be non-negative")
        }
        guard r <= n else {
            throw OperationError.invalidValue("r cannot be greater than n")
        }

        var result = 1
        for i in 0..<r {
            let (product, overflow) = result.multipliedReportingOverflow(by: n - i)
            guard !overflow else { throw OperationError.invalidValue("Permutation exceeds integer precision") }
            result = product
        }
        return .integer(result)
    }
}

// MARK: - Fibonacci

struct FibonacciOperation: MathOperation {
    static var name = "fibonacci"
    static var arguments = ["n"]
    static var help = "Calculate nth Fibonacci number: fibonacci n"
    static var category = OperationCategory.combinatorics

    static func execute(args: [Any]) throws -> OperationResult {
        let n = try parseInt(args[0], argumentName: "n")

        guard n >= 0 else {
            throw OperationError.invalidValue("n must be non-negative")
        }
        guard n <= 92 else {
            throw OperationError.invalidValue("n too large (max 92 for Int)")
        }

        func fib(_ n: Int) -> Int {
            if n <= 1 { return n }
            var a = 0, b = 1
            for _ in 2...n {
                let temp = a + b
                a = b
                b = temp
            }
            return b
        }

        return .integer(fib(n))
    }
}

// MARK: - Even Check

struct IsEvenOperation: MathOperation {
    static var name = "is_even"
    static var arguments = ["n"]
    static var help = "Check if number is even: is_even n"
    static var category = OperationCategory.combinatorics

    static func execute(args: [Any]) throws -> OperationResult {
        let n = try parseInt(args[0], argumentName: "n")
        return .boolean(n % 2 == 0)
    }
}

// MARK: - Odd Check

struct IsOddOperation: MathOperation {
    static var name = "is_odd"
    static var arguments = ["n"]
    static var help = "Check if number is odd: is_odd n"
    static var category = OperationCategory.combinatorics

    static func execute(args: [Any]) throws -> OperationResult {
        let n = try parseInt(args[0], argumentName: "n")
        return .boolean(n % 2 != 0)
    }
}

// MARK: - Perfect Square Check

struct IsPerfectSquareOperation: MathOperation {
    static var name = "is_perfect_square"
    static var arguments = ["n"]
    static var help = "Check if number is a perfect square: is_perfect_square n"
    static var category = OperationCategory.combinatorics

    static func execute(args: [Any]) throws -> OperationResult {
        let n = try parseInt(args[0], argumentName: "n")

        guard n >= 0 else {
            return .boolean(false)
        }

        let sqrtN = Int(sqrt(Double(n)))
        return .boolean(sqrtN * sqrtN == n)
    }
}

// MARK: - Digit Sum

struct DigitSumOperation: MathOperation {
    static var name = "digit_sum"
    static var arguments = ["n"]
    static var help = "Calculate sum of digits: digit_sum n"
    static var category = OperationCategory.combinatorics

    static func execute(args: [Any]) throws -> OperationResult {
        var n = try parseInt(args[0], argumentName: "n").magnitude

        var sum = 0
        while n > 0 {
            sum += Int(n % 10)
            n /= 10
        }

        return .integer(sum)
    }
}

// MARK: - Reverse Number

struct ReverseNumberOperation: MathOperation {
    static var name = "reverse_number"
    static var arguments = ["n"]
    static var help = "Reverse digits of number: reverse_number n"
    static var category = OperationCategory.combinatorics

    static func execute(args: [Any]) throws -> OperationResult {
        let n = try parseInt(args[0], argumentName: "n")
        let isNegative = n < 0
        guard let reversed = Int(String(String(n.magnitude).reversed())) else {
            throw OperationError.invalidValue("Reversed digits exceed integer precision")
        }
        return .integer(isNegative ? -reversed : reversed)
    }
}
