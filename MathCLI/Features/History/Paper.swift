import CoreGraphics
import CoreText
import Foundation

nonisolated enum PaperStyle: String, CaseIterable, Identifiable, Sendable {
    case napkin = "Napkin", receipt = "Receipt", printer = "Printer", blueprint = "Blueprint"
    var id: Self { self }
    var name: String {
        switch self {
        case .napkin: "Back of the napkin"
        case .receipt: "Corner store receipt"
        case .printer: "Green-bar printer"
        case .blueprint: "Drafting table"
        }
    }
    var ink: UInt32 {
        switch self {
        case .napkin: 0x20447B
        case .receipt: 0x282724
        case .printer: 0x234536
        case .blueprint: 0xEDF8FF
        }
    }
    var stock: UInt32 {
        switch self {
        case .napkin: 0xFAF4E6
        case .receipt: 0xFFFDF5
        case .printer: 0xFFFEF6
        case .blueprint: 0x0B3860
        }
    }
    var width: CGFloat { self == .receipt ? 640 : 800 }
    var inset: CGFloat {
        switch self {
        case .napkin: 88
        case .receipt: 48
        case .printer: 80
        case .blueprint: 72
        }
    }
    var top: CGFloat {
        switch self {
        case .napkin: 207
        case .receipt: 211
        case .printer: 151
        case .blueprint: 190
        }
    }
    var bottom: CGFloat {
        switch self {
        case .napkin: 159
        case .receipt: 240
        case .printer: 120
        case .blueprint: 155
        }
    }

    func font(_ size: CGFloat, bold: Bool) -> CTFont {
        let mono = bold ? "Menlo-Bold" : "Menlo-Regular"
        let pen = bold ? "Noteworthy-Bold" : "Noteworthy-Light"
        return CTFontCreateWithName((self == .napkin ? pen : mono) as CFString, size, nil)
    }
}

