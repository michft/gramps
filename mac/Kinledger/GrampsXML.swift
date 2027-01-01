// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

/// Project the records used by the viewer into the same input as its GEDCOM reader.
/// XML references use opaque handles, independent of the IDs displayed in Gramps.
enum GrampsXML {
    private struct InvalidBackup: LocalizedError {
        var errorDescription: String? {
            String(localized: "This Gramps XML backup is incomplete, damaged or unsupported.")
        }
    }

    static func gedcom(_ data: Data) throws -> String {
        // Gramps writes UTF-8 and an external DTD declaration. Never fetch that
        // DTD or accept an internal entity definition, even for a local file.
        guard !data.contains(0), data.range(of: Data("<!ENTITY".utf8)) == nil,
              String(data: data, encoding: .utf8) != nil else { throw InvalidBackup() }
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = reader
        guard parser.parse(), parser.parserError == nil, reader.path.isEmpty,
              !reader.people.isEmpty else { throw InvalidBackup() }
        return try reader.render()
    }

    private final class Record {
        var first = "", surname = "", suffix = ""
        var links: [(tag: String, handle: String, role: String)] = []
        var type = "", date = "", place = ""
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var path: [String] = []
        var people: [String: String] = [:]
        private var families: [String: String] = [:]
        private var records: [(tag: String, id: String, record: Record)] = []
        private var events: [String: Record] = [:]
        private var places: [String: Record] = [:]
        private var handles = Set<String>()
        private var ids = Set<String>()
        private var current: Record?
        private var primaryName = false
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement tag: String, namespaceURI: String?,
                    qualifiedName: String?, attributes a: [String: String]) {
            path.append(tag)
            text = ""
            if path.count == 1 {
                guard tag == "database", a["xmlns"]?.hasPrefix("http://gramps-project.org/xml/") != false
                else { return parser.abortParsing() }
            } else if path.count == 3 {
                guard ["person", "family", "event", "placeobj"].contains(tag) else { return }
                guard let handle = a["handle"], !handle.isEmpty, handles.insert(handle).inserted
                else { return parser.abortParsing() }
                let item = Record()
                current = item
                switch (path[1], tag) {
                case ("people", "person"), ("families", "family"):
                    let id = a["id"] ?? handle
                    guard !id.isEmpty, !id.contains(where: { $0.isWhitespace || $0 == "@" }),
                          ids.insert(id).inserted else { return parser.abortParsing() }
                    if tag == "person" { people[handle] = id } else { families[handle] = id }
                    records.append((tag == "person" ? "INDI" : "FAM", id, item))
                case ("events", "event"): events[handle] = item
                case ("places", "placeobj"): places[handle] = item
                default: parser.abortParsing()
                }
            } else if path.count == 4, let item = current {
                switch (path[2], tag) {
                case ("person", "name"): primaryName = a["alt"] != "1"
                case ("person", "eventref"), ("family", "eventref"),
                     ("family", "father"), ("family", "mother"), ("family", "childref"),
                     ("person", "parentin"), ("person", "childof"):
                    guard let ref = a["hlink"] else { return parser.abortParsing() }
                    item.links.append((tag, ref, a["role"] ?? ""))
                case ("event", "place"):
                    guard let ref = a["hlink"], !ref.isEmpty else { return parser.abortParsing() }
                    item.place = ref
                case ("event", "dateval"), ("event", "datestr"), ("event", "daterange"), ("event", "datespan"):
                    guard let date = Self.date(tag, a) else { return parser.abortParsing() }
                    item.date = date
                case ("placeobj", "pname"):
                    if item.place.isEmpty { item.place = a["value"] ?? "" }
                default: break
                }
            } else if path.count == 5, primaryName, tag == "surname", let prefix = a["prefix"] {
                text = prefix + " "
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if current != nil { text += string }
        }

        func parser(_ parser: XMLParser, foundCDATA data: Data) {
            if current != nil { text += String(decoding: data, as: UTF8.self) }
        }

        func parser(_ parser: XMLParser, didEndElement tag: String, namespaceURI: String?,
                    qualifiedName: String?) {
            defer { path.removeLast() }
            guard let item = current else { return }
            switch path.count {
            case 3: current = nil
            case 4:
                if tag == "name" { primaryName = false }
                if tag == "type", path[2] == "event" { item.type = text }
                if tag == "ptitle", path[2] == "placeobj" { item.place = text }
            case 5 where primaryName:
                switch tag {
                case "first": item.first = text
                case "surname": item.surname += (item.surname.isEmpty ? "" : " ") + text
                case "suffix": item.suffix = text
                default: break
                }
            default: break
            }
        }

        private static func date(_ tag: String, _ a: [String: String]) -> String? {
            let prefix = ["before": "BEF ", "after": "AFT ", "about": "ABT ", "from": "FROM ",
                          "to": "TO ", "estimated": "EST ", "calculated": "CAL "]
            let quality = prefix[a["quality"] ?? ""] ?? ""
            let value: String
            if tag == "datespan" || tag == "daterange" {
                guard let start = a["start"], let end = a["stop"] else { return nil }
                value = tag == "datespan" ? "FROM \(start) TO \(end)" : "BET \(start) AND \(end)"
            } else {
                guard let raw = a["val"] else { return nil }
                value = (prefix[a["type"] ?? ""] ?? "") + raw
            }
            return quality + value + (a["cformat"].map { " (\($0))" } ?? "")
        }

        func render() throws -> String {
            // Flatten line breaks so XML text cannot introduce another GEDCOM record.
            func clean(_ value: String) -> String {
                value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            }
            let kinds = ["Birth": "BIRT", "Death": "DEAT", "Burial": "BURI", "Marriage": "MARR",
                         "Christening": "CHR", "Baptism": "BAPM", "Divorce": "DIV"]
            var result = "0 HEAD\n1 CHAR UTF-8\n"
            for (kind, id, item) in records {
                result += "0 @\(id)@ \(kind)\n"
                if kind == "INDI" {
                    let name = [item.first, item.surname, item.suffix].map {
                        clean($0).replacingOccurrences(of: "/", with: " ")
                    }
                    result += "1 NAME \(name[0]) /\(name[1])/ \(name[2])\n"
                }
                for (tag, handle, role) in item.links {
                    switch tag {
                    case "eventref":
                        guard let event = events[handle] else { throw InvalidBackup() }
                        let primary = ["", "Primary", "Family"].contains(role)
                        if primary, let code = kinds[event.type] {
                            result += "1 \(code)\n"
                        } else {
                            result += "1 EVEN\n2 TYPE " + clean(primary ? event.type : "\(role) – \(event.type)") + "\n"
                        }
                        if !event.date.isEmpty { result += "2 DATE " + clean(event.date) + "\n" }
                        if !event.place.isEmpty {
                            guard let place = places[event.place] else { throw InvalidBackup() }
                            result += "2 PLAC " + clean(place.place) + "\n"
                        }
                    case "parentin", "childof":
                        guard families[handle] != nil else { throw InvalidBackup() }
                    default:
                        guard let person = people[handle] else { throw InvalidBackup() }
                        let link = tag == "father" ? "HUSB" : tag == "mother" ? "WIFE" : "CHIL"
                        result += "1 \(link) @\(person)@\n"
                    }
                    guard result.utf8.count <= 128 * 1024 * 1024 else { throw InvalidBackup() }
                }
            }
            return result + "0 TRLR\n"
        }
    }
}
