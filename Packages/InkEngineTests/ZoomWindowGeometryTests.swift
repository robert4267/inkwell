import CoreContracts
@testable import DocumentStore
@testable import UI
import XCTest

final class ZoomWindowGeometryTests: XCTestCase {
    private let a4 = CGSize(width: 595, height: 842)

    private func makeWindow(_ kind: PaperTemplate.Kind, view: CGSize = CGSize(width: 820, height: 210),
                        size: CGSize? = nil) -> ZoomWindowGeometry {
        let page = PageDocument(size: size ?? a4, paper: Paper(template: PaperTemplate(kind: kind)))
        return ZoomWindowGeometry(page: ZoomWindowPage(page, drawing: BackdropRenderer()), viewSize: view)
    }

    /// Where a page line appears in the window, in view points.
    private func viewY(_ y: CGFloat, in window: ZoomWindowGeometry) -> CGFloat {
        window.transform.toView(CGPoint(x: 0, y: y)).y
    }

    // MARK: Rectangle and transform

    func testTransformMapsTheRectangleOntoTheWindow() {
        for kind in [PaperTemplate.Kind.blank, .ruledWide, .cornell, .squared] {
            var window = makeWindow(kind)
            window.newLine()
            window.moveRight()
            let shown = window.transform.toView(window.rect)
            XCTAssertEqual(shown.minX, 0, accuracy: 0.001)
            XCTAssertEqual(shown.minY, 0, accuracy: 0.001)
            XCTAssertEqual(shown.width, 820, accuracy: 0.001)
            XCTAssertEqual(shown.height, 210, accuracy: 0.001)
        }
    }

    func testNeverShowsMoreThanThePageWidth() {
        var window = makeWindow(.blank, view: CGSize(width: 1180, height: 300), size: CGSize(width: 210, height: 298))
        window.setZoom(2)
        XCTAssertEqual(window.zoom, 1180 / 210, accuracy: 0.001)
        XCTAssertEqual(window.left, 0)
        window.setWidth(9999)
        XCTAssertEqual(window.width, 210, accuracy: 0.001)
        window.setWidth(1)
        XCTAssertEqual(window.zoom, 8, accuracy: 0.001)
    }

    func testRotationKeepsLineLeftEdgeAndZoom() {
        var window = makeWindow(.ruledWide)
        for _ in 0..<5 { window.newLine() }
        window.moveRight()
        let left = window.left
        window.resize(to: CGSize(width: 1180, height: 260))
        XCTAssertEqual(window.line, 5)
        XCTAssertEqual(window.left, min(left, 595 - 1180 / 3.5), accuracy: 0.001)
        XCTAssertEqual(window.zoom, 3.5)
        window.resize(to: CGSize(width: 320, height: 160))
        XCTAssertEqual(window.line, 5)
        XCTAssertEqual(window.zoom, 3.5)
    }

    func testClosingKeepsThePlace() {
        var window = makeWindow(.ruledWide)
        for _ in 0..<5 { window.newLine() }
        window.resize(to: CGSize(width: 820, height: 0))
        window.resize(to: .zero)
        window.resize(to: CGSize(width: 820, height: 210))
        XCTAssertEqual(window.line, 5)
    }

    func testResizeBeforeFirstLayoutStartsAtTheMargin() {
        var window = makeWindow(.ruledWide, view: .zero)
        XCTAssertFalse(window.isReady)
        window.resize(to: CGSize(width: 820, height: 210))
        XCTAssertEqual(window.left, window.page.lineStart - 0.04 * window.width, accuracy: 0.001)
    }

    func testDraggingStaysOnThePageAndOnLines() {
        var window = makeWindow(.ruledWide)
        window.move(to: CGPoint(x: -100, y: -100))
        XCTAssertEqual(window.left, 0)
        XCTAssertEqual(window.line, 0)
        window.move(to: CGPoint(x: 9999, y: 9999))
        XCTAssertEqual(window.rect.maxX, 595, accuracy: 0.001)
        XCTAssertEqual(window.line, window.page.lines?.last)
        window.move(to: CGPoint(x: 100, y: 300))
        let once = window
        window.move(to: once.rect.origin)
        XCTAssertEqual(window, once)
    }

