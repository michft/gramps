// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

enum ZEDCOMTests {
    // Fictional examples with ZIP comments. The first uses DEFLATE, CRLF and Windows-1252.
    private static let zed = Data(base64Encoded: """
        UEsDBBQAAAAIAAAAIQCiALSzmQAAAO4AAAAKAAAAZmFtaWx5LlRYVG1OvQ6CMBDem/Qd7g0ANzcOKPQMreRaSJwI
        A4kmGgddfGTfQq+Mut19/zlYg41WBYTjyOBO1jBF7IxAtUUG9IG0yqEcSiDfkBAenZln4+Fwf7whC7fL85xptYMw
        sk9EgkRaEUdhGowGin1eyDP0WCfZtFxXOVJB/Vsg4o6mLdMtr38dX2dbQotOjHYMlUzd5lMvqSKJ3LNWH1BLAQIU
        AxQAAAAIAAAAIQCiALSzmQAAAO4AAAAKAAAAAAAAAAAAAACAAQAAAABmYW1pbHkuVFhUUEsFBgAAAAABAAEAOAAA
        AMEAAAAMAEV4YW1wbGUgdHJlZQ==
        """, options: .ignoreUnknownCharacters)!

    // The stored UTF-8 tree follows a companion XML member.
    private static let uzed = Data(base64Encoded: """
        UEsDBBQAAAAAAAAAIQDihu11BwAAAAcAAAAIAAAAaW5mby54bWw8aW5mby8+UEsDBBQAAAAAAAAAIQAt4TQ1TgAA
        AE4AAAAIAAAAdHJlZS50eHQwIEhFQUQKMSBTT1VSIE1ZSEVSSVRBR0UKMSBDSEFSIFVURi04CjAgQElAIElOREkK
        MSBOQU1FX19FTiDmnY4gL1Rlc3QvCjAgVFJMUgpQSwECFAMUAAAAAAAAACEA4obtdQcAAAAHAAAACAAAAAAAAAAA
        AAAAgAEAAAAAaW5mby54bWxQSwECFAMUAAAAAAAAACEALeE0NU4AAABOAAAACAAAAAAAAAAAAAAAgAEtAAAAdHJl
        ZS50eHRQSwUGAAAAAAIAAgBsAAAAoQAAAAwARXhhbXBsZSB0cmVl
        """, options: .ignoreUnknownCharacters)!

    // A valid GEDCOM from an unrelated source in an ordinary ZIP.
    private static let unrelated = Data(base64Encoded: """
        UEsDBBQAAAAAAAAAIQCP8l8uMQAAADEAAAAJAAAAb3RoZXIudHh0MCBIRUFECjEgU09VUiBPVEhFUgowIEBQQCBJ
        TkRJCjEgTkFNRSBQYXQKMCBUUkxSClBLAQIUAxQAAAAAAAAAIQCP8l8uMQAAADEAAAAJAAAAAAAAAAAAAACAAQAA
        AABvdGhlci50eHRQSwUGAAAAAAEAAQA3AAAAWAAAAAAA
        """, options: .ignoreUnknownCharacters)!

    static func run() throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("Zed")
        try zed.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let tree = try Tree(contentsOf: file)
        precondition(tree.people["P"]?.name == "José Smith")
        precondition(tree.people["P"]?.birth == "1901")
        precondition(tree.people["C"]?.name == "May Smith")
        precondition(tree.people["C"]?.parents == ["P"])
        precondition(tree.events.first?.place == "Vale__EN")
        let original = try Data(contentsOf: file)
        precondition(original == zed)

        let second = try Tree(data: (Data([0]) + uzed).dropFirst())
        precondition(second.people["I"]?.name == "李 Test")

        let directory = zed.range(of: Data([0x50, 0x4b, 1, 2]))!.lowerBound
        var encrypted = zed
        encrypted[6] |= 1
        encrypted[directory + 8] |= 1
        var crc = zed
        crc[14] ^= 1
        crc[directory + 16] ^= 1
        var oversized = zed
        oversized[25] = 9
        oversized[directory + 27] = 9
        var understated = zed
        understated[22] = 1
        understated[directory + 24] = 1
        var badOffset = zed
        badOffset[directory + 45] = 255
        var ambiguous = uzed
        while let range = ambiguous.range(of: Data("info.xml".utf8)) {
            ambiguous.replaceSubrange(range, with: "info.txt".utf8)
        }
        for bad in [encrypted, ambiguous, unrelated] {
            do {
                _ = try Tree(data: bad)
                preconditionFailure("Accepted an unsupported archive")
            } catch Tree.ReadError.zedcom {}
        }
        do {
            _ = try Tree(data: oversized)
            preconditionFailure("Ignored the expansion limit")
        } catch Tree.ReadError.tooLarge {}
        for bad in [crc, understated, badOffset] {
            do {
                _ = try Tree(data: bad)
                preconditionFailure("Accepted a damaged archive")
            } catch Tree.ReadError.archive {}
        }
        for length in ZEDCOM.signature.count..<zed.count {
            precondition((try? Tree(data: zed.prefix(length))) == nil)
        }
    }
}
