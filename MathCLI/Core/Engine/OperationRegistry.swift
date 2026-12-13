import Foundation

struct CommandReference: Decodable {
    let example: String
    let usage: String
    let help: String
    let category: String
}

struct CalculatorOperation: Identifiable {
    let name: String
    let arguments: [String]
    let help: String
    let category: OperationCategory
    let isVariadic: Bool
    let action: ([Any]) throws -> OperationResult
    var id: String { name }

    func execute(args: [Any]) throws -> OperationResult {
        let count = arguments.count
        if !isVariadic && args.count != count {
            let optionalLast = ["log", "round", "import_session", "export_session", "run"].contains(name)
            guard optionalLast && args.count == count - 1 else {
                throw OperationError.invalidArgumentCount(expected: count, got: args.count)
            }
        }
        return try action(args).checked()
    }
}

/// A single catalog serves the command line, expression calls, search, and keypad.
final class OperationRegistry {
    static let shared = OperationRegistry()
    private var operations: [String: CalculatorOperation] = [:]
    private(set) var sorted: [CalculatorOperation] = []
    private(set) var references: [String: CommandReference] = [:]

    private struct SearchEntry {
        let operation: CalculatorOperation
        let parts: [Substring]
        let terms: [Substring]

        init(_ operation: CalculatorOperation, reference: CommandReference?) {
            self.operation = operation
            self.parts = operation.name.split(separator: "_")
            let category = reference?.category ?? operation.category.rawValue
            // Include the searchable category titles from cli.command_parser.
            // Several are different from the group names used by the iOS UI.
            let title: String
            switch category {
            case "arithmetic": title = "Basic Arithmetic"
            case "algebra": title = "Advanced Math"
            case "number_theory": title = "Number Theory & Combinatorics"
            case "matrix": title = "Matrix Operations"
            case "conversion": title = "Unit Conversions"
            case "general": title = "Other Operations"
            default: title = ""
            }
            let content = "\(operation.name) \(category) \(title) \(reference?.help ?? operation.help)"
            self.terms = content.lowercased().split { !$0.isLetter && !$0.isNumber }
        }
    }

    private lazy var searchIndex = sorted.map { SearchEntry($0, reference: references[$0.name]) }

    private init() {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        if let url = bundle.url(forResource: "Commands", withExtension: "json"),
           let data = try? Data(contentsOf: url) {
            references = (try? JSONDecoder().decode([String: CommandReference].self, from: data)) ?? [:]
        }
        registerAllOperations()
        registerAdditionalOperations()
        sorted = operations.values.sorted { $0.name < $1.name }
    }

    private func register<T: MathOperation>(_ type: T.Type) {
        register(type.name, type.arguments, type.category, variadic: type.isVariadic, help: type.help,
                 action: type.execute)
    }

    func register(_ name: String, _ arguments: [String], _ category: OperationCategory,
                  variadic: Bool = false, help: String? = nil,
                  action: @escaping ([Any]) throws -> OperationResult) {
        let summary = help ?? references[name]?.help ?? name.replacingOccurrences(of: "_", with: " ")
        operations[name] = CalculatorOperation(name: name, arguments: arguments, help: summary,
                                             category: category, isVariadic: variadic, action: action)
    }

