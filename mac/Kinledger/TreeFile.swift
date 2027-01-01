// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import zlib

extension Tree {
    /// Keep the original URL (including file provider access) through the coordinated read.
    init(contentsOf url: URL) throws {
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var error: NSError?
        var result: Result<Data, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { local in
            result = Result { try Data(contentsOf: local) }
        }
        if let error { throw error }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        try self.init(data: result.get())
    }

    static func readDocument(_ input: Data) throws -> String {
        // A Data slice can have a non-zero startIndex. Binary readers expect offsets from zero.
        let data = input.startIndex == 0 ? input : Data(input)
        if data.starts(with: [0x35, 0x30, 0x30, 0]) { return try PAF5.gedcom(data) }
        if data.starts(with: [0x50, 0x41, 0x46, 0]) { return try PAF3.gedcom(data) }
        if data.starts(with: ZEDCOM.signature) {
            return try GEDCOMText.decode(ZEDCOM(data: data).treeMember())
        }
        if data.starts(with: [0x1f, 0x8b]) {
            return try GrampsXML.gedcom(decompress(data, windowBits: MAX_WBITS + 16))
        }
        let prefix = data.dropFirst(data.starts(with: [0xef, 0xbb, 0xbf]) ? 3 : 0)
        if prefix.first(where: { ![9, 10, 13, 32].contains($0) }) == 0x3c {
            return try GrampsXML.gedcom(data)
        }
        return try GEDCOMText.decode(data)
    }

    static let expansionLimit = 128 * 1024 * 1024

    /// Require one complete stream. Gzip has a built-in checksum, ZIP checks its own CRC.
    static func decompress(_ input: Data, windowBits: Int32, limit: Int = expansionLimit) throws -> Data {
        var stream = z_stream()
        guard let count = uInt(exactly: input.count),
              inflateInit2_(&stream, windowBits, ZLIB_VERSION,
                            Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw ReadError.archive }
        defer { inflateEnd(&stream) }
        return try input.withUnsafeBytes { raw in
            stream.next_in = UnsafeMutablePointer(mutating: raw.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = count
            var output = Data()
            var chunk = [UInt8](repeating: 0, count: 64 * 1024)
            while true {
                let status = chunk.withUnsafeMutableBufferPointer { buffer in
                    stream.next_out = buffer.baseAddress
                    stream.avail_out = uInt(buffer.count)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let bytes = chunk.count - Int(stream.avail_out)
                guard output.count + bytes <= expansionLimit else { throw ReadError.tooLarge }
                guard output.count + bytes <= limit else { throw ReadError.archive }
                output.append(contentsOf: chunk.prefix(bytes))
                if status == Z_STREAM_END && stream.avail_in == 0 { return output }
                guard status == Z_OK && bytes > 0 else { throw ReadError.archive }
            }
        }
    }
}
