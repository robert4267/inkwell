import CoreContracts
import DocumentStore
import Foundation
import ImageIO
import Observation
import PDFEngine
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Brings files into the library of one window, whether they were picked, dropped, or sent by another app.
/// Nothing is added before all files of one go are read, so stopping leaves nothing behind.
@MainActor
@Observable
final class FileImports {
    enum Place {
        /// New notebooks in this folder, or at the top level.
        case library(FolderID?)
        /// New pages in a notebook. Without a page to follow they come first.
        case pages(of: NotebookID, after: PageID?)
    }

    struct Progress: Equatable {
        var title: String
        var done = 0
        /// 0 while the amount is not known.
        var total = 0
        var canStop = true
    }

    private struct Job {
        let files: [URL]
        let place: Place
    }

    /// What one go has brought up so far.
    private struct Findings {
        struct Notebook {
            let title: String
            let pages: [PageDocument]
            var summary: String?
            var notes: [String] = []
        }

        var notebooks: [Notebook] = []
        var pictures: [(name: String, page: PageDocument)] = []
        /// Full sentences about files that could not be read.
        var problems: [String] = []
        /// Backups report by themselves.
        var hasBackup = false
    }

    private(set) var progress: Progress?
    /// A short note that goes away by itself.
    var message: String?
    @ObservationIgnored let anchor = WindowAnchor()
    @ObservationIgnored private weak var window: AppWindow?
    @ObservationIgnored private var jobs: [Job] = []
    @ObservationIgnored private var work: Task<Void, Never>?
    /// Files can arrive while the app is still starting.
    @ObservationIgnored private var isReady = false
    /// Tells late news of an earlier file from that of this one.
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var picker: FilePicker?

    init(window: AppWindow) { self.window = window }

    var isWorking: Bool { work != nil }

    // MARK: Asking

    /// Once the library is loaded and the tabs of last time are back.
    func begin() {
        isReady = true
        startNext()
    }

    /// Files are read after this returns, one after another.
    func add(_ files: [URL], to place: Place = .library(nil)) {
        guard !files.isEmpty else { return }
        jobs.append(Job(files: files, place: place))
        startNext()
    }

    func stop() {
        jobs = []
        work?.cancel()
    }

