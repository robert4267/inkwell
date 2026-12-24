import Foundation

/// For the settings.
public struct BackupStatus: Sendable, Equatable {
    public var isOn: Bool
    /// When the last daily backup was made.
    public var last: Date?
    /// Name of the folder that gets a copy.
    public var outsideFolder: String?
    /// Why the last copy to that folder failed, as a sentence.
    public var outsideProblem: String?

    public init(isOn: Bool, last: Date? = nil, outsideFolder: String? = nil, outsideProblem: String? = nil) {
        self.isOn = isOn
        self.last = last
        self.outsideFolder = outsideFolder
        self.outsideProblem = outsideProblem
    }
}

enum BackupError: LocalizedError, Equatable {
    case notABackup, tooNew, folderMissing, ownFolder

    var errorDescription: String? {
        switch self {
        case .notABackup: "This file is not an Inkwell backup."
        case .tooNew: "This backup was made by a newer version of Inkwell. Update the app first."
        case .ownFolder: "It is deleted together with Inkwell. Please choose another one."
        case .folderMissing: "The folder could not be found. Please choose it again."
        }
    }
}

/// Describes a backup file, inside it.
struct BackupManifest: Codable, Equatable {
    static let fileName = "manifest.json"
    static let currentFormat = 1

    let format: Int
    let date: Date
    let notebooks: Int
    let folders: Int
}
