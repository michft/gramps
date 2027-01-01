import Foundation

@main
struct TreeTests {
    static func main() throws {
        let sample = try Tree(data: Data(contentsOf: URL(fileURLWithPath: "../../example/gedcom/sample.ged")))
        precondition(sample.people.count == 42 && sample.families.count == 15)
        precondition(sample.people["I0"]?.name == "Anna Hansdotter")
        precondition(sample.events.first?.place.contains("Löderup") == true)
        let source = """
        0 HEAD
        1 CHAR UTF-8
        0 @F@ FAM
        1 HUSB @A@
        1 WIFE @B@
        1 CHIL @C@
        1 CHIL @C@
        1 CHIL @Missing@
        1 MARR
        2 DATE ABT 1900
        0 @A@ INDI
        1 NAME Jane /Doe/
        1 NAME Jane /Other/
        0 @B@ INDI
        0 @C@ INDI
        0 TRLR
        """
        let tree = try Tree(data: Data(("\u{FEFF}" + source.replacingOccurrences(of: "\n", with: "\r\n")).utf8))
        precondition(tree.people["A"]?.surname == "Doe")
        precondition(tree.people["C"]?.parents == ["A", "B"])
        precondition(tree.people["B"]?.children == ["C"])
        precondition(tree.people["A"]?.partners == ["B"])
        precondition(tree.events.first?.participants == ["A", "B"])
        precondition(tree.families.first?.marriage == "ABT 1900")
        for bad in ["", "0 HEAD\n0 TRLR", source.replacingOccurrences(of: "UTF-8", with: "UNSUPPORTED"),
                    source.replacingOccurrences(of: "@C@ INDI", with: "@A@ INDI"), String(source.dropLast(6))]
        {
            precondition((try? Tree(data: Data(bad.utf8))) == nil)
        }
        try GEDCOMTextTests.run()
        try ZEDCOMTests.run()
        try PAF3Tests.run()
        try PAF5Tests.run()
        try GrampsXMLTests.run()
        try checkDocuments(source)
    }

    private static func checkDocuments(_ gedcom: String) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Famille Å #1 100%.GED")
        try Data(gedcom.utf8).write(to: file)
        let fromDisk = try Tree(contentsOf: file)
        precondition(fromDisk.people["C"]?.parents == ["A", "B"])
        let xml = "<database><people><person handle='h' id='I9'><name><first>Eva</first></name></person></people></database>"
        let plain = try Tree(data: Data(xml.utf8))
        precondition(plain.people["I9"]?.name == "Eva")
        // Same XML as above, compressed as a single gzip member.
        let archive = Data(base64Encoded: "H4sIAAAAAAAA/7NJSSxJTEosTrWzKUjNL8gB00XF+XkKGYl5KTmptuoZ6gqZKbbqnpbqdjZ5iblABWmZRcUldq5liTb6EKaNPkRCH6IVzICYpQ83HgBCgBalaQAAAA==")!
        let compressed = try Tree(data: archive)
        precondition(compressed.people["I9"]?.name == "Eva")
        var corrupt = archive
        corrupt[archive.count - 8] ^= 1
        for bad in [archive.dropLast(), corrupt, archive + Data([0]), Data([31, 139])] {
            precondition((try? Tree(data: bad)) == nil)
        }
    }
}
