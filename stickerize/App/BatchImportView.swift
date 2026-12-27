import StickerizeKit
import SwiftUI
import UIKit

extension ImportedImage: StickerImportSource {}

/// The app owns this flow. The memory-constrained Share extension keeps its single-image editor.
struct BatchImportView: View {
    let batch: LibraryModel.EditorBatch
    @Environment(LibraryModel.self) private var library
    @State private var destination: UUID?
    @State private var choosingFolder = false
    @State private var keepFolders = true
    @State private var keepAnimation = true
    @State private var reviewing: [ImportedImage]?
    @State private var session: BulkStickerImport.Session<ImportedImage>?
    @State private var writer: Task<Void, Never>?
    @State private var processed = 0
    @State private var saved = 0
    @State private var stopping = false
    @State private var result: BulkStickerImport.Result?

    init(batch: LibraryModel.EditorBatch) {
        self.batch = batch
        _destination = State(initialValue: batch.destination)
    }

    private var destinationPath: [String] { library.library.path(to: destination).map(\.name) }

    private var canChoose: Bool {
        writer == nil && reviewing == nil && result == nil && library.editorBatch?.id == batch.id
    }

    var body: some View {
        if let reviewing {
            StickerEditorFlow(items: reviewing, store: library.store, destination: destination,
                              destinationPath: destinationPath) { _ in library.finishEditing() }
        } else {
            NavigationStack {
                Group {
                    if let result {
                        summary(result)
                    } else if writer != nil {
                        progress
                    } else {
                        options
                    }
                }
                .navigationTitle("Import Stickers")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if writer == nil, result == nil {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel", systemImage: "xmark") {
                                guard canChoose else { return }
                                library.finishEditing(showOpeningNote: false)
                            }
                            .accessibilityIdentifier("batch.cancel")
                        }
                    }
                }
            }
        }
    }

    private var options: some View {
        List {
            VStack(spacing: 6) {
                HStack(spacing: -12) {
                    ForEach(Array(batch.items.prefix(3).enumerated()), id: \.offset) { position, item in
                        ImportPreview(item: item)
                            .rotationEffect(.degrees(Double(position - min(3, batch.items.count) / 2) * 12))
                    }
                }
                .padding(.vertical, 10)
                .accessibilityHidden(true)
                Text(batch.archiveName ?? String(localized: "Selected Images"))
                    .font(.title2.bold()).multilineTextAlignment(.center).lineLimit(2)
                Text(readyText).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
            Section {
                Button { choosingFolder = true } label: {
                    HStack {
                        Label("Save to", systemImage: "folder")
                        Spacer()
                        Text(destinationPath.isEmpty ? String(localized: "Top Level") : destinationPath.joined(separator: " › "))
                            .lineLimit(2).truncationMode(.middle).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
                    }
                }
                .accessibilityIdentifier("batch.destination")
                if batch.items.contains(where: { !$0.folderPath.isEmpty }) {
                    Toggle(isOn: $keepFolders) { Label("Keep subfolders", systemImage: "square.stack") }
                        .accessibilityIdentifier("batch.folders")
                }
                if batch.items.contains(where: \.isAnimated) {
                    Toggle(isOn: $keepAnimation) { Label("Keep animation", systemImage: "play.circle") }
                        .accessibilityIdentifier("batch.animation")
                }
            } header: {
                Text("Import options")
            } footer: {
                Text(keepAnimation
                     ? "Save whole images with names from the files. Review one by one to cut out subjects or add outlines."
                     : "Save whole images using the first frame of each animation. Review one by one to edit stickers.")
            }
            if let note = batch.openingNote {
                Section {
                    DisclosureGroup {
                        Text(note.body).font(.callout)
                    } label: {
                        Label("Review skipped files", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.primary, .orange)
                    }
                }
            }
        }
        .listSectionSpacing(20)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 4) {
                Button(action: startSaving) {
                    Text(batch.items.count == 1 ? "Save 1 sticker" : "Save all \(batch.items.count) stickers")
                        .frame(maxWidth: .infinity, minHeight: 31)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                .accessibilityIdentifier("batch.saveAll")
                Button("Review one by one") {
                    guard canChoose else { return }
                    reviewing = batch.preparedItems(in: destinationPath, keepFolders: keepFolders).map { item in
                        guard !keepAnimation && item.isAnimated else { return item }
                        return ImportedImage(source: item.source, suggestedName: item.suggestedName,
                                             maxPixelSize: item.maxPixelSize, isAnimated: false,
                                             animationMemoryBudget: item.animationMemoryBudget, folderPath: item.folderPath)
                    }
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("batch.review")
            }
            .font(.headline)
            .padding(.horizontal, 20).padding(.top, 12)
            .background(.regularMaterial)
        }
        .sheet(isPresented: $choosingFolder) {
            FolderPicker(title: String(localized: "Save to"), current: .some(destination), excluded: []) {
                destination = $0
            }
        }
    }

    private var readyText: String {
        if let count = batch.skippedCount, count > 0 {
            return String(localized: "\(batch.items.count) ready to save · \(count) skipped")
        }
        return String(localized: "\(batch.items.count) ready to save")
    }

    private func startSaving() {
        guard canChoose else { return }
        let items = batch.preparedItems(in: destinationPath, keepFolders: keepFolders)
        let session = BulkStickerImport.Session(items, to: library.store, in: destination, keepAnimation: keepAnimation)
        self.session = session
        run(session)
    }

    private func run(_ session: BulkStickerImport.Session<ImportedImage>) {
        guard writer == nil, library.editorBatch?.id == batch.id else { return }
        stopping = false
        result = nil
        writer = Task {
            result = await library.saveWholeImages(session) {
                processed = $0
                saved = $1
            }
            writer = nil
        }
    }

    private var progress: some View {
        VStack(spacing: 20) {
            Text(stopping ? "Stopping…" : "Saving stickers…").font(.title2.bold())
            ProgressView(value: Double(processed), total: Double(batch.items.count))
                .accessibilityValue("\(processed) of \(batch.items.count)")
            Text("\(processed) of \(batch.items.count) processed · \(saved) saved")
                .monospacedDigit().foregroundStyle(.secondary)
            Button("Stop import", role: .cancel) {
                stopping = true
                writer?.cancel()
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("batch.stop")
            .disabled(stopping)
            Text("Stopping keeps stickers already saved.").font(.footnote).foregroundStyle(.secondary)
        }
        .padding(28)
        .multilineTextAlignment(.center)
    }

    private func summary(_ result: BulkStickerImport.Result) -> some View {
        List {
            Section {
                LabeledContent("Saved", value: result.saved.formatted())
                if !result.failures.isEmpty {
                    LabeledContent("Failed to save", value: result.failures.count.formatted())
                }
                if result.remaining > 0 {
                    LabeledContent("Left to import", value: result.remaining.formatted())
                }
            } header: {
                Text(result.remaining > 0 ? "Import stopped" : "Import finished")
            } footer: {
                if result.remaining > 0, result.saved > 0 {
                    Text("Resume skips files already processed. If you close and import the same files again, you may get duplicates.")
                }
            }
            if let note = batch.openingNote {
                Section("Skipped before saving") { Text(note.body).font(.callout) }
            }
            if !result.failures.isEmpty {
                Section("Couldn't save") {
                    ForEach(result.failures) { failure in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(failure.id). \(failure.name)").font(.headline)
                            Text(failure.reason).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 4) {
                if result.remaining > 0, let session {
                    Button { run(session) } label: {
                        Text("Resume remaining").frame(maxWidth: .infinity, minHeight: 31)
                    }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    .accessibilityIdentifier("batch.resume")
                    Button("Close import", action: finish)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("batch.done")
                } else {
                    Button(action: finish) {
                        Text("Done").frame(maxWidth: .infinity, minHeight: 31)
                    }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    .accessibilityIdentifier("batch.done")
                }
            }
            .font(.headline)
            .padding().background(.regularMaterial)
        }
    }

    private func finish() {
        guard writer == nil, result != nil, library.editorBatch?.id == batch.id else { return }
        library.finishEditing(showOpeningNote: false)
    }
}

private struct ImportPreview: View {
    let item: ImportedImage
    @State private var preview: UIImage?

    var body: some View {
        Group {
            if let preview {
                Image(uiImage: preview).resizable().scaledToFit()
            } else {
                Image(systemName: "photo").font(.largeTitle).foregroundStyle(.secondary)
            }
        }
        .frame(width: 82, height: 82)
        .shadow(color: .black.opacity(0.12), radius: 3, y: 2)
        .task(id: item.id) {
            let source = item.source
            let thumbnail = await Task.detached(priority: .userInitiated) {
                switch source {
                case let .data(data): try? ImageLoader.image(from: data, maxPixelSize: 200)
                case let .file(url): ImageLoader.thumbnail(contentsOf: url, maxPixelSize: 200)
                }
            }.value
            if !Task.isCancelled, let thumbnail { preview = UIImage(cgImage: thumbnail) }
        }
    }
}
