import StickerizeKit
import SwiftUI
import UIKit

/// Keep the ZIP alive for the whole activity sheet, including Save to Files and AirDrop.
final class CollectionExport: Identifiable, Sendable {
    let url: URL

    init(store: StickerStore) throws {
        let directory = ImageImport.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let day = Date.now.formatted(.iso8601.year().month().day())
        url = directory.appendingPathComponent("Stickerize-\(day).zip")
        do {
            try store.exportCollection(to: url)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    deinit { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
}

extension LibraryModel {
    func exportCollection() async {
        guard !isBusy else { return }
        isExporting = true
        defer { isExporting = false }
        do {
            export = try await Task.detached(priority: .userInitiated) { [store] in
                try CollectionExport(store: store)
            }.value
        } catch {
            show("Couldn’t Export Collection", error)
        }
    }
}

struct CollectionShareSheet: UIViewControllerRepresentable {
    let export: CollectionExport

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [export.url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct CollectionImportView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var importing = false
    @State private var result: LibraryModel.UserMessage?
    let collection: StickerCollection

    private var counts: String {
        let stickers = collection.stickerCount == 1 ? String(localized: "1 sticker") : String(localized: "\(collection.stickerCount) stickers")
        let folders = collection.folderCount == 1 ? String(localized: "1 folder") : String(localized: "\(collection.folderCount) folders")
        return [stickers, folders].joined(separator: " · ")
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(410), .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(importing)
    }

    private var content: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 0)
            if collection.previews.isEmpty {
                Image(systemName: "folder.fill").font(.largeTitle).foregroundStyle(.tint)
            } else {
                HStack(spacing: 8) {
                    ForEach(collection.previews.indices, id: \.self) { index in
                        if let image = UIImage(data: collection.previews[index]) {
                            Image(uiImage: image).resizable().scaledToFit()
                                .frame(maxWidth: 68, maxHeight: 68)
                        }
                    }
                }
                .accessibilityHidden(true)
            }
            VStack(spacing: 8) {
                if let result {
                    Text(result.title).font(.title2.bold())
                    Text(result.body).foregroundStyle(.secondary)
                } else {
                    Text("Import Collection?").font(.title2.bold())
                    Text(counts)
                        .font(.headline)
                    Text("Only new items will be added. Your edits stay intact and duplicates are skipped.")
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if importing {
                ProgressView("Importing…")
            } else if result != nil {
                Button { dismiss() } label: { Text("Done").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .accessibilityIdentifier("collection.done")
            } else {
                Button { Task { await merge() } } label: {
                    Label("Import Collection", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("collection.confirm")
                Button("Cancel", role: .cancel) { dismiss() }
            }
        }
        .padding(24)
    }

    private func merge() async {
        guard !importing, result == nil else { return }
        importing = true
        defer { importing = false }
        do {
            let summary = try await Task.detached(priority: .userInitiated) { [store = library.store, collection] in
                try store.importCollection(collection)
            }.value
            library.reload()
            let skipped = summary.alreadyHere + summary.duplicates
            if summary.added == 0 && summary.foldersAdded == 0 {
                result = .init(title: String(localized: "Nothing New to Import"),
                               body: String(localized: "Your library is unchanged."))
            } else {
                let added = String(localized: "Stickers added: \(summary.added)\nFolders added: \(summary.foldersAdded)")
                result = .init(title: String(localized: "Collection Imported"),
                               body: skipped == 0 ? added : added + String(localized: "\nDuplicates skipped: \(skipped)"))
            }
        } catch {
            result = .init(title: String(localized: "Couldn’t Import Collection"), body: error.localizedDescription)
        }
    }
}
