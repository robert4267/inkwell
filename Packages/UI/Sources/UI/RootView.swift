import CoreContracts
import DocumentStore
import InkEngine
import SwiftUI

public struct RootView: View {
    private let version: String
    @State private var window: AppWindow
    /// Survives the app being closed, one value per window.
    @SceneStorage("window") private var memory = Data()
    @Environment(\.scenePhase) private var phase
    /// The library stays hidden until the tabs of last time are back, so that it does not flash up.
    @State private var isReady = false

    public init(version: String) {
        self.version = version
        _window = State(initialValue: AppWindow(library: .shared))
    }

    public var body: some View {
        ZStack {
            if let editor = window.editor {
                EditorScreen(model: editor, version: version)
                    .environment(window)
                    // Under the library the page stays ready, but takes no touches or keys.
                    .disabled(window.showsLibrary || window.asksAgain)
                    .accessibilityHidden(window.showsLibrary || window.asksAgain)
                    #if DEBUG
                    .overlay { EditorDemo.part(editor) }
                    #endif
            }
            if !isReady {
                ChromeColor.tabs.ignoresSafeArea()
            } else if window.showsLibrary {
                LibraryScreen(window: window, version: version)
                    .allowsHitTesting(!window.isArriving)
                    .transition(.opacity)
            }
        }
        #if DEBUG
        .overlay { if let editor = window.editor, isReady, !window.showsLibrary { TapProbe(model: editor) } }
        #endif
        .modifier(ImportStatus(imports: window.imports))
        .modifier(LibraryProblems(library: window.library))
        .modifier(PageCoverModifier(window: window))
        // From the Files app and share sheets, also when that starts the app.
        .onOpenURL { if $0.isFileURL { window.imports.add([$0]) } }
        .onChange(of: isReady) {
            #if DEBUG
            ImportSamples.addIfAsked(to: window.imports)
            #endif
            window.imports.begin()
        }
        .task {
            guard !isReady else { return }
            defer { isReady = true }
            if !window.library.isLoaded { await window.library.load() }
            // Made by "Open in new window".
            if let id = window.library.waiting {
                window.library.waiting = nil
                return await window.open(id)
            }
            #if DEBUG
            if await EditorDemo.start(window) { return }
            #endif
            if let saved = try? JSONDecoder().decode(AppWindow.Memory.self, from: memory) { await window.restore(saved) }
        }
        .task(id: phase) {
            // A big library may need longer than iPadOS gives after leaving, so the day's backup also runs in use.
            guard phase == .active, window.library.store is NotebookStore else { return }
            try? await Task.sleep(for: .seconds(60))
            if !Task.isCancelled { try? await LibraryBackup.shared.backUpIfDue(now: Date()) }
        }
        .onChange(of: window.memory) { _, new in memory = (try? JSONEncoder().encode(new)) ?? Data() }
        .onChange(of: phase) { _, new in
            if new != .active { SaveOnLeave.run(window) }
            if new == .background { window.leaveApp() }
            if new == .active { window.returnToApp() }
        }
    }
}

private struct LibraryProblems: ViewModifier {
    let library: LibraryModel

    func body(content: Content) -> some View {
        content.background {
            ProblemAlert(problem: library.problem) { library.problem = nil }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// Finishes saving while iPadOS lets the app run a little longer.
@MainActor
private enum SaveOnLeave {
    static func run(_ window: AppWindow) {
        // Typing goes on when the user comes back.
        window.editor?.keepDraftNow()
        window.library.noteLastChanges()
        let extraTime = ExtraTime()
        extraTime.work = Task {
            await window.library.flush()
            // Without one the day's backup is tried again next time. Settings show when the last one was made.
            if window.library.store is NotebookStore { try? await LibraryBackup.shared.backUpIfDue(now: Date()) }
            extraTime.end()
        }
    }
}

@MainActor
private final class ExtraTime {
    /// Told to stop when the time is up, so that a backup is not cut off in the middle.
    var work: Task<Void, Never>?
    private var task = UIBackgroundTaskIdentifier.invalid

    init() {
        task = UIApplication.shared.beginBackgroundTask(withName: "Save") { [weak self] in
            MainActor.assumeIsolated {
                self?.work?.cancel()
                self?.end()
            }
        }
    }

    func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}

extension LibraryModel {
    /// All windows of the app work on one library.
    static let shared: LibraryModel = {
        #if DEBUG
        TapSupport.resetIfAsked()
        if EditorDemo.name != nil { return LibraryModel(store: MemoryLibrary()) }
        #endif
        return LibraryModel(store: NotebookStore.shared)
    }()
}

extension NotebookStore {
    static let shared = NotebookStore(root: defaultRoot)
}

extension LibraryBackup {
    static let shared = LibraryBackup(store: .shared, backups: defaultFolder, defaults: .standard,
                                      stickers: StickerLibrary.defaultFile)
}
