import CoreContracts
import CoreGraphics
@testable import DocumentStore
@testable import InkEngine
import UIKit
@testable import UI
import XCTest

/// Files on their way in: PDFs as notebooks, several files at once, and files that cannot be read.
@MainActor
final class FixImportTests: XCTestCase {
    private var folder = URL.temporaryDirectory

    override func setUp() async throws {
        folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    // MARK: Building

    private func file(_ name: String, _ data: Data) throws -> URL {
        let url = folder.appending(path: name, directoryHint: .notDirectory)
        try data.write(to: url)
        return url
    }

    /// Written by hand, because Core Graphics cannot write a turned page.
    private nonisolated static func pdf(_ pages: [(about: String, content: String)]) -> Data {
        let kids = pages.indices.map { "\(3 + $0 * 2) 0 R" }.joined(separator: " ")
        var objects = ["<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [\(kids)] /Count \(pages.count) >>"]
        for (i, page) in pages.enumerated() {
            objects.append("<< /Type /Page /Parent 2 0 R \(page.about) /Resources << >> /Contents \(4 + i * 2) 0 R >>")
            objects.append("<< /Length \(page.content.utf8.count) >>\nstream\n\(page.content)\nendstream")
        }
        var text = "%PDF-1.4\n", table = "0000000000 65535 f \n"
        for (i, object) in objects.enumerated() {
            table += String(format: "%010d 00000 n \n", text.utf8.count)
            text += "\(i + 1) 0 obj\n\(object)\nendobj\n"
        }
        let start = text.utf8.count
        text += "xref\n0 \(objects.count + 1)\n\(table)trailer\n"
        text += "<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(start)\n%%EOF\n"
        return Data(text.utf8)
    }

    private nonisolated static let red = "1 0 0 rg 0 0 300 400 re f"
    private nonisolated static let blue = "0 0 1 rg 0 0 300 400 re f"
    private nonisolated static let plain = "/MediaBox [0 0 300 400]"

    private nonisolated static func sheet(_ content: String) -> (about: String, content: String) { (plain, content) }

    private func makeWindow() async -> AppWindow {
        let window = AppWindow(library: LibraryModel(store: NotebookStore(root: folder.appending(path: "library"))))
        await window.library.load()
        window.imports.begin()
        return window
    }

    /// Waits until the imports are done.
    private func add(_ files: [URL], to window: AppWindow, at place: FileImports.Place = .library(nil)) async throws {
        window.imports.add(files, to: place)
        let end = ContinuousClock.now + .seconds(30)
        while window.imports.isWorking {
            guard ContinuousClock.now < end else { return XCTFail("the import never ends") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    // MARK: PDFs

    func testAPDFOpensAsANotebook() async throws {
        // The visible part is 200 x 250 around a black field at its lower left. Turned clockwise that is the upper left.
        let turned = "1 g 0 0 400 400 re f 0 g 50 100 60 60 re f"
        let window = await makeWindow()
        try await add([try file("Lecture.pdf", Self.pdf([
            Self.sheet(Self.red), ("/MediaBox [0 0 400 400] /CropBox [50 100 250 350] /Rotate 90", turned), Self.sheet(Self.blue),
        ]))], to: window)

        XCTAssertNil(window.library.problem)
        XCTAssertFalse(window.showsLibrary, "it is open")
        let editor = try XCTUnwrap(window.editor)
        XCTAssertEqual(editor.document.title, "Lecture")
        XCTAssertEqual(editor.document.pages.map(\.size),
                       [CGSize(width: 300, height: 400), CGSize(width: 250, height: 200), CGSize(width: 300, height: 400)])
        let pages = editor.document.pages.map { editor.document.content(of: $0) }
        XCTAssertEqual(pages.map(\.paper.template.assetPage), [1, 2, 3])
        XCTAssertEqual(Set(pages.compactMap { $0.paper.template.asset?.id }).count, 1, "the file is kept once")

        func check(_ page: Int, _ x: CGFloat, _ y: CGFloat, _ color: SIMD3<Int>, line: UInt = #line) throws {
            XCTAssertLessThan(BackdropShot.distance(try BackdropShot(pages[page]).color(x, y), color), 40, line: line)
        }
        try check(0, 150, 200, SIMD3(255, 0, 0))
        try check(1, 30, 30, SIMD3(0, 0, 0))
        try check(1, 30, 170, SIMD3(255, 255, 255))
        try check(1, 220, 30, SIMD3(255, 255, 255))
        try check(2, 150, 200, SIMD3(0, 0, 255))
    }

    func testThePagesAreThereAfterARestart() async throws {
        let first = await makeWindow()
        try await add([try file("Two.pdf", Self.pdf([Self.sheet(Self.red), Self.sheet(Self.blue)]))], to: first)
        await first.library.flush()

        let second = await makeWindow()
        let id = try XCTUnwrap(second.library.contents.notebooks.first?.id)
        await second.open(id)
        let document = try XCTUnwrap(second.editor?.document)
        let last = document.content(of: document.pages[1])
        XCTAssertEqual(last.paper.template.assetPage, 2)
        XCTAssertLessThan(BackdropShot.distance(try BackdropShot(last).color(150, 200), SIMD3(0, 0, 255)), 40)
    }

    func testPaperSavedBeforePageNumbersStillOpens() throws {
        let asset = PageAsset(kind: .pdf, data: Self.pdf([Self.sheet(Self.red)]))
        let paper = Paper(template: PaperTemplate(kind: .imported, asset: asset))
        let old = try JSONEncoder().encode(paper)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("assetPage"), "nothing is written for page 1")
        XCTAssertEqual(try JSONDecoder().decode(Paper.self, from: old), paper)
    }

    /// Off the main actor, because the drawing is.
    nonisolated func testManyThreadsDrawOneDocument() {
        let asset = PageAsset(kind: .pdf, data: Self.pdf([Self.sheet(Self.red), Self.sheet(Self.blue)]))
        let pages = [1, 2].map {
            PageDocument(size: CGSize(width: 300, height: 400),
                         paper: Paper(template: PaperTemplate(kind: .imported, asset: asset, assetPage: $0)))
        }
        DispatchQueue.concurrentPerform(iterations: 200) { i in
            let expected = i % 2 == 0 ? SIMD3(255, 0, 0) : SIMD3(0, 0, 255)
            let found = (try? BackdropShot(pages[i % 2], scale: 0.2))?.color(150, 200)
            XCTAssertLessThan(found.map { BackdropShot.distance($0, expected) } ?? 1000, 40)
        }
    }

    func testALongPDF() async throws {
        let window = await makeWindow()
        try await add([try file("Long.pdf", Self.pdf(Array(repeating: Self.sheet(Self.red), count: 300)))], to: window)
        XCTAssertEqual(window.editor?.document.pages.count, 300)
        await window.library.flush()
        let files = try FileManager.default.subpathsOfDirectory(atPath: folder.path(percentEncoded: false))
        XCTAssertEqual(files.filter { $0.contains("/assets/") }.count, 1)
    }

    func testHighlightedTextStaysReadable() async throws {
        let asset = PageAsset(kind: .pdf, data: Self.pdf([("/MediaBox [0 0 200 200]", "1 g 0 0 200 200 re f 0 g 90 0 20 200 re f")]))
        let marker = Stroke(style: InkStyle(tool: .highlighter, color: InkColor(red: 1, green: 1, blue: 0), width: 30), points: (0..<20).map {
            StrokePoint(x: 20 + Float($0) * 8, y: 100, force: 0.5, altitude: 1, azimuth: 0, rollAngle: 0, timestamp: Double($0) / 240)
        })
        let page = PageDocument(size: CGSize(width: 200, height: 200),
                                paper: Paper(template: PaperTemplate(kind: .imported, asset: asset, assetPage: 1)), strokes: [marker])
        let renderer = try InkRenderer(shaper: RendererPlainShaper(), mailbox: LiveInkMailbox(), counters: PerformanceCounters(),
                                       backdrop: BackdropRenderer(), memoryLimit: 64 << 20)
        await renderer.setPage(page, change: .reload)
        await renderer.setTransform(PageTransform(zoom: 1, origin: .zero))
        let shot = try await renderer.snapshot(size: page.size, scale: 2, waitForTiles: true)
        XCTAssertLessThanOrEqual(shot.rendererPixel(200, 200).distance(to: .black), 8, "the black stays black")
        XCTAssertLessThan(shot.rendererPixel(100, 200).blue, 200, "beside it is the marker")
        XCTAssertGreaterThan(shot.rendererPixel(100, 200).red, 240)
    }

    func testAPDFWithAPassword() async throws {
        let url = folder.appending(path: "Secret.pdf")
        let info = [kCGPDFContextUserPassword: "sesame", kCGPDFContextOwnerPassword: "sesame"] as CFDictionary
        var box = CGRect(x: 0, y: 0, width: 300, height: 400)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, info))
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.closePDF()
        // There is no window here to ask for the password in.
        let window = await makeWindow()
        try await add([url], to: window)
        XCTAssertEqual(window.library.contents.notebooks.count, 0)
        XCTAssertTrue(window.library.problem?.contains("password") ?? false)
    }

    func testPagesGoIntoAnOpenNotebook() async throws {
        let window = await makeWindow()
        let id = window.library.createNotebook(title: "Notes", cover: nil, in: nil,
                                               pages: [EditorDocument.firstPage, EditorDocument.firstPage])
        await window.open(id)
        let document = try XCTUnwrap(window.editor?.document)
        let before = document.pages.map(\.id)
        try await add([try file("Two.pdf", Self.pdf([Self.sheet(Self.red), Self.sheet(Self.blue)]))], to: window,
                      at: .pages(of: id, after: before[0]))
        XCTAssertEqual(document.pages.count, 4)
        XCTAssertEqual([document.pages[0].id, document.pages[3].id], before)
        XCTAssertEqual(document.currentIndex, 1, "the first new page is on screen")
        XCTAssertEqual(window.library.contents.notebooks.count, 1)
    }

    // MARK: Other files

    func testSeveralFilesAndAnArchive() async throws {
        let one = try file("One.pdf", Self.pdf([Self.sheet(Self.red)]))
        let zip = folder.appending(path: "More.zip")
        let writer = try ZipWriter(url: zip)
        try writer.add("a/Two.pdf", data: Self.pdf([Self.sheet(Self.blue)]))
        try writer.add("b/Three.pdf", data: Self.pdf([Self.sheet(Self.blue)]))
        try writer.add("__MACOSX/a/._Two.pdf", data: Data([1]))
        try writer.add("readme.txt", data: Data([1]))
        try writer.finish()
        let window = await makeWindow()
        try await add([one, zip], to: window)
        XCTAssertEqual(window.library.contents.notebooks.map(\.title).sorted(), ["One", "Three", "Two"])
        XCTAssertTrue(window.showsLibrary, "none of them is opened")
        XCTAssertNil(window.library.problem)
    }

    func testAPicture() async throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20)).pngData { $0.fill(CGRect(x: 0, y: 0, width: 40, height: 20)) }
        let window = await makeWindow()
        try await add([try file("Map.png", image)], to: window)
        XCTAssertEqual(window.editor?.document.title, "Map")
        XCTAssertEqual(window.editor?.page.items.count, 1)
    }

    func testAFileThatIsSomethingElse() async throws {
        let window = await makeWindow()
        try await add([try file("Letter.docx", Data("hello".utf8))], to: window)
        XCTAssertTrue(window.library.problem?.contains("Letter") ?? false)
        window.library.problem = nil
        try await add([try file("Broken.pdf", Data("hello".utf8))], to: window)
        XCTAssertTrue(window.library.problem?.contains("damaged") ?? false)
        XCTAssertEqual(window.library.contents.notebooks.count, 0)
    }

    func testStoppingLeavesNothingBehind() async throws {
        let window = await makeWindow()
        window.imports.add([try file("Long.pdf", Self.pdf(Array(repeating: Self.sheet(Self.red), count: 300)))])
        window.imports.stop()
        while window.imports.isWorking { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(window.library.contents.notebooks.count, 0)
        XCTAssertNil(window.library.problem)
        try await add([try file("Next.pdf", Self.pdf([Self.sheet(Self.red)]))], to: window)
        XCTAssertEqual(window.library.contents.notebooks.map(\.title), ["Next"])
    }

    func testFilesWaitForTheLibrary() async throws {
        let window = AppWindow(library: LibraryModel(store: MemoryLibrary()))
        window.imports.add([try file("Early.pdf", Self.pdf([Self.sheet(Self.red)]))])
        XCTAssertFalse(window.imports.isWorking)
        await window.library.load()
        window.imports.begin()
        while window.imports.isWorking { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(window.editor?.document.title, "Early")
    }
}
