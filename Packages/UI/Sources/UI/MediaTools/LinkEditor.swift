import CoreContracts
import SwiftUI

/// Links a text to a page of this notebook or to a web address.
struct LinkEditor: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Link").font(.headline)
            addressRow
            pageMenu
            if current != nil {
                Button("Remove link", role: .destructive) { set(nil) }.frame(minHeight: 44)
            }
            Text("Links open in read-only mode.").font(.footnote).foregroundStyle(ChromeColor.quiet)
        }
        .padding(16)
        .frame(width: 300)
        .onAppear { if case .url(let url)? = current { address = url.absoluteString } }
    }

    private var addressRow: some View {
        HStack {
            TextField("Web address", text: $address)
                .textFieldStyle(.roundedBorder)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit { linkToAddress() }
            Button { linkToAddress() } label: {
                Text("Set").frame(minWidth: 44, minHeight: 44).contentShape(.rect)
            }
            .disabled(LinkText.url(from: address) == nil)
        }
        .frame(minHeight: 44)
    }

    private var pageMenu: some View {
        Menu {
            ForEach(Array(model.document.pages.enumerated()), id: \.element.id) { index, page in
                Button("Page \(index + 1)") { set(.page(page.id)) }
            }
        } label: {
            Label(pageTitle, systemImage: "doc").frame(minHeight: 44)
        }
    }

    private var current: ItemLink? { model.textTarget?.textBox?.link }

    private var pageTitle: String {
        guard case .page(let id)? = current else { return "Link to a page" }
        guard let index = model.document.index(of: id) else { return "Deleted page" }
        return "Page \(index + 1)"
    }

    private func linkToAddress() {
        if let url = LinkText.url(from: address) { set(.url(url)) }
    }

    private func set(_ link: ItemLink?) {
        model.setLink(link)
        dismiss()
    }
}

enum LinkText {
    /// Accepts addresses typed without `https://`. Nil when it is no web or mail address.
    static func url(from text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        let lower = text.lowercased()
        if lower.hasPrefix("mailto:") { return text.contains("@") ? URL(string: text) : nil }
        let hasScheme = lower.hasPrefix("http://") || lower.hasPrefix("https://")
        if !hasScheme, text.contains("@"), !text.contains("/") { return URL(string: "mailto:" + text) }
        guard let url = URL(string: hasScheme ? text : "https://" + text), let host = url.host(),
              host.contains(".") else { return nil }
        return url
    }
}
