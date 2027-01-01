import Compression
import Foundation

/// Just enough of the zip format to read files from an extension and put changed ones in.
struct Zip {
    private struct Entry {
        var name: String
        /// How the file is listed at the end of the archive.
        var record: [UInt8]
    }

    /// Everything in front of the list of files.
    private var body: [UInt8]
    private var entries: [Entry] = []

    var names: [String] { entries.map(\.name) }

    init?(_ data: Data) {
        let bytes = [UInt8](data)
        // The end record comes last, with at most a comment of 64 KB after it.
        guard bytes.count >= 22, let end = stride(from: bytes.count - 22, through: max(0, bytes.count - 65557), by: -1)
            .first(where: { bytes[$0] == 0x50 && bytes[$0 + 1] == 0x4b && bytes[$0 + 2] == 5 && bytes[$0 + 3] == 6 }) else { return nil }
        let count = Self.number(bytes, end + 10, 2), start = Self.number(bytes, end + 16, 4)
        guard start <= end else { return nil }
        body = Array(bytes[..<start])
        var at = start
        for _ in 0..<count {
            guard at + 46 <= end, Self.number(bytes, at, 4) == 0x02014b50 else { return nil }
            let nameLength = Self.number(bytes, at + 28, 2)
            let length = 46 + nameLength + Self.number(bytes, at + 30, 2) + Self.number(bytes, at + 32, 2)
            guard at + length <= end else { return nil }
            entries.append(Entry(name: String(decoding: bytes[(at + 46)..<(at + 46 + nameLength)], as: UTF8.self), record: Array(bytes[at..<(at + length)])))
            at += length
        }
    }

    func read(_ name: String) -> Data? {
        guard let record = entries.first(where: { $0.name == name })?.record else { return nil }
        let packed = Self.number(record, 20, 4), size = Self.number(record, 24, 4), at = Self.number(record, 42, 4)
        guard at + 30 <= body.count, Self.number(body, at, 4) == 0x04034b50 else { return nil }
        let start = at + 30 + Self.number(body, at + 26, 2) + Self.number(body, at + 28, 2)
        guard start + packed <= body.count else { return nil }
        let content = Array(body[start..<(start + packed)])
        switch Self.number(record, 10, 2) {
        case 0: return Data(content)
        case 8:
            guard size > 0 else { return Data() }
            var result = [UInt8](repeating: 0, count: size)
            let written = compression_decode_buffer(&result, size, content, content.count, nil, COMPRESSION_ZLIB)
            return written == size ? Data(result) : nil
        default: return nil
        }
    }

    /// Adds a file, or replaces the one with that name.
    mutating func write(_ name: String, _ content: Data) {
        let nameBytes = Array(name.utf8), at = body.count
        // The same in both places where a file is described: version, UTF-8 names, not compressed, 1 January 1980.
        let facts = Self.bytes(20, 2) + Self.bytes(0x800, 2) + Self.bytes(0, 2) + Self.bytes(0, 2) + Self.bytes(0x21, 2)
            + Self.bytes(Self.checksum(content), 4) + Self.bytes(content.count, 4) + Self.bytes(content.count, 4)
            + Self.bytes(nameBytes.count, 2) + Self.bytes(0, 2)
        body += Self.bytes(0x04034b50, 4) + facts + nameBytes + [UInt8](content)
        entries.removeAll { $0.name == name }
        entries.append(Entry(name: name, record: Self.bytes(0x02014b50, 4) + Self.bytes(20, 2) + facts + Self.bytes(0, 2) + Self.bytes(0, 2)
            + Self.bytes(0, 2) + Self.bytes(0, 4) + Self.bytes(at, 4) + nameBytes))
    }

    var data: Data {
        let list = entries.flatMap(\.record)
        return Data(body + list + Self.bytes(0x06054b50, 4) + Self.bytes(0, 4) + Self.bytes(entries.count, 2) + Self.bytes(entries.count, 2)
            + Self.bytes(list.count, 4) + Self.bytes(body.count, 4) + Self.bytes(0, 2))
    }

    private static func number(_ bytes: [UInt8], _ at: Int, _ length: Int) -> Int {
        (0..<length).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) }
    }

    private static func bytes(_ number: Int, _ length: Int) -> [UInt8] { (0..<length).map { UInt8(truncatingIfNeeded: number >> (8 * $0)) } }

    private static let table: [UInt32] = (0..<256).map { start in
        (0..<8).reduce(UInt32(start)) { value, _ in value & 1 == 1 ? 0xedb88320 ^ (value >> 1) : value >> 1 }
    }

    private static func checksum(_ data: Data) -> Int {
        Int(~data.reduce(~UInt32(0)) { table[Int(UInt8(truncatingIfNeeded: $0) ^ $1)] ^ ($0 >> 8) })
    }
}
