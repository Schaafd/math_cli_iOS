import SwiftUI

enum RecipePack: String, CaseIterable, Identifiable {
    case essentials = "Everyday"
    case geometry = "Geometry"
    case analysis = "Data analysis"
    case motion = "Motion"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .essentials: "percent"
        case .geometry: "triangle"
        case .analysis: "chart.xyaxis.line"
        case .motion: "speedometer"
        }
    }

    var examples: String {
        switch self {
        case .essentials: "Percentages and equal shares"
        case .geometry: "Triangles, circles, cylinders and distance"
        case .analysis: "Weighted mean, z-score and interpolation"
        case .motion: "Speed, acceleration and kinetic energy"
        }
    }

    var cards: [Recipe] {
        switch self {
        case .essentials:
            [
                Recipe("Percentage change", "({new} - {original}) / abs({original}) * 100", ["120", "80"], unit: "%", illustration: .change),
                Recipe("Share of a total", "{part} / {total} * 100", ["18", "72"], unit: "%", illustration: .share),
                Recipe("Split evenly", "{total} / {people}", ["84", "4"], illustration: .split)
            ]
        case .geometry:
            [
                Recipe("Right triangle · hypotenuse", "sqrt({base}^2 + {height}^2)", ["3", "4"], illustration: .triangle),
                Recipe("Circle area", "pi * {radius}^2", ["5"], illustration: .circle),
                Recipe("Cylinder volume", "pi * {radius}^2 * {height}", ["2", "8"], illustration: .cylinder),
                Recipe("Distance between points", "sqrt(({x2}-{x1})^2 + ({y2}-{y1})^2)", ["4", "1", "6", "2"], illustration: .distance)
            ]
        case .analysis:
            [
                Recipe("Weighted mean", "({a}*{weight_a} + {b}*{weight_b}) / ({weight_a} + {weight_b})", ["82", "2", "94", "3"], illustration: .weights),
                Recipe("Z-score", "({value} - {mean}) / {deviation}", ["24", "18", "3"], illustration: .standardScore),
                Recipe("Linear interpolation", "{y1} + ({x}-{x1}) * ({y2}-{y1}) / ({x2}-{x1})", ["6", "4", "2", "10", "6"], illustration: .interpolation)
            ]
        case .motion:
            [
                Recipe("Average speed", "{distance} / {time}", ["120", "2"], unit: " m/s", illustration: .speed),
                Recipe("Acceleration", "({final_velocity} - {initial_velocity}) / {time}", ["30", "10", "5"], unit: " m/s²", illustration: .acceleration),
                Recipe("Kinetic energy", "0.5 * {mass} * {speed}^2", ["10", "4"], unit: " J", illustration: .energy)
            ]
        }
    }
}

