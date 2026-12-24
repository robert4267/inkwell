import CoreGraphics
import SwiftUI
@testable import UI
import UIKit
import XCTest

final class ChromeMotionTests: XCTestCase {
    /// Wide enough for a docked page panel on every simulator.
    private static let size = CGSize(width: 1180, height: 820)

    @MainActor
    private func show(_ model: EditorModel) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        // A child of fixed size, because the simulator may be held upright.
        let host = UIHostingController(rootView: EditorScreen(model: model, version: "test"))
        let root = UIViewController()
        root.addChild(host)
        host.view.autoresizingMask = []
        host.view.frame = CGRect(origin: .zero, size: Self.size)
        root.view.addSubview(host.view)
        host.didMove(toParent: root)
        window.rootViewController = root
        window.makeKeyAndVisible()
        return window
    }

    @MainActor
    private func findCanvas(in view: UIView) -> CanvasHostView? {
        if let canvas = view as? CanvasHostView { return canvas }
        for child in view.subviews { if let found = findCanvas(in: child) { return found } }
        return nil
    }

    /// Lets animations run, and returns the widths the canvas had on the way.
    @MainActor
    private func widths(in window: UIWindow, for seconds: TimeInterval = 1.2) throws -> Set<CGFloat> {
        var widths: Set<CGFloat> = []
        let end = Date(timeIntervalSinceNow: seconds)
        while Date() < end {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            widths.insert(try XCTUnwrap(findCanvas(in: window)).bounds.width)
        }
        return widths
    }

    @MainActor
    private func canvasFrame(in window: UIWindow) throws -> CGRect {
        let canvas = try XCTUnwrap(findCanvas(in: window))
        return canvas.convert(canvas.bounds, to: window)
    }

    @MainActor
    func testDockingThePanelResizesTheCanvasOnlyOnce() throws {
        let model = try EditorModel()
        let window = try show(model)
        defer { window.isHidden = true }
        _ = try widths(in: window)
        let full = Self.size.width, beside = full - FloatingLayout.panelWidth
        XCTAssertEqual(try canvasFrame(in: window).width, full, accuracy: 0.5)

        model.showsPagePanel = true
        XCTAssertTrue(try widths(in: window).isSubset(of: [full, beside]))
        var frame = try canvasFrame(in: window)
        XCTAssertEqual(frame.minX, FloatingLayout.panelWidth, accuracy: 0.5)
        XCTAssertEqual(frame.width, beside, accuracy: 0.5)

        model.showsPagePanel = false
        XCTAssertTrue(try widths(in: window).isSubset(of: [full, beside]))
        frame = try canvasFrame(in: window)
        XCTAssertEqual(frame.minX, 0, accuracy: 0.5)
        XCTAssertEqual(frame.width, full, accuracy: 0.5)
    }

    @MainActor
    func testClosingThePanelHalfwayLeavesTheCanvasWhole() throws {
        let model = try EditorModel()
        let window = try show(model)
        defer { window.isHidden = true }
        _ = try widths(in: window)
        model.showsPagePanel = true
        _ = try widths(in: window, for: 0.1)
        model.showsPagePanel = false
        _ = try widths(in: window)
        let frame = try canvasFrame(in: window)
        XCTAssertEqual(frame.minX, 0, accuracy: 0.5)
        XCTAssertEqual(frame.width, Self.size.width, accuracy: 0.5)
    }
}
