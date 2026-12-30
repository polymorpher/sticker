import Foundation

/// Writes an ordinary ZIP with stored entries. Sticker PNG/GIF data is already compressed.
/// Only the central directory and the current entry need to be in memory.
struct StoredZipWriter {
    private let file: FileHandle
    private var directory = Data()
    private var count: UInt16 = 0
    private var offset: UInt32 = 0

    static func write(to url: URL, entries: (inout Self) throws -> Void) throws {
        try Data().write(to: url, options: .withoutOverwriting)
        do {
            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }
            var writer = StoredZipWriter(file: file)
            try entries(&writer)
            try writer.finish()
            try file.close()
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    /// Collection exports stay well below the classic ZIP limits. No ZIP64, compression or extra fields.
    mutating func append(_ name: String, data: Data) throws {
        let filename = Data(name.utf8)
        guard count < UInt16.max - 1, let length = UInt16(exactly: filename.count),
              let size = UInt32(exactly: data.count),
              let next = UInt32(exactly: Int(offset) + 30 + filename.count + data.count)
        else { throw ZipError.tooManyEntries }

        var fields = Data()
        fields.word(20)         // version needed
        fields.word(0x0800)     // UTF-8
        fields.word(0)          // stored
        fields.word(0)
        fields.word(0x0021)     // fixed DOS date, 1980-01-01
        fields.dword(CRC32.checksum(data))
        fields.dword(size)
        fields.dword(size)
        fields.word(length)
        fields.word(0)

        var header = Data()
        header.dword(0x0403_4b50)
        header.append(fields)
        header.append(filename)
        try file.write(contentsOf: header)
        try file.write(contentsOf: data)

        directory.dword(0x0201_4b50)
        directory.word(20)      // version made by
        directory.append(fields)
        directory.word(0)       // comment
        directory.word(0)       // disk
        directory.word(0)       // internal attributes
        directory.dword(0)      // external attributes
        directory.dword(offset)
        directory.append(filename)
        count += 1
        offset = next
    }

    private func finish() throws {
        guard let length = UInt32(exactly: directory.count) else { throw ZipError.tooManyEntries }
        try file.write(contentsOf: directory)
        var end = Data()
        end.dword(0x0605_4b50)
        end.word(0)
        end.word(0)
        end.word(count)
        end.word(count)
        end.dword(length)
        end.dword(offset)
        end.word(0)
        try file.write(contentsOf: end)
    }
}

private extension Data {
    mutating func word(_ value: UInt16) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    mutating func dword(_ value: UInt32) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
