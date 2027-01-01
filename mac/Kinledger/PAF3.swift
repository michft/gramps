// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

/// Read the 300/300 layout with 8 KiB pages. The record layout was inferred
/// from a recovered file, so reject inconsistent metadata and links.
enum PAF3 {
    private struct InvalidFile: LocalizedError {
        var errorDescription: String? {
            String(localized: "This PAF 3 file is empty, damaged or uses an unsupported layout.")
        }
    }

    static func gedcom(_ data: Data) throws -> String {
        let pageSize = 8192
        let pageCount = data.count / pageSize
        guard data.starts(with: "PAF\0300\0300\0".utf8), data.count % pageSize == 4096,
              (1...4096).contains(pageCount) else { throw InvalidFile() }
        let bytes = Array(data)
        // Only read fixed fields in the header or a previously checked slot.
        func number(_ offset: Int) -> Int {
            let bits = UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8)
                | (UInt32(bytes[offset + 2]) << 16) | (UInt32(bytes[offset + 3]) << 24)
            return Int(Int32(bitPattern: bits))
        }
        func page(_ index: Int) -> Int { 4096 + index * pageSize }
        func slots(_ type: UInt8, width: Int, header: Int) throws -> [Int] {
            let pages = (0..<pageCount).filter { bytes[4096 + $0] == type }
            let count = number(header)
            let capacity = pageSize / width
            guard pages.count == number(header + 4), count >= 0,
                  count <= pages.count * capacity else { throw InvalidFile() }
            return (0..<count).map { page(pages[$0 / capacity]) + $0 % capacity * width }
        }

        let persons = try slots(2, width: 298, header: 14)
        let families = try slots(3, width: 110, header: 30)
        let links = try slots(5, width: 39, header: 130)
        let people = persons.indices.filter { bytes[persons[$0]] != 68 } // D = deleted
        guard !people.isEmpty else { throw InvalidFile() }

        func field(_ pointer: Int, kind: UInt8) throws -> String? {
            if pointer == 0 || pointer == -1 { return nil }
            guard pointer >= 4096, pointer < bytes.count else { throw InvalidFile() }
            let block = (pointer - 4096) / pageSize
            let start = pointer + 13
            let end = min(page(block + 1), start + 82)
            guard bytes[4096 + block] == 1, start < end, bytes[pointer + 12] == kind,
                  let zero = bytes[start..<end].firstIndex(of: 0),
                  let value = String(bytes: bytes[start..<zero], encoding: .windowsCP1252),
                  value.rangeOfCharacter(from: .controlCharacters) == nil else { throw InvalidFile() }
            return value
        }

        var lines = ["0 HEAD", "1 SOUR PAF3RECOVERY", "1 CHAR UTF-8"]
        func event(_ tag: String, at start: Int) throws {
            let year = (number(start) & 0xffff) >> 3
            let month = Int(bytes[start + 2] >> 3)
            let day = Int(bytes[start + 3] >> 3)
            let place = try [6, 10, 14, 18].compactMap {
                try field(number(start + $0), kind: 2)
            }.joined(separator: ", ")
            guard year != 0 || !place.isEmpty else { return }
            lines.append("1 " + tag)
            if year != 0 {
                let months = ["", "JAN", "FEB", "MAR", "APR", "MAY", "JUN",
                              "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
                let date = DateComponents(year: year, month: max(1, month), day: max(1, day))
                guard month < months.count, day == 0 || month > 0,
                      date.isValidDate(in: Calendar(identifier: .gregorian)) else { throw InvalidFile() }
                let value = [day == 0 ? "" : String(day), months[month], String(year)]
                    .filter { !$0.isEmpty }.joined(separator: " ")
                // A qualifier with unknown meaning must not become an exact date.
                let qualifier = bytes[start + 4]
                lines.append(qualifier == 0 ? "2 DATE " + value
                    : "2 NOTE PAF 3 date with unresolved qualifier \(qualifier): \(value)")
            }
            if !place.isEmpty { lines.append("2 PLAC " + place) }
        }

        func validPerson(_ id: Int) -> Bool {
            id > 0 && id <= persons.count && bytes[persons[id - 1]] != 68
        }
        var spouses: [Int: [Int]] = [:]
        var parents: [Int: Int] = [:]
        var visited = Set<Int>()
        for (index, family) in families.enumerated() {
            let id = index + 1
            guard bytes[family] == 0 else { throw InvalidFile() }
            lines.append("0 @F\(id)@ FAM")
            let father = number(family + 5)
            let mother = number(family + 9)
            guard father != mother || father == 0 else { throw InvalidFile() }
            for (parent, tag) in [(father, "HUSB"), (mother, "WIFE")] where parent != 0 {
                guard validPerson(parent) else { throw InvalidFile() }
                lines.append("1 \(tag) @I\(parent)@")
                spouses[parent, default: []].append(id)
            }
            let first = number(family + 13)
            var row = first
            while row != 0 {
                guard row > 0, row <= links.count, visited.insert(row).inserted else { throw InvalidFile() }
                let slot = links[row - 1]
                let child = number(slot + 13)
                guard bytes[slot] == 98, number(slot + 1) == id, validPerson(child),
                      child != father, child != mother, number(persons[child - 1] + 222) == row
                else { throw InvalidFile() }
                lines.append("1 CHIL @I\(child)@")
                parents[child] = id
                row = number(slot + 5)
                if row == first { break } // circular sibling list
            }
            try event("MARR", at: family + 17)
        }
        for (index, slot) in links.enumerated() where bytes[slot] != 68 {
            let id = number(slot + 13)
            guard bytes[slot] == 98, validPerson(id), number(persons[id - 1] + 222) == index + 1,
                  number(slot + 1) == 0 || visited.contains(index + 1) else { throw InvalidFile() }
        }
        for index in people {
            let id = index + 1
            let person = persons[index]
            let spouse = number(person + 218)
            let row = number(person + 222)
            let sex = bytes[person]
            guard [77, 70, 85].contains(sex),
                  spouse == 0 || spouses[id]?.contains(spouse) == true,
                  row == 0 || (row > 0 && row <= links.count && bytes[links[row - 1]] == 98
                      && number(links[row - 1] + 13) == id) else { throw InvalidFile() }
            let given = try [5, 9, 13].compactMap { try field(number(person + $0), kind: 0) }
                .joined(separator: " ")
            let surname = try field(number(person + 1), kind: 0) ?? ""
            lines.append("0 @I\(id)@ INDI")
            lines.append("1 NAME \(given) /\(surname)/")
            lines.append("1 SEX \(UnicodeScalar(sex))")
            for (j, tag) in ["BIRT", "CHR", "DEAT", "BURI"].enumerated() {
                try event(tag, at: person + 22 + j * 38)
            }
            if let family = parents[id] { lines.append("1 FAMC @F\(family)@") }
            for family in spouses[id] ?? [] { lines.append("1 FAMS @F\(family)@") }
        }
        lines.append("0 TRLR")
        return lines.joined(separator: "\n")
    }
}
