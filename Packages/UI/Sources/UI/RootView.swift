import InkEngine
import SwiftUI

/// Placeholder that proves the app installs, launches and can reach the GPU.
public struct RootView: View {
    private let version: String
    private let gpu = MetalSupport.deviceName()

    public init(version: String) { self.version = version }

    public var body: some View {
        ContentUnavailableView {
            Label("Inkwell", systemImage: "pencil.and.scribble")
        } description: {
            Text("Build \(version)")
            Text(gpu.map { "Graphics ready: \($0)" } ?? "Graphics unavailable")
        }
    }
}