    /// Lets the user choose files whose pages go into an open notebook.
    func pickPages(for notebook: NotebookID, after page: PageID?) {
        let place = Place.pages(of: notebook, after: page)
        #if DEBUG
        if let sample = ImportSamples.picked { return add([sample], to: place) }
        #endif
        Task {
            // The popover with the button is still closing.
            await anchor.waitUntilFree()
            guard let root = anchor.view?.window?.rootViewController else { return }
            let picker = FilePicker { [weak self] files in
                self?.picker = nil
                self?.add(files, to: place)
            }
            self.picker = picker
            let controller = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf, .image])
            controller.allowsMultipleSelection = true
            controller.delegate = picker
            root.present(controller, animated: true)
        }
    }

    private func startNext() {
        guard isReady, work == nil, !jobs.isEmpty else { return }
        work = Task {
            while !Task.isCancelled, !jobs.isEmpty { await run(jobs.removeFirst()) }
            progress = nil
            work = nil
            // What came in after stopping.
            startNext()
        }
    }

    // MARK: Reading

    private func run(_ job: Job) async {
        message = nil
        let folder = FileManager.default.temporaryDirectory.appending(path: "Import-\(UUID().uuidString)", directoryHint: .isDirectory)
        // What was read stays readable after its file is gone.
        defer { try? FileManager.default.removeItem(at: folder) }
        var found = Findings()
        for file in job.files {
            let name = file.deletingPathExtension().lastPathComponent
            guard !Task.isCancelled else { break }
            progress = Progress(title: "Opening \u{201C}\(name)\u{201D}")
            do {
                let copy = try await Self.copy(file, into: folder)
                try await read(copy, of: job, in: folder, to: &found)
            } catch is CancellationError {
                break
            } catch {
                found.problems.append("\u{201C}\(name)\u{201D} could not be added. \(error.localizedDescription)")
            }
        }
        guard !Task.isCancelled else {
            say(found.hasBackup ? "The import was stopped." : "The import was stopped. Nothing was added.")
            return
        }
        await finish(found, at: job.place)
    }

    /// `file` is our own copy.
    private func read(_ file: URL, of job: Job, in folder: URL, isInArchive: Bool = false, to found: inout Findings) async throws {
        let name = file.deletingPathExtension().lastPathComponent
        switch await FileKind.of(file) {
        case .pdf:
            guard let pdf = try await readPDF(file, name: name) else { return }
            found.notebooks.append(.init(title: name, pages: pdf.pages, notes: pdf.notes))
        case .goodNotes: try await readGoodNotes(file, name: name, to: &found)
        case .picture:
            guard let picture = await ImageImport.prepare(file), let page = PicturePage.make(picture) else {
                throw FileImportError.unreadablePicture
            }
            found.pictures.append((name, page))
        case .backup:
            guard case .library = job.place, let window else { throw FileImportError.backupAsPages }
            found.hasBackup = true
            progress = nil
            if !window.showsLibrary { window.goHome() }
            await LibraryState.of(window).restoreBackup(file)
        case .archive:
            switch try await ImportArchive.open(file, into: folder) {
            case .goodNotes: try await readGoodNotes(file, name: name, to: &found)
            case .files(let files):
                guard !isInArchive, !files.isEmpty else { throw FileImportError.unknown }
                for inner in files {
                    try Task.checkCancellation()
                    let innerName = inner.deletingPathExtension().lastPathComponent
                    progress = Progress(title: "Opening \u{201C}\(innerName)\u{201D}")
                    do {
                        try await read(inner, of: job, in: folder, isInArchive: true, to: &found)
                    } catch let error where !(error is CancellationError) {
                        found.problems.append("\u{201C}\(innerName)\u{201D} could not be added. \(error.localizedDescription)")
                    }
                }
            }
        case .other: throw FileImportError.unknown
        }
    }

    private func readGoodNotes(_ file: URL, name: String, to found: inout Findings) async throws {
        let notebook = try await GoodNotesImporter.read(file, progress: report())
        found.notebooks.append(.init(title: notebook.title.isEmpty ? name : notebook.title, pages: notebook.pages,
                                     summary: notebook.summary, notes: notebook.notes))
    }

    /// Asks for the password as often as it takes. Nil when the user gives up.
    private func readPDF(_ file: URL, name: String) async throws -> ImportedPDF? {
        var password: String?
        while true {
            do {
                return try await PDFImporter.read(file, password: password,
                                                  isDark: { BackdropRenderer.isDark($0, page: $1) }, progress: report())
            } catch let error as PDFImportError where error == .needsPassword || error == .wrongPassword {
                guard let typed = try await askPassword(for: name, isRetry: error == .wrongPassword) else { return nil }
                password = typed
            }
        }
    }

    private func report() -> @Sendable (Int, Int) -> Void {
        self.turn += 1
        let turn = self.turn
        return { done, total in Task { @MainActor in self.advance(to: done, of: total, turn: turn) } }
    }

    /// News may arrive out of order, or after the end.
    private func advance(to done: Int, of total: Int, turn: Int) {
        guard turn == self.turn, let now = progress, now.canStop, done > now.done else { return }
        progress = Progress(title: now.title, done: done, total: total)
    }

    private func askPassword(for name: String, isRetry: Bool) async throws -> String? {
        await anchor.waitUntilFree()
        try Task.checkCancellation()
        guard let root = anchor.view?.window?.rootViewController else { throw PDFImportError.needsPassword }
        return await withCheckedContinuation { answer in
            let alert = UIAlertController(title: isRetry ? "That password is not right" : "This PDF needs a password",
                                          message: "\u{201C}\(name)\u{201D} is protected. Inkwell adds it without the password. You can lock the notebook afterwards.",
                                          preferredStyle: .alert)
            alert.addTextField {
                $0.isSecureTextEntry = true
                $0.placeholder = "Password"
            }
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in answer.resume(returning: nil) })
            alert.addAction(UIAlertAction(title: "Open", style: .default) { [weak alert] _ in
                answer.resume(returning: alert?.textFields?.first?.text ?? "")
            })
            root.present(alert, animated: true)
        }
    }

    /// Picked files may lie in another app's folder or in iCloud, and may change while they are read.
    private nonisolated static func copy(_ file: URL, into folder: URL) async throws -> URL {
        let isScoped = file.startAccessingSecurityScopedResource()
        defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
        let place = folder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let copy = place.appending(path: file.lastPathComponent, directoryHint: .notDirectory)
        try FileAccess.reading(file) { (source: URL) throws -> Void in
            guard try source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory != true else { throw FileImportError.unknown }
            try FileManager.default.copyItem(at: source, to: copy)
        }
        // iPadOS puts files here that other apps send. They are ours to clear away.
        let inbox = URL.documentsDirectory.appending(path: "Inbox", directoryHint: .isDirectory).standardizedFileURL.path(percentEncoded: false)
        if file.standardizedFileURL.path(percentEncoded: false).hasPrefix(inbox) { try? FileManager.default.removeItem(at: file) }
        return copy
    }

    // MARK: Adding

    private func finish(_ found: Findings, at place: Place) async {
        guard let window else { return }
        var notebooks = found.notebooks
        if let first = found.pictures.first {
            // Pictures chosen together belong together.
            let title = found.pictures.count == 1 ? first.name : "Pictures \(LibraryWords.date(Date()))"
            notebooks.append(.init(title: title, pages: found.pictures.map(\.page)))
        }
        guard !notebooks.isEmpty else {
            if found.problems.count == 1 {
                window.library.problem = found.problems[0]
            } else if !found.problems.isEmpty {
                await show(found.problems, title: "What could not be added")
            }
            return
        }
        let pages = notebooks.flatMap(\.pages)
        progress = Progress(title: "Saving", canStop: false)

        var added = ""
        switch place {
        case .library(let folder):
            let library = window.library
            // The folder may have gone since.
            let target = folder.flatMap { library.folder($0) != nil && !library.isInTrash($0) ? $0 : nil }
            let ids = notebooks.map { library.createNotebook(title: $0.title, cover: nil, in: target, pages: $0.pages) }
            if ids.count == 1 {
                await anchor.waitUntilFree()
                await window.open(ids[0])
                added = "\u{201C}\(notebooks[0].title)\u{201D} was added with \(LibraryWords.count(pages.count, "page", "pages"))"
            } else {
                await library.flush()
                added = "\(ids.count) notebooks were added"
            }
        case .pages(let notebook, let before):
            // Reports by itself when the notebook cannot be opened.
            guard let document = await window.library.document(for: notebook) else { return }
            let index = before.map { document.index(of: $0).map { $0 + 1 } ?? document.pages.count } ?? 0
            document.insert(pages, at: index)
            if let editor = window.editor, editor.document === document { editor.goToPage(index) }
            await window.library.flush()
            added = "\(LibraryWords.count(pages.count, "page was", "pages were")) added"
        }
        progress = nil

        var lines: [String] = []
        for notebook in notebooks {
            let own = [notebook.summary].compactMap { $0 } + notebook.notes
            lines += notebooks.count == 1 ? own : own.map { "\u{201C}\(notebook.title)\u{201D}: \($0)" }
        }
        lines += found.problems
        if lines.isEmpty {
            say(added)
        } else {
            if notebooks.allSatisfy(\.notes.isEmpty), found.problems.isEmpty { lines.append("Nothing was left out.") }
            await show(["\(added)."] + lines, title: "Import")
        }
    }

    private func say(_ text: String) {
        message = text
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    /// Above the notebook that has just opened, or the library.
    private func show(_ lines: [String], title: String) async {
        await anchor.waitUntilFree()
        guard let root = anchor.view?.window?.rootViewController else {
            window?.library.problem = lines.joined(separator: "\n")
            return
        }
        let sheet = UIHostingController(rootView: NotesSheet(title: title, notes: lines))
        sheet.modalPresentationStyle = .formSheet
        root.present(sheet, animated: true)
    }
}

