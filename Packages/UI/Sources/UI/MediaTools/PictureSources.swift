import CoreContracts
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Takes the pictures of one choice.
@MainActor
struct PictureReceiver {
    /// Called once per picture, with nil when one is unreadable.
    let add: (PageAsset?) -> Void
    /// Called after the last one.
    var finish: () -> Void = {}
}

/// Photo library and Files pickers. Asks for a new receiver after each choice.
struct PictureSources: ViewModifier {
    @Binding var picksPhotos: Bool
    @Binding var picksFiles: Bool
    let largestSide: Int
    let begin: @MainActor () -> PictureReceiver
    @State private var photos: [PhotosPickerItem] = []

    init(picksPhotos: Binding<Bool>, picksFiles: Binding<Bool>, largestSide: Int = ImageImport.largestSide,
         begin: @escaping @MainActor () -> PictureReceiver) {
        _picksPhotos = picksPhotos
        _picksFiles = picksFiles
        self.largestSide = largestSide
        self.begin = begin
    }

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $picksPhotos, selection: $photos, maxSelectionCount: 10, matching: .images,
                          preferredItemEncoding: .current)
            .onChange(of: photos) { _, chosen in
                guard !chosen.isEmpty else { return }
                photos = []
                load(chosen)
            }
            .fileImporter(isPresented: $picksFiles, allowedContentTypes: [.image, .pdf],
                          allowsMultipleSelection: true) { result in
                switch result {
                case .success(let files): load(files)
                case .failure: begin().add(nil)
                }
            }
    }

    private func load(_ photos: [PhotosPickerItem]) {
        let side = largestSide, receiver = begin()
        Task { @MainActor in
            for photo in photos { receiver.add(await ImageImport.prepare(photo, largestSide: side)) }
            receiver.finish()
        }
    }

    private func load(_ files: [URL]) {
        let side = largestSide, receiver = begin()
        Task { @MainActor in
            for file in files { receiver.add(await ImageImport.prepare(file, largestSide: side)) }
            receiver.finish()
        }
    }
}
