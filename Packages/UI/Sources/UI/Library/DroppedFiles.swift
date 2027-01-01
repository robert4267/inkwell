import Foundation
import UniformTypeIdentifiers

/// Files and pictures dragged into the library from other apps.
@MainActor
enum DroppedFiles {
    static let types: [UTType] = [.pdf, .image, .zip, UTType(importedAs: "app.inkwell.goodnotes"),
                                  UTType(exportedAs: "app.inkwell.backup")]
    private static let home = URL.temporaryDirectory.appending(path: "Dropped", directoryHint: .isDirectory)

    /// Copies all of one drop. Has to be called while the drop is being handled, because the files are only there then.
    /// `missing` counts those that did not arrive.
    static func take(_ providers: [NSItemProvider],
                     then: @escaping @MainActor (_ files: [URL], _ missing: Int) -> Void) {
        clearOld()
        let folder = home.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let (arrivals, arrival) = AsyncStream.makeStream(of: (Int, URL?).self)
        for (number, provider) in providers.enumerated() {
            let type = provider.registeredTypeIdentifiers.first { name in
                UTType(name).map { type in types.contains { type.conforms(to: $0) } } ?? false
            }
            guard let type else {
                arrival.yield((number, nil))
                continue
            }
            _ = provider.loadFileRepresentation(forTypeIdentifier: type) { @Sendable file, _ in
                arrival.yield((number, file.flatMap { copy($0, into: folder.appending(path: "\(number)", directoryHint: .isDirectory)) }))
            }
        }
        let count = providers.count
        Task {
            var files: [Int: URL] = [:], arrived = 0
            for await (number, file) in arrivals {
                files[number] = file
                arrived += 1
                if arrived == count { break }
            }
            then(files.sorted { $0.key < $1.key }.map(\.value), count - files.count)
        }
    }

    /// The file given by iPadOS is gone as soon as this returns.
    private nonisolated static func copy(_ file: URL, into folder: URL) -> URL? {
        let copy = folder.appending(path: file.lastPathComponent, directoryHint: .notDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: file, to: copy)
            return copy
        } catch {
            return nil
        }
    }

    /// The import may still read those of today.
    private static func clearOld() {
        let files = (try? FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for file in files {
            let made = (try? file.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
            if made.timeIntervalSinceNow < -86_400 { try? FileManager.default.removeItem(at: file) }
        }
    }
}