enum FileImportError: LocalizedError {
    case unknown, unreadablePicture, backupAsPages

    var errorDescription: String? {
        switch self {
        case .unknown: "Inkwell can import PDFs, pictures, GoodNotes files, its own backups, and ZIP files with these in them."
        case .unreadablePicture: "The picture could not be read."
        case .backupAsPages: "A backup can only be opened from the library."
        }
    }
}

enum FileKind: Equatable {
    case pdf, goodNotes, picture, backup, archive, other

    /// What is in the file counts more than its name.
    static func of(_ file: URL) async -> FileKind {
        let name = file.pathExtension.lowercased()
        if name == "inkwellbackup" { return .backup }
        if name == "goodnotes" { return .goodNotes }
        guard let handle = try? FileHandle(forReadingFrom: file) else { return .other }
        defer { try? handle.close() }
        let start = (try? handle.read(upToCount: 1024)) ?? Data()
        if name == "pdf" || start.range(of: Data("%PDF-".utf8)) != nil { return .pdf }
        if start.starts(with: [0x50, 0x4B, 0x03, 0x04]) { return .archive }
        if let source = CGImageSourceCreateWithURL(file as CFURL, nil), CGImageSourceGetCount(source) > 0 { return .picture }
        return .other
    }
}

@MainActor
private final class FilePicker: NSObject, UIDocumentPickerDelegate {
    private let done: @MainActor ([URL]) -> Void

