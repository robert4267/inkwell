import XCTest

/// The shortest way through the app. When this fails, look here first.
final class SmokeTaps: TapCase {
    func testWriteAndComeBack() throws {
        startInNotebook()
        shoot("notebook")
        draw(from: (0.2, 0.3), to: (0.7, 0.32))
        expect("one stroke is on the page") { $0.strokes == 1 }
        tap("Undo")
        expect("the stroke is gone") { $0.strokes == 0 }
        tap("Redo")
        expect("the stroke is back") { $0.strokes == 1 }
        shoot("stroke")
        restart()
        waitForEditor()
        expect("the stroke was saved") { $0.strokes == 1 && $0.tabs == ["Taps"] }
        shoot("restarted")
        tap("Library")
        shoot("library")
        printScreen()
    }

    func testDemoStarts() throws {
        startDemo("writing")
        expect("the sample has ink") { $0.strokes > 3 }
        printScreen()
    }
}