struct Recipe: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var formula: String
    var defaults: [String]
    var unit: String
    enum Illustration: String, Codable {
        case change, share, split, triangle, circle, cylinder, distance
        case weights, standardScore, interpolation, speed, acceleration, energy
    }
    var illustration: Illustration?

    init(_ name: String, _ formula: String, _ defaults: [String] = [], unit: String = "",
         illustration: Illustration? = nil) {
        self.id = UUID()
        self.name = name
        self.formula = formula
        self.defaults = defaults
        self.unit = unit
        self.illustration = illustration
    }

    /// Only numeric parameters are substituted, so an entry cannot add a
    /// pipeline, assignment or file operation. Repeated names share one field.
    func parameters() throws -> [String] {
        guard !formula.isEmpty, formula.utf8.count <= 512 else {
            throw OperationError.invalidValue("Use a formula of up to 512 bytes.")
        }
        var names: [String] = []
        var field: String?
        for c in formula {
            if c == "{" && field == nil { field = "" }
            else if c == "}" {
                guard let key = field, CommandText.valid(key) else {
                    throw OperationError.invalidValue("Put a name like {width} inside each pair of braces.")
                }
                if !names.contains(key) { names.append(key) }
                field = nil
            } else if field != nil { field?.append(c) }
        }
        guard field == nil, names.count <= 12 else { throw OperationError.invalidValue("Use up to 12 fields and close each brace.") }
        return names
    }

    func equation(_ values: [String: String], validating: Bool = false) throws -> String {
        try prepare(values, validating: validating).expression
    }

    func prepare(_ values: [String: String], validating: Bool = false) throws
        -> (expression: String, numbers: [String: Double]) {
        var expanded = formula
        var numbers: [String: Double] = [:]
        for key in try parameters() {
            let value = validating ? "1" : (values[key] ?? "").trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: ",", with: ".")
            guard value.utf8.count <= 48, let number = Double(value), number.isFinite,
                  value.allSatisfy({ "0123456789eE.-+".contains($0) }) else {
                throw OperationError.invalidValue("Enter a number for \(key.replacingOccurrences(of: "_", with: " ")).")
            }
            numbers[key] = number
            expanded = expanded.replacingOccurrences(of: "{\(key)}", with: "(" + value + ")")
        }
        if !validating && !defaults.isEmpty { try validateGuidedInputs(numbers) }
        _ = try Formula.parse(expanded)
        return (expanded, numbers)
    }

    /// Only draw a valid guided example. Personal formulas can use any field
    /// names without inheriting another calculator’s units or illustration.
    func sketch(_ values: [String: Double], answer: Double) -> RecipeSketch? {
        guard let illustration, answer.isFinite, let names = try? parameters(),
              names.allSatisfy({ values[$0]?.isFinite == true }) else { return nil }
        func n(_ key: String) -> Double { values[key] ?? 0 }
        switch illustration {
        case .change: return .comparison(n("original"), n("new"))
        case .share:
            if (0...100).contains(answer) { return .portion(answer / 100, divisions: 0) }
            return .comparison(n("total"), n("part"))
        case .split: return .split(n("people"))
        case .triangle: return .triangle(n("base"), n("height"))
        case .circle: return .circle
        case .cylinder: return .cylinder(n("radius"), n("height"))
        case .distance: return .triangle(n("x2") - n("x1"), n("y2") - n("y1"))
        case .weights: return .comparison(n("weight_a"), n("weight_b"))
        case .standardScore: return .normalCurve(answer)
        case .interpolation:
            let t = (n("x") - n("x1")) / (n("x2") - n("x1"))
            if t < 0 { return .segment(from: answer, to: n("y2"), fraction: 0) }
            if t > 1 { return .segment(from: n("y1"), to: answer, fraction: 1) }
            return .segment(from: n("y1"), to: n("y2"), fraction: t)
        case .speed: return .segment(from: 0, to: n("distance"), fraction: 1)
        case .acceleration: return .segment(from: n("initial_velocity"), to: n("final_velocity"), fraction: 1)
        case .energy: return .quadratic
        }
    }

    // Constraints apply only to the packaged calculators. A user-created
    // expression is free to give any meaning to "time", "radius" and so on.
    private func validateGuidedInputs(_ values: [String: Double]) throws {
        if let count = values["people"], count < 1 || count.rounded() != count {
            throw OperationError.invalidValue("Enter a whole number of people, at least 1.")
        }
        for name in ["time", "mass", "radius", "height", "base", "deviation"] {
            if let n = values[name], n <= 0 {
                throw OperationError.invalidValue("Use a positive value for \(name).")
            }
        }
        for name in ["speed", "distance", "weight_a", "weight_b"] {
            if let n = values[name], n < 0 {
                let label = name.replacingOccurrences(of: "_", with: " ").capitalized
                throw OperationError.invalidValue("\(label) cannot be negative.")
            }
        }
        if values["weight_a"] == 0 && values["weight_b"] == 0 {
            throw OperationError.invalidValue("At least one weight must be positive.")
        }
        if let x1 = values["x1"], values["x"] != nil && x1 == values["x2"] {
            throw OperationError.invalidValue("Use different values for x1 and x2.")
        }
        if values["original"] == 0 {
            throw OperationError.invalidValue("Percentage change needs a nonzero original value.")
        }
        if values["part"] != nil && values["total"] == 0 {
            throw OperationError.invalidValue("Enter a nonzero total.")
        }
    }

    func fieldTitle(_ key: String) -> String {
        let title = key.replacingOccurrences(of: "_", with: " ").capitalized
        guard !defaults.isEmpty else { return title }
        switch key {
        case "distance": return title + " (m)"
        case "time": return title + " (s)"
        case "initial_velocity", "final_velocity", "speed": return title + " (m/s)"
        case "mass": return title + " (kg)"
        case "deviation": return "Standard deviation"
        default: return title
        }
    }

    func example() -> [String: String] {
        let names = (try? parameters()) ?? []
        return Dictionary(uniqueKeysWithValues: zip(names, defaults))
    }

    func readyToSave() throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.count <= 80 else {
            throw OperationError.invalidValue("Give the recipe a name of up to 80 characters.")
        }
        _ = try equation([:], validating: true)
    }
}

