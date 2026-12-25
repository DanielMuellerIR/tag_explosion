import SwiftUI
import TagExplosionCore

struct EpubExcerpt: View {
    let url: URL
    let stamp: FileStamp
    @State private var book: EpubReading?
    @State private var section: Int?
    @State private var pages: [String] = []
    @State private var page = 0
    @State private var loading = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Leseprobe").font(.headline)
                Spacer()
                if let book, !book.contents.isEmpty {
                    Menu {
                        Button("Buchanfang") { section = nil }
                        Divider()
                        ForEach(book.contents.indices, id: \.self) { i in
                            Button(book.contents[i].title) { section = i }
                        }
                    } label: { Label("Inhaltsverzeichnis", systemImage: "list.bullet") }
                    .fixedSize()
                }
                if pages.count > 1 {
                    Button { page -= 1 } label: { Label("Zurück", systemImage: "chevron.left") }
                        .disabled(page == 0).labelStyle(.iconOnly)
                    Text("\(page + 1) / \(pages.count)").monospacedDigit()
                    Button { page += 1 } label: { Label("Weiter", systemImage: "chevron.right") }
                        .disabled(page + 1 >= pages.count).labelStyle(.iconOnly)
                }
            }
            if let section, let book, book.contents.indices.contains(section) {
                Text(book.contents[section].title).font(.headline).lineLimit(2)
            }
            if loading {
                ProgressView().controlSize(.small)
            } else if pages.indices.contains(page) {
                Text(verbatim: pages[page]).font(.system(.body, design: .serif))
                    .lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Keine Textprobe verfügbar").foregroundStyle(.secondary)
            }
        }
        .padding(14).background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 12))
        .task(id: section) {
            loading = true
            page = 0
            pages = []
            let current = book
            let index = section
            let result = try? await BlockingWork.run {
                let reader = try current ?? EpubReading.open(url, expecting: stamp)
                return (reader, try reader.pages(section: index))
            }
            guard !Task.isCancelled else { return }
            book = result?.0 ?? current
            pages = result?.1 ?? []
            loading = false
        }
    }
}