    init(done: @escaping @MainActor ([URL]) -> Void) { self.done = done }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { done(urls) }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { done([]) }
}

/// Shows how far an import is, over whatever is on screen.
struct ImportStatus: ViewModifier {
    let imports: FileImports

    func body(content: Content) -> some View {
        content
            .background { WindowReader(anchor: imports.anchor).accessibilityHidden(true) }
            .overlay(alignment: .bottom) {
                Group {
                    if let progress = imports.progress {
                        ImportProgressPill(progress: progress) { imports.stop() }
                    } else if let message = imports.message {
                        Text(message)
                            .foregroundStyle(ChromeColor.ink)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 12)
                            .modifier(PillBackground())
                            .task(id: message) {
                                try? await Task.sleep(for: .seconds(MessageTime.seconds(5)))
                                if !Task.isCancelled { imports.message = nil }
                            }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 24)
            }
    }
}

private struct ImportProgressPill: View {
    let progress: FileImports.Progress
    let stop: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if progress.total > 0 {
                ProgressView(value: Double(progress.done), total: Double(progress.total)).frame(width: 90)
            } else {
                ProgressView()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(progress.title).foregroundStyle(ChromeColor.ink).lineLimit(1)
                if progress.total > 0 {
                    Text("\(progress.done) of \(progress.total) pages").font(.footnote).foregroundStyle(ChromeColor.quiet)
                }
            }
            if progress.canStop {
                Button(action: stop) {
                    Text("Cancel")
                        .fontWeight(.semibold)
                        .foregroundStyle(ChromeColor.accent)
                        .frame(minWidth: 60, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(ChromeButtonStyle())
                .accessibilityLabel("Cancel import")
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, progress.canStop ? 8 : 18)
        .frame(minHeight: 52)
        .frame(maxWidth: 460)
        .fixedSize(horizontal: false, vertical: true)
        .modifier(PillBackground())
    }
}

#if DEBUG
/// Files for the tests in `Taps/`, because those cannot work the file picker.
/// `-import pdf` or `-import locked` sends one from outside. `-pick pdf` answers the picker for new pages.
@MainActor
enum ImportSamples {
    static let password = "sesame"

    static func addIfAsked(to imports: FileImports) {
        if let name = UserDefaults.standard.string(forKey: "import"), let file = make(name) { imports.add([file]) }
    }

    static var picked: URL? { UserDefaults.standard.string(forKey: "pick").flatMap { make($0) } }

    /// Three pages of different sizes.
    private static func make(_ name: String) -> URL? {
        let url = FileManager.default.temporaryDirectory.appending(path: "Sample \(name).pdf", directoryHint: .notDirectory)
        let info = name == "locked" ? [kCGPDFContextUserPassword: password, kCGPDFContextOwnerPassword: password] as CFDictionary : nil
        guard let context = CGContext(url as CFURL, mediaBox: nil, info) else { return nil }
        for (number, size) in [CGSize(width: 595, height: 842), CGSize(width: 842, height: 595), CGSize(width: 400, height: 400)].enumerated() {
            var box = CGRect(origin: .zero, size: size)
            context.beginPage(mediaBox: &box)
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(context)
            NSAttributedString(string: "Page \(number + 1)", attributes: [.font: UIFont.systemFont(ofSize: 60)])
                .draw(at: CGPoint(x: 60, y: 60))
            UIGraphicsPopContext()
            context.endPage()
        }
        context.closePDF()
        return url
    }
}
#endif
