import Foundation
import StickerizeKit
import XCTest

final class StickerCollectionTests: XCTestCase {
    private let root = TestImages.temporaryDirectory()
    private var archive: URL { root.appendingPathComponent("Shared.zip") }
    private lazy var source = store("Original")
    private lazy var receiver = store("TestFlight")

    private func store(_ name: String) -> StickerStore {
        StickerStore(directory: root.appendingPathComponent(name), changeNotificationName: "collection.\(UUID())")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func sample(_ width: Int = 420) throws -> EncodedSticker {
        try StickerEncoder.encode(TestImages.halves(width: width, height: 400))
    }

    private func snapshot() throws -> StickerCollection {
        try source.exportCollection(to: archive)
        let collection = try XCTUnwrap(StickerCollection.open(archive))
        try FileManager.default.removeItem(at: archive)
        return collection
    }

    func testSharingRestoresOrderFoldersMetadataAndOriginalAssets() throws {
        let folder = try source.createFolder(named: "宠物")
        let child = try source.createFolder(named: "猫猫", in: folder.id)
        _ = try source.createFolder(named: "Still empty")
        let bytes = try sample()
        try source.add(bytes, name: "Mittens", emoji: "🐾", in: child.id)
        try source.add(bytes, name: "Second copy on purpose", emoji: "🐈")
        let original = try source.library()
        let collection = try snapshot()
        XCTAssertEqual(collection.previews.count, 2)
        XCTAssertEqual(collection.folderCount, 3)
        XCTAssertEqual(try receiver.importCollection(collection), .init(added: 2, foldersAdded: 3))
        let after = try receiver.library()
        XCTAssertEqual(after.stickers, original.stickers)
        XCTAssertEqual(Set(after.folders), Set(original.folders))
        for sticker in after.stickers {
            XCTAssertEqual(try receiver.data(for: sticker), bytes.data)
        }
        XCTAssertEqual(try receiver.importCollection(collection), .init(alreadyHere: 2, foldersMatched: 3))
        XCTAssertEqual(try receiver.stickers(), original.stickers)
        XCTAssertEqual(try receiver.library().folders.count, 3)
    }

    func testOwnArchiveNeverRevertsChangesOrRewritesManifest() throws {
        let folder = try source.createFolder(named: "Pets")
        let sticker = try source.add(sample(), name: "Cat", in: folder.id)
        let collection = try snapshot()
        try source.update(sticker.id, name: "New name", emoji: "😼")
        try source.move([sticker.id], to: nil)
        try source.renameFolder(folder.id, to: "Dogs")
        let manifest = source.directory.appendingPathComponent("manifest.json")
        let before = try Data(contentsOf: manifest)
        let attributes = try FileManager.default.attributesOfItem(atPath: manifest.path)
        XCTAssertEqual(try source.importCollection(collection), .init(alreadyHere: 1, foldersMatched: 1))
        XCTAssertEqual(try Data(contentsOf: manifest), before)
        let newAttributes = try FileManager.default.attributesOfItem(atPath: manifest.path)
        XCTAssertEqual(attributes[.systemFileNumber] as? NSNumber, newAttributes[.systemFileNumber] as? NSNumber)
    }

    func testOverlapAcrossIndependentIDsAndMatchingFolderPaths() throws {
        let local = try receiver.createFolder(named: "PETS")
        let own = try receiver.add(sample(), name: "Local", in: local.id)
        let other = try source.createFolder(named: "Pets")
        try source.add(sample(), name: "Different label", in: other.id)
        let new = try source.add(sample(500), name: "Friend", in: other.id)
        let collection = try snapshot()
        XCTAssertEqual(try receiver.importCollection(collection), .init(added: 1, duplicates: 1, foldersMatched: 1))
        XCTAssertEqual(try receiver.stickers().map(\.id), [own.id, new.id])
        XCTAssertEqual(try receiver.stickers().last?.folderID, local.id)
        XCTAssertEqual(try receiver.importCollection(collection), .init(alreadyHere: 1, duplicates: 1, foldersMatched: 1))
        XCTAssertEqual(try receiver.library().folders.count, 1)
    }

    func testConflictingUntrackedFileRollsBackOtherImagesAndFolders() throws {
        let folder = try source.createFolder(named: "New")
        let last = try source.add(sample(), name: "Last", in: folder.id)
        let first = try source.add(sample(500), name: "First")
        let collection = try snapshot()
        _ = try receiver.createFolder(named: "Existing")
        let existing = Data("Never replace this".utf8)
        try existing.write(to: receiver.fileURL(for: last))
        XCTAssertThrowsError(try receiver.importCollection(collection))
        XCTAssertEqual(try receiver.data(for: last), existing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: receiver.fileURL(for: first).path))
        XCTAssertEqual(try receiver.library().folders.map(\.name), ["Existing"])
        XCTAssertEqual(try receiver.stickers(), [])
    }

    func testRestoresMissingFileWithoutRevertingItsName() throws {
        let sticker = try source.add(sample(), name: "Original")
        let collection = try snapshot()
        try source.rename(sticker.id, to: "Renamed")
        try FileManager.default.removeItem(at: source.fileURL(for: sticker))
        XCTAssertEqual(try source.importCollection(collection).added, 1)
        XCTAssertEqual(try source.stickers().map(\.name), ["Renamed"])
        XCTAssertEqual(try source.importCollection(collection).added, 0)
    }

    func testTransfersRefuseToOverwriteOrShareDamagedMetadata() throws {
        try source.add(sample(), name: "New")
        let collection = try snapshot()
        try receiver.add(sample(510), name: "Saved")
        let url = receiver.directory.appendingPathComponent("manifest.json")
        let damaged = Data(#"{"stickers":[],"folders":[{"id":"broken"}]}"#.utf8)
        try damaged.write(to: url)
        XCTAssertThrowsError(try receiver.importCollection(collection))
        XCTAssertThrowsError(try receiver.exportCollection(to: archive))
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.path))
        XCTAssertEqual(try Data(contentsOf: url), damaged)
    }

    func testIncompleteBackupIsNeverOfferedForSharing() throws {
        let missing = try source.add(sample(), name: "Gone")
        try FileManager.default.removeItem(at: source.fileURL(for: missing))
        XCTAssertThrowsError(try source.exportCollection(to: archive))
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.path))
    }
}