    // MARK: Line locking

    func testEveryLineSitsAtTheSameHeightInTheWindow() throws {
        for kind in [PaperTemplate.Kind.ruledNarrow, .ruledWide, .cornell, .squared] {
            for zoom: CGFloat in [2, 3.5, 8] {
                var window = makeWindow(kind)
                window.setZoom(zoom)
                let grid = try XCTUnwrap(templateLineGrid(kind, size: a4))
                let lines = try XCTUnwrap(window.page.lines)
                XCTAssertEqual(lines.spacing, grid.spacing)
                let height = viewY(lines.y(0), in: window)
                XCTAssertGreaterThanOrEqual(window.top, -0.001)
                for i in 1...10 {
                    let top = window.top
                    XCTAssertTrue(window.newLine())
                    XCTAssertEqual(window.top - top, grid.spacing, accuracy: 0.0001)
                    XCTAssertEqual(viewY(grid.firstLine + (lines.first - grid.firstLine) + CGFloat(i) * grid.spacing,
                                         in: window), height, accuracy: 0.001)
                }
                window.moveUp()
                XCTAssertEqual(window.line, 9)
            }
        }
    }

    func testStopsAtTheLastPrintedLine() {
        for size in [a4, CGSize(width: 420, height: 595), CGSize(width: 612, height: 792), CGSize(width: 842, height: 595)] {
            let wide = WritingLines.ruled(size, spacing: WritingLines.wideSpacing)
            XCTAssertEqual(makeWindow(.ruledWide, size: size).page.lines?.last, wide.count - 1)
            // Cornell writing starts below the header line.
            XCTAssertEqual(makeWindow(.cornell, size: size).page.lines?.last, wide.count - 2)
            let narrow = WritingLines.ruled(size, spacing: WritingLines.narrowSpacing)
            XCTAssertEqual(makeWindow(.ruledNarrow, size: size).page.lines?.last, narrow.count - 1)
            let squares = WritingLines.squares(size), lines = makeWindow(.squared, size: size).page.lines
            XCTAssertEqual(lines?.y(lines?.last ?? 0) ?? 0, squares.y(squares.count - 1), accuracy: 0.001)
        }
    }

    func testSquaredPaperLeavesRoomAboveTheFirstLine() throws {
        let lines = try XCTUnwrap(makeWindow(.squared).page.lines)
        XCTAssertGreaterThanOrEqual(lines.first, lines.spacing)
        XCTAssertLessThan(lines.first, lines.spacing * 2)
    }

    func testCornellStartsRightOfTheCueColumn() {
        let window = makeWindow(.cornell)
        XCTAssertEqual(window.page.lineStart, CornellLayout(a4).cueX + 8, accuracy: 0.001)
        XCTAssertGreaterThan(window.left, 100)
    }

    // MARK: Advancing

    func testAdvancePutsTheLastWordNearTheLeftEdge() {
        for zoom: CGFloat in [2.5, 3.5, 6] {
            var window = makeWindow(.ruledWide)
            window.setZoom(zoom)
            XCTAssertEqual(window.zoneStart, window.left + 0.85 * window.width, accuracy: 0.001)
            let ink = window.zoneStart + 2
            XCTAssertEqual(window.advance(past: ink), .moved)
            XCTAssertEqual(window.line, 0)
            let expected = 820 * ZoomWindowGeometry.lead
            let shown = window.transform.toView(CGPoint(x: ink, y: 0)).x
            // At a low zoom the end of the line comes first.
            if window.isAtLineEnd { XCTAssertGreaterThanOrEqual(shown, expected - 0.001) }
            else { XCTAssertEqual(shown, expected, accuracy: 0.001) }
        }
    }

