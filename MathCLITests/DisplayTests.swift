import XCTest
import SwiftUI
import SwiftData
@testable import MathCLI

@MainActor
final class DisplayTests: XCTestCase {
    // Like StorageRoot, own the SwiftData container for the entire session.
    private var retainedContainer: ModelContainer?

    func testSizeClassesAndReservedRegions() {
        let size = CGSize(width: 844, height: 652)
        let center = CGRect(x: 410, y: 0, width: 24, height: size.height)
        let horizontal = CGRect(x: 0, y: 316, width: size.width, height: 20)
        for keyboard in [true, false] {
            for region in [horizontal, center] {
                let geometry = WorkspaceGeometry.resolve(size: size, regular: true, mode: .automatic,
                                                         typing: keyboard, divisions: [region])
                XCTAssertFalse(geometry.display.intersects(region))
                XCTAssertFalse(geometry.controls.intersects(region))
                XCTAssertFalse(geometry.display.intersects(geometry.controls))
                XCTAssertEqual(geometry.layout, region == center ? .book : .tabletop)
            }
        }
        for w in [0, 250, 320, 375, 465, 590, 690, 834, 1024, 1366] {
            for h in [0, 70, 200, 320, 445, 592, 800, 1000] {
                let size = CGSize(width: CGFloat(w), height: CGFloat(h))
                let g = WorkspaceGeometry.resolve(size: size, regular: w >= 640, mode: .automatic, typing: false, divisions: [])
                for frame in [g.display, g.controls] {
                    XCTAssertGreaterThanOrEqual(frame.minX, 0)
                    XCTAssertGreaterThanOrEqual(frame.minY, 0)
                    XCTAssertLessThanOrEqual(frame.maxX, size.width)
                    XCTAssertLessThanOrEqual(frame.maxY, size.height)
                }
            }
        }
    }

    func testKeypadAndErrorRecovery() throws {
        let manager = try makeManager()
        let vm = CalculatorViewModel(sessions: manager)
        for key in ["7", "+", "9", "×", "2"] { vm.press(key) }
        vm.submit()
        XCTAssertEqual(vm.last?.result, "25")
        vm.press("×")
        vm.press("4")
        vm.submit()
        XCTAssertEqual(vm.last?.result, "100")
        vm.edit("8÷0")
        vm.submit()
        XCTAssertEqual(vm.input, "8÷0")
        XCTAssertNotNil(vm.error)
        XCTAssertEqual(vm.engine.lastResult.scalar, 100)
        vm.press("delete")
        vm.press("4")
        vm.submit()
        XCTAssertEqual(vm.last?.result, "2")
        vm.press("AC")
        for key in ["sqrt(", "9", "()", "+", "0", ".", ".", "5"] { vm.press(key) }
        XCTAssertEqual(vm.input, "sqrt(9)+0.5")
        vm.submit()
        XCTAssertEqual(vm.last?.result, "3.5")
        XCTAssertEqual(vm.history.entries.count, 4)
        vm.edit("50")
        vm.press("%")
        vm.submit()
        XCTAssertEqual(vm.last?.result, "0.5")
    }

    func testTabletAndFoldLayoutSamples() async throws {
        // Hosted samples exercise the production view at deterministic window
        // sizes. They supplement the real device XCUITest screenshots.
        let manager = try makeManager()
        let model = CalculatorViewModel(sessions: manager)
        for command in ["radius = 6", "pi * radius^2", "ans / 4", "plot sin -6 6"] {
            model.edit(command)
            model.submit()
        }
        let configurations: [(String, CGSize, [CGRect])] = [
            ("20-book", CGSize(width: 764, height: 642), [CGRect(x: 374, y: 0, width: 16, height: 642)]),
            ("21-tabletop", CGSize(width: 848, height: 676), [CGRect(x: 0, y: 328, width: 848, height: 20)]),
            ("22-small", CGSize(width: 320, height: 510), []),
            ("23-wide", CGSize(width: 1024, height: 770), [])
        ]
        for (name, size, divisions) in configurations {
            let view = CalculatorView(testDivisions: divisions)
                .environment(model)
                .environment(manager)
                .environment(\.horizontalSizeClass, size.width >= 640 ? .regular : .compact)
                .environment(\.palette, MathCLITheme.default.palette(.light))
                .defaultAppStorage(WorkspaceDefaults.current)
                .frame(width: size.width, height: size.height)
            let host = UIHostingController(rootView: view)
            host.safeAreaRegions = []
            host.view.frame = CGRect(origin: .zero, size: size)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(160))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    private func makeManager() throws -> SessionManager {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Session.self, HistoryEntry.self, configurations: config)
        retainedContainer = container
        return SessionManager(modelContext: container.mainContext)
    }
}
