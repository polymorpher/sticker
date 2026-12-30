import Foundation
@testable import StickerizeKit
import StickerizeTestSupport
import UniformTypeIdentifiers
import XCTest

final class CollectionArchiveTests: XCTestCase {
    private let directory = TestImages.temporaryDirectory()
    private let output = TestImages.temporaryDirectory()
    private var archive: URL { directory.appendingPathComponent("Stickers.zip") }
    private let date = Date(timeIntervalSince1970: 1_700_000_000)
    private let png = TestImages.encode(TestImages.halves(width: 300, height: 301), type: .png)
    private var sticker: Sticker {
        Sticker(name: "猫", emoji: "🐈‍⬛", createdAt: date, pixelWidth: 300, pixelHeight: 301, byteCount: png.count)
    }
    private var marker: TestZip.Entry { .init("stickerize.json", Data(#"{"version":1}"#.utf8)) }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.removeItem(at: output)
        super.tearDown()
    }

    private func json(_ manifest: StickerManifest) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(manifest)
    }

    private func reject(_ entries: [TestZip.Entry], file: StaticString = #filePath, line: UInt = #line) throws {
        try TestZip(entries).data().write(to: archive)
        XCTAssertTrue(try CollectionArchive.isCollection(archive), file: file, line: line)
        XCTAssertThrowsError(try CollectionArchive.read(from: archive, into: output), file: file, line: line)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: output.path), [], file: file, line: line)
    }

    func testNativeRoundTripPreservesExactFilesMetadataAndOrderWithoutPrivateData() throws {
        let folder = StickerFolder(name: "猫 / Cats")
        let child = StickerFolder(name: "猫咪", parentID: folder.id)
        var first = sticker
        first.folderID = child.id
        let frames = [TestImages.halves(width: 300, height: 300),
                      TestImages.square(canvas: 300, rect: CGRect(x: 30, y: 30, width: 200, height: 200))]
        let gif = try AnimatedStickerEncoder.gifData(frames: frames, delays: [0.1, 0.2], loopCount: 3)
        let second = Sticker(name: first.name, createdAt: date, pixelWidth: 300, pixelHeight: 300, byteCount: gif.count, format: .gif)
        let manifest = StickerManifest(stickers: [second, first], folders: [child, folder, StickerFolder(name: "Empty")])
        try png.write(to: directory.appendingPathComponent(first.fileName))
        try gif.write(to: directory.appendingPathComponent(second.fileName))
        for extra in ["manifest.json", "recents.json", "private.txt", "unused.png"] {
            try Data("private".utf8).write(to: directory.appendingPathComponent(extra))
        }

        try CollectionArchive.write(manifest: manifest, from: directory, to: archive)
        let zip = try ZipArchive(contentsOf: archive)
        XCTAssertEqual(zip.entries.map(\.path), ["stickerize.json", "manifest.json", second.fileName, first.fileName])
        XCTAssertTrue(zip.entries.allSatisfy { $0.method == 0 })
        #if os(macOS)
        // Verify the stored headers and checksums with an independent ZIP implementation.
        let check = try Process.run(URL(fileURLWithPath: "/usr/bin/unzip"), arguments: ["-tqq", archive.path])
        check.waitUntilExit()
        XCTAssertEqual(check.terminationStatus, 0)
        #endif
        XCTAssertTrue(try CollectionArchive.isCollection(archive))
        XCTAssertEqual(try CollectionArchive.read(from: archive, into: output), manifest)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: output.path).sorted(), [first.fileName, second.fileName].sorted())
        XCTAssertEqual(try Data(contentsOf: output.appendingPathComponent(first.fileName)), png)
        XCTAssertEqual(try Data(contentsOf: output.appendingPathComponent(second.fileName)), gif)
    }

    func testDeflatedLegacyLibraryInFinderWrapper() throws {
        let old = Sticker(name: "猫", createdAt: date, pixelWidth: 300, pixelHeight: 301, byteCount: png.count)
        let json = """
        {"stickers":[{"id":"\(old.id)","name":"猫","createdAt":"2023-11-14T22:13:20Z",
        "pixelWidth":300,"pixelHeight":301,"byteCount":\(png.count)}]}
        """
        try TestZip([
            .directory("Library"), .init("Library/manifest.json", Data(json.utf8)),
            .init("Library/" + old.fileName, png), .init("Library/orphan.png", png),
            .init("__MACOSX/Library/._manifest.json", Data()), .init("Library/.DS_Store", Data())
        ]).data().write(to: archive)
        XCTAssertTrue(try CollectionArchive.isCollection(archive))
        XCTAssertEqual(try CollectionArchive.read(from: archive, into: output), StickerManifest(version: 1, stickers: [old]))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: output.path), [old.fileName])
        XCTAssertEqual(try Data(contentsOf: output.appendingPathComponent(old.fileName)), png)
    }

    func testFlatEmptyLegacyLibrary() throws {
        let empty = StickerManifest(folders: [StickerFolder(name: "Empty")])
        try TestZip([.init("manifest.json", try json(empty), deflate: false)]).data().write(to: archive)
        XCTAssertTrue(try CollectionArchive.isCollection(archive))
        XCTAssertEqual(try CollectionArchive.read(from: archive, into: output), empty)
    }

    func testOrdinaryZipAndUnrelatedManifestAreNotCollections() throws {
        let image = TestZip.Entry("cat.png", png)
        let metadata = TestZip.Entry("manifest.json", Data(#"{"version":1,"icons":[]}"#.utf8))
        let icon = TestZip.Entry("icons/" + sticker.fileName, png)
        for entries in [[image], [image, metadata], [icon, metadata]] {
            try TestZip(entries).data().write(to: archive)
            XCTAssertFalse(try CollectionArchive.isCollection(archive))
            XCTAssertNil(try CollectionArchive.read(from: archive, into: output))
        }
    }

    func testDamagedMarkedCollectionNeverFallsBackToImageImport() throws {
        let metadata = TestZip.Entry("manifest.json", try json(StickerManifest()))
        try reject([marker])
        try reject([.init("stickerize.json", Data(#"{"version":2}"#.utf8)), metadata])
        try reject([.init("stickerize.json", Data("broken".utf8)), metadata])
        try reject([marker, marker, metadata])
        try reject([marker, metadata, metadata])
        try reject([marker, metadata, .init("nested/manifest.json", metadata.data)])
        try reject([marker, .init("manifest.json", Data(repeating: 0x20, count: 16 * 1024 * 1024 + 1))])
        try reject([marker, .init("manifest.json", Data(#"{"version":3,"stickers":[]}"#.utf8))])
        try reject([marker, .init("manifest.json", Data(#"{"version":2,"folders":[]}"#.utf8))])
        try reject([marker, .init("manifest.json", Data(#"{"stickers":[],"folders":[{}]}"#.utf8))])
    }

    func testMissingDamagedOrMislabeledImagesAreRejected() throws {
        let original = sticker
        let metadata = TestZip.Entry("manifest.json", try json(StickerManifest(stickers: [original])))
        let image = TestZip.Entry(original.fileName, png)
        try reject([metadata])
        try reject([metadata, image, image])
        try reject([metadata, .init(original.fileName, png.dropLast())])
        try reject([metadata, .init(original.fileName, Data(repeating: 1, count: png.count))])
        var damaged = image
        damaged.crc = 123
        try reject([metadata, damaged])
        let wrongSize = Sticker(name: "A", pixelWidth: 301, pixelHeight: 300, byteCount: png.count)
        let wrongFormat = Sticker(name: "B", pixelWidth: 300, pixelHeight: 301, byteCount: png.count, format: .gif)
        for bad in [wrongSize, wrongFormat] {
            try reject([.init("manifest.json", json(StickerManifest(stickers: [bad]))), .init(bad.fileName, png)])
        }
    }

    func testInvalidLinksDuplicatesAndCyclesAreRejected() throws {
        let original = sticker
        let folder = StickerFolder(name: "One")
        var broken = original
        broken.folderID = UUID()
        let other = StickerFolder(name: "Two", parentID: folder.id)
        var cyclic = folder
        cyclic.parentID = other.id
        let image = TestZip.Entry(original.fileName, png)
        for bad in [
            StickerManifest(stickers: [original, original]), StickerManifest(stickers: [broken]),
            StickerManifest(folders: [other]), StickerManifest(folders: [folder, folder]),
            StickerManifest(folders: [folder, StickerFolder(name: "ＯＮＥ")]), StickerManifest(folders: [cyclic, other])
        ] {
            try reject([marker, .init("manifest.json", json(bad)), image])
        }
        var valid = original
        valid.folderID = folder.id
        let bytes = try json(StickerManifest(stickers: [valid], folders: [folder]))
        let text = String(decoding: bytes, as: UTF8.self)
        let badLink = text.replacingOccurrences(of: #""folderID":"\#(folder.id)""#, with: #""folderID":false"#)
        XCTAssertNotEqual(text, badLink)
        try reject([.init("manifest.json", Data(badLink.utf8)), image])
    }

    func testExcessiveFolderDepthCountAndPixelDimensionsAreRejected() throws {
        var folders: [StickerFolder] = []
        for _ in 0..<129 { folders.append(StickerFolder(name: "Nested", parentID: folders.last?.id)) }
        try reject([marker, .init("manifest.json", json(StickerManifest(folders: folders)))])
        let stickers = Array(repeating: sticker, count: 10_001)
        try reject([marker, .init("manifest.json", json(StickerManifest(stickers: stickers)))])
        let dimension = StickerSpec.maxPixelDimension + 1
        let large = TestImages.encode(TestImages.halves(width: dimension, height: 300), type: .png)
        let oversize = Sticker(name: "Large", pixelWidth: dimension, pixelHeight: 300, byteCount: large.count)
        try reject([.init("manifest.json", json(StickerManifest(stickers: [oversize]))), .init(oversize.fileName, large)])
    }

    func testUnsafePathsAndSymlinksAreRejectedBeforeExtraction() throws {
        let original = sticker
        let metadata = TestZip.Entry("manifest.json", try json(StickerManifest(stickers: [original])))
        for path in ["../", "/", "C:/", "folder/../", "..\\"] {
            try reject([marker, metadata, .init(path + original.fileName, png)])
        }
        var link = TestZip.Entry(original.fileName, png)
        link.versionMadeBy = 3 << 8
        link.externalAttributes = 0o120777 << 16
        try reject([marker, metadata, link])
    }

    func testFailedExportLeavesNothingBehindAndCannotReplaceAnExistingFile() throws {
        let original = sticker
        let manifest = StickerManifest(stickers: [original])
        let url = directory.appendingPathComponent(original.fileName)
        let target = directory.appendingPathComponent("private.png")
        try png.write(to: target)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)
        XCTAssertThrowsError(try CollectionArchive.write(manifest: manifest, from: directory, to: archive))
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.path))
        try png.write(to: archive)
        XCTAssertThrowsError(try CollectionArchive.write(manifest: StickerManifest(), from: directory, to: archive))
        XCTAssertEqual(try Data(contentsOf: archive), png)
    }
}
