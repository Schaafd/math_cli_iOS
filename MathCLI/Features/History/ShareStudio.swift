import SwiftUI
import CoreTransferable
import ImageIO
import UniformTypeIdentifiers
import UIKit

extension SharedCalculation {
    @MainActor init(_ entry: HistoryEntry) {
        self.init(id: entry.id, expression: entry.command, answer: entry.copyText)
    }
}

/// The system asks for bytes only when a destination is chosen. No private
/// history, session names or temporary documents are left in a cache folder.
nonisolated struct PaperImage: Transferable {
    let image: CGImage

    func png() throws -> Data {
        let bytes = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil)
        else { throw PaperDocument.Problem.drawing }
        CGImageDestinationAddImage(target, image, nil)
        guard CGImageDestinationFinalize(target) else { throw PaperDocument.Problem.drawing }
        return bytes as Data
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { try $0.png() }
            .suggestedFileName("Calculation.png")
    }
}

nonisolated struct PaperPDF: Transferable {
    let document: PaperDocument
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { try $0.document.pdf() }
            .suggestedFileName("Calculations.pdf")
    }
}

nonisolated struct EquationPDF: Transferable {
    let data: Data
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { $0.data }
            .suggestedFileName("Math Zen.pdf")
    }
}

nonisolated struct EquationFile: Transferable {
    let source: String
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: UTType(filenameExtension: "tex", conformingTo: .text) ?? .plainText) {
            Data($0.source.utf8)
        }.suggestedFileName("Math Zen.tex")
    }
}

private nonisolated enum StudioOutput: String, CaseIterable, Sendable {
    case paper = "Paper", latex = "LaTeX", text = "Text"
}

private nonisolated struct StudioRequest: Equatable, Sendable {
    var style = PaperStyle.napkin
    var output: StudioOutput = .paper
    var mathStyle = LaTeXStyle.ivory
    var format = EquationFormat.pretty
    var selection: Set<UUID>
    var answers = true
    var page = 0

    func draw(rows: [SharedCalculation], previous: StudioPreview?) throws -> StudioPreview {
        var layout = self
        layout.page = 0
        if let previous, previous.layout == layout, let document = previous.paper {
            return StudioPreview(request: self, paper: document, image: try document.image(page: page), text: "")
        }
        let selected = rows.filter { selection.contains($0.id) }
        if output == .text {
            var lines: [String] = []
            for row in selected {
                try Task.checkCancellation()
                lines.append(format.equation(row.expression, answer: answers ? row.answer : nil))
            }
            return StudioPreview(request: self, paper: nil, image: nil,
                                 text: lines.joined(separator: format == .markdown ? "\n\n" : "\n"))
        }
        let document = try PaperDocument(rows: selected, style: style, pretty: format == .pretty, answers: answers)
        return StudioPreview(request: self, paper: document, image: try document.image(page: page), text: "")
    }
}

private nonisolated struct StudioPreview: Sendable {
    let request: StudioRequest
    let paper: PaperDocument?
    let image: CGImage?
    let text: String
    var book: LaTeXDocument?
    var layout: StudioRequest {
        var result = request
        result.page = 0
        return result
    }
}

