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
    /// When the finger came down, and when it came down for the second time.
    @State private var pressed: ContinuousClock.Instant?
    @State private var pressedAgain: ContinuousClock.Instant?
    @State private var waitingSince = ContinuousClock.now
    @State private var anchor = WindowAnchor()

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
        .buttonStyle(PressStyle(pressed: press))
        .fixedSize()
        .accessibilityLabel("New")
        .accessibilityHint("Tap twice quickly for a QuickNote")
        .background { WindowReader(anchor: anchor).accessibilityHidden(true) }
        .popover(isPresented: $isOpen) {
            PopoverBody(width: 272) { NewMenu(state: state, choose: choose) }
        }
    }

    /// The time for a second tap runs from here, so that the menu opens sooner after a long press.
    private func press() {
        let now = ContinuousClock.now
        // News of the first press that comes late is no second one.
        if let waiting, waitingSince.duration(to: now) > .milliseconds(40) {
            waiting.cancel()
            self.waiting = nil
            pressedAgain = now
        } else {
            pressed = now
        }
    }

    private func tap() {
        let now = ContinuousClock.now
        let isSecond = waiting != nil || (pressedAgain.map { $0.duration(to: now) < .seconds(1) } ?? false)
        let held = pressed?.duration(to: now) ?? .zero
        pressed = nil
        pressedAgain = nil
        if isSecond {
            waiting?.cancel()
            waiting = nil
            state.createQuickNote()
            return
        }
        waitingSince = now
        waiting = Task {
            try? await Task.sleep(for: max(.zero, Self.secondTapWait - held))
            guard !Task.isCancelled else { return }
            waiting = nil
            isOpen = true
        }
    }

    private func choose(_ action: @escaping @MainActor () -> Void) {
        isOpen = false
        Task {
            // Nothing else can open while the menu is still closing.
            await anchor.waitUntilFree()
            action()
        }
    }
}

/// Looks like the other buttons, and tells when the finger comes down.
private struct PressStyle: ButtonStyle {
    let pressed: @MainActor () -> Void

    func makeBody(configuration: Configuration) -> some View {
        ChromeButtonStyle().makeBody(configuration: configuration)
            .onChange(of: configuration.isPressed) { _, isDown in if isDown { pressed() } }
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
                row("Take photo", .camera) { state.takePhoto() }
            }
        }
        .padding(-6)
    }

    private func row(_ title: String, _ icon: LibraryIcon,
                     action: @escaping @MainActor () -> Void) -> some View {
        Button { choose(action) } label: {
            HStack(spacing: 12) {
                icon.image.frame(width: 26)
                Text(title)
                Spacer(minLength: 0)
            }
            .foregroundStyle(ChromeColor.ink)
            .padding(.horizontal, 6)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(ChromeButtonStyle())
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
                Task { await state.createNotebook { await ImageImport.prepare(chosen) } }
            }
            .fullScreenCover(isPresented: $state.isTakingPhoto, onDismiss: {
                // iPadOS asks inside the camera, and the answer may have been no.
                if CameraAccess.isRefused { state.question = .cameraRefused }
            }) {
                CameraPicker { taken in
                    state.isTakingPhoto = false
                    guard let taken else { return }
                    Task { await state.createNotebook { await ImageImport.prepare(taken) } }
                }
                .ignoresSafeArea()
            }
    }
}
