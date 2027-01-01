// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

/// Read PAF 5's fixed-size records into the viewer's GEDCOM vocabulary.
/// Database IDs are one-based slot numbers, including unused and deleted slots.
enum PAF5 {
    private enum Failure: LocalizedError {
        case damaged, empty

        var errorDescription: String? {
            switch self {
            case .damaged:
                String(localized: "This PAF 5 file is damaged or uses an unsupported layout. Open a recovered GEDCOM copy instead.")
            case .empty:
                String(localized: "This PAF 5 file contains no people.")
            }
        }
    }

    static func gedcom(_ data: Data) throws -> String {
        try Database(data).read()
    }

    private struct Database {
        // The allocation map occupies the first 8 KiB page after the header.
        static let map = 12_288
        static let pageSize = 8_192
        let bytes: [UInt8]

        init(_ data: Data) throws {
            guard data.starts(with: [0x35, 0x30, 0x30, 0]),
                  data.count >= Self.map + Self.pageSize,
                  data.count <= Self.map + Self.pageSize * Self.pageSize else { throw Failure.damaged }
            bytes = Array(data)
            guard bytes[Self.map] == 11,
                  Self.map + number(14) * Self.pageSize == bytes.count else { throw Failure.damaged }
        }

        // Little-endian fields at constant offsets within a validated header or record.
        func number(_ offset: Int) -> Int {
            Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
                | Int(bytes[offset + 2]) << 16 | Int(bytes[offset + 3]) << 24
        }

        func records(type: UInt8, header: Int, size: Int, marker: Int, active: String) throws -> [Int: Int] {
            var offsets: [Int: Int] = [:]
            var slots = 0, pages = 0, occupied = 0
            for page in 0..<number(14) where bytes[Self.map + page] == type {
                pages += 1
                for index in 0..<(Self.pageSize / size) {
                    slots += 1
                    let offset = Self.map + Self.pageSize * page + size * index
                    let flag = bytes[offset + marker]
                    if flag == 0 { continue }
                    occupied += 1
                    if flag == 0x44 { continue } // deleted
                    guard active.utf8.contains(flag) else { throw Failure.damaged }
                    offsets[slots] = offset
                }
            }
            guard pages == number(header + 4), occupied == number(header) else { throw Failure.damaged }
            return offsets
        }

        func string(_ pointer: Int, kind: UInt8) throws -> String {
            guard pointer != 0 else { return "" }
            let start = pointer + (kind == 1 ? 15 : 13)
            guard pointer >= Self.map, start < bytes.count,
                  bytes[Self.map + (pointer - Self.map) / Self.pageSize] == (kind == 1 ? 9 : 1),
                  bytes[pointer + 12] == kind,
                  let end = bytes[start..<min(start + 512, bytes.count)].firstIndex(of: 0),
                  let text = String(bytes: bytes[start..<end], encoding: .utf8) else { throw Failure.damaged }
            return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }

        func date(_ offset: Int) throws -> String {
            if bytes[offset] == 34 {
                let text = try string(number(offset + 2), kind: 3)
                return text.isEmpty ? "" : "(\(text))"
            }
            let qualifier = Int(bytes[offset + 1])
            let precision = bytes[offset + 3]
            // Preserve supported date precision. Leave unknown encodings undated.
            guard bytes[offset] == 18, qualifier < 4,
                  (bytes[offset + 2] == 1 && [1, 33, 97].contains(precision))
                    || (bytes[offset + 2] == 2 && precision == 97) else { return "" }
            let julianDay = number(offset + 4)
            guard (1_721_426...5_373_484).contains(julianDay) else { throw Failure.damaged }

            // Julian day number to proleptic Gregorian calendar, years 1...9999.
            let a = julianDay + 32044
            let b = (4 * a + 3) / 146097
            let c = a - (146097 * b) / 4
            let d = (4 * c + 3) / 1461
            let e = c - 1461 * d / 4
            let m = (5 * e + 2) / 153
            let year = 100 * b + d - 4800 + m / 10
            let month = m + 3 - 12 * (m / 10)
            let day = e - (153 * m + 2) / 5 + 1
            let months = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
            var result = ["", "ABT ", "AFT ", "BEF "][qualifier]
            if precision == 1 { result += "\(day) " }
            if precision != 97 { result += months[month - 1] + " " }
            return result + String(year)
        }

