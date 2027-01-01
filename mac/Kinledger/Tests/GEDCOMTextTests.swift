// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

enum GEDCOMTextTests {
    static func run() throws {
        func sample(_ charset: String, _ bytes: [UInt8], source: String = "TEST") -> Data {
            Data("0 HEAD\r\n1 SOUR \(source)\r\n1 CHAR \(charset)\r\n0 @I1@ INDI\r\n1 NAME ".utf8)
                + Data(bytes) + Data("\r\n0 TRLR\r\n".utf8)
        }
        let tree = try Tree(data: sample("ANSEL", [0x4a, 0x6f, 0x73, 0xe2, 0x65]))
        precondition(tree.people["I1"]?.name == "José")
        let ansel = try GEDCOMText.decode(sample("ANSEL", [0xa1, 0xe2, 0x6f, 0x20, 0xe2, 0xe3, 0x61, 0xbc]))
        precondition(ansel.contains("Łó ấơ"))
        let mixed = try GEDCOMText.decode(sample("ANSEL", [0x93, 0x92, 0xbc, 32, 49, 0xbc, 65], source: "PAF 2.31"))
        precondition(mixed.contains("“’£ 1ơA"))
        for name in ["ANSI", "Windows-1252", "cp1252"] {
            let text = try GEDCOMText.decode(sample(name, [0x80, 0xe9, 0x92]))
            precondition(text.contains("€é’"))
        }
        let ascii = try GEDCOMText.decode(sample("ASCII", [65]))
        precondition(ascii.contains("1 NAME A"))
        let unicode = "0 HEAD\n1 CHAR UNICODE\n0 @I@ INDI\n1 NAME Åsa /李/\n0 TRLR"
        for encoding in [String.Encoding.utf16LittleEndian, .utf16BigEndian] {
            for prefix in ["", "\u{feff}"] {
                let data = (prefix + unicode).data(using: encoding)!
                let decoded = try GEDCOMText.decode(data)
                precondition(decoded == unicode)
                precondition((try? GEDCOMText.decode(data.dropLast())) == nil)
            }
        }
        let plain = "0 HEAD\n0 @I@ INDI\n1 NAME Renée\n1 CHAR UNKNOWN\n0 TRLR"
        let decoded = try GEDCOMText.decode(Data(("\u{feff}" + plain).utf8))
        precondition(decoded == plain)
        for bad in [
            sample("ANSEL", [0xe2]), sample("ANSEL", [0xff]), sample("ANSEL", [0x93]),
            sample("UTF-8", [0xff]), sample("ASCII", [0x80]), sample("UNKNOWN", [65]),
            sample("UNICODE", [65]), Data("0 HEAD\n1 CHAR UTF-8\n1 CHAR ANSEL\n".utf8),
            Data([0xff, 0xfe, 0, 0xd8]), Data("0 HEAD\n1 CHAR ANSEL\n".utf8) + Data([0xe8])
        ] {
            precondition((try? GEDCOMText.decode(bad)) == nil)
        }
    }
}
