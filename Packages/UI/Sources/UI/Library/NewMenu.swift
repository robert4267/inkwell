import CoreContracts
import PhotosUI
import SwiftUI
import UIKit

/// The blue button for everything new. Two quick taps start a QuickNote.
struct NewButton: View {
    private static let secondTapWait = Duration.milliseconds(230)

    let state: LibraryState
    @State private var isOpen = false
    @State private var waiting: Task<Void, Never>?
    /// Runs once the menu is gone, because a sheet cannot open while it closes.
    @State private var chosen: (@MainActor () -> Void)?

    var body: some View {
        Button(action: tap) {
            HStack(spacing: 6) {
                LibraryIcon.plus.image
                Text("New")
            }
            .fontWeight(.semibold)
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(Color(red: 0.122, green: 0.471, blue: 0.784), in: .rect(cornerRadius: 10))
            .contentShape(.rect)
        }
        .buttonStyle(ChromeButtonStyle())
        .fixedSize()
        .accessibilityLabel("New")
        .accessibilityHint("Tap twice quickly for a QuickNote")
        .popover(isPresented: $isOpen) {
            PopoverBody(width: 272) { NewMenu(state: state, choose: choose) }
                .onDisappear {
                    chosen?()
                    chosen = nil
                }
        }
    }

    private func tap() {
        if let waiting {
            waiting.cancel()
            self.waiting = nil
            state.createQuickNote()
            return
        }
        waiting = Task {
            try? await Task.sleep(for: Self.secondTapWait)
            guard !Task.isCancelled else { return }
            waiting = nil
            isOpen = true
        }
    }

    private func choose(_ action: @escaping @MainActor () -> Void) {
        chosen = action
        isOpen = false
    }
}

private struct NewMenu: View {
    let state: LibraryState
    let choose: (@escaping @MainActor () -> Void) -> Void

    var body: some View {
        VStack(spacing: 0) {
            row("Notebook", .notebook) { state.sheet = .newNotebook }
            row("QuickNote", .quickNote) { state.createQuickNote() }
            row("Folder", .newFolder) { state.sheet = .newFolder }
            Divider().padding(.vertical, 6)
            row("Import", .importFile) { state.pickFile(for: .anything) }
            row("Image", .picture) { state.isPickingPhoto = true }
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                row("Take photo", .camera) { state.isTakingPhoto = true }
            }
            Divider().padding(.vertical, 6)
            row("Scan documents", .scan, later: "with PDFs") {}
            row("Quick record", .record, later: "with audio") {}
        }
        .padding(-6)
    }

    private func row(_ title: String, _ icon: LibraryIcon, later: String? = nil,
                     action: @escaping @MainActor () -> Void) -> some View {
        Button { choose(action) } label: {
            HStack(spacing: 12) {
                icon.image.frame(width: 26)
                Text(title)
                Spacer(minLength: 0)
                if let later { Text(later).font(.footnote).foregroundStyle(ChromeColor.quiet) }
            }
            .foregroundStyle(ChromeColor.ink)
            .padding(.horizontal, 6)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(ChromeButtonStyle())
        .disabled(later != nil)
    }
}

/// The photo library and the camera, for a notebook that starts with a picture.
struct NewPictures: ViewModifier {
    @Bindable var state: LibraryState
    @State private var photo: PhotosPickerItem?

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $state.isPickingPhoto, selection: $photo, matching: .images,
                          preferredItemEncoding: .current)
            .onChange(of: photo) { _, chosen in
                guard let chosen else { return }
                photo = nil
                Task { state.createNotebook(with: await ImageImport.prepare(chosen)) }
            }
            .fullScreenCover(isPresented: $state.isTakingPhoto) {
                CameraPicker { taken in
                    state.isTakingPhoto = false
                    guard let taken else { return }
                    Task { state.createNotebook(with: await ImageImport.prepare(taken)) }
                }
                .ignoresSafeArea()
            }
    }
}