    func getOperation(name: String) -> CalculatorOperation? { operations[name] }
    func getAllOperationNames() -> [String] { sorted.map(\.name) }
    func getOperations(in category: OperationCategory) -> [(String, CalculatorOperation)] {
        sorted.filter { $0.category == category }.map { ($0.name, $0) }
    }
    func getAvailableCategories() -> [OperationCategory] {
        Array(Set(sorted.map(\.category))).sorted { $0.rawValue < $1.rawValue }
    }
    /// Follow the terminal's exact, prefix, partial name, then word ranking.
    /// The catalog is already alphabetical within each group.
    func searchOperations(query: String) -> [(String, CalculatorOperation)] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if term.isEmpty { return sorted.map { ($0.name, $0) } }
        guard term.utf8.count <= 512 else { return [] }
        let qualified = term.contains("_")
        let words = term.split { $0.isWhitespace || $0 == "_" }
        let fragment = term.replacingOccurrences(of: " ", with: "_")
        var prefixes: [CalculatorOperation] = []
        var related: [CalculatorOperation] = []
        var descriptions: [CalculatorOperation] = []
        for entry in searchIndex {
            let op = entry.operation
            if op.name.hasPrefix(fragment) {
                prefixes.append(op)
            } else if qualified {
                if op.name.contains(term) { related.append(op) }
            } else if entry.parts.contains(where: { $0.hasPrefix(term) || $0.hasSuffix(term) }) {
                related.append(op)
            } else if words.allSatisfy({ word in entry.terms.contains { $0.hasPrefix(word) } }) {
                descriptions.append(op)
            }
        }
        return (prefixes + related + descriptions).map { ($0.name, $0) }
    }

    private static let libraryAliases: [String: [String]] = [
        "√": ["sqrt"], "π": ["pi"], "^": ["power"], "²": ["power"], "!": ["factorial"],
        "+": ["add"], "−": ["subtract"], "-": ["subtract"], "×": ["multiply"], "*": ["multiply"],
        "÷": ["divide"], "/": ["divide"], "%": ["mod"], "∑": ["sum"], "σ": ["std_dev", "pop_std_dev"],
        "average": ["mean", "geometric_mean", "harmonic_mean", "rolling_mean"], "avg": ["mean"],
        "∫": ["integrate", "integrate_symbolic"], "integral": ["integrate", "integrate_symbolic"],
        "temperature": ["celsius_to_fahrenheit", "fahrenheit_to_celsius", "celsius_to_kelvin",
                        "kelvin_to_celsius", "fahrenheit_to_kelvin", "kelvin_to_fahrenheit"]
    ]

    /// Accept common keyboard symbols and everyday names in Library without
    /// changing what counts as a valid command in a saved calculation.
    func libraryMatches(_ query: String) -> [CalculatorOperation] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let names = Self.libraryAliases[term] { return names.compactMap { operations[$0] } }
        return searchOperations(query: term).map(\.1)
    }

    var count: Int { operations.count }

    private func registerAllOperations() {

        // Basic Arithmetic (14 operations)
        register(AddOperation.self)
        register(SubtractOperation.self)
        register(MultiplyOperation.self)
        register(DivideOperation.self)
        register(PowerOperation.self)
        register(SqrtOperation.self)
        register(FactorialOperation.self)
        register(LogOperation.self)
        register(SinOperation.self)
        register(CosOperation.self)
        register(TanOperation.self)
        register(ToRadiansOperation.self)
        register(ToDegreesOperation.self)
        register(AbsOperation.self)

        // Extended Trigonometry (10 operations)
        register(AsinOperation.self)
        register(AcosOperation.self)
        register(AtanOperation.self)
        register(Atan2Operation.self)
        register(SinhOperation.self)
        register(CoshOperation.self)
        register(TanhOperation.self)
        register(AsinhOperation.self)
        register(AcoshOperation.self)
        register(AtanhOperation.self)

        // Advanced Math (8 operations)
        register(CeilOperation.self)
        register(FloorOperation.self)
        register(RoundOperation.self)
        register(TruncOperation.self)
        register(GcdOperation.self)
        register(LcmOperation.self)
        register(ModOperation.self)
        register(ExpOperation.self)

        // Statistics (15 operations)
        register(MeanOperation.self)
        register(MedianOperation.self)
        register(ModeOperation.self)
        register(GeometricMeanOperation.self)
        register(HarmonicMeanOperation.self)
        register(VarianceOperation.self)
        register(PopVarianceOperation.self)
        register(StdDevOperation.self)
        register(PopStdDevOperation.self)
        register(RangeOperation.self)
        register(MinOperation.self)
        register(MaxOperation.self)
        register(SumOperation.self)
        register(ProductOperation.self)
        register(CountOperation.self)

        // Constants (7 operations)
        register(PiOperation.self)
        register(EOperation.self)
        register(GoldenRatioOperation.self)
        register(SpeedOfLightOperation.self)
        register(PlanckOperation.self)
        register(AvogadroOperation.self)
        register(BoltzmannOperation.self)

        // Unit Conversions (38 operations)
        // Temperature
        register(CelsiusToFahrenheitOperation.self)
        register(FahrenheitToCelsiusOperation.self)
        register(CelsiusToKelvinOperation.self)
        register(KelvinToCelsiusOperation.self)
        // Distance
        register(MilesToKilometersOperation.self)
        register(KilometersToMilesOperation.self)
        register(FeetToMetersOperation.self)
        register(MetersToFeetOperation.self)
        register(InchesToCentimetersOperation.self)
        register(CentimetersToInchesOperation.self)
        // Weight
        register(PoundsToKilogramsOperation.self)
        register(KilogramsToPoundsOperation.self)
        // Volume
        register(GallonsToLitersOperation.self)
        register(LitersToGallonsOperation.self)
        // Speed
        register(MphToKphOperation.self)
        register(KphToMphOperation.self)
        // Time
        register(HoursToSecondsOperation.self)
        register(MinutesToSecondsOperation.self)
        register(DaysToHoursOperation.self)
        register(WeeksToDaysOperation.self)
        register(YearsToDaysOperation.self)
        register(SecondsToMillisecondsOperation.self)
        // Data Size
        register(KbToBytesOperation.self)
        register(MbToBytesOperation.self)
        register(GbToBytesOperation.self)
        register(TbToBytesOperation.self)
        register(BytesToKbOperation.self)
        register(BytesToMbOperation.self)
        register(BytesToGbOperation.self)
        register(BytesToTbOperation.self)
        // Energy
        register(JoulesToCaloriesOperation.self)
        register(CaloriesToJoulesOperation.self)
        register(KwhToJoulesOperation.self)
        register(JoulesToKwhOperation.self)
        // Pressure
        register(PsiToPascalOperation.self)
        register(PascalToPsiOperation.self)
        register(BarToPascalOperation.self)
        register(PascalToBarOperation.self)

        // Geometry (15 operations)
        register(DistanceOperation.self)
        register(Distance3dOperation.self)
        register(AreaCircleOperation.self)
        register(CircumferenceOperation.self)
        register(AreaTriangleOperation.self)
        register(AreaTriangleHeronOperation.self)
        register(PythagoreanOperation.self)
        register(PythagoreanSideOperation.self)
        register(AreaRectangleOperation.self)
        register(PerimeterRectangleOperation.self)
        register(AreaSquareOperation.self)
        register(VolumeSphereOperation.self)
        register(SurfaceAreaSphereOperation.self)
        register(VolumeCylinderOperation.self)
        register(AreaRegularPolygonOperation.self)

        // Combinatorics (10 operations)
        register(CombinationsOperation.self)
        register(PermutationsOperation.self)
        register(FibonacciOperation.self)
        register(IsEvenOperation.self)
        register(IsOddOperation.self)
        register(IsPerfectSquareOperation.self)
        register(DigitSumOperation.self)
        register(ReverseNumberOperation.self)

        // Number Theory (15 operations)
        register(IsPrimeNTOperation.self)
        register(PrimeFactorsNTOperation.self)
        register(NextPrimeOperation.self)
        register(PrimeCountOperation.self)
        register(EulerPhiOperation.self)
        register(DivisorsOperation.self)
        register(PerfectNumberOperation.self)
        register(CatalanOperation.self)
        register(BellNumberOperation.self)
        register(StirlingOperation.self)
        register(PartitionOperation.self)
        register(MobiusOperation.self)
        register(TotientOperation.self)

        // Complex Numbers (18 operations)
        register(CaddOperation.self)
        register(CsubOperation.self)
        register(CmulOperation.self)
        register(CdivOperation.self)
        register(MagnitudeOperation.self)
        register(PhaseOperation.self)
        register(ConjugateOperation.self)
        register(PolarOperation.self)
        register(FromPolarOperation.self)
        register(RectangularOperation.self)
        register(CsqrtOperation.self)
        register(CexpOperation.self)
        register(ClogOperation.self)
        register(CsinOperation.self)
        register(CcosOperation.self)
        register(CtanOperation.self)
        register(CpowerOperation.self)
        register(CisOperation.self)
        register(RealPartOperation.self)
        register(ImagPartOperation.self)

        // Variables (6 operations)
        register(SetOperation.self)
        register(PersistOperation.self)
        register(GetOperation.self)
        register(VarsOperation.self)
        register(UnsetOperation.self)
        register(ClearVarsOperation.self)

        // Control Flow (13 operations)
        register(EqOperation.self)
        register(NeqOperation.self)
        register(GtOperation.self)
        register(GteOperation.self)
        register(LtOperation.self)
        register(LteOperation.self)
        register(AndOperation.self)
        register(OrOperation.self)
        register(NotOperation.self)
        register(IfOperation.self)
        register(IsNumberOperation.self)
        register(IsStringOperation.self)
        register(IsBoolOperation.self)

        // User Functions (3 operations)
        register(DefOperation.self)
        register(FuncsOperation.self)
        register(UndefOperation.self)

        // Scripts (2 operations)
        register(RunOperation.self)
        register(EvalOperation.self)

        // Export/Integration (6 operations)
        register(ExportSessionOperation.self)
        register(ImportSessionOperation.self)
        register(ExportVarsOperation.self)
        register(ImportVarsOperation.self)
        register(ExportFuncsOperation.self)
        register(ImportFuncsOperation.self)

        // Matrix Operations (12 operations)
        register(DetOperation.self)
        register(TransposeOperation.self)
        register(EigenvaluesOperation.self)
        register(EigenvectorsOperation.self)
        register(TraceOperation.self)
        register(RankOperation.self)
        register(InverseOperation.self)
        register(MatrixMultiplyOperation.self)
        register(IdentityOperation.self)
        register(ZerosOperation.self)
        register(OnesOperation.self)
        register(DiagonalOperation.self)

        // Calculus (12 operations)
        register(DerivativeOperation.self)
        register(Derivative2Operation.self)
        register(PartialOperation.self)
        register(GradientOperation.self)
        register(DivergenceOperation.self)
        register(LaplacianOperation.self)
        register(IntegrateOperation.self)
        register(IntegrateSymbolicOperation.self)
        register(LimitOperation.self)
        register(TaylorOperation.self)
        register(SeriesOperation.self)
        register(SolveOdeOperation.self)

        // Data Analysis (12 operations)
        register(LoadDataOperation.self)
        register(DescribeDataOperation.self)
        register(CorrelationMatrixOperation.self)
        register(GroupByOperation.self)
        register(DetectOutliersOperation.self)
        register(MissingValuesOperation.self)
        register(PivotTableOperation.self)
        register(RollingMeanOperation.self)
        register(TimeSeriesAnalysisOperation.self)
        register(DataInfoOperation.self)
        register(SaveDataOperation.self)
        register(UniqueValuesOperation.self)

        // Data Transform (11 operations)
        register(FilterDataOperation.self)
        register(NormalizeDataOperation.self)
        register(SortDataOperation.self)
        register(AggregateDataOperation.self)
        register(FillNullsOperation.self)
        register(DropNullsOperation.self)
        register(MergeDataOperation.self)
        register(SampleDataOperation.self)
        register(AddColumnOperation.self)
        register(DropColumnOperation.self)
        register(RenameColumnOperation.self)

        // Plotting (8 operations)
        register(PlotHistOperation.self)
        register(PlotBoxOperation.self)
        register(PlotScatterOperation.self)
        register(PlotHeatmapOperation.self)
        register(PlotOperation.self)
        register(PlotLineOperation.self)
        register(PlotBarOperation.self)
        register(PlotDataOperation.self)
    }
}