struct ShareStudio: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    // Freeze the input when opening the studio. A newly synced calculation
    // must never silently join an export the user is about to send.
    @State private var rows: [SharedCalculation]
    @State private var options: StudioRequest
    @State private var preview: StudioPreview?
    @State private var error: String?
    @State private var proof: PageProof?
    @State private var choosing = false
    @State private var showSource = false
    @State private var copied = false

    init(rows: [SharedCalculation], startWithLaTeX: Bool = false) {
        _rows = State(initialValue: rows)
        _options = State(initialValue: StudioRequest(output: startWithLaTeX ? .latex : .paper, selection: Set(rows.map(\.id))))
    }

    private var request: StudioRequest {
        var value = options
        if value.output != .text && value.format != .plain { value.format = .pretty }
        return value
    }

    var body: some View {
        GeometryReader { bounds in
            // A short equation page is landscape. Use the width of a tall
            // sheet for it, leaving two columns for longer notebook pages
            // and shallow windows where the controls need to stay beside it.
            let fullWidthMath = options.output == .latex && options.selection.count <= 3
                && bounds.size.height >= max(468, bounds.size.width * 0.8)
            let split = options.output != .text && !fullWidthMath && bounds.size.width >= 520 && typeSize <= .xLarge
            let reserve: CGFloat = split ? 110 : (options.output == .latex ? 358 : 332)
            let height = max(182, min(570, bounds.size.height - reserve))
            ScrollView {
                VStack(spacing: 16) {
                    header(narrow: bounds.size.width < 367)
                    if split {
                        HStack(alignment: .top, spacing: 18) {
                            VStack(spacing: 8) { rendering(height: height) }
                                .frame(maxWidth: .infinity)
                            VStack(spacing: 16) {
                                choices(columns: 2)
                                controls
                            }.frame(width: min(244, bounds.size.width * 0.395))
                        }
                    } else {
                        choices(columns: typeSize >= .xxLarge ? 2 : 4)
                        rendering(height: height)
                        controls
                    }
                }
                .frame(maxWidth: 820)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .frame(maxWidth: .infinity)
            }
        }
        .background(palette.deck.ignoresSafeArea())
        .navigationTitle("Format & share")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let preview, preview.request == request {
                actions(preview)
                    .frame(maxWidth: 660).padding(.horizontal, 16).padding(.vertical, 10)
                    .frame(maxWidth: .infinity).background(.regularMaterial)
            }
        }
        .sheet(isPresented: $choosing) {
            RowSelection(rows: rows, selected: options.selection) { chosen in
                options.selection = chosen
                options.page = 0
            }
        }
        .sheet(isPresented: $showSource) {
            if let book = preview?.book { sourceView(book) }
        }
        .fullScreenCover(item: $proof) { page in PaperLoupe(proof: page) }
        .task(id: request) { await render(request) }
    }

    @ViewBuilder private func header(narrow: Bool) -> some View {
        let arrangement = (typeSize >= .xxLarge || (narrow && rows.count > 1)) ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 16))
        arrangement {
            Picker("Output", selection: Binding(get: { options.output }, set: {
                options.page = 0
                options.output = $0
            })) {
                ForEach(StudioOutput.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }.pickerStyle(.segmented).accessibilityIdentifier("ShareMode")
            if rows.count > 1 {
                Button { choosing = true } label: {
                    Label("\(options.selection.count) of \(rows.count)", systemImage: "checklist")
                        .font(.subheadline.weight(.semibold)).monospacedDigit().fixedSize()
                }
                .buttonStyle(.bordered).tint(palette.digit)
                .accessibilityLabel("Choose calculations, \(options.selection.count) of \(rows.count)")
                .accessibilityIdentifier("ChooseRows")
            }
        }
    }

    @ViewBuilder private var textFormat: some View {
        let picker = Picker("Format", selection: $options.format) {
            ForEach(EquationFormat.allCases) { format in Text(format == .latex ? "TeX" : format.rawValue).tag(format) }
        }.accessibilityIdentifier("TextFormat")
        if typeSize >= .xLarge {
            picker.pickerStyle(.menu).frame(maxWidth: .infinity, alignment: .leading)
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    private var styles: some View {
        HStack(spacing: 8) {
            ForEach(LaTeXStyle.allCases) { style in
                let active = options.mathStyle == style
                Button {
                    options.mathStyle = style
                    options.page = 0
                } label: {
                    VStack(spacing: 6) {
                        EquationSwatch(style: style)
                            .frame(height: 42)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(alignment: .topTrailing) {
                                if active {
                                    Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                                        .foregroundStyle(palette.key, palette.tint).font(.system(size: 16)).padding(3)
                                }
                            }
                            .padding(3)
                            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(active ? palette.tint : .clear, lineWidth: 2))
                        Text(style.rawValue)
                            .font(.caption.weight(active ? .bold : .medium))
                            .foregroundStyle(active ? palette.tint : palette.quiet)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(style.title)
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier("LaTeX." + style.rawValue)
            }
        }
    }

    @ViewBuilder private func choices(columns: Int) -> some View {
        switch options.output {
        case .text: textFormat
        case .latex: styles
        case .paper: papers(columns: columns)
        }
    }

    private func papers(columns: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 12) {
            ForEach(PaperStyle.allCases) { paper in
                let active = options.style == paper
                Button {
                    options.style = paper
                    options.page = 0
                } label: {
                    VStack(spacing: 7) {
                        PaperSwatch(style: paper)
                            .frame(height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                            .overlay(alignment: .topTrailing) {
                                if active {
                                    Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                                        .foregroundStyle(palette.key, palette.tint)
                                        .font(.system(size: 17, weight: .bold)).padding(3)
                                }
                            }
                            .padding(3)
                            .overlay(RoundedRectangle(cornerRadius: 12)
                                .stroke(active ? palette.tint : .clear, lineWidth: 2))
                        Text(paper.rawValue).font(.caption.weight(active ? .bold : .medium))
                            .foregroundStyle(active ? palette.tint : palette.quiet).minimumScaleFactor(0.85)
                    }
                }
                .buttonStyle(.plain).accessibilityLabel(paper.name)
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier("Paper." + paper.rawValue)
            }
        }.sensoryFeedback(.selection, trigger: options.style)
    }

    @ViewBuilder private func rendering(height: CGFloat) -> some View {
        if let preview, preview.request == request {
            if let image = preview.image {
                let book = preview.book
                let clear = book != nil && options.mathStyle == .clear
                let title = preview.paper?.style.name ?? "LaTeX"
                let description = book?.pages[options.page].descriptions.joined(separator: "\n")
                    ?? preview.paper?.pages[options.page].lines.map(\.text).joined(separator: " ") ?? ""
                let total = book?.pages.count ?? preview.paper?.pages.count ?? 0
                Button {
                    proof = PageProof(title: title, image: image, description: description, transparent: clear)
                } label: {
                    Image(decorative: image, scale: 2)
                        .resizable().scaledToFit()
                        .background { if clear { TransparencyGrid() } }
                        .frame(maxWidth: .infinity, maxHeight: height)
                        .shadow(color: .black.opacity(0.17), radius: 10, y: 6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(description)
                .accessibilityHint("Inspect the page full screen")
                .accessibilityIdentifier(book == nil ? "PaperPreview" : "LaTeXPreview")
                if total > 1 { pageSwitcher(total: total) }
            } else {
                Text(verbatim: preview.text).font(.body.monospaced()).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20).background(palette.key, in: RoundedRectangle(cornerRadius: 16))
                    .accessibilityIdentifier("TextPreview")
            }
        } else if let error {
            ContentUnavailableView("Preview unavailable", systemImage: "doc", description: Text(error))
        } else {
            ProgressView("Preparing preview").frame(maxWidth: .infinity, minHeight: 180)
        }
    }

    private func pageSwitcher(total: Int) -> some View {
        HStack(spacing: 18) {
            Button { options.page -= 1 } label: { Label("Previous page", systemImage: "chevron.backward") }
                .disabled(options.page == 0).accessibilityIdentifier("PreviousSharePage")
            Text("\(options.page + 1) / \(total)").font(.callout.monospacedDigit())
            Button { options.page += 1 } label: { Label("Next page", systemImage: "chevron.forward") }
                .disabled(options.page + 1 >= total).accessibilityIdentifier("NextSharePage")
        }.labelStyle(.iconOnly).buttonStyle(.bordered).tint(palette.digit)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            if options.output == .paper {
                Toggle("Typeset equations", isOn: Binding(get: { options.format != .plain }, set: {
                    options.format = $0 ? .pretty : .plain
                    options.page = 0
                })).accessibilityIdentifier("Typeset")
            }
            if rows.contains(where: { $0.answer != nil }) {
                Toggle("Include results", isOn: Binding(get: { options.answers }, set: {
                    options.answers = $0
                    options.page = 0
                })).accessibilityIdentifier("IncludeAnswers")
            }
            if options.output == .latex, let preview, preview.request == request, let book = preview.book {
                Button { showSource = true } label: {
                    HStack {
                        Label("LaTeX source", systemImage: "chevron.left.forwardslash.chevron.right")
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold))
                    }
                    .foregroundStyle(palette.digit)
                    .frame(minHeight: 44).fullControlArea()
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("LaTeXSource")
                if book.fallbackCount > 0 {
                    Label("Some lines are shown as typed. Check for unfinished math or unsupported commands.",
                          systemImage: "info.circle").font(.footnote).foregroundStyle(palette.quiet)
                } else if options.mathStyle == .clear {
                    Text("The PNG has a transparent background. The grid is only a preview.")
                        .font(.footnote).foregroundStyle(palette.quiet)
                }
            }
            Text("Check the preview for private values. Only the selected calculations are shared.")
                .font(.footnote).foregroundStyle(palette.quiet)
        }.padding(16).background(palette.key, in: RoundedRectangle(cornerRadius: 18))
    }

    // The footer sits on glass. Keep the labels on opaque faces so an
    // equation or the keyboard behind the sheet cannot change their contrast.
    private var primaryAction: ProofControl {
        ProofControl(fill: palette.tint, ink: palette.onTint, inset: 9)
    }

    private var secondaryAction: ProofControl {
        ProofControl(fill: palette.utilityKey, ink: palette.digit, inset: 9)
    }

    @ViewBuilder private func actions(_ output: StudioPreview) -> some View {
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            if let image = output.image, let book = output.book {
                let cover = Image(decorative: image, scale: 2)
                let many = book.pages.count > 1
                ShareLink(item: PaperImage(image: image), preview: SharePreview("Equation", image: cover)) {
                    Label(many ? "Page" : "Image", systemImage: "photo")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(primaryAction)
                .accessibilityLabel(many ? "Share this page as PNG" : "Share equation as PNG")
                .accessibilityIdentifier("ShareLaTeXPNG")
                ShareLink(item: EquationPDF(data: book.pdf), preview: SharePreview("Calculations", image: cover)) {
                    Label("PDF", systemImage: "doc.richtext").frame(maxWidth: .infinity)
                }
                .buttonStyle(secondaryAction)
                .accessibilityLabel("Share full PDF")
                .accessibilityIdentifier("ShareLaTeXPDF")
                Button { copyTeX(book) } label: {
                    Label(copied ? "Copied" : "TeX", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(secondaryAction)
                .accessibilityLabel(copied ? "LaTeX copied" : "Copy LaTeX")
                .accessibilityIdentifier("CopyTeX")
            } else if let image = output.image, let paper = output.paper {
                let many = paper.pages.count > 1
                let cover = Image(decorative: image, scale: 2)
                ShareLink(item: PaperImage(image: image), preview: SharePreview(paper.style.name, image: cover)) {
                    Label(many ? "This page" : "Image", systemImage: "photo")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(primaryAction).accessibilityIdentifier("SharePNG")
                ShareLink(item: PaperPDF(document: paper), preview: SharePreview("Calculations", image: cover)) {
                    Label(many ? "Full PDF" : "PDF", systemImage: "doc.richtext").frame(maxWidth: .infinity)
                }.buttonStyle(secondaryAction).accessibilityIdentifier("SharePDF")
            } else {
                Button {
                    UIPasteboard.general.string = output.text
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(secondaryAction).accessibilityIdentifier("CopyFormatted")
                ShareLink(item: output.text) {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(primaryAction).accessibilityIdentifier("ShareText")
            }
        }
        .lineLimit(1).minimumScaleFactor(0.75)
    }

    private func copyTeX(_ book: LaTeXDocument) {
        UIPasteboard.general.string = book.source
        copied = true
        UIAccessibility.post(notification: .announcement, argument: "LaTeX copied")
    }

    private func sourceView(_ book: LaTeXDocument) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Copy the math for a LaTeX editor, or share a complete document with all selected equations.")
                        .font(.subheadline).foregroundStyle(palette.quiet)
                    Text(verbatim: book.source)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(palette.digit)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18).background(palette.key, in: RoundedRectangle(cornerRadius: 16))
                        .accessibilityIdentifier("LaTeXCode")
                    Button { copyTeX(book) } label: {
                        Label(copied ? "Copied" : "Copy LaTeX", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }.buttonStyle(primaryAction)
                    ShareLink(item: EquationFile(source: book.texFile), preview: SharePreview("Math Zen.tex")) {
                        Label("Share .tex file", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(secondaryAction).accessibilityIdentifier("ShareTeXFile")
                }
                .padding(20)
            }
            .background(palette.deck.ignoresSafeArea())
            .navigationTitle("LaTeX source")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { SheetDone(identifier: "CloseTeX") { showSource = false } }
        }
        .tint(palette.tint)
        .presentationDragIndicator(.visible)
    }

    private func typeset(_ next: StudioRequest) async throws -> StudioPreview {
        var layout = next
        layout.page = 0
        let book: LaTeXDocument
        if let previous = preview, previous.layout == layout, let existing = previous.book {
            book = existing
        } else {
            let chosen = rows.filter { next.selection.contains($0.id) }
            book = try await LaTeXDocument.render(rows: chosen, style: next.mathStyle, answers: next.answers)
        }
        let image = try book.image(page: next.page)
        return StudioPreview(request: next, paper: nil, image: image, text: "", book: book)
    }

    private func render(_ next: StudioRequest) async {
        error = nil
        copied = false
        do {
            let result: StudioPreview
            if next.output == .latex {
                result = try await typeset(next)
            } else {
                let job = Task.detached(priority: .userInitiated) { [rows, preview] in
                    try next.draw(rows: rows, previous: preview)
                }
                result = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
            }
            try Task.checkCancellation()
            if next == request { preview = result }
        } catch {
            if !Task.isCancelled && next == request { self.error = error.localizedDescription }
        }
    }
}

private struct TransparencyGrid: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            for row in 0..<Int(ceil(size.height / 9)) {
                for col in stride(from: row % 2, to: Int(ceil(size.width / 9)), by: 2) {
                    context.fill(Path(CGRect(x: col * 9, y: row * 9, width: 9, height: 9)),
                                 with: .color(Color(white: 0.92)))
                }
            }
        }
        .clipped().accessibilityHidden(true)
    }
}

/// VoiceOver reads the button's style and selection. The sample shows
/// the actual paper and two periods of the wave used on exported pages.
private struct EquationSwatch: View {
    let style: LaTeXStyle

    var body: some View {
        Canvas { context, size in
            let width = max(0, min(78, size.width - 42))
            let start = CGPoint(x: (size.width - width) / 2, y: size.height / 2)
            var wave = Path()
            wave.addLines(LaTeXStyle.wave(from: start, width: width, amplitude: -width * 11 / 96))
            let ink = style == .clear ? Color.black : Color(cgColor: style.accent)
            context.stroke(wave, with: .color(ink),
                           style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
        .background {
            if let paper = style.paper { Color(cgColor: paper) }
            else { TransparencyGrid() }
        }
    }
}

private struct PaperSwatch: View {
    let style: PaperStyle
    var body: some View {
        let stock = Color(rgb: Int(style.stock)), ink = Color(rgb: Int(style.ink))
        ZStack {
            stock
            Canvas { ctx, size in
                let w = size.width, h = size.height
                func rule(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ opacity: Double) {
                    ctx.fill(Path(CGRect(x: x, y: y, width: width, height: height)), with: .color(ink.opacity(opacity)))
                }
                switch style {
                case .napkin:
                    rule(0, h/2, w, 1, 0.10)
                    rule(w/2, 0, 1, h, 0.10)
                    ctx.stroke(Path(ellipseIn: CGRect(x: -7, y: -12, width: 33, height: 33)),
                               with: .color(.brown.opacity(0.3)), lineWidth: 1.5)
                case .printer:
                    for y in stride(from: 0, to: h, by: 16) { rule(8, y, w-16, 8, 0.12) }
                    for y in stride(from: 4, to: h, by: 10) {
                        for x in [CGFloat(2), w-6] {
                            ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 4, height: 4)), with: .color(ink))
                        }
                    }
                case .receipt:
                    for x in stride(from: 10, to: w-10, by: 3) {
                        rule(x, h-10, Int(x).isMultiple(of: 2) ? 2 : 1, 6, 0.8)
                    }
                case .blueprint:
                    for y in stride(from: 0, to: h, by: 8) { rule(0, y, w, 0.6, 0.25) }
                    for x in stride(from: 0, to: w, by: 8) { rule(x, 0, 0.6, h, 0.25) }
                }
            }
            Text("πr²").font(.custom(style == .napkin ? "Noteworthy-Bold" : "Menlo-Bold", fixedSize: 18))
                .foregroundStyle(ink).rotationEffect(.degrees(style == .napkin ? -6 : 0))
                .offset(y: style == .receipt ? -3 : 0)
        }.accessibilityHidden(true)
    }
}

