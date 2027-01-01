// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

enum GEDCOMText {
    static func decode(_ data: Data) throws -> String {
        // GEDCOM 5 uses UNICODE for UTF-16. Some writers omit its byte order mark.
        let little = data.starts(with: [0xff, 0xfe]) || data.starts(with: [0x30, 0, 0x20, 0])
        let big = data.starts(with: [0xfe, 0xff]) || data.starts(with: [0, 0x30, 0, 0x20])
        if little || big {
            guard data.count.isMultiple(of: 2),
                  var text = String(data: data, encoding: little ? .utf16LittleEndian : .utf16BigEndian)
            else { throw Tree.ReadError.encoding }
            if text.first == "\u{feff}" { text.removeFirst() }
            if let name = try header(text).charset,
               !["UNICODE", "UTF16", little ? "UTF16LE" : "UTF16BE"].contains(name) {
                throw Tree.ReadError.encoding
            }
            return text
        }

        let bom = data.starts(with: [0xef, 0xbb, 0xbf])
        let bytes = data.dropFirst(bom ? 3 : 0)
        let utf8 = String(validating: bytes, as: UTF8.self)
        // Only inspect the ASCII header tags in this pass. Never return lossy text.
        let info = try header(utf8 ?? String(decoding: bytes, as: UTF8.self))
        switch info.charset ?? "UTF8" {
        case "UTF8":
            guard let utf8 else { throw Tree.ReadError.encoding }
            return utf8
        case "ASCII", "USASCII":
            guard let utf8, bytes.allSatisfy({ $0 < 128 }) else { throw Tree.ReadError.encoding }
            return utf8
        case "ANSI", "WINDOWS1252", "CP1252":
            guard !bom, let text = String(data: bytes, encoding: .windowsCP1252)
            else { throw Tree.ReadError.encoding }
            return text
        case "ANSEL" where !bom:
            return try ansel(bytes, legacyPAF: info.legacyPAF)
        default:
            throw Tree.ReadError.encoding
        }
    }

    private static func header(_ text: String) throws -> (charset: String?, legacyPAF: Bool) {
        var charset: String?
        var legacyPAF = false
        var rest = text[...]
        while !rest.isEmpty {
            let line = rest.prefix { !$0.isNewline }
            rest = rest[line.endIndex...].dropFirst()
            let fields = line.split(maxSplits: 2, whereSeparator: \.isWhitespace)
            guard fields.count >= 2 else { continue }
            if fields[0] == "0", fields[1] != "HEAD" { break }
            guard fields[0] == "1" else { continue }
            if fields[1] == "CHAR" {
                guard fields.count == 3, charset == nil else { throw Tree.ReadError.encoding }
                charset = fields[2].trimmingCharacters(in: .whitespaces).uppercased()
                    .replacingOccurrences(of: "-", with: "")
            } else if fields[1] == "SOUR", fields.count == 3 {
                legacyPAF = fields[2].trimmingCharacters(in: .whitespaces) == "PAF 2.31"
            }
        }
        return (charset, legacyPAF)
    }

    // Single-byte and combining tables from AnselReader in gramps/plugins/lib/libgedcom.py.
    private static let letters: [UInt8: Unicode.Scalar] = [
        0x8d: "\u{200d}", 0x8e: "\u{200c}",
        0xa1: "Ł", 0xa2: "Ø", 0xa3: "Đ", 0xa4: "Þ", 0xa5: "Æ", 0xa6: "Œ", 0xa7: "ʹ",
        0xa8: "·", 0xa9: "♭", 0xaa: "®", 0xab: "±", 0xac: "Ơ", 0xad: "Ư", 0xae: "ʼ",
        0xb0: "ʻ", 0xb1: "ł", 0xb2: "ø", 0xb3: "đ", 0xb4: "þ", 0xb5: "æ", 0xb6: "œ",
        0xb7: "ʺ", 0xb8: "ı", 0xb9: "£", 0xba: "ð", 0xbc: "ơ", 0xbd: "ư", 0xbe: "□",
        0xbf: "■", 0xc0: "°", 0xc1: "ℓ", 0xc2: "℗", 0xc3: "©", 0xc4: "♯", 0xc5: "¿",
        0xc6: "¡", 0xc7: "ß", 0xc8: "€", 0xcd: "e", 0xce: "o", 0xcf: "ß"
    ]
    private static let marks: [UInt8: Unicode.Scalar] = [
        0xe0: "\u{309}", 0xe1: "\u{300}", 0xe2: "\u{301}", 0xe3: "\u{302}",
        0xe4: "\u{303}", 0xe5: "\u{304}", 0xe6: "\u{306}", 0xe7: "\u{307}",
        0xe8: "\u{308}", 0xe9: "\u{30c}", 0xea: "\u{30a}", 0xeb: "\u{fe20}",
        0xec: "\u{fe21}", 0xed: "\u{315}", 0xee: "\u{30b}", 0xef: "\u{310}",
        0xf0: "\u{327}", 0xf1: "\u{328}", 0xf2: "\u{323}", 0xf3: "\u{324}",
        0xf4: "\u{325}", 0xf5: "\u{333}", 0xf6: "\u{332}", 0xf7: "\u{326}",
        0xf8: "\u{31c}", 0xf9: "\u{32e}", 0xfa: "\u{fe22}", 0xfb: "\u{fe23}",
        0xfc: "\u{338}", 0xfe: "\u{313}"
    ]

    private static func ansel(_ bytes: Data, legacyPAF: Bool) throws -> String {
        var result = String.UnicodeScalarView()
        result.reserveCapacity(bytes.count)
        var pending: [Unicode.Scalar] = []
        for index in bytes.indices {
            let byte = bytes[index]
            if let mark = marks[byte] {
                guard pending.count < 8 else { throw Tree.ReadError.encoding }
                pending.append(mark)
                continue
            }
            let base: Unicode.Scalar
            switch byte {
            case 0..<128:
                guard pending.isEmpty || byte >= 32 else { throw Tree.ReadError.encoding }
                base = Unicode.Scalar(byte)
            // Mixed punctuation and currency bytes found in PAF 2.31 exports.
            case 0x92 where legacyPAF: base = "’"
            case 0x93 where legacyPAF: base = "“"
            case 0xbc where legacyPAF:
                let next = bytes[(index + 1)...].first { $0 != 32 && $0 != 9 }
                base = (48...57).contains(next ?? 0) ? "£" : "ơ"
            default:
                guard let letter = letters[byte] else { throw Tree.ReadError.encoding }
                base = letter
            }
            result.append(base)
            if !pending.isEmpty {
                // ANSEL puts accents before their base, outermost accent first.
                result.append(contentsOf: pending.reversed())
                pending.removeAll(keepingCapacity: true)
            }
        }
        guard pending.isEmpty else { throw Tree.ReadError.encoding }
        return String(result).precomposedStringWithCanonicalMapping
    }
}
