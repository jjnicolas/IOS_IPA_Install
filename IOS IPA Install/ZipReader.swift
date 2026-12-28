import Compression
import Foundation

/// Reads single files out of a zip archive, in memory. The archive is untrusted, so
/// every offset is checked and sizes are capped. Zip64 (over 4 GB) isn't supported.
struct ZipReader {
    struct Entry {
        let name: String
        fileprivate let method: Int
        fileprivate let compressedSize: Int
        fileprivate let size: Int
        fileprivate let headerOffset: Int
    }

    let entries: [Entry]
    private let file: FileHandle
    private static let maxDirectorySize = 64 << 20
    private static let maxFileSize = 32 << 20

    init?(url: URL) {
        guard let file = try? FileHandle(forReadingFrom: url),
              let fileSize = try? file.seekToEnd() else { return nil }
        self.file = file

        // The end record is the last 22 bytes, plus a comment of up to 64 KB
        let tailSize = min(Int(fileSize), 22 + 0xFFFF)
        guard tailSize >= 22,
              let tail = Self.read(file, at: Int(fileSize) - tailSize, count: tailSize),
              let end = stride(from: tailSize - 22, through: 0, by: -1).first(where: {
                  tail.integer(at: $0, bytes: 4) == 0x0605_4B50
              }),
              let directorySize = tail.integer(at: end + 12, bytes: 4),
              let directoryOffset = tail.integer(at: end + 16, bytes: 4),
              directorySize <= Self.maxDirectorySize,
              let directory = Self.read(file, at: directoryOffset, count: directorySize)
        else { return nil }

        var entries: [Entry] = []
        var position = 0
        while directory.integer(at: position, bytes: 4) == 0x0201_4B50 {
            guard let method = directory.integer(at: position + 10, bytes: 2),
                  let compressedSize = directory.integer(at: position + 20, bytes: 4),
                  let size = directory.integer(at: position + 24, bytes: 4),
                  let nameLength = directory.integer(at: position + 28, bytes: 2),
                  let extraLength = directory.integer(at: position + 30, bytes: 2),
                  let commentLength = directory.integer(at: position + 32, bytes: 2),
                  let headerOffset = directory.integer(at: position + 42, bytes: 4),
                  position + 46 + nameLength <= directory.count
            else { return nil }

            let nameStart = position + 46
            entries.append(Entry(
                name: String(decoding: directory[nameStart..<nameStart + nameLength], as: UTF8.self),
                method: method,
                compressedSize: compressedSize,
                size: size,
                headerOffset: headerOffset
            ))
            position = nameStart + nameLength + extraLength + commentLength
        }
        self.entries = entries
    }

    func contents(of entry: Entry) -> Data? {
        guard entry.size <= Self.maxFileSize, entry.compressedSize <= Self.maxFileSize,
              let header = Self.read(file, at: entry.headerOffset, count: 30),
              header.integer(at: 0, bytes: 4) == 0x0403_4B50,
              let nameLength = header.integer(at: 26, bytes: 2),
              let extraLength = header.integer(at: 28, bytes: 2),
              let stored = Self.read(
                  file, at: entry.headerOffset + 30 + nameLength + extraLength, count: entry.compressedSize
              )
        else { return nil }

        switch entry.method {
        case 0:
            return Data(stored)
        case 8:
            guard entry.size > 0 else { return Data() }
            var output = [UInt8](repeating: 0, count: entry.size)
            // COMPRESSION_ZLIB is raw deflate, as used by zip. It never writes past entry.size.
            let written = compression_decode_buffer(
                &output, entry.size, stored, stored.count, nil, COMPRESSION_ZLIB
            )
            return written == entry.size ? Data(output) : nil
        default:
            return nil
        }
    }

    private static func read(_ file: FileHandle, at offset: Int, count: Int) -> [UInt8]? {
        guard count > 0 else { return [] }
        guard (try? file.seek(toOffset: UInt64(offset))) != nil,
              let data = try? file.read(upToCount: count), data.count == count else { return nil }
        return [UInt8](data)
    }
}

private extension [UInt8] {
    /// Little-endian unsigned integer, or nil if it would be out of bounds.
    func integer(at offset: Int, bytes: Int) -> Int? {
        guard offset >= 0, offset + bytes <= count else { return nil }
        return (0..<bytes).reduce(0) { $0 | Int(self[offset + $1]) << (8 * $1) }
    }
}