private struct RowSelection: View {
    let rows: [SharedCalculation]
    @State var selected: Set<UUID>
    let commit: (Set<UUID>) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Button(selected.count == rows.count ? "Deselect all" : "Select all") {
                    selected = selected.count == rows.count ? [] : Set(rows.map(\.id))
                }.accessibilityIdentifier("SelectAllRows")
                ForEach(rows) { row in
                    let on = selected.contains(row.id)
                    Button {
                        if on { selected.remove(row.id) } else { selected.insert(row.id) }
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                            VStack(alignment: .leading, spacing: 6) {
                                Text(verbatim: row.expression).font(.body.monospaced()).lineLimit(3)
                                if let answer = row.answer {
                                    Text(verbatim: answer).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }.foregroundStyle(.primary)
                        }
                    }.accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .navigationTitle("Calculations")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use \(selected.count)") { commit(selected); dismiss() }
                        .disabled(selected.isEmpty).accessibilityIdentifier("UseRows")
                }
            }
        }
    }
}


private struct PageProof: Identifiable {
    let id = UUID()
    let title: String
    let image: CGImage
    let description: String
    let transparent: Bool
}

/// The full-size proof always uses the same pixels that go to the PNG destination.
private struct PaperLoupe: View {
    @Environment(\.palette) private var palette
    let proof: PageProof
    @State private var scale: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(proof.title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                Button("Done") { dismiss() }
                    .buttonStyle(ProofControl(fill: .white, ink: .black))
                    .accessibilityIdentifier("CloseProof")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            GeometryReader { bounds in
                let zoom = min(4, max(1, scale * pinch))
                let ratio = CGFloat(proof.image.width) / CGFloat(proof.image.height)
                let width = max(1, min(bounds.size.width - 24, (bounds.size.height - 24) * ratio)) * zoom
                ScrollView([.horizontal, .vertical]) {
                    Image(decorative: proof.image, scale: 2).resizable().scaledToFit()
                        .frame(width: width, height: width / ratio)
                        .background { if proof.transparent { Color.white } }
                        .padding(12)
                        .frame(minWidth: bounds.size.width, minHeight: bounds.size.height)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(proof.description)
                        .onTapGesture(count: 2) { scale = scale > 1 ? 1 : 2 }
                        .simultaneousGesture(MagnifyGesture()
                            .updating($pinch) { value, state, _ in state = value.magnification }
                            .onEnded { value in scale = min(4, max(1, scale * value.magnification)) })
                }
                .defaultScrollAnchor(.center)
            }
            HStack(spacing: 12) {
                Button { scale = max(1, scale - 0.5) } label: {
                    Label("Zoom out", systemImage: "minus.magnifyingglass")
                }.disabled(scale <= 1)
                Button("Fit") { scale = 1 }
                    .buttonStyle(ProofControl(fill: palette.glow, ink: .black))
                    .accessibilityLabel("Fit to screen")
                    .accessibilityValue(Text(Double(scale), format: .percent.precision(.fractionLength(0))))
                    .accessibilityIdentifier("ResetZoom")
                Button { scale = min(4, scale + 0.5) } label: {
                    Label("Zoom in", systemImage: "plus.magnifyingglass")
                }.disabled(scale >= 4).accessibilityIdentifier("ZoomIn")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(ProofControl(fill: Color(white: 0.15), ink: .white))
            .padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity)
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .accessibilityAction(.escape) { dismiss() }
    }
}

/// Keep the same contrast in the share sheet and the full-screen proof.
private struct ProofControl: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.palette) private var palette
    let fill: Color
    let ink: Color
    var inset: CGFloat = 16

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(enabled ? ink : Color(white: 0.68))
            .padding(.horizontal, inset).padding(.vertical, 8)
            .frame(minWidth: 56, minHeight: 46)
            .background(enabled ? fill : Color(white: 0.08), in: Capsule())
            .overlay {
                if palette.contrast && enabled {
                    Capsule().strokeBorder(ink, lineWidth: 1.6)
                }
            }
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
