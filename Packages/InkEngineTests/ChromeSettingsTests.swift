import CoreContracts
import SwiftUI
@testable import UI
import UIKit
import XCTest

final class ChromeSettingsTests: XCTestCase {
    private static let suite = "ChromeSettingsTests"

    @MainActor
    private func emptyDefaults() throws -> UserDefaults {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: Self.suite))
        defaults.removePersistentDomain(forName: Self.suite)
        return defaults
    }

    @MainActor
    func testToolbarSurvivesARestart() throws {
        let defaults = try emptyDefaults()
        let settings = ChromeSettings(defaults: defaults)
        XCTAssertEqual(settings.toolbar.visible, ToolKind.allCases)
        settings.toolbar.move(from: IndexSet(integer: 8), to: 0)
        settings.toolbar.setHidden(true, .image)

        let again = ChromeSettings(defaults: defaults)
        XCTAssertEqual(again.toolbar, settings.toolbar)
        XCTAssertEqual(again.toolbar.visible.first, .laser)
        XCTAssertFalse(again.toolbar.visible.contains(.image))
    }

    @MainActor
    func testOtherChoicesSurviveARestart() throws {
        let defaults = try emptyDefaults()
        let settings = ChromeSettings(defaults: defaults)
        settings.undoOnRight = true
        settings.turnsVertically = true
        settings.pillPlace = CGPoint(x: 0.25, y: 0.75)
        var again = ChromeSettings(defaults: defaults)
        XCTAssertTrue(again.undoOnRight)
        XCTAssertTrue(again.turnsVertically)
        XCTAssertEqual(again.pillPlace, CGPoint(x: 0.25, y: 0.75))
        settings.pillPlace = nil
        again = ChromeSettings(defaults: defaults)
        XCTAssertNil(again.pillPlace)
    }

    @MainActor
    func testRecentPaperIsNewestFirstAndImportsAreNotStored() throws {
        let defaults = try emptyDefaults()
        let settings = ChromeSettings(defaults: defaults)
        let size = CGSize(width: 595, height: 842)
        let dotted = PageSetup(paper: Paper(template: PaperTemplate(kind: .dotted)), size: size)
        let music = PageSetup(paper: Paper(color: .dark, template: PaperTemplate(kind: .music)), size: size)
        let asset = PageAsset(kind: .image, data: Data([1]))
        let imported = PageSetup(paper: Paper(template: PaperTemplate(kind: .imported, asset: asset)), size: size)
        for setup in [dotted, music, imported, dotted] { settings.remember(setup) }
        XCTAssertEqual(settings.recentSetups, [dotted, imported, music])
        XCTAssertEqual(ChromeSettings(defaults: defaults).recentSetups, [dotted, music])
    }

    @MainActor
    func testColorHistoryIsNewestFirstWithoutRepeats() throws {
        let defaults = try emptyDefaults()
        let settings = ChromeSettings(defaults: defaults)
        let red = try XCTUnwrap(InkColor(hex: "#FF0000")), blue = try XCTUnwrap(InkColor(hex: "0000ff"))
        for color in [red, blue, red] { settings.remember(color) }
        XCTAssertEqual(settings.colorHistory, [red, blue])
        XCTAssertEqual(ChromeSettings(defaults: defaults).colorHistory, [red, blue])
    }

    func testArrangementRepairsStoredNames() {
        let arrangement = ToolbarArrangement(order: ["laser", "unknown", "laser", "pen"], hidden: ["text", "gone"])
        XCTAssertEqual(Array(arrangement.order.prefix(3)), [.laser, .pen, .lasso])
        XCTAssertEqual(Set(arrangement.order), Set(ToolKind.allCases))
        XCTAssertEqual(arrangement.order.count, ToolKind.allCases.count)
        XCTAssertEqual(arrangement.hidden, [.text])
    }

    func testLastVisibleToolCannotBeHidden() {
        var arrangement = ToolbarArrangement()
        for kind in ToolKind.allCases { arrangement.setHidden(true, kind) }
        XCTAssertEqual(arrangement.visible, [.laser])
        arrangement.setHidden(false, .pen)
        XCTAssertEqual(arrangement.visible, [.pen, .laser])
    }

    func testMillimetres() {
        XCTAssertEqual(PenWidth.points(25.4), 72, accuracy: 0.001)
        XCTAssertEqual(PenWidth.millimetres(72), 25.4, accuracy: 0.001)
        XCTAssertEqual(PenWidth.points(0.1), 0.2835, accuracy: 0.001)
        XCTAssertEqual(PenWidth.points(2), 5.669, accuracy: 0.001)
        for width: Float in [0.8, 1.6, 14, 30] {
            XCTAssertEqual(PenWidth.points(PenWidth.millimetres(width)), width, accuracy: 0.0001)
        }
        XCTAssertEqual(PenWidth.range(for: .ballPen), 0.1...2)
        XCTAssertGreaterThan(PenWidth.range(for: .tape).upperBound, 2)
    }

    @MainActor
    func testHexColors() throws {
        let color = try XCTUnwrap(InkColor(hex: " #1A54d9 "))
        XCTAssertEqual(color.hex, "#1A54D9")
        XCTAssertEqual(InkColor(hex: "f00"), InkColor(red: 1, green: 0, blue: 0))
        for bad in ["", "#12", "12345G", "1234567"] { XCTAssertNil(InkColor(hex: bad), bad) }
        XCTAssertEqual(InkColor(chrome: color.chromeColor).hex, color.hex)
    }

    func testEverySymbolExists() {
        for icon in ChromeIcon.allCases { XCTAssertNotNil(UIImage(systemName: icon.rawValue), icon.rawValue) }
    }

    @MainActor
    func testTemplateSizes() {
        var choice = TemplateChoice(paper: Paper(), size: CGSize(width: 400, height: 600))
        XCTAssertEqual(choice.size, CGSize(width: 400, height: 600))
        choice.isLandscape = true
        XCTAssertEqual(choice.size, CGSize(width: 600, height: 400))
        choice.format = .preset("Letter")
        XCTAssertEqual(choice.size, CGSize(width: 792, height: 612))

        let pdf = PageAsset(kind: .pdf, data: Data([1]))
        choice.use(pdf, natural: CGSize(width: 500, height: 700), isDark: false, fitsPage: true)
        XCTAssertEqual(choice.size.width, 500, accuracy: 0.01)
        XCTAssertEqual(choice.size.height, 700, accuracy: 0.01)
        XCTAssertEqual(choice.paper.template.asset, pdf)
        choice.kind = .blank
        XCTAssertNil(choice.paper.template.asset)
    }
}
