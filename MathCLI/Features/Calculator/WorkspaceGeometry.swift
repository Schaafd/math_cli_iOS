import SwiftUI

enum WorkspaceMode: String, CaseIterable, Identifiable {
    case automatic, duo, stacked
    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .duo: "Duo"
        case .stacked: "Stacked"
        }
    }
}

struct WorkspaceGeometry: Equatable {
    enum Layout { case stacked, sideBySide, book, tabletop, typing }
    let layout: Layout
    let display: CGRect
    let controls: CGRect
    var split: Bool { layout == .sideBySide || layout == .book }

    /// The inner display and small regular windows have room for a six-column
    /// keypad. A larger tablet can fit two complete, full-size phone layouts.
    private static func wideCalculator(_ size: CGSize, regular: Bool) -> Bool {
        regular && size.width >= 620 && size.height >= 500 && max(size.width, size.height) <= 2 * 510
    }

    /// The graph and calculator are separate, complete instruments. Their
    /// frames are local to the same safe area. Reserve the actual hinge first.
    static func dock(size: CGSize, regular: Bool, divisions: [CGRect], typing: Bool = false) -> Self? {
        let bounds = CGRect(origin: .zero, size: size)
        guard regular, size.width >= 620, size.height >= (typing ? 210 : 500) else { return nil }
        let folds = divisions.filter { !$0.isNull && !$0.isInfinite && $0.intersects(bounds) }
        if !folds.isEmpty {
            let panes = resolve(size: size, regular: regular, mode: .duo, typing: false, divisions: folds)
            guard panes.layout == .book || panes.layout == .tabletop,
                  min(panes.display.width, panes.controls.width) >= 300,
                  min(panes.display.height, panes.controls.height) >= 240,
                  folds.allSatisfy({ !$0.intersects(panes.display) && !$0.intersects(panes.controls) }) else { return nil }
            return panes
        }

        // A narrow gutter keeps the two sets of controls visually separate.
        let right = min(510, round(size.width * 0.49))
        let seam = size.width - right
        return Self(layout: .sideBySide, display: CGRect(x: 0, y: 0, width: seam - 4, height: size.height),
                    controls: CGRect(x: seam + 4, y: 0, width: right - 4, height: size.height))
    }

    static func dockedCalculator(size: CGSize, typing: Bool) -> Self {
        if typing { return Self(layout: .typing, display: CGRect(origin: .zero, size: size), controls: .zero) }
        // Five digit rows and two scientific rows need at least 398 points.
        // On a tabletop the lower half is wide and shallow instead.
        if size.height < 500, size.width >= 566 {
            return resolve(size: size, regular: false, mode: .duo, typing: false, divisions: [])
        }
        let pad = min(max(0, size.height - 166), min(560, max(402, round(size.height * 0.65))))
        return Self(layout: .stacked,
                    display: CGRect(x: 0, y: 0, width: size.width, height: size.height - pad),
                    controls: CGRect(x: 0, y: size.height - pad, width: size.width, height: pad))
    }

    static func prefersDock(size: CGSize, regular: Bool, mode: WorkspaceMode) -> Bool {
        mode == .duo || wideCalculator(size, regular: regular)
    }

    /// The input view keeps its identity across these changes. Rectangles are
    /// local to the *safe* part of the window, not the device's full screen.
    static func resolve(size: CGSize, regular: Bool, mode: WorkspaceMode, typing: Bool,
                        divisions: [CGRect], preferredHeight: CGFloat = 0) -> Self {
        let w = max(0, size.width), h = max(0, size.height)
        let bounds = CGRect(x: 0, y: 0, width: w, height: h)
        for region in divisions where !region.isNull && !region.isInfinite {
            let fold = region.intersection(bounds)
            guard !fold.isEmpty else { continue }
            let vertical = region.height > region.width
            let extent = vertical ? w : h
            let start = max(0, (vertical ? fold.minX : fold.minY) - 6)
            let end = min(extent, (vertical ? fold.maxX : fold.maxY) + 6)
            if vertical, start >= 260, w - end >= 244 {
                return Self(layout: .book,
                            display: CGRect(x: 0, y: 0, width: start, height: h),
                            controls: CGRect(x: end, y: 0, width: w - end, height: h))
            }
            if !vertical, start >= 116, h - end >= (typing ? 60 : 100) {
                return Self(layout: .tabletop,
                            display: CGRect(x: 0, y: 0, width: w, height: start),
                            controls: CGRect(x: 0, y: end, width: w, height: h - end))
            }
            // A narrow multitasking window or software keyboard can leave
            // just a sliver beyond the fold. Fit the whole instrument on the
            // usable side instead of placing the cursor in the hinge.
            let first = start >= extent - end
            let offset = first ? 0 : end
            let length = first ? start : extent - end
            let usable = vertical ? CGSize(width: length, height: h) : CGSize(width: w, height: length)
            let local = resolve(size: usable, regular: regular, mode: mode, typing: typing,
                                divisions: [], preferredHeight: preferredHeight)
            func place(_ frame: CGRect) -> CGRect {
                frame.offsetBy(dx: vertical ? offset : 0, dy: vertical ? 0 : offset)
            }
            return Self(layout: local.layout, display: place(local.display), controls: place(local.controls))
        }
        // In portrait the full-width scientific keypad fits below the tape.
        // Keep both panes available for command help once typing begins.
        let portrait = w >= 620 && h >= 850 && h > w * 1.2
        let expanded = mode == .automatic && !typing && wideCalculator(size, regular: regular)
        let wide = (regular && (!portrait || typing)) || w > h * 1.18 || mode == .duo
        if w >= 566, wide, !expanded, mode != .stacked || h < 480, !typing || (w >= 620 && h >= 252) {
            let right = min(540, max(290, round(w * (regular ? 0.49 : 0.52))))
            let seam = max(0, w - right)
            return Self(layout: .sideBySide,
                        display: CGRect(x: 0, y: 0, width: seam, height: h),
                        controls: CGRect(x: seam, y: 0, width: right, height: h))
        }
        if typing { return Self(layout: .typing, display: bounds, controls: .zero) }
        let automatic = min(504, max(302, round(h * (expanded ? 0.60 : 0.535))))
        let requested = preferredHeight > 0 && preferredHeight.isFinite ? preferredHeight : automatic
        let minimumDisplay = min(220, max(120, h - 302))
        let pad = min(max(0, h - minimumDisplay), max(302, min(requested, 560)))
        return Self(layout: .stacked,
                    display: CGRect(x: 0, y: 0, width: w, height: h - pad),
                    controls: CGRect(x: 0, y: h - pad, width: w, height: pad))
    }

    static func divisions(in proxy: GeometryProxy) -> [CGRect] {
        #if compiler(>=6.4) && os(iOS) && !targetEnvironment(macCatalyst)
        if #available(iOS 27.1, *) {
            return proxy.reservedRegions(kind: .division).map(\.frame)
        }
        #endif
        return []
    }
}
