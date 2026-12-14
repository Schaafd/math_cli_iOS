import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The calculator and the terminal send the same selected rows through the
/// phone's typesetter. This process takes no paths and never opens a notebook.
enum DeskEquations {
    enum Format: String, CaseIterable, Decodable {
        case png, pdf, tex

        var type: UTType {
            switch self {
            case .pdf: .pdf
            case .png: .png
            case .tex: UTType(filenameExtension: "tex", conformingTo: .text) ?? .plainText
            }
        }

        func data(_ book: LaTeXDocument) throws -> Data {
            switch self {
            case .pdf: return book.pdf
            case .tex: return Data(book.texFile.utf8)
            case .png:
                guard book.pages.count == 1 else { throw Problem.multiplePages }
                let image = try book.image(page: 0)
                guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
                else { throw LaTeXDocument.Problem.drawing }
                return data
            }
        }
    }

    private struct Job: Decodable {
        struct Row: Decodable { var expression: String; var answer: String? }
        var style: String
        var format: Format
        var rows: [Row]
    }

    private enum Problem: Error { case invalid, multiplePages }

    static func renderInput() -> Never {
        NSApplication.shared.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do {
                var bytes = Data()
                while let chunk = try FileHandle.standardInput.read(upToCount: 65536), !chunk.isEmpty {
                    bytes.append(chunk)
                    guard bytes.count <= 1_000_000 else { throw Problem.invalid }
                }
                let job = try JSONDecoder().decode(Job.self, from: bytes)
                guard let style = LaTeXStyle.allCases.first(where: { $0.rawValue.lowercased() == job.style }),
                      (1...500).contains(job.rows.count) else { throw Problem.invalid }
                let rows = job.rows.map { SharedCalculation(expression: $0.expression, answer: $0.answer) }
                let book = try await LaTeXDocument.render(rows: rows, style: style, answers: true)
                let data = try job.format.data(book)
                try FileHandle.standardOutput.write(contentsOf: data)
                exit(0)
            } catch Problem.multiplePages { exit(3) }
            catch { exit(2) }
        }
        RunLoop.main.run(until: Date().addingTimeInterval(60))
        exit(1)
    }
}

struct DeskEquationPanel: View {
    @Environment(\.dismiss) private var dismiss
    let row: SharedCalculation
    @State private var style = LaTeXStyle.ivory
    @State private var answers = true
    @State private var book: LaTeXDocument?
    @State private var image: CGImage?
    @State private var problem: String?
    @State private var copied = false

    private struct Options: Equatable { let style: LaTeXStyle; let answers: Bool }

    var body: some View {
        let options = Options(style: style, answers: answers)
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("LaTeX").font(.title2.bold())
                Spacer()
                if row.answer != nil { Toggle("Include result", isOn: $answers) }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Picker("Page", selection: $style) {
                ForEach(LaTeXStyle.allCases) { page in Text(page.rawValue).tag(page) }
            }
            .pickerStyle(.segmented).labelsHidden()
            if let image, let book {
                Image(decorative: image, scale: 2)
                    .resizable().scaledToFit()
                    .background { if style == .clear { Color.white } }
                    .frame(maxWidth: .infinity, maxHeight: 320)
                    .accessibilityLabel(book.pages[0].descriptions.joined())
                    .shadow(color: .black.opacity(0.15), radius: 6, y: 4)
                ScrollView {
                    Text(verbatim: book.source).textSelection(.enabled)
                        .font(.body.monospaced())
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .frame(height: 72)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                if book.fallbackCount > 0 {
                    Text("Shown as typed. Check for unfinished math or unsupported commands.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                HStack {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(book.source, forType: .string)
                        copied = true
                    } label: {
                        Label(copied ? "Copied" : "Copy LaTeX", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.borderedProminent)
                    Spacer()
                    ForEach(DeskEquations.Format.allCases, id: \.rawValue) { format in
                        Button("Save ." + format.rawValue) { save(book, as: format) }
                    }
                }
            } else if problem == nil {
                ProgressView("Preparing preview").frame(maxWidth: .infinity, minHeight: 210)
            }
            if let problem { Text(problem).foregroundStyle(.secondary) }
        }
        .padding(22)
        .frame(width: 580)
        .task(id: options) {
            image = nil
            book = nil
            copied = false
            problem = nil
            do {
                let result = try await LaTeXDocument.render(rows: [row], style: options.style, answers: options.answers)
                try Task.checkCancellation()
                image = try result.image(page: 0)
                book = result
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }

    private func save(_ book: LaTeXDocument, as format: DeskEquations.Format) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Math Zen." + format.rawValue
        panel.allowedContentTypes = [format.type]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try format.data(book).write(to: url, options: .atomic)
            problem = nil
        } catch { problem = error.localizedDescription }
    }
}