@MainActor
@Observable
final class RecipeBook {
    static let shared = RecipeBook()
    static let storageKey = "MathCLI.Recipes"
    private let defaults: UserDefaults
    private(set) var items: [Recipe]
    private(set) var unreadable = false

    init(defaults: UserDefaults? = nil) {
        let prefs = defaults ?? WorkspaceDefaults.current
        self.defaults = prefs
        if let data = prefs.data(forKey: Self.storageKey) {
            do { items = try JSONDecoder().decode([Recipe].self, from: data) }
            catch { items = []; unreadable = true }
        } else { items = [] }
    }

    func save(_ recipe: Recipe, access: FeatureAccess) throws {
        try recipe.readyToSave()
        var next = items
        if let index = next.firstIndex(where: { $0.id == recipe.id }) {
            next[index] = recipe
        } else {
            guard access.mayAddRecipe(currentCount: items.count) else {
                throw OperationError.invalidValue("The free library includes three recipes. Pro unlocks more slots.")
            }
            next.append(recipe)
        }
        try store(next)
    }

    func remove(_ recipe: Recipe) throws { try store(items.filter { $0.id != recipe.id }) }

    private func store(_ next: [Recipe]) throws {
        guard !unreadable else { throw OperationError.invalidValue("Can’t read saved recipes. Your library hasn’t been replaced.") }
        let data = try JSONEncoder().encode(next)
        defaults.set(data, forKey: Self.storageKey)
        items = next
    }
}

struct RecipesView: View {
    @Environment(ProStore.self) private var store
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var book = RecipeBook.shared
    @State private var editing: Recipe?
    @State private var deleting: Recipe?
    @State private var problem: String?
    var body: some View {
        List {
            Section {
                ForEach(book.items) { recipe in
                    NavigationLink { RecipeForm(recipe: recipe, pack: .essentials) } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(recipe.name).font(.headline)
                            Text(recipe.formula).font(.system(.subheadline, design: .monospaced))
                                .lineLimit(2).truncationMode(.middle).foregroundStyle(palette.quiet)
                        }.padding(.vertical, 4)
                    }
                        .accessibilityIdentifier("PersonalRecipe." + recipe.name)
                        .swipeActions {
                            Button(role: .destructive) { deleting = recipe } label: { Label("Delete", systemImage: "trash") }
                            Button { editing = recipe } label: { Label("Edit", systemImage: "pencil") }.tint(.blue)
                        }
                }
                if store.access.mayAddRecipe(currentCount: book.items.count) {
                    Button { editing = Recipe("", "") } label: { Label("New recipe", systemImage: "plus") }
                        .accessibilityIdentifier("NewRecipe")
                } else {
                    NavigationLink { UpgradeView() } label: { Label("More saved recipes with Pro", systemImage: "lock") }
                }
            } header: {
                HStack {
                    Text("My recipes")
                    Spacer()
                    if !store.access.pro {
                        let count = book.items.count
                        Text(count > FeatureAccess.includedRecipes ? "\(count) saved" :
                             "\(count) of \(FeatureAccess.includedRecipes) free")
                            .monospacedDigit().font(.footnote)
                    }
                }
            } footer: {
                if book.unreadable { Text("Existing recipes couldn’t be read. Your library is unchanged.") }
                else if !store.access.pro && book.items.count >= FeatureAccess.includedRecipes {
                    Text("Your existing recipes always stay available. Pro lets you add more.")
                        .foregroundStyle(palette.quiet)
                }
            }
            Section("Calculation packs") {
                ForEach(RecipePack.allCases) { pack in
                    let unlocked = store.access.allows(pack)
                    NavigationLink {
                        if unlocked { PackList(pack: pack) }
                        else { UpgradeView() }
                    } label: {
                        HStack(alignment: .center, spacing: 12) {
                            if !typeSize.isAccessibilitySize {
                                RecipeIllustration(sketch: .badge(for: pack))
                                    .frame(width: 42, height: 38)
                                    .frame(width: 48, height: 48)
                                    .background(palette.screen, in: RoundedRectangle(cornerRadius: 14))
                            }
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(pack.rawValue).font(.headline)
                                    Spacer(minLength: 0)
                                    if !unlocked { LockLabel() }
                                    if pack == .essentials && !store.access.pro {
                                        Text("Free").font(.caption.bold()).foregroundStyle(palette.tint)
                                    }
                                }
                                Text(pack.examples)
                                    .font(.subheadline).foregroundStyle(palette.quiet)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.vertical, 5)
                    }
                    .accessibilityIdentifier("Pack." + pack.rawValue)
                }
            }
        }
        .contentMargins(.top, 12)
        .sheet(item: $editing) { recipe in
            NavigationStack { RecipeEditor(recipe: recipe, book: book) }
        }
        .confirmationDialog("Delete this recipe?", isPresented: Binding(get: { deleting != nil }, set: { _ in deleting = nil }), presenting: deleting) { recipe in
            Button("Delete recipe", role: .destructive) {
                do { try book.remove(recipe) } catch { problem = error.localizedDescription }
            }
        }
        .alert("Can’t change recipes", isPresented: Binding(get: { problem != nil }, set: { _ in problem = nil })) {
            Button("OK", role: .cancel) {}
        } message: { Text(problem ?? "") }
    }
}

