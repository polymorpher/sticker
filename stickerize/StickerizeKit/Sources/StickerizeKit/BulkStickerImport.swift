import CoreGraphics
import Foundation

/// The input remains encoded or file-backed until its turn. The writer never retains decoded frames between items.
public protocol StickerImportSource: Sendable {
    var suggestedName: String { get }
    var folderPath: [String] { get }
    var isAnimated: Bool { get }
    func decode() throws -> CGImage
    func decodeAnimation() throws -> AnimatedFrames
}

/// Whole-image import without cropping, subject detection, or any change to the input files.
public enum BulkStickerImport {
    public struct Failure: Sendable, Identifiable {
        /// One-based position also identifies the file if several have the same name.
        public let id: Int
        public let name: String
        public let reason: String
    }

    public struct Result: Sendable {
        public let total: Int
        public fileprivate(set) var saved = 0
        public fileprivate(set) var failures: [Failure] = []
        public var processed: Int { saved + failures.count }
        public var remaining: Int { total - processed }
    }

    /// Keeps the original file order, destination and options until the sheet closes. Resuming uses the
    /// last committed sticker as the insertion point, even when the most recent attempt failed.
    public actor Session<Item: StickerImportSource> {
        private let items: [Item]
        private let store: StickerStore
        private let destination: UUID?
        private let keepFolders: Bool
        private let keepAnimation: Bool
        private var result: Result
        private var lastSaved: UUID?
        private var running = false

        public init(_ items: [Item], to store: StickerStore, in destination: UUID?,
                    keepFolders: Bool = true, keepAnimation: Bool = true) {
            self.items = items
            self.store = store
            self.destination = destination
            self.keepFolders = keepFolders
            self.keepAnimation = keepAnimation
            self.result = Result(total: items.count)
        }

        /// Stop cancels the calling task. An in-flight write finishes and counts toward the cumulative result.
        /// A new task can call run again to continue after all previously saved or failed entries.
        public func run(
            progress: @Sendable (_ processed: Int, _ saved: Int) async -> Void = { _, _ in }
        ) async -> Result {
            // A second call during a progress callback must not start another writer.
            guard !running else { return result }
            running = true
            defer { running = false }
            while result.remaining > 0, !Task.isCancelled {
                let index = result.processed
                let item = items[index]
                do {
                    lastSaved = try autoreleasepool { try add(item).id }
                    result.saved += 1
                } catch is CancellationError where Task.isCancelled {
                    break
                } catch {
                    let name = (item.folderPath + [item.suggestedName]).joined(separator: " / ")
                    result.failures.append(Failure(id: index + 1, name: name, reason: error.localizedDescription))
                }
                await progress(result.processed, result.saved)
            }
            return result
        }

        /// An animation that cannot be preserved is reported, never silently replaced with a still.
        private func add(_ item: Item) throws -> Sticker {
            let encoded: EncodedSticker
            if keepAnimation && item.isAnimated {
                let animation = try item.decodeAnimation()
                try Task.checkCancellation()
                guard animation.frames.count > 1 else { throw ImageLoadingError.unreadable }
                encoded = try AnimatedStickerEncoder.encode(animation)
            } else {
                let image = try item.decode()
                try Task.checkCancellation()
                encoded = try StickerEncoder.encode(image)
            }
            try Task.checkCancellation()
            return try store.add(encoded, name: item.suggestedName, in: destination,
                                 path: keepFolders ? item.folderPath : [], after: lastSaved)
        }
    }

    /// One-shot import for callers that do not need to resume.
    public static func save<Item: StickerImportSource>(
        _ items: [Item], to store: StickerStore, in destination: UUID?,
        keepFolders: Bool = true, keepAnimation: Bool = true,
        progress: @Sendable (_ processed: Int, _ saved: Int) async -> Void = { _, _ in }
    ) async -> Result {
        await Session(items, to: store, in: destination, keepFolders: keepFolders, keepAnimation: keepAnimation)
            .run(progress: progress)
    }
}