    func testAWholeLineEndsAtTheMarginAndReturns() {
        for kind in [PaperTemplate.Kind.ruledWide, .cornell, .squared, .blank] {
            for zoom: CGFloat in [2, 3.5, 8] {
                var window = makeWindow(kind)
                window.setZoom(zoom)
                window.start()
                let start = window.left, top = window.top
                var steps = 0
                while window.top == top, steps < 50 {
                    XCTAssertLessThanOrEqual(window.rect.maxX, 595.001)
                    XCTAssertLessThanOrEqual(window.zoneStart, window.page.lineEnd + 0.001)
                    XCTAssertEqual(window.advance(past: window.zoneStart + 0.5), window.top == top ? .moved : .newLine)
                    steps += 1
                }
                XCTAssertLessThan(steps, 50)
                XCTAssertEqual(window.left, start, accuracy: 0.001)
            }
        }
    }

    func testZoneBeginsAtTheMarginAtTheEndOfALine() {
        var window = makeWindow(.ruledWide)
        while window.canMoveRight { window.moveRight() }
        XCTAssertEqual(window.zoneStart, window.page.lineEnd, accuracy: 0.001)
        window.setZone(0.5)
        XCTAssertLessThanOrEqual(window.zoneStart, window.page.lineEnd + 0.001)
    }

    func testInkRightBeforeTheMarginGoesToTheNextLine() {
        var window = makeWindow(.ruledWide)
        window.move(to: CGPoint(x: 340, y: 0))
        XCTAssertFalse(window.isAtLineEnd)
        XCTAssertEqual(window.advance(past: window.page.lineEnd - 3), .newLine)
        XCTAssertEqual(window.line, 1)
    }

    func testStopsAtTheBottomOfThePage() {
        for kind in [PaperTemplate.Kind.ruledWide, .blank] {
            var window = makeWindow(kind)
            var steps = 0
            while window.newLine(), steps < 200 { steps += 1 }
            XCTAssertLessThan(steps, 200)
            XCTAssertFalse(window.canMoveDown)
            while window.canMoveRight { window.moveRight() }
            let before = window
            XCTAssertEqual(window.advance(past: window.zoneStart + 1), .endOfPage)
            XCTAssertEqual(window, before)
        }
    }

    func testPlainPaperMovesByTheWindowHeight() {
        var window = makeWindow(.blank)
        XCTAssertEqual(window.height, 60, accuracy: 0.001)
        XCTAssertTrue(window.newLine())
        XCTAssertEqual(window.top, 60, accuracy: 0.001)
        window.moveUp()
        XCTAssertEqual(window.top, 0, accuracy: 0.001)
        while window.newLine() {}
        XCTAssertEqual(window.rect.maxY, 842, accuracy: 0.001)
    }

    func testZoneStaysWithinItsLimits() {
        var window = makeWindow(.blank)
        window.setZone(0.9)
        XCTAssertEqual(window.zone, 0.5)
        window.setZone(-1)
        XCTAssertEqual(window.zone, 0.05)
    }

    // MARK: Pages

    func testAnotherPageStartsOverAndOtherPaperDoesNot() throws {
        var window = makeWindow(.ruledWide)
        for _ in 0..<8 { window.newLine() }
        window.moveRight()
        let left = window.left, top = window.top
        window.show(makeWindow(.ruledNarrow).page, restarts: false)
        XCTAssertEqual(window.left, left, accuracy: 0.001)
        let spacing = try XCTUnwrap(window.page.lines).spacing
        XCTAssertEqual(window.top, top, accuracy: spacing / 2 + 0.001)
        window.show(makeWindow(.ruledWide).page, restarts: true)
        XCTAssertEqual(window, makeWindow(.ruledWide))
    }

    func testPanelHeightLimits() {
        XCTAssertEqual(ZoomWindowDock.height(wanted: 270, clearance: 20, available: 1000), 290)
        XCTAssertEqual(ZoomWindowDock.height(wanted: 10, clearance: 0, available: 1000), 160)
        XCTAssertEqual(ZoomWindowDock.height(wanted: 5000, clearance: 0, available: 1000), 600)
        XCTAssertEqual(ZoomWindowDock.height(wanted: 270, clearance: 400, available: 600), 560)
        XCTAssertEqual(ZoomWindowDock.height(wanted: 270, clearance: 400, available: 500), 500)
    }
}
