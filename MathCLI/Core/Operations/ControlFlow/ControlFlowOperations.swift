//
//  ControlFlowOperations.swift
//  MathCLI
//
//  Control flow operations (13 operations)
//

import Foundation

extension OperationResult {
    /// Apply the CLI's token coercion once. An existing value supplied through
    /// a variable or pipe keeps its type, even for text such as "001".
    static func controlArgument(_ raw: Any) -> Self {
        if let typed = raw as? OperationResult { return typed }
        let text = String(describing: raw)
        if let bool = Bool(text.lowercased()) { return .boolean(bool) }
        if let n = Int(text) { return .integer(n) }
        if let n = Double(text), n.isFinite { return .number(n) }
        return .string(text)
    }

    fileprivate func equals(_ other: Self) -> Bool {
        switch (self, other) {
        case let (.string(a), .string(b)): return a == b
        case let (.integer(a), .integer(b)): return a == b
        case let (.integer(a), .number(b)), let (.number(b), .integer(a)): return Int(exactly: b) == a
        case let (.array(a), .array(b)): return a == b
        case let (.matrix(a), .matrix(b)): return a == b
        case let (.complex(a, b), .complex(c, d)): return a == c && b == d
        default:
            guard let x = scalar, let y = other.scalar else { return false }
            return x == y
        }
    }

    fileprivate func orderedNumber() throws -> Double {
        switch self {
        case .integer(let n): return Double(n)
        case .number(let n): return n
        case .string(let text): return try Calculation.number(text)
        default: throw OperationError.invalidValue("Compare two numbers")
        }
    }
}

private func parseBool(_ raw: Any) throws -> Bool {
    switch OperationResult.controlArgument(raw) {
    case .boolean(let flag): return flag
    case .integer(let n): return n != 0
    case .number(let n): return n != 0
    case .string(let s):
        if ["true", "yes", "1"].contains(s.lowercased()) { return true }
        if ["false", "no", "0"].contains(s.lowercased()) { return false }
    default: break
    }
    throw OperationError.invalidValue("Use true, false, yes, no or a number")
}

// MARK: - Comparison Operations

struct EqOperation: MathOperation {
    static var name = "eq"
    static var arguments = ["a", "b"]
    static var help = "Check if a equals b: eq a b"
    static var category = OperationCategory.controlFlow

    static func execute(args: [Any]) throws -> OperationResult {
        .boolean(OperationResult.controlArgument(args[0]).equals(.controlArgument(args[1])))
    }
}

struct NeqOperation: MathOperation {
    static var name = "neq"
    static var arguments = ["a", "b"]
    static var help = "Check if a not equals b: neq a b"
    static var category = OperationCategory.controlFlow

    static func execute(args: [Any]) throws -> OperationResult {
        .boolean(!OperationResult.controlArgument(args[0]).equals(.controlArgument(args[1])))
    }
}

struct GtOperation: MathOperation {
    static var name = "gt"
    static var arguments = ["a", "b"]
    static var help = "Check if a greater than b: gt a b"
    static var category = OperationCategory.controlFlow

    static func execute(args: [Any]) throws -> OperationResult {
        let a = try OperationResult.controlArgument(args[0]).orderedNumber()
        let b = try OperationResult.controlArgument(args[1]).orderedNumber()
        return .boolean(a > b)
    }
}

struct GteOperation: MathOperation {
    static var name = "gte"
    static var arguments = ["a", "b"]
    static var help = "Check if a greater than or equal to b: gte a b"
    static var category = OperationCategory.controlFlow

    static func execute(args: [Any]) throws -> OperationResult {
        let a = try OperationResult.controlArgument(args[0]).orderedNumber()
        let b = try OperationResult.controlArgument(args[1]).orderedNumber()
        return .boolean(a >= b)
    }
}

struct LtOperation: MathOperation {
    static var name = "lt"
    static var arguments = ["a", "b"]
    static var help = "Check if a less than b: lt a b"
    static var category = OperationCategory.controlFlow

    static func execute(args: [Any]) throws -> OperationResult {
        let a = try OperationResult.controlArgument(args[0]).orderedNumber()
        let b = try OperationResult.controlArgument(args[1]).orderedNumber()
        return .boolean(a < b)
    }
}

struct LteOperation: MathOperation {
    static var name = "lte"
    static var arguments = ["a", "b"]
    static var help = "Check if a less than or equal to b: lte a b"
    static var category = OperationCategory.controlFlow

    static func execute(args: [Any]) throws -> OperationResult {
        let a = try OperationResult.controlArgument(args[0]).orderedNumber()
        let b = try OperationResult.controlArgument(args[1]).orderedNumber()
        return .boolean(a <= b)
    }
}

// MARK: - Logical Operations

struct AndOperation: MathOperation {
    static var name = "and"
    static var arguments = ["a", "b"]
    static var help = "Logical AND: and a b"
    static var category = OperationCategory.controlFlow

    static func execute(args: [Any]) throws -> OperationResult {
        let a = try parseBool(args[0])
        let b = try parseBool(args[1])
        return .boolean(a && b)
    }
}

struct OrOperation: MathOperation {
    static var name = "or"
    static var arguments = ["a", "b"]
    static var help = "Logical OR: or a b"
    static var category = OperationCategory.controlFlow

    static func execute(args: [Any]) throws -> OperationResult {
        let a = try parseBool(args[0])
        let b = try parseBool(args[1])
        return .boolean(a || b)
    }
}

struct NotOperation: MathOperation {
    static var name = "not"
    static var arguments = ["value"]
    static var help = "Logical NOT: not value"
    static var category = OperationCategory.controlFlow

    static func execute(args: [Any]) throws -> OperationResult {
        let value = try parseBool(args[0])
        return .boolean(!value)
    }
}

// MARK: - Conditional

struct IfOperation: MathOperation {
    static var name = "if"
    static var arguments = ["condition", "then_value", "else_value"]
    static var help = "Conditional (ternary): if condition then_value else_value"
    static var category = OperationCategory.controlFlow

    static func execute(args: [Any]) throws -> OperationResult {
        guard args.count == 3 else {
            throw OperationError.invalidArgumentCount(expected: 3, got: args.count)
        }

        let index = try parseBool(args[0]) ? 1 : 2
        return .controlArgument(args[index])
    }
}

// MARK: - Type Checking

struct IsNumberOperation: MathOperation {
    static var name = "is_number"
    static var arguments = ["value"]
    static var help = "Check if value is a number: is_number value"
    static var category = OperationCategory.controlFlow

    static func execute(args: [Any]) throws -> OperationResult {
        switch OperationResult.controlArgument(args[0]) {
        case .integer, .number: return .boolean(true)
        case .string(let text): return .boolean(Double(text)?.isFinite == true)
        default: return .boolean(false)
        }
    }
}

struct IsStringOperation: MathOperation {
    static var name = "is_string"
    static var arguments = ["value"]
    static var help = "Check if value is a string: is_string value"
    static var category = OperationCategory.controlFlow

    static func execute(args: [Any]) throws -> OperationResult {
        if case .string = OperationResult.controlArgument(args[0]) { return .boolean(true) }
        return .boolean(false)
    }
}

struct IsBoolOperation: MathOperation {
    static var name = "is_bool"
    static var arguments = ["value"]
    static var help = "Check if value is a boolean: is_bool value"
    static var category = OperationCategory.controlFlow

    static func execute(args: [Any]) throws -> OperationResult {
        if case .boolean = OperationResult.controlArgument(args[0]) { return .boolean(true) }
        return .boolean(false)
    }
}
