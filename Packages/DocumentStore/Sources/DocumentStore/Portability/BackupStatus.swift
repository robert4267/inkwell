import Foundation

/// For the settings.
public struct BackupStatus: Sendable, Equatable {
    public var isOn: Bool
    /// When the last daily backup was made.
    public var last: Date?
    /// Why the last daily backup was not made, as a sentence.
    public var dailyProblem: String?
    /// Name of the folder that gets a copy.
    public var outsideFolder: String?
    /// Why the last copy to that folder failed, as a sentence.
    public var outsideProblem: String?

    public init(isOn: Bool, last: Date? = nil, dailyProblem: String? = nil, outsideFolder: String? = nil,
                outsideProblem: String? = nil) {
        self.isOn = isOn
        self.last = last
        self.dailyProblem = dailyProblem
        self.outsideFolder = outsideFolder
        self.outsideProblem = outsideProblem
    }
}

enum BackupError: LocalizedError, Equatable {
    case notABackup, tooNew, folderMissing, ownFolder, noRoom

    var errorDescription: String? {
        switch self {
        case .notABackup: "This file is not an Inkwell backup."
        case .tooNew: "This backup was made by a newer version of Inkwell. Update the app first."
        case .ownFolder: "It is deleted together with Inkwell. Please choose another one."
        case .noRoom: "This iPad has too little free space for a backup. Old backups can be deleted in the Files app."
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
