@testable import UI
import XCTest

final class ChromeLayoutTests: XCTestCase {
    // MARK: Tool row

    private func bar(_ width: CGFloat, active: ToolKind = .pen,
                     _ arrangement: ToolbarArrangement = ToolbarArrangement()) -> BarLayout {
        BarLayout(width: width, arrangement: arrangement, active: active)
    }

    private func usedWidth(_ layout: BarLayout) -> CGFloat {
        let buttons = 4 + layout.tools.count + (layout.showsShare ? 1 : 0) + (layout.showsReadOnly ? 1 : 0)
        return CGFloat(buttons) * BarLayout.button + CGFloat(buttons - 3) * BarLayout.gap
            + BarLayout.groupGap * 2 + BarLayout.padding * 2
    }

    func testEverythingFitsOnAPortraitIPad() {
        let layout = bar(820)
        XCTAssertEqual(layout.tools, ToolKind.allCases)
        XCTAssertTrue(layout.overflow.isEmpty)
        XCTAssertTrue(layout.showsShare)
        XCTAssertTrue(layout.showsReadOnly)
    }

    func testNothingIsClippedOrLostAtAnyWidth() {
        for width in stride(from: CGFloat(320), through: 1400, by: 1) {
            for active in ToolKind.allCases {
                let layout = bar(width, active: active)
                XCTAssertLessThanOrEqual(usedWidth(layout), width, "at \(width)")
                XCTAssertTrue(layout.tools.contains(active), "at \(width)")
                XCTAssertEqual(Set(layout.tools + layout.overflow), Set(ToolKind.allCases))
                XCTAssertEqual(layout.tools.count + layout.overflow.count, ToolKind.allCases.count)
            }
        }
    }

    func testShareGoesBeforeTools() {
        XCTAssertTrue(bar(744).showsShare)
        let layout = bar(700)
        XCTAssertFalse(layout.showsShare)
        XCTAssertTrue(layout.showsReadOnly)
        XCTAssertTrue(layout.overflow.isEmpty)
    }

    func testSlideOverKeepsTheActiveTool() {
        let layout = bar(320, active: .laser)
        XCTAssertEqual(layout.tools, [.lasso, .laser])
        XCTAssertFalse(layout.showsReadOnly)
    }

    func testHiddenToolShowsOnlyWhileActive() {
        var arrangement = ToolbarArrangement()
        arrangement.setHidden(true, .lasso)
        XCTAssertFalse(bar(1000, arrangement).tools.contains(.lasso))
        XCTAssertTrue(bar(1000, active: .lasso, arrangement).tools.contains(.lasso))
    }

    // MARK: Pills

    private func floating(_ width: CGFloat, panel: Bool = false, right: Bool = false) -> FloatingLayout {
        FloatingLayout(size: CGSize(width: width, height: 700), showsPanel: panel, undoOnRight: right)
    }

    func testOptionsAreCentredWhenThereIsRoom() {
        let frame = floating(1180).options(contentWidth: 700, place: nil)
        XCTAssertEqual(frame.midX, 590)
        XCTAssertEqual(frame.minY, 12)
    }

    func testDockedPanelMovesThePills() {
        let layout = floating(1180, panel: true)
        XCTAssertTrue(layout.isPanelDocked)
        XCTAssertEqual(layout.undo.minX, 276)
        XCTAssertEqual(layout.options(contentWidth: 400, place: nil).midX, 264 + (1180 - 264) / 2)
        XCTAssertFalse(floating(820, panel: true).isPanelDocked)
    }

    func testOptionsNeverCoverUndoAndStayInside() {
        for width in stride(from: CGFloat(320), through: 1400, by: 10) {
            for content in stride(from: CGFloat(50), through: 900, by: 50) {
                for right in [false, true] {
                    let layout = floating(width, panel: true, right: right)
                    let frame = layout.options(contentWidth: content, place: nil)
                    XCTAssertFalse(frame.intersects(layout.undo), "\(content) in \(width)")
                    XCTAssertGreaterThanOrEqual(frame.minX, layout.area.minX - 0.01)
                    XCTAssertLessThanOrEqual(frame.maxX, layout.area.maxX + 0.01)
                    XCTAssertFalse(layout.timer(avoiding: frame).intersects(frame))
                }
            }
        }
    }

    func testDraggedPlaceSurvivesAndStaysInsideASmallerWindow() {
        let wide = floating(1180)
        let start = wide.options(contentWidth: 300, place: nil)
        let moved = wide.kept(start.offsetBy(dx: 250, dy: 400))
        let again = wide.options(contentWidth: 300, place: wide.place(of: moved))
        XCTAssertEqual(again.minX, moved.minX, accuracy: 0.01)
        XCTAssertEqual(again.minY, moved.minY, accuracy: 0.01)

        let narrow = floating(400)
        let small = narrow.options(contentWidth: 300, place: CGPoint(x: 1, y: 1))
        XCTAssertEqual(small.maxX, narrow.area.maxX, accuracy: 0.01)
        XCTAssertEqual(small.maxY, narrow.area.maxY, accuracy: 0.01)
    }

    // MARK: Squeeze palette

    func testPaletteStaysOnScreen() {
        let size = CGSize(width: 820, height: 1000)
        for point in [CGPoint.zero, CGPoint(x: 820, y: 1000), CGPoint(x: 400, y: 500)] {
            let center = PaletteLayout.center(for: point, in: size)
            let disc = CGRect(x: center.x, y: center.y, width: 0, height: 0)
                .insetBy(dx: -PaletteLayout.radius, dy: -PaletteLayout.radius)
            XCTAssertTrue(CGRect(origin: .zero, size: size).contains(disc))
        }
        XCTAssertEqual(PaletteLayout.center(for: CGPoint(x: 400, y: 500), in: size), CGPoint(x: 400, y: 500))
    }

    func testPaletteButtonsDoNotOverlap() {
        for (count, radius) in [(ToolKind.allCases.count, PaletteLayout.outerRadius),
                                (PaletteLayout.maxColors, PaletteLayout.innerRadius)] {
            let offsets = PaletteLayout.offsets(count: count, radius: radius)
            XCTAssertEqual(offsets[0].height, -radius, accuracy: 0.001)
            let gap = hypot(offsets[1].width - offsets[0].width, offsets[1].height - offsets[0].height)
            XCTAssertGreaterThanOrEqual(gap, 44)
        }
    }
}
