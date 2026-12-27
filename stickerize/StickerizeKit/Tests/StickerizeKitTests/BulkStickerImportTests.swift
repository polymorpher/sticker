import CoreGraphics
import Foundation
import os
import StickerizeKit
import StickerizeTestSupport
import UniformTypeIdentifiers
import XCTest

@MainActor
final class BulkStickerImportTests: XCTestCase {
    private struct Source: StickerImportSource {
        let suggestedName: String
        var folderPath: [String] = []
        var isAnimated = false
        var broken = false
        var onDecode: (@Sendable (String) -> Void)?

        func decode() throws -> CGImage {
            onDecode?(suggestedName)
            guard !broken else { throw ImageLoadingError.unreadable }
            return TestImages.halves(width: 40, height: 25)
        }

        func decodeAnimation() throws -> AnimatedFrames {
            guard !broken else { throw ImageLoadingError.unreadable }
            let frames = [try decode(), TestImages.square(canvas: 40, rect: CGRect(x: 1, y: 2, width: 12, height: 12))]
            return AnimatedFrames(frames: frames, delays: [0.1, 0.25])
        }
    }

    private func makeStore() -> StickerStore {
        let directory = TestImages.temporaryDirectory()
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return StickerStore(directory: directory, changeNotificationName: "xyz.hiddenstate.stickerize.tests.\(UUID())")
    }

    func testPreservesOrderNamesFoldersAndGIFWhileReportingDecodeFailure() async throws {
        let store = makeStore()
        let destination = try store.createFolder(named: "Inbox", in: nil)
        try store.add(StickerEncoder.encode(TestImages.halves(width: 40, height: 25)), name: "Earlier")
        let items = [
            Source(suggestedName: "Hug", folderPath: ["Pets", "开心"]),
            Source(suggestedName: "Bad", folderPath: ["Broken"], broken: true),
            Source(suggestedName: "Dance", folderPath: ["Pets", "开心"], isAnimated: true),
            Source(suggestedName: "Sleep")
        ]
        let result = await BulkStickerImport.save(items, to: store, in: destination.id)
        XCTAssertEqual(result.saved, 3)
        XCTAssertEqual(result.processed, 4)
        XCTAssertEqual(result.remaining, 0)
        XCTAssertEqual(result.failures.map(\.id), [2])
        XCTAssertEqual(result.failures.first?.name, "Broken / Bad")
        let library = try store.library()
        XCTAssertEqual(library.stickers.map(\.name), ["Hug", "Dance", "Sleep", "Earlier"])
        XCTAssertEqual(library.folders.count, 3)
        let animation = library.stickers[1]
        XCTAssertEqual(library.path(to: animation.folderID).map(\.name), ["Inbox", "Pets", "开心"])
        XCTAssertEqual(library.stickers[2].folderID, destination.id)
        XCTAssertEqual(animation.format, .gif)
        XCTAssertEqual(AnimatedImageLoader.frameCount(contentsOf: store.fileURL(for: animation)), 2)
    }

