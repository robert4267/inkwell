import CoreGraphics
@testable import UI
import XCTest

final class ChromeAdditionsTests: XCTestCase {
    // MARK: Squeeze palette

    private func gap(_ a: CGSize, _ b: CGSize) -> CGFloat { hypot(a.width - b.width, a.height - b.height) }

    func testOuterRingHasRoomForAllToolsAndThicknesses() {
        let tools = PaletteLayout.toolOffsets(count: ToolKind.allCases.count)
        let widths = PaletteLayout.widthOffsets(count: 3)
        let all = tools + widths
        for i in all.indices {
            for j in all.indices where j > i { XCTAssertGreaterThanOrEqual(gap(all[i], all[j]), 44, "\(i) and \(j)") }
        }
        for inner in PaletteLayout.offsets(count: ToolState.maxQuickColors, radius: PaletteLayout.innerRadius) {
            for outer in all { XCTAssertGreaterThanOrEqual(gap(inner, outer), 44) }
        }
    }

    func testThicknessesRunFromLeftToRightAtTheBottom() {
        let widths = PaletteLayout.widthOffsets(count: 3)
        XCTAssertLessThan(widths[0].width, widths[1].width)
        XCTAssertLessThan(widths[1].width, widths[2].width)
        XCTAssertEqual(widths[1].height, PaletteLayout.outerRadius, accuracy: 0.001)
        XCTAssertEqual(PaletteLayout.toolOffsets(count: 1)[0].height, -PaletteLayout.outerRadius, accuracy: 0.001)
    }

    // MARK: Reordering colours

    func testDraggedSwatchGoesToTheNearestPlace() {
        let cell = SwatchGrid.cell
        func target(_ from: Int, _ columns: CGFloat, _ rows: CGFloat, count: Int = 8) -> Int {
            SwatchGrid.target(from: from, travel: CGSize(width: columns * cell.width, height: rows * cell.height),
                              count: count)
        }
        XCTAssertEqual(target(0, 0.4, 0), 0)
        XCTAssertEqual(target(0, 0.6, 0), 1)
        XCTAssertEqual(target(2, -5, 0), 0)
        XCTAssertEqual(target(1, 0, 1), 7)
        XCTAssertEqual(target(7, 0, -1), 1)
        XCTAssertEqual(target(3, 0, 1), 7, "past the last one")
        XCTAssertEqual(target(3, 9, -4, count: 4), 3)
    }

    func testPreviewShowsTheOrderThatTheMoveMakes() {
        let colors = ToolState().preset.colors
        for from in colors.indices {
            for target in colors.indices {
                var state = ToolState()
                state.reduce(.movePenColor(from: from, to: target))
                for (i, color) in colors.enumerated() {
                    XCTAssertEqual(state.preset.colors[SwatchGrid.index(of: i, moving: from, to: target)], color)
                }
            }
        }
    }
}