private struct PackList: View {
    @Environment(ProStore.self) private var store
    let pack: RecipePack
    var body: some View {
        if store.access.allows(pack) {
            List(pack.cards, id: \.name) { recipe in
                NavigationLink(recipe.name) { RecipeForm(recipe: recipe, pack: pack) }
                    .accessibilityIdentifier("Recipe." + recipe.name)
            }.navigationTitle(pack.rawValue)
        } else { UpgradeView() }
    }
}

struct RecipeEditor: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @Environment(ProStore.self) private var store
    @State var recipe: Recipe
    let book: RecipeBook
    @State private var problem: String?
    var body: some View {
        Form {
            Section {
                TextField("Recipe name", text: $recipe.name).accessibilityIdentifier("RecipeName")
                TextField("Formula", text: $recipe.formula, axis: .vertical)
                    .font(.system(.body, design: .monospaced))
                    .lineLimit(2...8).autocorrectionDisabled().textInputAutocapitalization(.never)
                    .accessibilityIdentifier("RecipeFormula")
            } footer: {
                Text("Use braces for inputs. For example, {width} * {height} gives you two number fields.")
                    .foregroundStyle(palette.quiet)
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.primary)
            }
        }
        .navigationTitle("Save formula").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    do { try book.save(recipe, access: store.access); dismiss() }
                    catch { problem = error.localizedDescription }
                }
                .accessibilityIdentifier("SaveRecipe")
            }
        }
    }
}

struct RecipeForm: View {
    @Environment(CalculatorViewModel.self) private var model
    @Environment(ProStore.self) private var store
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("decimalPlaces") private var places = 10
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var focused: String?
    let recipe: Recipe
    let pack: RecipePack
    @State private var fields: [String: String]
    @State private var problem: String?

    init(recipe: Recipe, pack: RecipePack) {
        self.recipe = recipe
        self.pack = pack
        _fields = State(initialValue: recipe.example())
    }