    func testFiftyEntryArchiveSavesAllFortyEightReadableFilesAndLeavesSourceUnchanged() async throws {
        struct File: StickerImportSource {
            let url: URL
            let suggestedName: String
            let folderPath: [String]
            var isAnimated: Bool { AnimatedImageLoader.frameCount(contentsOf: url) > 1 }
            func decode() throws -> CGImage { try ImageLoader.image(contentsOf: url) }
            func decodeAnimation() throws -> AnimatedFrames { try AnimatedImageLoader.frames(contentsOf: url) }
        }
        let work = TestImages.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: work) }
        let png = TestImages.encode(TestImages.halves(width: 24, height: 24), type: .png)
        let frames = try Source(suggestedName: "Jump", isAnimated: true).decodeAnimation()
        let gif = try AnimatedStickerEncoder.gifData(frames: frames.frames, delays: frames.delays, loopCount: 0)
        var entries = (1...47).map { TestZip.Entry("Cats/Hug_\($0).png", png) }
        entries.append(TestZip.Entry("Dogs/Jump.gif", gif))
        var broken = TestZip.Entry("Broken/file.png", png)
        broken.crc = 1
        var encrypted = TestZip.Entry("Private/file.png", png)
        encrypted.flags |= 1
        let archive = try TestZip(entries + [broken, encrypted]).write(to: work.appendingPathComponent("Reactions.zip"))
        let source = try Data(contentsOf: archive)
        let files = try ImageFinder.find(in: archive, workDirectory: work)
        XCTAssertEqual(files.skipped.count, 2)
        let paths = ImportFolders.paths(rootName: archive.lastPathComponent, entries: files.images.map(\.path))
        let items = zip(files.images, paths).map {
            File(url: $0.url, suggestedName: StickerName.fromFileName($0.fileName) ?? StickerName.fallback, folderPath: $1)
        }
        let store = makeStore()
        let result = await BulkStickerImport.save(items, to: store, in: nil)
        XCTAssertEqual(result.saved, 48)
        XCTAssertTrue(result.failures.isEmpty)
        let library = try store.library()
        XCTAssertEqual(library.stickers.map(\.name), (1...47).map { "Hug \($0)" } + ["Jump"])
        XCTAssertEqual(library.path(to: library.stickers.last?.folderID).map(\.name), ["Reactions", "Dogs"])
        XCTAssertEqual(library.stickers.last?.format, .gif)
        XCTAssertEqual(try Data(contentsOf: archive), source)
    }

    func testFlattenAndKeepFirstFrame() async throws {
        let store = makeStore()
        let item = Source(suggestedName: "Wave", folderPath: ["Hello"], isAnimated: true)
        let result = await BulkStickerImport.save([item], to: store, in: nil, keepFolders: false, keepAnimation: false)
        XCTAssertEqual(result.saved, 1)
        let library = try store.library()
        XCTAssertTrue(library.folders.isEmpty)
        XCTAssertEqual(library.stickers.first?.format, .png)
    }

    func testStopKeepsOnlyCompletedWrites() async throws {
        let store = makeStore()
        let items = (1...6).map { Source(suggestedName: "Sticker \($0)") }
        let result = await Task {
            await BulkStickerImport.save(items, to: store, in: nil) { processed, saved in
                XCTAssertEqual(saved, processed)
                if processed == 2 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }.value
        XCTAssertEqual(result.saved, 2)
        XCTAssertEqual(result.remaining, 4)
        XCTAssertTrue(result.failures.isEmpty)
        XCTAssertEqual(try store.library().stickers.map(\.name), ["Sticker 1", "Sticker 2"])
    }

    func testResumeTwicePreservesFailurePositionsFolderOrderAndInsertionPoint() async throws {
        let store = makeStore()
        let destination = try store.createFolder(named: "Inbox", in: nil)
        try store.add(StickerEncoder.encode(TestImages.halves(width: 40, height: 25)), name: "Earlier")
        let attempts = OSAllocatedUnfairLock(initialState: [String]())
        let record: @Sendable (String) -> Void = { name in attempts.withLock { $0.append(name) } }
        let items = [
            Source(suggestedName: "A", folderPath: ["Pets", "Cats"], onDecode: record),
            Source(suggestedName: "Bad", folderPath: ["One"], broken: true, onDecode: record),
            Source(suggestedName: "B", folderPath: ["Pets", "Dogs"], onDecode: record),
            Source(suggestedName: "Bad", folderPath: ["Two"], broken: true, onDecode: record),
            Source(suggestedName: "C", folderPath: ["Pets", "Cats"], onDecode: record),
            Source(suggestedName: "D", onDecode: record)
        ]
        let session = BulkStickerImport.Session(items, to: store, in: destination.id)
        let first = await Task {
            await session.run { processed, _ in
                if processed == 2 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }.value
        XCTAssertEqual(first.saved, 1)
        XCTAssertEqual(first.failures.map(\.id), [2])
        XCTAssertEqual(first.remaining, 4)
        let firstID = try XCTUnwrap(try store.library().stickers.first?.id)

        let second = await Task {
            await session.run { processed, saved in
                XCTAssertTrue((3...4).contains(processed))
                XCTAssertEqual(saved, 2)
                if processed == 4 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }.value
        XCTAssertEqual(second.saved, 2)
        XCTAssertEqual(second.failures.map(\.id), [2, 4])
        XCTAssertEqual(second.remaining, 2)
        let result = await session.run { processed, saved in
            XCTAssertTrue((5...6).contains(processed))
            XCTAssertEqual(saved, processed - 2)
        }
        XCTAssertEqual(result.saved, 4)
        XCTAssertEqual(result.remaining, 0)
        XCTAssertEqual(result.failures.map(\.id), [2, 4])
        XCTAssertEqual(result.failures.map(\.name), ["One / Bad", "Two / Bad"])
        _ = await session.run { _, _ in XCTFail("Already finished") }
        XCTAssertEqual(attempts.withLock { $0 }, items.map(\.suggestedName))
        let library = try store.library()
        XCTAssertEqual(library.stickers.map(\.name), ["A", "B", "C", "D", "Earlier"])
        XCTAssertEqual(library.stickers.first?.id, firstID)
        XCTAssertEqual(library.stickers.map { library.path(to: $0.folderID).map(\.name) },
                       [["Inbox", "Pets", "Cats"], ["Inbox", "Pets", "Dogs"],
                        ["Inbox", "Pets", "Cats"], ["Inbox"], []])
    }

    func testResumeAfterStopDuringFirstDecodeRetriesOnlyUncommittedEntry() async throws {
        let store = makeStore()
        let cancelOnce = OSAllocatedUnfairLock(initialState: true)
        let item = Source(suggestedName: "A", folderPath: ["Ignored"], isAnimated: true) { _ in
            cancelOnce.withLock { shouldCancel in
                if shouldCancel {
                    shouldCancel = false
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            }
        }
        let session = BulkStickerImport.Session([item], to: store, in: nil, keepFolders: false, keepAnimation: false)
        let stopped = await Task { await session.run() }.value
        XCTAssertEqual(stopped.processed, 0)
        XCTAssertEqual(stopped.remaining, 1)
        XCTAssertTrue(try store.library().stickers.isEmpty)
        let result = await session.run()
        XCTAssertEqual(result.saved, 1)
        XCTAssertEqual(result.remaining, 0)
        let library = try store.library()
        XCTAssertEqual(library.stickers.map(\.name), ["A"])
        XCTAssertEqual(library.stickers.first?.format, .png)
        XCTAssertTrue(library.folders.isEmpty)
    }

    func testUnwritableDestinationDoesNotClaimSuccess() async throws {
        let directory = TestImages.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("occupied")
        try Data([0]).write(to: file)
        let store = StickerStore(directory: file, changeNotificationName: "xyz.hiddenstate.stickerize.tests.\(UUID())")
        let result = await BulkStickerImport.save([Source(suggestedName: "Dog")], to: store, in: nil)
        XCTAssertEqual(result.saved, 0)
        XCTAssertEqual(result.failures.count, 1)
        XCTAssertFalse(result.failures[0].reason.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), Data([0]))
    }
}
