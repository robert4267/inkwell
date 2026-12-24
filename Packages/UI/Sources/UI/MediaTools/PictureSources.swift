import CoreContracts
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Photo library and Files pickers. Calls `add` once per picture, with nil when one is unreadable,
/// between `begin` and `finish`.
struct PictureSources: ViewModifier {
    @Binding var picksPhotos: Bool
    @Binding var picksFiles: Bool
    let largestSide: Int
    let begin: () -> Void
    let finish: () -> Void
    let add: (PageAsset?) -> Void
    @State private var photos: [PhotosPickerItem] = []

    init(picksPhotos: Binding<Bool>, picksFiles: Binding<Bool>, largestSide: Int = ImageImport.largestSide,
         begin: @escaping () -> Void = {}, finish: @escaping () -> Void = {}, add: @escaping (PageAsset?) -> Void) {
        _picksPhotos = picksPhotos
        _picksFiles = picksFiles
        self.largestSide = largestSide
        self.begin = begin
        self.finish = finish
        self.add = add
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
                case .failure: add(nil)
                }
            }
    }

    private func load(_ photos: [PhotosPickerItem]) {
        let side = largestSide, begin = self.begin, finish = self.finish, add = self.add
        Task { @MainActor in
            begin()
            for photo in photos { add(await ImageImport.prepare(photo, largestSide: side)) }
            finish()
        }
    }

    private func load(_ files: [URL]) {
        let side = largestSide, begin = self.begin, finish = self.finish, add = self.add
        Task { @MainActor in
            begin()
            for file in files { add(await ImageImport.prepare(file, largestSide: side)) }
            finish()
        }
    }
}
