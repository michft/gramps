// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import zlib

/// MyHeritage stores one genealogy text file and, in UZED, a companion XML file.
/// Read the ZIP directory in memory. Member names are never used as file paths.
struct ZEDCOM {
    static let signature: [UInt8] = [0x50, 0x4b, 3, 4]
    let data: Data

    // Each caller checks the fixed header length before reading its little-endian fields.
    private func word(_ offset: Int) -> Int {
        Int(data[offset]) | Int(data[offset + 1]) << 8
    }

    private func long(_ offset: Int) -> Int {
        word(offset) | word(offset + 2) << 16
    }

    func treeMember() throws -> Data {
        // The final directory record is 22 bytes plus up to 65535 bytes of ZIP comment.
        guard data.startIndex == 0, data.count >= 22 else { throw Tree.ReadError.archive }
        let offsets = stride(from: data.count - 22, through: max(0, data.count - 22 - 65535), by: -1)
        guard let end = offsets.first(where: {
            long($0) == 0x06054b50 && $0 + 22 + word($0 + 20) == data.count
        }) else { throw Tree.ReadError.archive }
        let count = word(end + 10)
        let directory = long(end + 16)
        guard long(end + 4) == 0, word(end + 8) == count, (1...2).contains(count)
        else { throw Tree.ReadError.zedcom }
        guard directory + long(end + 12) == end else { throw Tree.ReadError.archive }

        var offset = directory
        var treeOffset: Int?
        for _ in 0..<count {
            guard offset + 46 <= end, long(offset) == 0x02014b50, word(offset + 34) == 0
            else { throw Tree.ReadError.archive }
            let start = offset + 46
            let nameEnd = start + word(offset + 28)
            let next = nameEnd + word(offset + 30) + word(offset + 32)
            guard next <= end else { throw Tree.ReadError.archive }
            let name = String(decoding: data[start..<nameEnd], as: UTF8.self).lowercased()
            if name.hasSuffix(".txt") {
                guard treeOffset == nil else { throw Tree.ReadError.zedcom }
                treeOffset = offset
            } else if !name.hasSuffix(".xml") {
                throw Tree.ReadError.zedcom
            }
            offset = next
        }
        guard offset == end, let treeOffset else { throw Tree.ReadError.zedcom }
        return try extract(at: treeOffset, before: directory)
    }

    private func extract(at entry: Int, before directory: Int) throws -> Data {
        let flags = word(entry + 8)
        let method = word(entry + 10)
        let checksum = long(entry + 16)
        let compressed = long(entry + 20)
        let size = long(entry + 24)
        let local = long(entry + 42)
        // Allow DEFLATE options, a trailing data descriptor and UTF-8 file names.
        guard flags & ~0x080e == 0, method == 0 || method == 8 else { throw Tree.ReadError.zedcom }
        guard size <= Tree.expansionLimit else { throw Tree.ReadError.tooLarge }
        guard local + 30 <= directory, long(local) == 0x04034b50,
              word(local + 6) == flags, word(local + 8) == method else { throw Tree.ReadError.archive }
        let nameLength = word(local + 26)
        let start = local + 30 + nameLength + word(local + 28)
        let end = start + compressed
        guard end <= directory, nameLength == word(entry + 28),
              data[(local + 30)..<(local + 30 + nameLength)] == data[(entry + 46)..<(entry + 46 + nameLength)]
        else { throw Tree.ReadError.archive }
        if flags & 8 == 0 {
            guard long(local + 14) == checksum, long(local + 18) == compressed, long(local + 22) == size
            else { throw Tree.ReadError.archive }
        }
        let payload = data[start..<end]
        let bytes = method == 0 ? payload : try Tree.decompress(payload, windowBits: -MAX_WBITS, limit: size)
        guard bytes.count == size else { throw Tree.ReadError.archive }
        let actual = bytes.withUnsafeBytes { raw in
            crc32(0, raw.bindMemory(to: Bytef.self).baseAddress, uInt(size))
        }
        guard actual == checksum else { throw Tree.ReadError.archive }
        return bytes
    }
}
