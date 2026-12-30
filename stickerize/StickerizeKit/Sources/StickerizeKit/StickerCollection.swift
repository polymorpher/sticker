import CryptoKit
import Foundation

/// A validated snapshot awaiting confirmation. No access to the original ZIP is needed after opening.
public final class StickerCollection: Sendable, Identifiable {
    fileprivate let directory: URL
    fileprivate let manifest: StickerManifest

    public var stickerCount: Int { manifest.stickers.count }
    public var folderCount: Int { manifest.folders.count }
    public let previews: [Data]

    private init(directory: URL, manifest: StickerManifest) throws {
        self.directory = directory
        self.manifest = manifest
        previews = try manifest.stickers.prefix(4).map {
            try Data(contentsOf: directory.appendingPathComponent($0.fileName))
        }
    }

    /// Returns nil for an ordinary ZIP of photographs. A damaged collection must never go to the photo editor.
    public static func open(_ archive: URL, stagingIn base: URL = FileManager.default.temporaryDirectory) throws -> StickerCollection? {
        let directory = base.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var keep = false
        defer { if !keep { try? FileManager.default.removeItem(at: directory) } }
        guard let manifest = try CollectionArchive.read(from: archive, into: directory) else { return nil }
        let collection = try StickerCollection(directory: directory, manifest: manifest)
        keep = true
        return collection
    }

    deinit { try? FileManager.default.removeItem(at: directory) }
}

private struct FolderKey: Hashable {
    let parent: UUID?
    let name: String

    init(_ folder: StickerFolder) {
        parent = folder.parentID
        name = FolderName.key(folder.name)
    }
}

extension StickerStore {
    /// Append new stickers in the sender's order. Stable IDs survive a local move or rename. For
    /// independently created IDs also compare exact image bytes against the pre-existing library.
    /// An empty library therefore restores even deliberately repeated images from the sender.
    public func importCollection(_ collection: StickerCollection) throws -> MergeSummary {
        var summary = MergeSummary()
        try updateManifest(isTransfer: true) { manifest, copied in
            let incoming = collection.manifest
            let files = Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
            let known = Dictionary(uniqueKeysWithValues: manifest.stickers.map { ($0.id, $0) })
            let sizes = Set(incoming.stickers.lazy.filter { known[$0.id] == nil }.map(\.byteCount))
            var existing = Set<SHA256.Digest>()
            for sticker in manifest.stickers where sizes.contains(sticker.byteCount) && files.contains(sticker.fileName) {
                existing.insert(SHA256.hash(data: try data(for: sticker)))
            }
            let mapping = manifest.importFolders(incoming.folders, summary: &summary)
            for var sticker in incoming.stickers {
                if let local = known[sticker.id] {
                    if files.contains(local.fileName) {
                        summary.alreadyHere += 1
                    } else {
                        // Repair a missing asset only if the immutable metadata agrees. Keep local edits.
                        guard local.format == sticker.format, local.byteCount == sticker.byteCount,
                              local.pixelWidth == sticker.pixelWidth, local.pixelHeight == sticker.pixelHeight
                        else { throw CocoaError(.fileReadCorruptFile) }
                        let target = fileURL(for: local)
                        try FileManager.default.copyItem(at: collection.directory.appendingPathComponent(sticker.fileName), to: target)
                        copied.append(target)
                        summary.added += 1
                    }
                    continue
                }
                let data = try Data(contentsOf: collection.directory.appendingPathComponent(sticker.fileName))
                if !existing.isEmpty && existing.contains(SHA256.hash(data: data)) {
                    summary.duplicates += 1
                    continue
                }
                sticker.folderID = sticker.folderID.flatMap { mapping[$0] }
                let target = fileURL(for: sticker)
                try data.write(to: target, options: [.withoutOverwriting, .completeFileProtectionUntilFirstUserAuthentication])
                copied.append(target)
                manifest.stickers.append(sticker)
                summary.added += 1
            }
        }
        return summary
    }
}

private extension StickerManifest {
    /// Parents can follow children in a manifest. Walk the validated forest parent-first without recursion.
    mutating func importFolders(_ incoming: [StickerFolder], summary: inout StickerStore.MergeSummary) -> [UUID: UUID] {
        let localIDs = Set(folders.map(\.id))
        var paths = Dictionary(folders.map { (FolderKey($0), $0.id) }, uniquingKeysWith: { first, _ in first })
        var mapping: [UUID: UUID] = [:]
        let children = Dictionary(grouping: incoming, by: \.parentID)
        var queue = children[nil] ?? []
        var index = 0
        while index < queue.count {
            var folder = queue[index]
            index += 1
            queue += children[folder.id] ?? []
            folder.parentID = folder.parentID.flatMap { mapping[$0] }
            let key = FolderKey(folder)
            if let match = localIDs.contains(folder.id) ? folder.id : paths[key] {
                mapping[folder.id] = match
                summary.foldersMatched += 1
            } else {
                mapping[folder.id] = folder.id
                paths[key] = folder.id
                folders.append(folder)
                summary.foldersAdded += 1
            }
        }
        return mapping
    }
}
