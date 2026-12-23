import InkEngine
import SwiftUI

/// Slice 1 testbed: one page and the pen engine. The real editor arrives in Slice 3.
public struct RootView: View {
    private let version: String
    @State private var canvas = Result { try CanvasModel() }

    public init(version: String) { self.version = version }

    public var body: some View {
        switch canvas {
        case .success(let model):
            CanvasScreen(model: model, version: version)
        case .failure(let error):
            ContentUnavailableView("Graphics unavailable", systemImage: "exclamationmark.triangle",
                                   description: Text("Build \(version). \(error.localizedDescription)"))
        }
    }
}