/// The same measured lines drive the on-screen preview, PNGs and vector PDF.
/// Long calculations can span pages. Never ellipsize or drop a result.
nonisolated struct PaperDocument: Sendable {
    enum Problem: LocalizedError {
        case tooLarge, drawing
        var errorDescription: String? {
            switch self {
            case .tooLarge: "Choose fewer rows or share the full selection as text."
            case .drawing: "Couldn’t draw this page. Try another paper style."
            }
        }
    }
    struct Line: Sendable {
        let text: String
        let index: Int
        let answer: Bool
        let size: CGFloat
        var y: CGFloat = 0
    }
    struct Page: Sendable {
        var lines: [Line] = []
        var height: CGFloat = 0
    }

    let style: PaperStyle
    let count: Int
    let includesAnswers: Bool
    let pages: [Page]

    init(rows: [SharedCalculation], style: PaperStyle, pretty: Bool = true, answers: Bool = true) throws {
        guard !rows.isEmpty, rows.count <= 5000 else { throw Problem.tooLarge }
        self.style = style
        count = rows.count
        includesAnswers = answers && rows.contains { $0.answer != nil }
        var pages: [Page] = [], page = Page()
        var y = style.top
        let limit: CGFloat = style == .receipt ? 1430 : 1270
        let maxY = limit - style.bottom
        let width = style.width - 2 * style.inset
        let numbers: CGFloat = style == .napkin ? 0 : 64
        let big = count == 1
        let size: CGFloat = style == .napkin ? (big ? 47 : 34) : (big ? 36 : 27)
        let format: EquationFormat = pretty ? .pretty : .plain
        var bytes = 0

        func finish() {
            guard !page.lines.isEmpty else { return }
            page.height = max(y + style.bottom, style == .napkin ? 598 : 492)
            if style == .printer { page.height = ceil(page.height / 48) * 48 }
            pages.append(page)
            page = Page()
            y = style.top
        }

        for (offset, row) in rows.enumerated() {
            try Task.checkCancellation()
            bytes += row.expression.utf8.count + (answers ? row.answer?.utf8.count ?? 0 : 0)
            guard bytes <= 1_000_000, pages.count <= 300 else { throw Problem.tooLarge }
            let command = format.equation(row.expression)
            var block = Self.wrap(command, number: offset + 1, style: style,
                                  width: width - numbers, desired: size, answer: false)
            let assigned = command.contains("=") ? command.components(separatedBy: "=").last?.trimmingCharacters(in: .whitespaces) : nil
            if answers, let result = row.answer, assigned != result {
                block += Self.wrap((assigned == nil ? "= " : "→ ") + result, number: 0, style: style,
                                   width: width, desired: size + (big ? 15 : 7), answer: true)
            }
            let height = block.reduce(0) { $0 + $1.size * 1.42 } + 36
            if y + height > maxY && !page.lines.isEmpty { finish() }
            if !page.lines.isEmpty { y += 27 }
            var answerSeen = false
            for var line in block {
                if line.answer && !answerSeen {
                    y += big ? 42 : 20
                    answerSeen = true
                }
                if y > maxY && !page.lines.isEmpty { finish() }
                guard pages.count <= 300 else { throw Problem.tooLarge }
                line.y = y
                page.lines.append(line)
                y += line.size * 1.42
            }
            y += 15
        }
        finish()
        self.pages = pages
    }

    private static func wrap(_ value: String, number: Int, style: PaperStyle,
                             width: CGFloat, desired: CGFloat, answer: Bool) -> [Line] {
        var lines: [Line] = []
        for part in value.components(separatedBy: "\n") {
            let content = part.isEmpty ? " " : part
            var size = desired
            func attributed(_ size: CGFloat) -> NSAttributedString {
                NSAttributedString(string: content, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): style.font(size, bold: answer)
                ])
            }
            if content.utf8.count < 300 {
                let measured = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(attributed(size)), nil, nil, nil)
                if measured > width { size = max(24, floor(size * width / (measured + 2))) }
            }
            let attr = attributed(size)
            let setter = CTTypesetterCreateWithAttributedString(attr)
            var start = 0
            while start < attr.length {
                var n = CTTypesetterSuggestLineBreak(setter, start, width)
                if n <= 0 { n = (content as NSString).rangeOfComposedCharacterSequence(at: start).length }
                let text = (content as NSString).substring(with: NSRange(location: start, length: n))
                lines.append(Line(text: text, index: lines.isEmpty ? number : 0, answer: answer, size: size))
                start += n
            }
        }
        return lines
    }

    func image(page index: Int, scale: CGFloat = 2) throws -> CGImage {
        guard pages.indices.contains(index), scale > 0, scale <= 3 else { throw Problem.drawing }
        let w = Int(ceil(style.width * scale)), h = Int(ceil(pages[index].height * scale))
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Problem.drawing }
        context.translateBy(x: 0, y: CGFloat(h))
        context.scaleBy(x: scale, y: -scale)
        draw(page: index, context: context)
        guard let image = context.makeImage() else { throw Problem.drawing }
        return image
    }

    func pdf() throws -> Data {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: nil, nil) else { throw Problem.drawing }
        for index in pages.indices {
            try Task.checkCancellation()
            var bounds = CGRect(x: 0, y: 0, width: style.width * 0.7, height: pages[index].height * 0.7)
            context.beginPage(mediaBox: &bounds)
            context.translateBy(x: 0, y: bounds.height)
            context.scaleBy(x: 0.7, y: -0.7)
            draw(page: index, context: context)
            context.endPage()
        }
        context.closePDF()
        return data as Data
    }

    private func draw(page index: Int, context: CGContext) {
        let page = pages[index]
        let pageNo = pages.count == 1 ? "" : "  ·  \(index+1)/\(pages.count)"
        let p = PaperCanvas(context, style, page.height)
        let quantity = String(format: "%03d", count)
        switch style {
        case .napkin: p.napkin(quantity + pageNo)
        case .receipt: p.receipt(quantity, pageNo: pageNo, includesAnswers: includesAnswers)
        case .printer: p.printer(quantity, pageNo: pageNo)
        case .blueprint: p.blueprint(quantity + pageNo)
        }
        context.saveGState()
        if style == .napkin {
            context.translateBy(x: 0, y: 9)
            context.rotate(by: -0.017)
        }
        let numbered = style != .napkin
        let right = style.width - style.inset
        for (i, line) in page.lines.enumerated() {
            if line.index > 0 && numbered {
                if i > 0 { p.rule(style.inset, line.y - 34, right, line.y - 34, style.ink, alpha: 0.3, dash: [4, 5]) }
                p.text(String(format: "%03d", line.index), style.inset, line.y, 17,
                       color: style == .blueprint ? 0x92DEFD : 0x63736A)
            }
            let x = line.answer ? right : style.inset + (numbered ? 64 : 0)
            p.text(line.text, x, line.y, line.size, color: style == .blueprint && line.answer ? 0xFFE194 : style.ink,
                   align: line.answer ? 1 : 0, bold: line.answer, pen: !numbered)
            if !numbered && line.answer && (i == page.lines.count - 1 || !page.lines[i + 1].answer) {
                p.swoosh(right - 163, line.y + 22, 162, 0xDB704F)
            }
        }
        context.restoreGState()
    }
}

