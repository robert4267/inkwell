import DocumentStore
import SwiftUI

/// Backups, imports, the lock, and what is new.
struct LibrarySettings: View {
    private static let news = [
        "A library with folders, drawn covers, favourites, search by name and a trash.",
        "Everything you write is saved by itself, and open notebooks come back after a restart.",
        "Notebooks can be locked.",
        "Daily backups, and importing GoodNotes files as far as they can be read.",
        "Select, turn, copy, move and recover pages.",
    ]

    let state: LibraryState
    let version: String
    let width: CGFloat
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                section("Backup") { backup }
                section("Import") {
                    SettingRow(title: "Import a GoodNotes file",
                               detail: "Brings in what can be read. You see a list of anything that could not.") {
                        button("Choose file") { state.pickFile(for: .goodNotes) }
                            .accessibilityLabel("Choose a GoodNotes file")
                    }
                }
                section("Notebook lock") { note(lockText) }
                section("What is new") {
                    note("Version \(version)")
                    ForEach(Self.news, id: \.self) { @Sendable in SettingsNote(text: "\u{2022} \($0)") }
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, LibraryLayout.margin(width))
            .padding(.top, 8)
            .padding(.bottom, 120)
        }
        .task { await state.refreshBackup() }
        .onChange(of: phase) { _, new in
            if new == .active { Task { await state.refreshBackup() } }
        }
    }

    private var lockText: String {
        """
        Lock a notebook from its menu. It then opens with Touch ID, Face ID or the passcode of this iPad, and its pages \
        are not shown in the library. The lock works inside Inkwell only. Backup files are not locked.
        """
    }

    // MARK: Backup

    @ViewBuilder
    private var backup: some View {
        SettingRow(title: "Back up everything now",
                   detail: "Makes one file with all notebooks. You choose where to keep it.") {
            button("Back up") { Task { await state.makeBackup() } }
        }
        SettingRow(title: "Restore from a backup",
                   detail: "Adds the notebooks from a backup file. Nothing you have is replaced.") {
            button("Choose file") { state.pickFile(for: .backup) }
                .accessibilityLabel("Choose a backup file")
        }
        SettingRow(title: "Daily backup", detail: dailyText, problem: state.backup?.dailyProblem) {
            Toggle("Daily backup", isOn: Binding(
                get: { state.backup?.isOn ?? true },
                set: { isOn in Task { await state.setDailyBackup(isOn) } }))
                .labelsHidden()
                .disabled(state.backup == nil)
        }
        SettingRow(title: "Also keep a copy in another folder", detail: outsideText,
                   problem: state.backup?.outsideProblem) {
            button(state.backup?.outsideFolder == nil ? "Choose folder" : "Change") {
                state.pickFile(for: .outsideFolder)
            }
        }
        if state.backup?.outsideFolder != nil {
            button("Stop these copies") { Task { await state.useOutsideFolder(nil) } }
        }
        note("""
            Backups in Inkwell\u{2019}s own folder are deleted together with the app. Copies in the folder you choose \
            here are not.
            """)
    }

    private var dailyText: String {
        let last = state.backup?.last.map { "The last one was made on \(LibraryWords.dayAndTime($0))." }
            ?? "None has been made yet."
        return "Keeps the last 5 daily copies on the iPad, visible in the Files app. \(last)"
    }

    private var outsideText: String {
        guard let folder = state.backup?.outsideFolder else {
            return "Choose a folder in the Files app that stays when Inkwell is deleted."
        }
        if state.backup?.isOn == false { return "Turn on the daily backup to keep copies in \u{201C}\(folder)\u{201D}." }
        return "Each daily backup is also copied to \u{201C}\(folder)\u{201D}."
    }

    // MARK: Pieces

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func note(_ text: String) -> some View { SettingsNote(text: text) }

    private func button(_ title: String, action: @escaping () -> Void) -> some View {
        LibraryTextButton(title: title, isBold: true, action: action).disabled(state.busy != nil)
    }
}

private struct SettingsNote: View {
    let text: String

    nonisolated init(text: String) { self.text = text }

    var body: some View { Text(text).font(.subheadline).foregroundStyle(ChromeColor.quiet) }
}

private struct SettingRow<Control: View>: View {
    let title: String
    let detail: String
    var problem: String?
    @ViewBuilder let control: Control

    var body: some View {
        VStack(spacing: 10) {
            // The button goes below the text where both do not fit beside each other.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    text.frame(minWidth: 230, idealWidth: 230, maxWidth: .infinity)
                    control.fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    text
                    control
                }
            }
            Divider()
        }
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).fontWeight(.semibold)
            Text(detail).font(.subheadline).foregroundStyle(ChromeColor.quiet)
            if let problem { Text(problem).font(.subheadline).foregroundStyle(.red) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Asks where a finished backup should go.
struct BackupSaver: ViewModifier {
    @Bindable var state: LibraryState

    func body(content: Content) -> some View {
        content.fileMover(isPresented: $state.isSavingBackup, file: state.finishedBackup) { result in
            state.backupWasSaved(result)
        } onCancellation: {
            state.backupWasSaved(nil)
        }
    }
}
