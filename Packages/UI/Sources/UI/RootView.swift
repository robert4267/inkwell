import InkEngine
import SwiftUI

public struct RootView: View {
    private let version: String
    @State private var editor = Result { try EditorModel(defaults: .standard) }

    public init(version: String) { self.version = version }

    public var body: some View {
        switch editor {
        case .success(let model):
            EditorScreen(model: model, version: version)
            #if DEBUG
                .onAppear { EditorDemo.prepare(model) }
                .overlay { EditorDemo.part(model) }
            #endif
        case .failure(let error):
            ContentUnavailableView("Graphics unavailable", systemImage: "exclamationmark.triangle",
                                   description: Text("Build \(version). \(error.localizedDescription)"))
        }
    }
}
