import CoreContracts
import Foundation
import SwiftUI
import Synchronization
import UIKit
import XCTest
@testable import UI

/// Stands in for Touch ID and the passcode.
private final class Passcode: Sendable {
    private let state = Mutex((asked: 0, isRight: true))

    var asked: Int { state.withLock { $0.asked } }
    func set(isRight: Bool) { state.withLock { $0.isRight = isRight } }

    func ask() -> Bool {
        state.withLock {
            $0.asked += 1
            return $0.isRight
        }
    }
}

@MainActor
private final class Answer {
    var text: String?
    var files: [URL]?
    var missing = 0
}

@MainActor
final class FixLibraryTests: XCTestCase {
    private func makeWindow(_ passcode: Passcode = Passcode()) async -> AppWindow {
        let library = LibraryModel(store: MemoryLibrary())
        library.asker = { _ in passcode.ask() }
        await library.load()
        return AppWindow(library: library)
    }

    private func add(_ title: String, to window: AppWindow, isLocked: Bool = false) -> NotebookID {
        let id = window.library.createNotebook(title: title, cover: nil, in: nil, pages: [EditorDocument.firstPage])
        if isLocked { window.library.change(id) { $0.isLocked = true } }
        return id
    }

    private func wait(until isDone: () -> Bool) async throws {
        for _ in 0..<100 where !isDone() { try await Task.sleep(for: .milliseconds(30)) }
        XCTAssertTrue(isDone())
    }

    // MARK: Lock

    func testContinueAsksAgain() async throws {
        let passcode = Passcode(), window = await makeWindow(passcode)
        let id = add("Diary", to: window, isLocked: true)
        await window.open(id)
        XCTAssertEqual(passcode.asked, 1)
        XCTAssertEqual(window.cover(isInFront: true), .none)
        XCTAssertEqual(window.cover(isInFront: false), .hidden, "the app switcher shows no page")

        window.goHome()
        XCTAssertEqual(window.cover(isInFront: false), .none, "the library may be seen")
        try await Task.sleep(for: .milliseconds(500))
        passcode.set(isRight: false)
        window.returnToEditor()
        try await wait { passcode.asked == 2 }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(window.showsLibrary, "without the passcode it stays closed")
        passcode.set(isRight: true)
        window.returnToEditor()
        try await wait { !window.showsLibrary }
        XCTAssertEqual(passcode.asked, 3)
        XCTAssertEqual(window.cover(isInFront: true), .none)
    }

    func testAMinuteAwayAsksAgain() async throws {
        let passcode = Passcode(), window = await makeWindow(passcode)
        await window.open(add("Diary", to: window, isLocked: true))
        let start = ContinuousClock.now
        window.leaveApp(at: start)
        window.returnToApp(at: start + .seconds(30))
        XCTAssertFalse(window.asksAgain, "a short look at another app")
        window.leaveApp(at: start)
        window.returnToApp(at: start + .seconds(61))
        XCTAssertEqual(window.cover(isInFront: true), .asking)
        passcode.set(isRight: false)
        let refused = await window.unlockEditor()
        XCTAssertFalse(refused)
        XCTAssertEqual(window.cover(isInFront: true), .asking)
        passcode.set(isRight: true)
        let allowed = await window.unlockEditor()
        XCTAssertTrue(allowed)
        XCTAssertEqual(window.cover(isInFront: true), .none)
    }

    func testOtherTabsAskByThemselves() async throws {
        let passcode = Passcode(), window = await makeWindow(passcode)
        let open = add("Maths", to: window), locked = add("Diary", to: window, isLocked: true)
        await window.open(locked)
        await window.open(open)
        window.goHome()
        try await Task.sleep(for: .milliseconds(500))
        window.returnToEditor()
        XCTAssertFalse(window.showsLibrary, "a notebook without a lock is there at once")
        XCTAssertEqual(passcode.asked, 1)
        let editor = try XCTUnwrap(window.editor)
        editor.open(try XCTUnwrap(editor.workspace.documents.first { $0.id == locked }))
        XCTAssertEqual(window.cover(isInFront: true), .asking, "the tab of a locked one shows no page")
        window.library.change(locked) { $0.isLocked = false }
        XCTAssertEqual(window.cover(isInFront: true), .none)
    }

    // MARK: Windows

    func testTheOtherWindowSaysWhereTheNotebookWent() async throws {
        let first = await makeWindow(), second = AppWindow(library: first.library)
        let id = add("Maths", to: first)
        await first.open(id)
        XCTAssertNil(first.imports.message)
        await second.open(id)
        XCTAssertEqual(first.imports.message, "\u{201C}Maths\u{201D} is now open in another window.")
        XCTAssertNil(second.imports.message)
    }