/// All coordinates are points from the upper left, including text baselines.
private nonisolated struct PaperCanvas {
    let c: CGContext
    let style: PaperStyle
    let h: CGFloat
    var ink: UInt32 { style.ink }

    init(_ c: CGContext, _ style: PaperStyle, _ height: CGFloat) {
        self.c = c
        self.style = style
        self.h = height
    }

    private func pigment(_ hex: UInt32, _ opacity: CGFloat = 1) -> CGColor {
        CGColor(red: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: opacity)
    }

    func rule(_ x: CGFloat, _ y: CGFloat, _ end: CGFloat, _ bottom: CGFloat,
              _ color: UInt32, alpha: CGFloat = 1, weight: CGFloat = 1.5, dash: [CGFloat] = []) {
        c.saveGState()
        c.setStrokeColor(pigment(color, alpha))
        c.setLineDash(phase: 0, lengths: dash)
        c.setLineWidth(weight)
        c.move(to: .init(x: x, y: y))
        c.addLine(to: .init(x: end, y: bottom))
        c.strokePath()
        c.restoreGState()
    }

    func text(_ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, color: UInt32? = nil,
              align: CGFloat = 0, bold: Bool = false, pen: Bool = false, spacing: CGFloat = 0) {
        let font = (pen ? PaperStyle.napkin : PaperStyle.printer).font(size, bold: bold)
        let string = NSAttributedString(string: text, attributes: [
            .init(kCTFontAttributeName as String): font, .init(kCTKernAttributeName as String): spacing,
            .init(kCTForegroundColorAttributeName as String): pigment(color ?? ink)
        ])
        let line = CTLineCreateWithAttributedString(string)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        c.saveGState()
        c.textMatrix = .identity
        c.translateBy(x: x - align * width, y: y)
        c.scaleBy(x: 1, y: -1)
        c.textPosition = .zero
        CTLineDraw(line, c)
        c.restoreGState()
    }

    func swoosh(_ x: CGFloat, _ y: CGFloat, _ length: CGFloat, _ color: UInt32) {
        c.saveGState()
        c.setStrokeColor(pigment(color))
        c.setLineWidth(3)
        c.setLineCap(.round)
        c.move(to: .init(x: x, y: y))
        c.addQuadCurve(to: .init(x: x + length, y: y - 2), control: .init(x: x + length * 0.5, y: y - 13))
        c.addLine(to: .init(x: x + length * 0.64, y: y + 4))
        c.strokePath()
        c.restoreGState()
    }

    func napkin(_ number: String) {
        c.saveGState()
        c.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 800, height: h),
                         cornerWidth: 12, cornerHeight: 12, transform: nil))
        c.clip()
        c.setFillColor(pigment(style.stock))
        c.fill(CGRect(x: 0, y: 0, width: 800, height: h))
        for x in stride(from: CGFloat(0), through: max(800, h), by: 6) {
            rule(x, 0, x, h, 0x906F41, alpha: 0.055, weight: 1)
            rule(0, x, 800, x, 0x906F41, alpha: 0.055, weight: 1)
        }
        for i in 0..<2 {
            let padding: CGFloat = i == 0 ? 19 : 29
            c.setStrokeColor(pigment(0xB89760, 0.44))
            c.setLineWidth(i == 0 ? 4 : 2)
            c.setLineDash(phase: 0, lengths: [2, 6])
            c.stroke(CGRect(x: padding, y: padding, width: 800 - padding * 2, height: h - padding * 2))
        }
        c.setLineDash(phase: 0, lengths: [])
        rule(400, 0, 400, h, 0x8A6C44, alpha: 0.1, weight: 5)
        rule(404, 0, 404, h, 0xFFFFFF, alpha: 0.72, weight: 4)
        rule(0, h/2, 800, h/2, 0x8A6C44, alpha: 0.1, weight: 5)
        rule(0, h/2 + 4, 800, h/2 + 4, 0xFFFFFF, alpha: 0.72, weight: 4)
        c.setStrokeColor(pigment(0xA55A23, 0.17))
        c.setLineWidth(6)
        c.setLineDash(phase: 0, lengths: [103, 5, 31, 3, 161, 7])
        c.strokeEllipse(in: CGRect(x: 563, y: -124, width: 276, height: 276))
        c.setLineWidth(2)
        c.strokeEllipse(in: CGRect(x: 569, y: -118, width: 265, height: 265))
        c.setFillColor(pigment(0xA65D27, 0.2))
        c.fillEllipse(in: CGRect(x: 573, y: 121, width: 13, height: 13))
        c.fillEllipse(in: CGRect(x: 592, y: 138, width: 5, height: 5))
        c.setLineDash(phase: 0, lengths: [])
        c.saveGState()
        c.rotate(by: -0.041)
        text("Back of the napkin", 82, 115, 37, bold: true, pen: true)
        swoosh(84, 137, 305, 0xD66747)
        c.restoreGState()
        c.setStrokeColor(pigment(0xDB7851))
        c.setLineWidth(3)
        c.move(to: CGPoint(x: 85, y: h - 80))
        for x in 0..<5 {
            c.addQuadCurve(to: CGPoint(x: CGFloat(112 + x*27), y: h - 80),
                           control: CGPoint(x: CGFloat(99 + x*27), y: h - 80 + (x.isMultiple(of: 2) ? -24 : 24)))
        }
        c.strokePath()
        text("MATH CLI   /   " + number, 710, h - 74, 16, align: 1, spacing: 2)
        c.restoreGState()
    }

    func receipt(_ number: String, pageNo: String, includesAnswers: Bool) {
        c.setFillColor(pigment(style.stock))
        c.move(to: CGPoint(x: 0, y: 10))
        for index in 0..<40 {
            c.addLine(to: CGPoint(x: index * 16 + 8, y: 2))
            c.addLine(to: CGPoint(x: index * 16 + 16, y: 10))
        }
        for index in (0..<40).reversed() {
            c.addLine(to: CGPoint(x: CGFloat(index * 16 + 16), y: h - 10))
            c.addLine(to: CGPoint(x: CGFloat(index * 16 + 8), y: h - 2))
        }
        c.addLine(to: CGPoint(x: 0, y: h - 10))
        c.closePath()
        c.fillPath()
        text("MATH CLI", 320, 72, 42, align: 0.5, bold: true, spacing: 7)
        text("CALCULATION RECEIPT" + pageNo, 320, 107, 16, align: 0.5, spacing: 4)
        for y in [129, h - 210] { rule(44, y, 596, y, ink, weight: 2, dash: [7, 6]) }
        text("ITEM", 46, 161, 16, bold: true, spacing: 3)
        text("RESULT", 592, 161, 16, align: 1, bold: true, spacing: 3)
        text("ITEMS  " + number, 46, h - 151, 21, bold: true)
        c.saveGState()
        c.translateBy(x: 504, y: h - 155)
        c.rotate(by: -0.098)
        c.setStrokeColor(pigment(0xAC3C24))
        c.setLineWidth(3)
        c.stroke(CGRect(x: -85, y: -25, width: 170, height: 50))
        text(includesAnswers ? "CHECKED" : "DRAFT", 0, 9, 23, color: 0xAC3C24, align: 0.5, bold: true, spacing: 3)
        c.restoreGState()
        c.setFillColor(pigment(ink))
        for i in 0..<68 where i % 7 != 4 {
            c.fill(CGRect(x: CGFloat(150 + i * 5), y: h - 103, width: CGFloat(1 + (i * 7) % 4), height: 37))
        }
        text("THANK YOU FOR DOING THE MATH", 320, h - 36, 15, align: 0.5, spacing: 2)
    }

    func printer(_ number: String, pageNo: String) {
        c.setFillColor(pigment(style.stock))
        c.fill(CGRect(x: 0, y: 0, width: 800, height: h))
        c.setFillColor(pigment(0xDCEBDD))
        for y in stride(from: CGFloat.zero, to: h, by: 84) {
            c.fill(CGRect(x: 50, y: y, width: 700, height: 42))
        }
        for x in [CGFloat(24), 776] {
            for y in stride(from: CGFloat(14), to: h, by: 48) {
                c.setFillColor(pigment(0x415E54))
                c.fillEllipse(in: CGRect(x: x - 10, y: y, width: 20, height: 20))
                c.setFillColor(pigment(0x283E36))
                c.fillEllipse(in: CGRect(x: x - 10, y: y + 2, width: 20, height: 20))
            }
        }
        for x in [CGFloat(50), 750] { rule(x, 0, x, h, 0x619071, weight: 2, dash: [4, 4]) }
        for y in [9, h - 9] { rule(0, y, 800, y, 0x619071, weight: 2, dash: [4, 4]) }
        text("MATH CLI   //   LINE PRINTER", 78, 72, 22, bold: true, spacing: 2)
        text(pageNo.isEmpty ? "SYS 01" : pageNo, 722, 72, 19, color: 0xA04C39, align: 1)
        for y in [93, h - 85] { rule(76, y, 724, y, ink, dash: [12, 5]) }
        text("*** END OF LISTING ***", 79, h - 46, 18, spacing: 2)
        text(number + (number == "001" ? " RECORD" : " RECORDS"), 719, h - 46, 18, align: 1)
    }

    func blueprint(_ number: String) {
        c.setFillColor(pigment(style.stock))
        c.fill(CGRect(x: 0, y: 0, width: 800, height: h))
        for start in stride(from: CGFloat.zero, through: max(800, h), by: 20) {
            let opacity = start.truncatingRemainder(dividingBy: 100) == 0 ? 0.28 : 0.11
            rule(start, 0, start, h, 0x64C8FC, alpha: opacity, weight: 1)
            rule(0, start, 800, start, 0x64C8FC, alpha: opacity, weight: 1)
        }
        let line: UInt32 = 0x99E1FF
        c.setStrokeColor(pigment(line))
        c.setLineWidth(1.5)
        c.stroke(CGRect(x: 35, y: 35, width: 730, height: h - 70))
        for x in [CGFloat(35), 765] {
            for y in [35, h - 35] {
                rule(x-18, y, x+18, y, line)
                rule(x, y-18, x, y+18, line)
            }
        }
        rule(35, h-110, 765, h-110, line)
        rule(519, h-110, 519, h-35, line)
        rule(65, 124, 735, 124, line)
        c.strokeEllipse(in: CGRect(x: 668, y: 55, width: 54, height: 54))
        rule(655, 82, 735, 82, line)
        rule(695, 45, 695, 119, line)
        rule(676, 101, 714, 63, line)
        text("FIG. 01   /   CALCULATIONS", 71, 95, 24, bold: true, spacing: 3)
        text("MATH CLI   +   DRAFTING TABLE", 66, h - 65, 17, spacing: 2)
        text("QTY " + number, 734, h - 65, 18, color: 0xFFE194, align: 1, bold: true)
    }
}
