import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A ZIP of the store's manifest and the original image files it lists. New exports add a
/// versioned marker so even a damaged export won't fall through to the ordinary image importer.
enum CollectionArchive {
    private static let marker = "stickerize.json"
    private static let manifestName = "manifest.json"
    private static let maxCount = 10_000
    private static let maxMetadata: UInt64 = 16 * 1024 * 1024
    private static let maxImages = 2 * 1024 * 1024 * 1024
    private struct Marker: Codable { let version: Int }

    static func write(manifest: StickerManifest, from directory: URL, to archive: URL) throws {
        try validate(manifest)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        let metadata = try encoder.encode(manifest)
        guard metadata.count <= maxMetadata else { throw Failure.tooLarge }

        try StoredZipWriter.write(to: archive) { zip in
            try zip.append(marker, data: encoder.encode(Marker(version: 1)))
            try zip.append(manifestName, data: metadata)
            for sticker in manifest.stickers {
                try Task.checkCancellation()
                try autoreleasepool {
                    let url = directory.appendingPathComponent(sticker.fileName)
                    let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                    guard info.isRegularFile == true, info.isSymbolicLink != true, info.fileSize == sticker.byteCount
                    else { throw Failure.badImage(sticker.fileName) }
                    let file = try FileHandle(forReadingFrom: url)
                    defer { try? file.close() }
                    let data = try file.read(upToCount: sticker.byteCount + 1) ?? Data()
                    try validate(data, for: sticker)
                    try zip.append(sticker.fileName, data: data)
                }
            }
        }
    }

