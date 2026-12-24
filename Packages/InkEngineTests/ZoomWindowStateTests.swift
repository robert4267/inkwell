import CoreGraphics
import XCTest
@testable import UI

@MainActor
final class ZoomWindowStateTests: XCTestCase {
    func testAutoAdvanceIsRemembered() throws {
        let name = "zoom-window-tests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        let state = ZoomWindowState(defaults: defaults)
        XCTAssertTrue(state.autoAdvances)
        state.setAutoAdvance(false)
        XCTAssertFalse(ZoomWindowState(defaults: defaults).autoAdvances)
    }

    func testALateCloseLeavesTheNextPanelAlone() throws {
        let model = try EditorModel()
        let state = model.zoomWindow
        let old = state.open(in: model)
        let new = state.open(in: model)
        state.coveredHeight = 200
        state.close(old)
        XCTAssertEqual(state.coveredHeight, 200)
        state.close(new)
        XCTAssertEqual(state.coveredHeight, 0)
    }
}
