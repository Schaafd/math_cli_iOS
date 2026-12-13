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

private nonisolated struct StudioRequest: Equatable, Sendable {
    var style = PaperStyle.napkin
    var textMode = false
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
        if textMode {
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
    @State private var copied = false

    init(rows: [SharedCalculation]) {
        _rows = State(initialValue: rows)
        _options = State(initialValue: StudioRequest(selection: Set(rows.map(\.id))))
    }

    private var request: StudioRequest {
        var value = options
        if !value.textMode && value.format != .plain { value.format = .pretty }
        return value
    }

    var body: some View {
        GeometryReader { bounds in
            let split = !options.textMode && bounds.size.width >= 520 && typeSize <= .xLarge
            let height = max(228, min(570, bounds.size.height - (split ? 110 : 332)))
            ScrollView {
                VStack(spacing: 16) {
                    header
                    if split {
                        HStack(alignment: .top, spacing: 18) {
                            VStack(spacing: 8) { rendering(height: height) }
                                .frame(maxWidth: .infinity)
                            VStack(spacing: 16) {
                                papers(columns: 2)
                                controls
                            }.frame(width: min(244, bounds.size.width * 0.395))
                        }
                    } else {
                        if options.textMode { textFormat }
                        else { papers(columns: typeSize >= .xxLarge ? 2 : 4) }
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
        .fullScreenCover(item: $proof) { page in PaperLoupe(proof: page) }
        .task(id: request) { await render(request) }
    }

    @ViewBuilder private var header: some View {
        let arrangement = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 16))
        arrangement {
            Picker("Output", selection: $options.textMode) {
                Text("Paper").tag(false)
                Text("Text").tag(true)
            }.pickerStyle(.segmented).accessibilityIdentifier("ShareMode")
            if rows.count > 1 {
                Button { choosing = true } label: {
                    Label("\(options.selection.count) of \(rows.count)", systemImage: "checklist")
                        .font(.subheadline.weight(.semibold)).monospacedDigit().fixedSize()
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Choose calculations, \(options.selection.count) of \(rows.count)")
                .accessibilityIdentifier("ChooseRows")
            }
        }
    }

    @ViewBuilder private var textFormat: some View {
        let picker = Picker("Format", selection: $options.format) {
            ForEach(EquationFormat.allCases) { format in Text(format.rawValue).tag(format) }
        }.accessibilityIdentifier("TextFormat")
        if typeSize >= .xLarge {
            picker.pickerStyle(.menu).frame(maxWidth: .infinity, alignment: .leading)
        } else {
            picker.pickerStyle(.segmented)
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
            if let paper = preview.paper, let image = preview.image {
                let description = paper.pages[options.page].lines.map(\.text).joined(separator: " ")
                Button {
                    proof = PageProof(title: paper.style.name, image: image, description: description)
                } label: {
                    Image(decorative: image, scale: 2)
                        .resizable().scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: height)
                        .shadow(color: .black.opacity(0.17), radius: 10, y: 6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(description)
                .accessibilityHint("Inspect the page full screen")
                .accessibilityIdentifier("PaperPreview")
                if paper.pages.count > 1 {
                    HStack(spacing: 18) {
                        Button { options.page -= 1 } label: {
                            Label("Previous page", systemImage: "chevron.backward")
                        }.disabled(options.page == 0)
                        Text("\(options.page + 1) / \(paper.pages.count)").font(.callout.monospacedDigit())
                        Button { options.page += 1 } label: {
                            Label("Next page", systemImage: "chevron.forward")
                        }.disabled(options.page + 1 >= paper.pages.count)
                    }.labelStyle(.iconOnly).buttonStyle(.bordered)
                }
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

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !options.textMode {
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
            Text("Check the preview for private values. Only the selected calculations are shared.")
                .font(.footnote).foregroundStyle(palette.quiet)
        }.padding(16).background(palette.key, in: RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder private func actions(_ output: StudioPreview) -> some View {
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            if let image = output.image, let paper = output.paper {
                let many = paper.pages.count > 1
                let cover = Image(decorative: image, scale: 2)
                ShareLink(item: PaperImage(image: image), preview: SharePreview(paper.style.name, image: cover)) {
                    Label(many ? "This page" : "Image", systemImage: "photo").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).accessibilityIdentifier("SharePNG")
                ShareLink(item: PaperPDF(document: paper), preview: SharePreview("Calculations", image: cover)) {
                    Label(many ? "Full PDF" : "PDF", systemImage: "doc.richtext").frame(maxWidth: .infinity)
                }.buttonStyle(.bordered).accessibilityIdentifier("SharePDF")
            } else {
                Button {
                    UIPasteboard.general.string = output.text
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.bordered).accessibilityIdentifier("CopyFormatted")
                ShareLink(item: output.text) {
                    Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).accessibilityIdentifier("ShareText")
            }
        }.controlSize(.large).font(.headline)
    }

    private func render(_ next: StudioRequest) async {
        error = nil
        copied = false
        let job = Task.detached(priority: .userInitiated) { [rows, preview] in
            try next.draw(rows: rows, previous: preview)
        }
        do {
            let result = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
            try Task.checkCancellation()
            if next == request { preview = result }
        } catch {
            if !Task.isCancelled && next == request { self.error = error.localizedDescription }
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
                        .padding(12)
                        .frame(minWidth: bounds.size.width, minHeight: bounds.size.height)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(proof.description)
                        .onTapGesture(count: 2) { scale = scale > 1 ? 1 : 2 }
                        .simultaneousGesture(MagnifyGesture()
                            .updating($pinch) { value, state, _ in state = value.magnification }
                            .onEnded { value in scale = min(4, max(1, scale * value.magnification)) })
                }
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

/// Give the viewer its own opaque controls. Material and inherited tints
/// otherwise change contrast as the user pans between dark and light stock.
private struct ProofControl: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    let fill: Color
    let ink: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(enabled ? ink : Color(white: 0.68))
            .padding(.horizontal, 16).padding(.vertical, 8)
            .frame(minWidth: 56, minHeight: 46)
            .background(enabled ? fill : Color(white: 0.08), in: Capsule())
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