        func event(_ tag: String, _ offset: Int) throws -> String {
            let when = try date(offset)
            let place = try string(number(offset + 12), kind: 2)
            if when.isEmpty && place.isEmpty { return "" }
            var result = "1 \(tag)\n"
            if !when.isEmpty { result += "2 DATE \(when)\n" }
            if !place.isEmpty { result += "2 PLAC \(place)\n" }
            return result
        }

        func read() throws -> String {
            let people = try records(type: 2, header: 22, size: 221, marker: 202, active: "MFU")
            let families = try records(type: 3, header: 130, size: 106, marker: 97, active: "YN")
            let links = try records(type: 5, header: 230, size: 46, marker: 37, active: "b")
            guard !people.isEmpty else { throw Failure.empty }

            var spouses: [Int: [Int]] = [:], parents: [Int: [Int]] = [:]
            var visited: Set<Int> = []
            var familyText = ""
            for (family, offset) in families.sorted(by: { $0.key < $1.key }) {
                familyText += "0 @F\(family)@ FAM\n"
                let father = number(offset + 4), mother = number(offset + 8)
                guard father == 0 || father != mother else { throw Failure.damaged }
                for (id, tag) in [(father, "HUSB"), (mother, "WIFE")] where id != 0 {
                    guard people[id] != nil else { throw Failure.damaged }
                    spouses[id, default: []].append(family)
                    familyText += "1 \(tag) @I\(id)@\n"
                }
                // Child links are circular lists. Only a return to the head can end a ring.
                let first = number(offset + 12)
                var link = first
                var children: Set<Int> = []
                while link != 0 {
                    guard visited.insert(link).inserted, let record = links[link],
                          number(record) == family else { throw Failure.damaged }
                    let child = number(record + 12)
                    guard people[child] != nil, child != father, child != mother,
                          children.insert(child).inserted else { throw Failure.damaged }
                    parents[child, default: []].append(family)
                    familyText += "1 CHIL @I\(child)@\n"
                    link = number(record + 4)
                    if link == first { break }
                }
                familyText += try event("MARR", offset + 52)
            }
            for (link, record) in links where number(record) != 0 && !visited.contains(link) {
                throw Failure.damaged
            }

            var result = "0 HEAD\n1 SOUR PAF5\n1 CHAR UTF-8\n"
            for (id, offset) in people.sorted(by: { $0.key < $1.key }) {
                let primary = number(offset + 4)
                guard primary == 0 || spouses[id]?.contains(primary) == true else { throw Failure.damaged }
                let link = number(offset + 8)
                if link != 0 {
                    guard let record = links[link], number(record + 12) == id else { throw Failure.damaged }
                }
                let name = try string(number(offset), kind: 1)
                guard name.filter({ $0 == "/" }).count == 2 else { throw Failure.damaged }
                result += "0 @I\(id)@ INDI\n1 NAME \(name)\n1 SEX \(UnicodeScalar(bytes[offset + 202]))\n"
                for (delta, tag) in [(64, "BIRT"), (88, "CHR"), (112, "DEAT"), (136, "BURI")] {
                    result += try event(tag, offset + delta)
                }
                for fid in parents[id] ?? [] { result += "1 FAMC @F\(fid)@\n" }
                for fid in spouses[id] ?? [] { result += "1 FAMS @F\(fid)@\n" }
            }
            return result + familyText + "0 TRLR\n"
        }
    }
}
