import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// A saved graph owns its samples. Moving the cursor and exporting the
/// data work even if the original table or function has since changed.
struct PlotInspector: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("decimalPlaces") private var places = 10
    @State private var index: Int
    @State private var copied = false
    @State private var export: MathCLITextDocument?
    @State private var exporting = false
    @State private var issue: String?
    let graph: PlotSnapshot

    init(graph: PlotSnapshot) {
        self.graph = graph
        _index = State(initialValue: graph.points.count / 2)
    }

    var body: some View {
        GeometryReader { proxy in
            let regions = WorkspaceGeometry.divisions(in: proxy)
            let panes = WorkspaceGeometry.resolve(size: proxy.size, regular: false, mode: .automatic,
                                                  typing: false, divisions: regions)
            if !regions.isEmpty {
                ZStack(alignment: .topLeading) {
                    graphPanel
                        .frame(width: panes.display.width, height: panes.display.height)
                        .position(x: panes.display.midX, y: panes.display.midY)
                    readout
                        .frame(width: panes.controls.width, height: panes.controls.height)
                        .position(x: panes.controls.midX, y: panes.controls.midY)
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            } else if proxy.size.width >= 630 && proxy.size.width > proxy.size.height * 1.35 {
                HStack(spacing: 4) {
                    graphPanel
                    readout.frame(width: min(418, max(275, proxy.size.width * 0.38)))
                }
            } else {
                VStack(spacing: 8) {
                    graphPanel
                    readout.frame(height: min(typeSize.isAccessibilitySize ? 390 : 292, proxy.size.height * 0.43))
                }
            }
        }
        .padding(8)
        .foregroundStyle(.white)
        .background(palette.screen.ignoresSafeArea())
        .tint(palette.glow)
        .preferredColorScheme(.dark)
        .onChange(of: index) { _, _ in copied = false }
        .fileExporter(isPresented: $exporting, document: export, contentType: .commaSeparatedText,
                      defaultFilename: "Plot samples.csv") { result in
            if case .failure(let error) = result { issue = error.localizedDescription }
            export = nil
        }
        .alert("Couldn’t export the plot", isPresented: Binding(get: { issue != nil }, set: { _ in issue = nil })) {
            Button("OK", role: .cancel) {}
        } message: { Text(issue ?? "") }
    }

    private var graphPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                MathMark().frame(width: 30, height: 26).accessibilityHidden(true)
                Text(graph.title)
                    .font(.system(.headline, design: .monospaced).weight(.medium))
                    .lineLimit(2).minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.headline)
                        .frame(width: 44, height: 44).fullControlArea()
                        .background(.white.opacity(0.1), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close graph")
                .accessibilityIdentifier("ClosePlot")
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            ResultChart(graph: graph, inspection: $index)
                .padding(.horizontal, 6)
                .padding(.vertical, 8)
                .accessibilityLabel(graph.summary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var readout: some View {
        ViewThatFits(in: .vertical) {
            controls
            ScrollView { controls }.scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: 640)
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Sample \(index + 1) of \(graph.points.count)")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit().foregroundStyle(palette.glow)
                Spacer(minLength: 0)
                Button {
                    guard graph.points.indices.contains(index) else { return }
                    UIPasteboard.general.string = graph.caption(graph.points[index], places: nil)
                    copied = true
                    UIAccessibility.post(notification: .announcement, argument: "Sample copied")
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .frame(width: 44, height: 44).fullControlArea()
                }
                .accessibilityLabel("Copy sample at full precision")
                .accessibilityIdentifier("CopySample")
            }
            sampleValues
                .font(.system(.title2, design: .rounded, weight: .medium))
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(reading)
                .accessibilityIdentifier("SampleReading")
            if graph.points.count > 1 {
                HStack(spacing: 10) {
                    step(-1)
                    Slider(value: Binding(get: { Double(index) }, set: { index = Int($0.rounded()) }),
                           in: 0...Double(graph.points.count - 1), step: 1)
                        .tint(palette.highlight)
                        .accessibilityLabel("Choose sample")
                        .accessibilityValue(reading)
                    step(1)
                }
            }
            if let fit = graph.fit {
                Text(fit.equation).font(.callout).monospacedDigit().foregroundStyle(palette.glow)
            }
            Divider().overlay(.white.opacity(0.16))
            Button {
                export = MathCLITextDocument(text: graph.samplesCSV)
                exporting = true
            } label: {
                Label("Export samples as CSV", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(palette.glow)
            }
            .accessibilityIdentifier("ExportSamples")
        }
        .font(.body.weight(.medium))
        .buttonStyle(.plain)
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 26))
        .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(.white.opacity(0.12)))
    }

    @ViewBuilder
    private var sampleValues: some View {
        if graph.points.indices.contains(index), [.line, .scatter, .bar].contains(graph.kind) {
            let point = graph.points[index]
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) {
                    coordinate("x", point.x)
                    coordinate("y", point.y)
                }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 5) {
                    coordinate("x", point.x)
                    coordinate("y", point.y)
                }
            }
        } else {
            Text(reading)
        }
    }

    private func coordinate(_ label: String, _ value: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(label).font(.system(.body, design: .monospaced, weight: .medium))
                .foregroundStyle(palette.glow)
            Text(OperationResult.number(value).displayed(places: places))
                .lineLimit(1).minimumScaleFactor(0.65)
        }
    }

    private var reading: String {
        guard graph.points.indices.contains(index) else { return "No sample" }
        return graph.caption(graph.points[index], places: places)
    }

    private func step(_ amount: Int) -> some View {
        let canMove = graph.points.indices.contains(index + amount)
        return Button {
            if canMove { index += amount }
        } label: {
            Image(systemName: amount < 0 ? "chevron.left" : "chevron.right")
                .frame(width: 44, height: 44).fullControlArea()
                .background(.white.opacity(0.09), in: Circle())
        }
        .opacity(canMove ? 1 : 0.45)
        .disabled(!canMove)
        .keyboardShortcut(amount < 0 ? .leftArrow : .rightArrow, modifiers: [])
        .accessibilityLabel(amount < 0 ? "Previous sample" : "Next sample")
        .accessibilityIdentifier(amount < 0 ? "PreviousPoint" : "NextPoint")
    }
}