    var body: some View {
        if store.access.allows(pack) {
            let keys = (try? recipe.parameters()) ?? []
            let calculation = try? recipe.prepare(fields)
            let number = calculation.flatMap { model.engine.preview($0.expression) }
            Form {
                Section {
                    preview(number, values: calculation?.numbers)
                        .padding(18).foregroundStyle(.white)
                        .background(palette.screen, in: RoundedRectangle(cornerRadius: 22))
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                if !keys.isEmpty {
                    Section {
                        ForEach(keys, id: \.self) { key in
                            let title = recipe.fieldTitle(key)
                            LabeledContent(title) {
                                HStack(spacing: 12) {
                                    TextField("Value", text: Binding(get: { fields[key] ?? "" }, set: { fields[key] = $0; problem = nil }))
                                        .font(.system(.title3, design: .rounded, weight: .medium)).monospacedDigit()
                                        .foregroundStyle(palette.tint)
                                        .multilineTextAlignment(.trailing)
                                        .keyboardType(.numbersAndPunctuation)
                                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                                        .focused($focused, equals: key)
                                        .submitLabel(key == keys.last ? .done : .next)
                                        .onSubmit {
                                            if let i = keys.firstIndex(of: key), i + 1 < keys.count { focused = keys[i + 1] }
                                            else { focused = nil }
                                        }
                                        .accessibilityLabel(title)
                                        .accessibilityIdentifier("RecipeField." + key)
                                    if recipe.illustration == .split && key == "people",
                                       let count = Int(fields[key] ?? ""), (1...1_000_000).contains(count) {
                                        Stepper("Number of people", value: Binding(
                                            get: { count },
                                            set: { fields[key] = String($0); focused = nil; problem = nil }
                                        ), in: 1...1_000_000)
                                        .labelsHidden().fixedSize()
                                        .accessibilityValue(String(count))
                                        .accessibilityIdentifier("PeopleStepper")
                                    }
                                }
                            }
                        }
                    } header: {
                        if keys.count > 1 { Text("Inputs") }
                    }
                }
                Section {
                    Button {
                        guard store.access.allows(pack) else { return }
                        do {
                            let input = try recipe.equation(fields)
                            if !recipe.defaults.isEmpty && number == nil {
                                problem = "Check the inputs. This result can’t be calculated."
                                return
                            }
                            model.use(input)
                        } catch { problem = error.localizedDescription }
                    } label: {
                        Label("Use calculation", systemImage: "arrow.down.left.square")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .accessibilityIdentifier("ApplyRecipe")
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.circle")
                            .foregroundStyle(.primary).accessibilityIdentifier("RecipeError")
                    }
                } footer: {
                    Text("Review the expression on the keypad. Press equals to add it to your notebook.")
                        .foregroundStyle(palette.quiet)
                }
            }
            .contentMargins(.top, 12)
            .navigationTitle(recipe.name)
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
        } else { UpgradeView() }
    }

    @ViewBuilder
    private func preview(_ number: OperationResult?, values: [String: Double]?) -> some View {
        let text = number.map { $0.displayed(places: places) + recipe.unit } ?? "—"
        let formula = Text(recipe.formula)
            .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
            .foregroundStyle(palette.glow)
        let answer = VStack(alignment: .trailing, spacing: 4) {
            Text("Preview").font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.glow).accessibilityHidden(true)
            Text(text)
                .font(.system(.largeTitle, design: .rounded, weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.55).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.numericText())
                .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: text)
                .accessibilityLabel("Preview " + text)
                .accessibilityIdentifier("RecipePreview")
        }

        let stacked = VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                if recipe.illustration != nil && !typeSize.isAccessibilitySize && text.count <= 12 {
                    ZStack {
                        if let values, let result = number?.scalar,
                           let sketch = recipe.sketch(values, answer: result) {
                            RecipeIllustration(sketch: sketch)
                        }
                    }.frame(width: 84, height: 68)
                }
                answer.frame(maxWidth: .infinity, alignment: .trailing)
            }
            formula.fixedSize(horizontal: false, vertical: true)
        }
        if recipe.illustration == nil && !typeSize.isAccessibilitySize {
            // Leave space above the keyboard on the outer display. Measure
            // both texts at natural width before choosing the inline version.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    formula.fixedSize()
                    Spacer(minLength: 16)
                    answer.fixedSize()
                }
                stacked
            }
        } else {
            stacked
        }
    }
}
