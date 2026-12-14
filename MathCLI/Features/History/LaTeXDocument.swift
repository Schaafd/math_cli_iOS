import CoreGraphics
import CoreText
import Foundation
import SwiftMath
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum LaTeXStyle: String, CaseIterable, Identifiable, Sendable {
    case ivory = "Ivory", midnight = "Midnight", clear = "Clear"
    var id: Self { self }
    var title: String {
        switch self {
        case .ivory: "Ivory paper"
        case .midnight: "Midnight paper"
        case .clear: "Clear, transparent background"
        }
    }
    fileprivate var ink: MTColor {
        switch self {
        case .ivory: MTColor(red: 0.06, green: 0.17, blue: 0.19, alpha: 1)
        case .midnight: MTColor(red: 0.94, green: 0.98, blue: 0.96, alpha: 1)
        case .clear: MTColor.black
        }
    }
    var paper: CGColor? {
        switch self {
        case .ivory: CGColor(red: 1.0, green: 0.985, blue: 0.95, alpha: 1)
        case .midnight: CGColor(red: 0.045, green: 0.135, blue: 0.17, alpha: 1)
        case .clear: nil
        }
    }
    var accent: CGColor {
        self == .midnight ? CGColor(red: 0.43, green: 0.93, blue: 0.85, alpha: 1)
                           : CGColor(red: 0.0, green: 0.39, blue: 0.36, alpha: 1)
    }

    /// Reuse the page ornament on the style buttons. Positive y runs
    /// upward in a PDF and downward in a SwiftUI canvas.
    static func wave(from start: CGPoint, width: CGFloat, amplitude: CGFloat) -> [CGPoint] {
        (0...96).map { index in
            let x = CGFloat(index) / 96
            return CGPoint(x: start.x + width * x, y: start.y + amplitude * sin(x * 4 * .pi))
        }
    }
}

/// Typeset each expression once, draw it into a vector PDF, then rasterize
/// that same page for preview and PNG. No web view, network or temporary files.
struct LaTeXDocument: Sendable {
    enum Problem: LocalizedError {
        case limit, layout, drawing
        var errorDescription: String? {
            switch self {
            case .limit: "Choose fewer calculations or use Text for the entire selection."
            case .layout: "This line is too long to read on the page. Shorten it or switch to Text."
            case .drawing: "Couldn’t prepare this equation. Try the original text."
            }
        }
    }

    struct Page: Sendable {
        let descriptions: [String]
        let width: CGFloat
        let height: CGFloat
    }

    let pages: [Page]
    let equations: [LaTeXEquation]
    let pdf: Data
    var fallbackCount: Int { equations.filter { $0.literal != nil }.count }
    var source: String { LaTeXEquation.copySource(equations) }
    var texFile: String { LaTeXEquation.document(equations) }

    private static let width: CGFloat = 900

