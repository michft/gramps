// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

enum PAF5Tests {
    static func run() throws {
        let map = 12_288
        let people = map + 8192, family = people + 8192, children = family + 8192
        let names = children + 8192, strings = names + 8192
        var data = Data(repeating: 0, count: strings + 8192)

        func set(_ offset: Int, _ value: UInt32) {
            withUnsafeBytes(of: value.littleEndian) {
                data.replaceSubrange(offset..<(offset + 4), with: $0)
            }
        }

        func text(_ offset: Int, _ value: String) {
            data.replaceSubrange(offset..<(offset + value.utf8.count), with: value.utf8)
        }

        text(0, "500")
        set(14, 6)
        data[map..<(map + 6)] = Data([11, 2, 3, 5, 9, 1])
        for header in [22, 130, 230] { set(header + 4, 1) }
        set(22, 3)
        set(130, 1)
        set(230, 1)
        // A deleted slot between parent and child must not renumber the child.
        text(people + 202, "M")
        text(people + 221 + 202, "D")
        let child = people + 442
        text(child + 202, "U")
        for (offset, name) in [(people, "René /Example/"), (child, "Sam /Example/")] {
            let address = names + offset - people
            set(offset, UInt32(address))
            data[address + 12] = 1
            text(address + 15, name)
        }
        set(people + 4, 1)
        set(child + 8, 1)
        text(family + 97, "N")
        set(family + 4, 1)
        set(family + 12, 1)
        set(children, 1)
        set(children + 4, 1)
        set(children + 12, 3)
        text(children + 37, "b")

        set(child + 64, 0x01010012)
        set(child + 68, 2_451_545)
        set(child + 76, UInt32(strings))
        data[strings + 12] = 2
        text(strings + 13, "Montréal")
        set(family + 52, 0x61010112)
        set(family + 56, 2_451_545)
        data[people + 112] = 34
        set(people + 114, UInt32(strings + 128))
        data[strings + 140] = 3
        text(strings + 141, "after winter")

        let tree = try Tree(data: data)
        precondition(tree.people["I3"]?.parents == ["I1"])
        precondition(tree.people["I3"]?.birth == "1 JAN 2000")
        let result = try PAF5.gedcom(data)
        precondition(result.contains("0 @I1@ INDI\n1 NAME René /Example/"))
        precondition(!result.contains("@I2@") && result.contains("0 @I3@ INDI\n1 NAME Sam /Example/"))
        precondition(result.contains("1 BIRT\n2 DATE 1 JAN 2000\n2 PLAC Montréal"))
        precondition(result.contains("1 DEAT\n2 DATE (after winter)"))
        precondition(result.contains("0 @F1@ FAM\n1 HUSB @I1@\n1 CHIL @I3@\n1 MARR\n2 DATE ABT 2000"))
        precondition(result.contains("1 FAMS @F1@") && result.contains("1 FAMC @F1@"))

        let valid = data
        for offset in [0, 14, 22, 134, 230, people, people + 8, child + 68,
                       child + 76, family + 4, children + 4, children + 12] {
            data = valid
            set(offset, UInt32.max)
            precondition((try? PAF5.gedcom(data)) == nil)
        }
        for length in [0, 4, map, valid.count - 1] {
            precondition((try? PAF5.gedcom(valid.prefix(length))) == nil)
        }

        data = Data(repeating: 0, count: people)
        text(0, "500")
        set(14, 1)
        data[map] = 11
        precondition((try? PAF5.gedcom(data)) == nil)
    }
}