    // MARK: Library

    func testACopyIsThereOnceSaved() async throws {
        let window = await makeWindow()
        let id = add("Maths", to: window)
        window.library.duplicate(id)
        let copy = try XCTUnwrap(window.library.contents.notebooks.first { $0.id != id })
        await window.library.saved()
        let session = try await window.library.store.open(copy.id)
        XCTAssertEqual(session.outline.pages.count, 1)
    }

    func testFilter() async throws {
        let window = await makeWindow(), state = LibraryState(window: window)
        let folder = window.library.createFolder(name: "School", look: FolderLook(), in: nil)
        let plain = add("Maths", to: window), locked = add("Diary", to: window, isLocked: true)
        let liked = add("Ideas", to: window)
        window.library.change(liked) { $0.isFavorite = true }
        func shown(_ filter: LibraryFilter) -> Set<LibraryEntry.ID> {
            state.filter = filter
            return Set(state.entries.map(\.id))
        }
        XCTAssertEqual(shown(.everything).count, 4)
        XCTAssertEqual(shown(.folders), [.folder(folder)])
        XCTAssertEqual(shown(.notebooks), [.notebook(plain), .notebook(locked), .notebook(liked)])
        XCTAssertEqual(shown(.favorites), [.notebook(liked)])
        XCTAssertEqual(shown(.locked), [.notebook(locked)])
        state.createFolder(name: "New", look: FolderLook())
        XCTAssertEqual(state.filter, .everything, "something new must be in sight")
        state.filter = .locked
        state.show(.favorites)
        state.show(.documents)
        XCTAssertEqual(state.filter, .everything)
    }

    func testHeaderFitsWithAFilter() async throws {
        let window = await makeWindow(), state = LibraryState(window: window)
        state.show(window.library.createFolder(name: "A folder with quite a long name", look: FolderLook(), in: nil))
        state.filter = .favorites
        for width in [CGFloat(320), 375, 507, 744, 900, 1180] {
            let header = LibraryHeader(state: state, isWide: width >= LibraryLayout.wide, width: width)
            let size = UIHostingController(rootView: header).sizeThatFits(in: CGSize(width: width, height: 900))
            XCTAssertLessThanOrEqual(size.width, width, "header at \(width)")
        }
    }

    /// Swiping the file picker away can leave the switch on.
    func testThePickerOpensAgain() async throws {
        let state = LibraryState(window: await makeWindow())
        state.isPickingFile = true
        state.pickFile(for: .backup)
        XCTAssertFalse(state.isPickingFile, "only a change opens it")
        state.pickFile(for: .anything)
        try await wait { state.isPickingFile }
        XCTAssertEqual(state.filePurpose, .backup, "a quick second tap changes nothing")
    }

    func testAnUnreadablePictureIsReported() async throws {
        let window = await makeWindow(), state = LibraryState(window: window)
        let seen = Answer()
        await state.createNotebook {
            seen.text = state.opening
            return nil
        }
        XCTAssertEqual(seen.text, "Getting the picture\u{2026}")
        XCTAssertNil(state.opening)
        XCTAssertNotNil(window.library.problem)
        XCTAssertTrue(window.library.contents.notebooks.isEmpty)
    }

    func testDroppedFilesArriveTogether() async throws {
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).pngData { _ in }
        let file = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).png")
        try picture.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let good = try XCTUnwrap(NSItemProvider(contentsOf: file)), other = NSItemProvider(object: "words" as NSString)
        let answer = Answer()
        DroppedFiles.take([good, other, good]) { files, missing in
            answer.files = files
            answer.missing = missing
        }
        try await wait { answer.files != nil }
        XCTAssertEqual(answer.missing, 1)
        XCTAssertEqual(answer.files?.count, 2)
        for copy in answer.files ?? [] { XCTAssertEqual(try Data(contentsOf: copy), picture) }
    }

    func testSlowOpeningIsShown() async throws {
        let window = await makeWindow()
        window.library.asker = { _ in
            try? await Task.sleep(for: .milliseconds(900))
            return true
        }
        let state = LibraryState(window: window)
        state.open(add("Diary", to: window, isLocked: true))
        XCTAssertNil(state.opening, "not for something quick")
        try await wait { state.opening != nil }
        try await wait { !state.isOpening }
        XCTAssertNil(state.opening)
        XCTAssertFalse(window.showsLibrary)
    }
}