    /// SwiftMath builds its native display list on the main actor. Yield
    /// between equations so an in-progress history export is cancellable.
    @MainActor
    static func render(rows: [SharedCalculation], style: LaTeXStyle, answers: Bool) async throws -> Self {
        guard !rows.isEmpty, rows.count <= 500 else { throw Problem.limit }
        let single = rows.count == 1
        let unframed = style == .clear
        let header: CGFloat = unframed ? 28 : 112
        let footer: CGFloat = unframed ? 28 : 60
        // Leave a full digit of air after the widest row label.
        let numberedMargin: CGFloat = rows.count >= 100 ? 104 : 88
        let margin: CGFloat = unframed ? 32 : (single ? 60 : numberedMargin)
        let space: CGFloat = single ? (unframed ? 0 : 66) : (unframed ? 42 : 66)
        let width = Self.width - 2 * margin
        let size: CGFloat = single ? 76 : 48
        var sheets: [[Line]] = []
        var lines: [Line] = []
        var equations: [LaTeXEquation] = []
        var bytes = 0
        var y = header

        for (index, row) in rows.enumerated() {
            try Task.checkCancellation()
            bytes += row.expression.utf8.count + (answers ? row.answer?.utf8.count ?? 0 : 0)
            guard bytes <= 180_000, sheets.count < 120 else { throw Problem.limit }
            var equation = LaTeXEquation(row, answers: answers)
            let line: Line
            if equation.literal == nil,
               let math = try Line.math(equation, number: index + 1, width: width, size: size, style: style) {
                line = math
            } else {
                equation = equation.asLiteral
                line = try Line.text(equation, number: index + 1, width: width, style: style)
            }
            guard header + space + line.height + footer <= 1260 else { throw Problem.layout }
            if y + line.height + space + footer > 1260, !lines.isEmpty {
                sheets.append(lines)
                lines = []
                y = header
            }
            lines.append(line)
            equations.append(equation)
            y += line.height + space
            await Task.yield()
        }
        if !lines.isEmpty { sheets.append(lines) }

        let data = NSMutableData()
        guard let writer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: writer, mediaBox: nil, nil) else { throw Problem.drawing }
        var pages: [Page] = []
        for (index, lines) in sheets.enumerated() {
            try Task.checkCancellation()
            let natural = header + lines.reduce(CGFloat.zero) { $0 + $1.height + space } + footer
            let height = ceil(max(natural, unframed ? 0 : (single ? 360 : 380)))
            let pageWidth = unframed && single ? ceil(lines[0].width + 56) : Self.width
            var frame = CGRect(x: 0, y: 0, width: pageWidth * 0.65, height: height * 0.65)
            context.beginPage(mediaBox: &frame)
            context.scaleBy(x: 0.65, y: 0.65)
            let canvas = Sheet(context: context, height: height, style: style)
            if !unframed { canvas.heading(page: index + 1, total: sheets.count) }
            var top = header + (height - natural) / 2
            for (position, line) in lines.enumerated() {
                let mid = height - top - (line.height + space) / 2
                if !single, !unframed {
                    if position != 0 { canvas.rule(at: height - top, alpha: 0.17) }
                    canvas.caption(String(format: "%02d", line.number), x: 48, y: mid - 6, size: 17)
                }
                context.saveGState()
                context.translateBy(x: (pageWidth - line.width) / 2, y: mid - line.height / 2)
                line.draw(context)
                context.restoreGState()
                top += line.height + space
            }
            context.endPage()
            pages.append(Page(descriptions: lines.map(\.description), width: pageWidth, height: height))
            await Task.yield()
        }
        context.closePDF()
        return Self(pages: pages, equations: equations, pdf: data as Data)
    }

    func image(page index: Int) throws -> CGImage {
        guard pages.indices.contains(index), let provider = CGDataProvider(data: pdf as CFData),
              let document = CGPDFDocument(provider), let page = document.page(at: index + 1) else { throw Problem.drawing }
        let bounds = page.getBoxRect(.mediaBox)
        // A clear single fraction may crop down to just a hundred points.
        // Rasterize directly from the vector page at presentation resolution.
        // Even a square crop uses less memory than a full notebook page.
        let sheet = pages[index]
        let scale = sheet.width < Self.width ? max(2, 2048 / max(sheet.width, sheet.height)) : 2
        let width = Int((sheet.width * scale).rounded()), height = Int((sheet.height * scale).rounded())
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Problem.drawing }
        context.scaleBy(x: CGFloat(width) / bounds.width, y: CGFloat(height) / bounds.height)
        context.drawPDFPage(page)
        guard let image = context.makeImage() else { throw Problem.drawing }
        return image
    }

    @MainActor
    private struct Line {
        let number: Int
        let description: String
        let width: CGFloat
        let height: CGFloat
        let draw: (CGContext) -> Void

        static func math(_ row: LaTeXEquation, number: Int, width: CGFloat,
                         size: CGFloat, style: LaTeXStyle) throws -> Self? {
            // Never pass an unsupported command through to a document. Render
            // and export it literally if SwiftMath rejects the expression.
            let label = MTMathUILabel(frame: .zero)
            label.displayErrorInline = false
            label.fontSize = size
            label.textColor = style.ink
            label.textAlignment = .left
            label.latex = row.source
            guard label.error == nil else { return nil }
            var natural = label.intrinsicContentSize
            if natural.width > width * size / 28 {
                label.fontSize = 30
                label.preferredMaxLayoutWidth = width - 8
                natural = label.intrinsicContentSize
            }
            guard natural.width.isFinite, natural.height.isFinite,
                  natural.width > 0, natural.height > 0 else { return nil }
            label.frame = CGRect(origin: .zero, size: CGSize(width: ceil(natural.width) + 3, height: natural.height))
            #if os(macOS)
            label.layoutSubtreeIfNeeded()
            #else
            label.layoutIfNeeded()
            #endif
            guard let display = label.displayList, display.width > 0 else { return nil }
            let ratio = min(1, width / display.width)
            guard ratio * label.fontSize >= 23 else { throw Problem.layout }
            return Self(number: number, description: row.description, width: display.width * ratio,
                        height: natural.height * ratio) { context in
                context.scaleBy(x: ratio, y: ratio)
                context.textMatrix = .identity
                // The glyphs use Core Text, but the bar of a fraction and
                // radical use NSBezierPath/UIBezierPath and the current
                // graphics context. Scope both to this PDF page, including
                // when the preview is rendered outside a view's draw pass.
                #if os(macOS)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
                defer { NSGraphicsContext.restoreGraphicsState() }
                #else
                UIGraphicsPushContext(context)
                defer { UIGraphicsPopContext() }
                #endif
                display.draw(context)
            }
        }

        static func text(_ row: LaTeXEquation, number: Int, width: CGFloat, style: LaTeXStyle) throws -> Self {
            guard row.description.utf8.count <= 8192 else { throw Problem.layout }
            let font = CTFontCreateWithName("Menlo-Regular" as CFString, 28, nil)
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): style.ink.cgColor
            ]
            let string = NSAttributedString(string: row.description, attributes: attributes)
            let typesetter = CTTypesetterCreateWithAttributedString(string)
            var lines: [CTLine] = [], start = 0
            while start < string.length {
                let count = CTTypesetterSuggestLineBreak(typesetter, start, width)
                guard count > 0, lines.count < 25 else { throw Problem.layout }
                lines.append(CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count)))
                start += count
            }
            let height = max(40, CGFloat(lines.count) * 40)
            return Self(number: number, description: row.description, width: width, height: height) { context in
                context.textMatrix = .identity
                for (index, line) in lines.enumerated() {
                    let w = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                    context.textPosition = CGPoint(x: (width - w) / 2, y: height - CGFloat(index) * 40 - 30)
                    CTLineDraw(line, context)
                }
            }
        }
    }

    @MainActor
    private struct Sheet {
        let context: CGContext
        let height: CGFloat
        let style: LaTeXStyle

        func rule(at y: CGFloat, alpha: CGFloat) {
            context.setFillColor(style.accent.copy(alpha: alpha) ?? style.accent)
            context.fill(CGRect(x: 48, y: y, width: width - 96, height: 1.25))
        }

        func caption(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat) {
            let string = NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("AvenirNext-DemiBold" as CFString, size, nil),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): style.accent,
                NSAttributedString.Key(kCTKernAttributeName as String): 2.3
            ])
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(string), context)
        }

        func heading(page: Int, total: Int) {
            guard let background = style.paper else { return }
            context.setFillColor(background)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let base = height - 66
            // The calculator's sigma and gold cursor, drawn as paths so the
            // mark stays sharp at any size on paper and in a PDF.
            context.setLineWidth(4.5)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.setStrokeColor(style.accent)
            context.addLines(between: [CGPoint(x: 74, y: base + 21), CGPoint(x: 51, y: base + 21),
                                       CGPoint(x: 63, y: base + 8), CGPoint(x: 51, y: base - 5),
                                       CGPoint(x: 64, y: base - 5)])
            context.strokePath()
            context.setStrokeColor(CGColor(red: 0.96, green: 0.56, blue: 0.24, alpha: 1))
            context.strokeLineSegments(between: [CGPoint(x: 73, y: base - 5), CGPoint(x: 81, y: base - 5)])
            caption("MATH ZEN", x: 100, y: base, size: 21)
            rule(at: height - 98, alpha: 0.36)
            if total > 1 {
                caption(String(format: "%02d / %02d", page, total), x: width - 150, y: base + 1, size: 17)
            } else {
                context.setLineWidth(2.8)
                context.setStrokeColor(style.accent)
                let start = CGPoint(x: width - 144, y: base + 8)
                context.addLines(between: LaTeXStyle.wave(from: start, width: 96, amplitude: 11))
                context.strokePath()
            }
        }
    }
}
