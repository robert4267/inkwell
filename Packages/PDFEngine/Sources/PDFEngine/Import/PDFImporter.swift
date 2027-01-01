import CoreContracts
import CoreGraphics
import Foundation

/// A PDF as pages to write on.
public struct ImportedPDF: Sendable {
    /// Never empty. All of them share one asset.
    public let pages: [PageDocument]
    /// What did not come over, in full sentences for the user.
    public let notes: [String]
}

public enum PDFImportError: LocalizedError, Equatable {
    case unreadable, noPages, needsPassword, wrongPassword, noSpace

    public var errorDescription: String? {
        switch self {
        case .unreadable: "This PDF is damaged, or it is not a PDF."
        case .noPages: "This PDF has no pages."
        case .needsPassword: "This PDF is protected with a password."
        case .wrongPassword: "The password is not right."
        case .noSpace: "The PDF could not be copied. There may not be enough free space on this iPad."
        }
    }
}

/// Every page of the PDF becomes the paper of a page. Its text and lines stay as they are, so they stay sharp.
public enum PDFImporter {
    /// Pages larger than this, such as posters, are made smaller, and tiny ones larger.
    private static let longestSide: CGFloat = 3000
    private static let shortestLongSide: CGFloat = 200
    /// Stands in for a page that cannot be read. A4.
    private static let blankSize = CGSize(width: 595.28, height: 841.89)
    /// A document holds on to the fonts and pictures of every page it drew, so it is opened anew now and then.
    private static let pagesPerOpening = 32

    /// `file` must stay as it is for as long as the pages are used, or be deleted: a deleted file can still be read.
    /// `isDark` tells whether the page with a number, from 1, is mostly dark. `progress` hears how many pages are
    /// done, and of how many. A PDF with a password is stored without it, because the notebook has its own lock.
    public static func read(_ file: URL, password: String? = nil, isDark: @Sendable (PageAsset, Int) -> Bool,
                            progress: @Sendable (Int, Int) -> Void) async throws -> ImportedPDF {
        guard var document = CGPDFDocument(file as CFURL) else { throw PDFImportError.unreadable }
        var source = file
        if !document.isUnlocked {
            guard let password else { throw PDFImportError.needsPassword }
            guard document.unlockWithPassword(password) else { throw PDFImportError.wrongPassword }
            source = file.deletingLastPathComponent().appending(path: "\(UUID().uuidString).pdf", directoryHint: .notDirectory)
            do {
                try copy(document, to: source)
                guard let open = CGPDFDocument(source as CFURL), open.isUnlocked else { throw PDFImportError.noSpace }
                document = open
            } catch {
                try? FileManager.default.removeItem(at: source)
                throw error
            }
        }
        let count = document.numberOfPages
        guard count > 0 else { throw PDFImportError.noPages }
        let asset = PageAsset(kind: .pdf, data: try Data(contentsOf: source, options: .alwaysMapped))

        var pages: [PageDocument] = [], unreadable = 0, hasRemarks = false
        for number in 1...count {
            try Task.checkCancellation()
            if number % pagesPerOpening == 0, let fresh = CGPDFDocument(source as CFURL) { document = fresh }
            autoreleasepool {
                guard let page = document.page(at: number), let size = Self.size(of: page) else {
                    unreadable += 1
                    pages.append(PageDocument(size: blankSize))
                    return
                }
                hasRemarks = hasRemarks || Self.hasRemarks(page)
                let paper = Paper(color: isDark(asset, number) ? .dark : .white,
                                  template: PaperTemplate(kind: .imported, asset: asset, assetPage: number))
                pages.append(PageDocument(size: size, paper: paper))
            }
            progress(number, count)
        }
        guard unreadable < count else { throw PDFImportError.unreadable }

        var notes: [String] = []
        if unreadable > 0 {
            notes.append(unreadable == 1 ? "1 page could not be read and is blank." : "\(unreadable) pages could not be read and are blank.")
        }
        if hasRemarks {
            notes.append("Remarks, drawings and form fields that were added to the PDF in another app are not shown.")
        }
        return ImportedPDF(pages: pages, notes: notes)
    }

    // MARK: Pages

    /// The part of the page that is shown, the right way up.
    private static func uprightSize(of page: CGPDFPage) -> CGSize? {
        let box = page.getBoxRect(.cropBox)
        guard box.width > 0, box.height > 0, box.width.isFinite, box.height.isFinite else { return nil }
        return page.rotationAngle % 180 != 0 ? CGSize(width: box.height, height: box.width) : box.size
    }

    private static func size(of page: CGPDFPage) -> CGSize? {
        guard let size = uprightSize(of: page) else { return nil }
        let longest = max(size.width, size.height)
        let scale = min(longestSide / longest, max(1, shortestLongSide / longest))
        let result = CGSize(width: size.width * scale, height: size.height * scale)
        // A strip that thin cannot be written on.
        return min(result.width, result.height) >= 10 ? result : nil
    }

    /// Core Graphics leaves out what lies on a page as an annotation. Links are not missed.
    private static func hasRemarks(_ page: CGPDFPage) -> Bool {
        var list: CGPDFArrayRef?
        guard let about = page.dictionary, CGPDFDictionaryGetArray(about, "Annots", &list), let list else { return false }
        for i in 0..<CGPDFArrayGetCount(list) {
            var remark: CGPDFDictionaryRef?
            var kind: UnsafePointer<CChar>?
            guard CGPDFArrayGetDictionary(list, i, &remark), let remark,
                  CGPDFDictionaryGetName(remark, "Subtype", &kind), let kind else { continue }
            if !["Link", "Popup"].contains(String(cString: kind)) { return true }
        }
        return false
    }

    // MARK: Passwords

    /// Writes all pages into a PDF without a password. Text and lines stay sharp.
    private static func copy(_ document: CGPDFDocument, to url: URL) throws {
        guard let context = CGContext(url as CFURL, mediaBox: nil, nil) else { throw PDFImportError.noSpace }
        defer { context.closePDF() }
        guard document.numberOfPages > 0 else { throw PDFImportError.noPages }
        for number in 1...document.numberOfPages {
            try Task.checkCancellation()
            autoreleasepool {
                let page = document.page(at: number)
                let size = page.flatMap(uprightSize) ?? blankSize
                var box = CGRect(origin: .zero, size: size)
                context.beginPage(mediaBox: &box)
                if let page {
                    context.concatenate(page.getDrawingTransform(.cropBox, rect: box, rotate: 0, preserveAspectRatio: true))
                    context.clip(to: page.getBoxRect(.cropBox))
                    context.drawPDFPage(page)
                }
                context.endPage()
            }
        }
    }
}
