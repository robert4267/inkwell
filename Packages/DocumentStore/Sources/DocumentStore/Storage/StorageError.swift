import Darwin
import Foundation

/// The texts are shown to the user behind a sentence that says what went wrong.
enum StorageError: LocalizedError, Equatable {
    case noSpace
    case cannotWrite
    case damaged
    case newerVersion
    case missingNotebook
    case missingPage
    case alreadyExists
    case noPages

    var errorDescription: String? {
        switch self {
        case .noSpace: "This iPad has no space left."
        case .cannotWrite: "The iPad did not accept the change."
        case .damaged: "A file is damaged. It was left as it is."
        case .newerVersion: "It was saved by a newer version of Inkwell."
        case .missingNotebook: "The notebook is not in the library any more."
        case .missingPage: "The page is not in the notebook any more."
        case .alreadyExists: "There is already a notebook in its place."
        case .noPages: "A notebook needs at least one page."
        }
    }

    /// For the system call that failed just now.
    static func fromSystem() -> StorageError {
        let code = errno
        return code == ENOSPC || code == EDQUOT ? .noSpace : .cannotWrite
    }
}
