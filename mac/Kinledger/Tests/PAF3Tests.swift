// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

enum PAF3Tests {
    static func run() throws {
        let directory = 4096
        let person = directory + 8192
        let strings = person + 8192
        let family = strings + 8192
        let child = family + 8192
        var data = Data(count: child + 8192)
        func write(_ value: Int, at offset: Int) {
            for index in 0..<4 {
                data[offset + index] = UInt8(truncatingIfNeeded: value >> (8 * index))
            }
        }
        data.replaceSubrange(0..<12, with: "PAF\0300\0300\0".utf8)
        data.replaceSubrange(directory..<(directory + 5), with: [11, 2, 1, 3, 5])
        write(2, at: 14)
        for offset in [18, 30, 34, 130, 134] { write(1, at: offset) }
        data[person] = 77
        data[person + 298] = 70
        write(strings, at: person + 1)
        write(strings + 42, at: person + 5)
        data.replaceSubrange((strings + 13)..<(strings + 16), with: "Doe".utf8)
        data.replaceSubrange((strings + 55)..<(strings + 59), with: [74, 111, 115, 233])
        write(1904 * 8, at: person + 22)
        data[person + 24] = 2 * 8
        data[person + 25] = 29 * 8
        write(strings + 70, at: person + 28)
        data[strings + 82] = 2
        data.replaceSubrange((strings + 83)..<(strings + 87), with: "Troy".utf8)
        write(1, at: person + 218)
        write(1, at: person + 298 + 222)
        write(1, at: family + 5)
        write(1, at: family + 13)
        data[child] = 98
        write(1, at: child + 1)
        write(1, at: child + 5)
        write(2, at: child + 13)
        let tree = try Tree(data: data)
        precondition(tree.people["I2"]?.parents == ["I1"])
        precondition(tree.people["I1"]?.name == "José Doe")
        let text = try PAF3.gedcom(data)
        for line in ["1 NAME José /Doe/", "2 DATE 29 FEB 1904", "2 PLAC Troy", "1 HUSB @I1@",
                     "1 CHIL @I2@", "1 FAMC @F1@", "1 FAMS @F1@"] {
            precondition(text.contains(line))
        }
        var qualified = data
        qualified[person + 26] = 4
        let uncertain = try PAF3.gedcom(qualified)
        precondition(uncertain.contains("2 NOTE") && !uncertain.contains("2 DATE"))
        for bad in [Data(), data.dropLast(), data.prefix(directory)] {
            precondition((try? PAF3.gedcom(bad)) == nil)
        }
        for (offset, value) in [(4, 0), (14, 255), (18, 0), (person, 0), (person + 24, 255),
                                (strings + 12, 2), (strings + 13, 10), (family + 5, 2),
                                (child + 1, 0), (child + 5, 2), (child + 13, 0),
                                (person + 4, 127), (person + 4, 255)] {
            var bad = data
            bad[offset] = UInt8(value)
            precondition((try? PAF3.gedcom(bad)) == nil)
        }
    }
}
