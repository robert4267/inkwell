import CoreContracts
import Observation
import SwiftUI
import UIKit

/// Makes the files for one share sheet and says how far it is.
@MainActor
@Observable
final class ShareWork {
    /// Pages done. Nil while nothing is being made.
    private(set) var done: Int?
    private(set) var total = 0
    var message: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// What was made last. It goes when something new is made.
    @ObservationIgnored private var folder: URL?

    func start(_ export: ShareExport, then show: @escaping @MainActor (ShareExport.Result) -> Void) {
        guard task == nil else { return }
        if let folder { try? FileManager.default.removeItem(at: folder) }
        folder = nil
        message = nil
        done = 0
        total = export.pages.count
        task = Task {
            do {
                let result = try await export.run { count in Task { @MainActor in self.advance(to: count) } }
                finish()
                guard !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: result.folder)
                    return
                }
                folder = result.folder
                message = Self.note(missing: result.missing)
                show(result)
            } catch is CancellationError {
                finish()
            } catch {
                finish()
                message = "This could not be shared. \(error.localizedDescription)"
            }
        }
    }

    func stop() { task?.cancel() }

    /// The steps may arrive out of order, or after the end.
    private func advance(to count: Int) {
        if let now = done { done = max(now, count) }
    }

    private func finish() {
        task = nil
        done = nil
    }

    static func note(missing: [Int]) -> String? {
        switch missing.count {
        case 0: nil
        case 1: "Page \(missing[0]) could not be read and was left out."
        default: "Pages \(missing.map { "\($0)" }.joined(separator: ", ")) could not be read and were left out."
        }
    }
}

/// Asks what to share and as what, and then opens the system's share sheet.
struct ShareSheet: View {
    private enum Part: String, CaseIterable, Identifiable, Sendable {
        case page = "This page", notebook = "Whole notebook"
        var id: String { rawValue }
    }

    let document: EditorDocument
    /// The page on screen. Nil offers only the whole notebook.
    let page: PageID?
    @State private var part = Part.page
    @State private var format = ShareExport.Format.pdf
    @State private var work = ShareWork()
    @State private var anchor = WindowAnchor()
    @Environment(\.dismiss) private var dismiss

    init(document: EditorDocument, page: PageID?) {
        self.document = document
        self.page = page
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if page != nil {
                        Picker("Pages", selection: $part) {
                            ForEach(Part.allCases) { @Sendable in Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    Picker("Format", selection: $format) {
                        ForEach(ShareExport.Format.allCases) { @Sendable in Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text(format == .pdf ? "One file. Writing stays sharp when you zoom in."
                        : "One PNG picture for each page.")
                }
                .disabled(work.done != nil)
                Section {
                    if let done = work.done {
                        ProgressView(value: Double(done), total: Double(max(work.total, 1))) {
                            Text("\(done) of \(work.total) pages")
                        }
                        Button("Stop") { work.stop() }
                    } else {
                        Button(format == .pdf ? "Share PDF" : "Share pictures", action: start)
                            .frame(maxWidth: .infinity)
                    }
                } footer: {
                    if let message = work.message { Text(message).foregroundStyle(.red) }
                }
            }
            .background { WindowReader(anchor: anchor) }
            .navigationTitle("Share")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .onDisappear { work.stop() }
    }

    private func start() {
        let chosen = document.pages.enumerated()
            .filter { page == nil || part == .notebook || $0.element.id == page }
            .map { ShareExport.Page(id: $0.element.id, number: $0.offset + 1) }
        guard !chosen.isEmpty else {
            work.message = "This page is not in the notebook any more."
            return
        }
        work.start(ShareExport(title: document.title, pages: chosen, format: format, session: document.session)) {
            show($0)
        }
    }

    private func show(_ result: ShareExport.Result) {
        guard let view = anchor.view, var top = view.window?.rootViewController else { return }
        // This sheet is already open, so the system's one has to go on top of it.
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        let leave: @MainActor () -> Void = { dismiss() }
        let failed: @MainActor (String) -> Void = { work.message = "This could not be shared. \($0)" }
        let folder = result.folder
        let sheet = UIActivityViewController(activityItems: result.files, applicationActivities: nil)
        // May be called on any thread.
        sheet.completionWithItemsHandler = { @Sendable _, isDone, _, error in
            if isDone { try? FileManager.default.removeItem(at: folder) }
            let isCancelled = (error as? CocoaError)?.code == CocoaError.Code.userCancelled
            let reason = isCancelled ? nil : error?.localizedDescription
            Task { @MainActor in
                if let reason { failed(reason) } else if isDone { leave() }
            }
        }
        sheet.popoverPresentationController?.sourceView = view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY,
                                                                  width: 1, height: 1)
        top.present(sheet, animated: true)
    }
}