    /// Never export a partial recovery of a damaged on-disk manifest as a complete backup.
    static func decodeManifest(_ data: Data) throws -> StickerManifest {
        guard data.count <= maxMetadata else { throw Failure.tooLarge }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(StrictManifest.self, from: data).value
        } catch is DecodingError {
            throw Failure.manifest
        }
    }

    static func isCollection(_ archive: URL) throws -> Bool {
        try signature(in: ZipArchive(contentsOf: archive)) != nil
    }

    /// Returns nil only for an ordinary image archive. Never use ZIP paths as filesystem paths.
    /// The caller owns the empty staging directory and removes it after a merge or a failure.
    static func read(from archive: URL, into directory: URL) throws -> StickerManifest? {
        let zip = try ZipArchive(contentsOf: archive)
        guard let index = signature(in: zip) else { return nil }
        let files = try libraryFiles(in: zip, at: index)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest: StickerManifest
        do {
            if let entry = files[marker] {
                let signature = try decoder.decode(Marker.self, from: zip.contents(of: entry, maxBytes: 1024))
                guard signature.version == 1 else { throw Failure.version }
            }
            guard let entry = files[manifestName] else { throw Failure.manifest }
            let metadata = try zip.contents(of: entry, maxBytes: maxMetadata)
            manifest = try decodeManifest(metadata)
        } catch is DecodingError {
            throw Failure.manifest
        }
        try validate(manifest)
        for sticker in manifest.stickers {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let entry = files[sticker.fileName.lowercased()], entry.uncompressedSize == sticker.byteCount
                else { throw Failure.badImage(sticker.fileName) }
                let data = try zip.contents(of: entry, maxBytes: UInt64(sticker.byteCount))
                try validate(data, for: sticker)
                try data.write(to: directory.appendingPathComponent(sticker.fileName), options: .withoutOverwriting)
            }
        }
        return manifest
    }

    /// A Finder-compressed legacy library can be under a wrapper folder. Most libraries can be
    /// spotted from the directory alone. Probe one bounded manifest for an empty or incomplete one.
    private static func signature(in zip: ZipArchive) -> ZipArchive.Entry? {
        guard let index = zip.entries.first(where: { entry in
            let name = entry.fileName.lowercased()
            return name == marker || name == manifestName
        }) else { return nil }
        if index.fileName.lowercased() == marker { return index }
        let root = index.path.dropLast(index.fileName.count)
        for entry in zip.entries {
            let name = entry.fileName.lowercased()
            if name == marker { return entry }
            if name.hasSuffix(".png") || name.hasSuffix(".gif"),
               entry.path.dropLast(entry.fileName.count) == root,
               UUID(uuidString: String(name.dropLast(4))) != nil { return index }
        }
        guard index.compressedSize <= 2 * maxMetadata,
              let bytes = try? zip.contents(of: index, maxBytes: maxMetadata),
              let legacy = try? JSONDecoder().decode(LegacySignature.self, from: bytes),
              legacy.hasStickers else { return nil }
        return index
    }

    private struct LegacySignature: Decodable {
        let hasStickers: Bool
        init(from decoder: Decoder) throws {
            hasStickers = try decoder.container(keyedBy: Key.self).contains(.stickers)
        }
    }

    /// Reject ambiguous libraries. Skip Finder metadata, stale files and unrelated sidecars.
    private static func libraryFiles(in zip: ZipArchive, at index: ZipArchive.Entry) throws -> [String: ZipArchive.Entry] {
        let root = index.path.dropLast(index.fileName.count)
        var files: [String: ZipArchive.Entry] = [:]
        for entry in zip.entries {
            guard !entry.isSymbolicLink, !entry.hadUnsafePath, !entry.hasOverlongName else { throw Failure.unsafe }
            let name = entry.fileName.lowercased()
            guard entry.path.dropLast(entry.fileName.count) == root else {
                if name == marker || name == manifestName { throw Failure.ambiguous }
                continue
            }
            guard name == marker || name == manifestName || name.hasSuffix(".png") || name.hasSuffix(".gif") else { continue }
            guard !entry.isDirectory, files.updateValue(entry, forKey: name) == nil else { throw Failure.ambiguous }
            // Also bound input for pathological deflate streams with very little output.
            let limit = name == manifestName ? maxMetadata : UInt64(StickerSpec.maxFileBytes)
            guard entry.compressedSize <= 2 * limit else { throw Failure.tooLarge }
        }
        return files
    }

    // The live store tolerates a malformed folder or parent ID to recover from damaged writes.
    // Check those strictly before a transfer so no metadata can silently go missing.
    private enum Key: CodingKey { case version, stickers, folders, parentID, folderID }

    private struct StrictManifest: Decodable {
        let value: StickerManifest

        init(from decoder: Decoder) throws {
            let root = try decoder.container(keyedBy: Key.self)
            let version = root.contains(.version) ? try root.decode(Int.self, forKey: .version) : 1
            guard (1...StickerManifest.currentVersion).contains(version) else { throw Failure.version }

            func items<T: Decodable>(_ key: Key, reference: Key) throws -> [T] {
                var array = try root.nestedUnkeyedContainer(forKey: key)
                guard (array.count ?? 0) <= maxCount else { throw Failure.tooLarge }
                var result: [T] = []
                while !array.isAtEnd {
                    let item = try array.superDecoder()
                    _ = try item.container(keyedBy: Key.self).decodeIfPresent(UUID.self, forKey: reference)
                    result.append(try T(from: item))
                }
                return result
            }

            value = try StickerManifest(version: version, stickers: items(.stickers, reference: .folderID),
                                        folders: root.contains(.folders) ? items(.folders, reference: .parentID) : [])
        }
    }

    private static func validate(_ manifest: StickerManifest) throws {
        guard (1...StickerManifest.currentVersion).contains(manifest.version) else { throw Failure.version }
        guard manifest.stickers.count <= maxCount, manifest.folders.count <= maxCount else { throw Failure.tooLarge }
        var folders: [UUID: StickerFolder] = [:]
        var siblingNames: [UUID?: Set<String>] = [:]
        for folder in manifest.folders {
            guard !folder.name.isEmpty, folder.name.unicodeScalars.count <= FolderName.maxScalars,
                  FolderName.clean(folder.name) == folder.name,
                  siblingNames[folder.parentID, default: []].insert(FolderName.key(folder.name)).inserted,
                  folders.updateValue(folder, forKey: folder.id) == nil else { throw Failure.folders }
        }
        // Limit depth (also rejects cycles) before exposing the hierarchy to recursive UI code.
        for folder in manifest.folders {
            var current = folder
            var depth = 1
            while let parent = current.parentID {
                guard depth < 128, let next = folders[parent] else { throw Failure.folders }
                current = next
                depth += 1
            }
        }

        var ids: Set<UUID> = []
        var total = 0
        let dimensions = StickerSpec.minPixelDimension...StickerSpec.maxPixelDimension
        for sticker in manifest.stickers {
            if let folder = sticker.folderID, folders[folder] == nil { throw Failure.folders }
            guard ids.insert(sticker.id).inserted, !sticker.name.isEmpty, sticker.name.count <= StickerSpec.maxNameLength,
                  sticker.emoji == StickerStore.cleanEmoji(sticker.emoji) else { throw Failure.manifest }
            guard dimensions.contains(sticker.pixelWidth), dimensions.contains(sticker.pixelHeight),
                  (1...StickerSpec.maxFileBytes).contains(sticker.byteCount) else { throw Failure.badImage(sticker.fileName) }
            total += sticker.byteCount
            guard total <= maxImages else { throw Failure.tooLarge }
        }
    }

    private static func validate(_ data: Data, for sticker: Sticker) throws {
        guard data.count == sticker.byteCount,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == sticker.format.type.identifier,
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetCount(source) > 0,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              info[kCGImagePropertyPixelWidth] as? Int == sticker.pixelWidth,
              info[kCGImagePropertyPixelHeight] as? Int == sticker.pixelHeight,
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              image.width == sticker.pixelWidth, image.height == sticker.pixelHeight,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
        else { throw Failure.badImage(sticker.fileName) }
    }

    private enum Failure: LocalizedError {
        case manifest, folders, ambiguous, version, tooLarge, unsafe, badImage(String)
        var errorDescription: String? {
            switch self {
            case .manifest: "The Stickerize collection manifest is missing or damaged. Export the collection again."
            case .folders: "The collection contains duplicate or invalid folders, or more than 128 nested levels."
            case .ambiguous: "The ZIP contains multiple collections or duplicate file names. Import one collection at a time."
            case .version: "This collection version isn’t supported. Check for a Stickerize update."
            case .tooLarge: "The collection exceeds 10,000 stickers, 10,000 folders, 16 MB of metadata or 2 GB of images."
            case .unsafe: "The collection contains an unsafe file path or symbolic link."
            case .badImage(let name): "Sticker \(name) is missing, damaged or doesn't match the collection manifest."
            }
        }
    }
}
