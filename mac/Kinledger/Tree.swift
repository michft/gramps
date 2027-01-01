import Foundation

struct Person: Identifiable, Sendable {
    let id, name, surname, birth, death: String
    var parents: [String] = []
    var children: [String] = []
    var partners: [String] = []
}

struct Family: Identifiable, Sendable {
    let id: String
    var parents, children: [String]
    let marriage, place: String
}

struct Event: Identifiable, Sendable {
    let id, kind, date, place: String
    var participants: [String]
}

struct Tree: Sendable {
    let people: [String: Person]
    let families: [Family]
    let events: [Event]

    enum ReadError: LocalizedError {
        case encoding, invalid, duplicate, archive, zedcom, tooLarge
        var errorDescription: String? {
            switch self {
            case .encoding: String(
                    localized: "The file is not readable in its declared encoding. Try a UTF-8 GEDCOM export."
                )
            case .invalid: String(localized: "Choose a GEDCOM, ZEDCOM, PAF or Gramps XML tree containing at least one person.")
            case .archive: String(localized: "The compressed tree is incomplete or damaged.")
            case .zedcom: String(localized: "Choose an unencrypted MyHeritage .zed or .uzed file containing one tree.")
            case .tooLarge: String(localized: "The expanded tree exceeds 128 MiB.")
            case .duplicate: String(localized: "Two records have the same GEDCOM identifier.")
            }
        }
    }

    /// Preserve the source's date text, including ranges and uncertain dates.
    private struct Field {
        let tag, value: String
        var details: [String: String] = [:]
        var date: String {
            details["DATE"] ?? ""
        }

        var place: String {
            details["PLAC"] ?? ""
        }
    }

    init(data: Data) throws {
        let isArchive = data.starts(with: ZEDCOM.signature)
        var myHeritage = false
        var text = try Self.readDocument(data)
        if text.first == "\u{FEFF}" {
            text.removeFirst()
        }
        var people: [String: Person] = [:]
        var families: [Family] = []
        var events: [Event] = []
        var identifiers = Set<String>()
        var record = "", id = ""
        var fields: [Field] = []
        let kinds = ["BIRT": "Birth", "DEAT": "Death", "BURI": "Burial", "MARR": "Marriage",
                     "DIV": "Divorce", "BAPM": "Baptism", "CHR": "Christening", "CENS": "Census",
                     "RESI": "Residence", "IMMI": "Immigration", "EMIG": "Emigration",
                     "ADOP": "Adoption", "OCCU": "Occupation", "CREM": "Cremation",
                     "ENGA": "Engagement", "NATU": "Naturalization", "EVEN": "Event"]

        func finishRecord() throws {
            func first(_ tag: String) -> Field? {
                fields.first { $0.tag == tag }
            }
            guard record == "INDI" || record == "FAM" else { return }
            guard !id.isEmpty else { throw ReadError.invalid }
            guard identifiers.insert(id).inserted else { throw ReadError.duplicate }
            var participants = [id]
            if record == "INDI" {
                let primary = first("NAME")
                let raw = primary?.value ?? ""
                let parts = raw.components(separatedBy: "/")
                let surname = primary?.details["SURN"] ?? (parts.count > 1 ? parts[1] : "")
                let name = raw.isEmpty ? [primary?.details["GIVN"] ?? "", surname].joined(separator: " ")
                    : parts.joined(separator: " ")
                let clean = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                people[id] = Person(id: id, name: clean.isEmpty ? id : clean, surname: surname,
                                    birth: first("BIRT")?.date ?? "", death: first("DEAT")?.date ?? "")
            } else {
                func links(_ tags: Set<String>) -> [String] {
                    var seen = Set<String>()
                    return fields.filter { tags.contains($0.tag) }
                        .map { $0.value.trimmingCharacters(in: CharacterSet(charactersIn: "@")) }
                        .filter { !$0.isEmpty && seen.insert($0).inserted }
                }
                participants = links(["HUSB", "WIFE"])
                families.append(Family(id: id, parents: participants, children: links(["CHIL"]),
                                       marriage: first("MARR")?.date ?? "", place: first("MARR")?.place ?? ""))
            }
            for field in fields {
                guard let kind = kinds[field.tag], field.value != "N" else { continue }
                events.append(Event(
                    id: "\(id):\(events.count)",
                    kind: field.tag == "EVEN" ? field.details["TYPE"] ?? kind : kind,
                    date: field.date,
                    place: field.place,
                    participants: participants
                ))
            }
        }

        for line in text.split(whereSeparator: \.isNewline) {
            let tokens = line.split(maxSplits: 2, whereSeparator: \.isWhitespace)
            guard tokens.count >= 2, let level = Int(tokens[0]) else { throw ReadError.invalid }
            // ZEDCOM localizes field tags. Leave values and record identifiers intact.
            let token = tokens[1]
            let tag = String(isArchive && level > 0 && token.hasSuffix("__EN") ? token.dropLast(4) : token)
            let value = tokens.count == 3 ? tokens[2].trimmingCharacters(in: .whitespaces) : ""
            if level == 0 {
                if isArchive && record == "HEAD" && !myHeritage { throw ReadError.zedcom }
                guard record != "TRLR", !record.isEmpty || tag == "HEAD" else { throw ReadError.invalid }
                try finishRecord()
                fields.removeAll(keepingCapacity: true)
                record = tag.hasPrefix("@") ? value : tag
                id = tag.hasPrefix("@") ? tag.trimmingCharacters(in: CharacterSet(charactersIn: "@")) : ""
            } else if level == 1 {
                if record == "HEAD", tag == "SOUR", value.uppercased() == "MYHERITAGE" {
                    myHeritage = true
                }
                fields.append(Field(tag: tag, value: value))
            } else if level == 2, !fields.isEmpty {
                fields[fields.count - 1].details[tag] = value
            }
        }
        guard record == "TRLR", !people.isEmpty else { throw ReadError.invalid }

        // Resolve forward references only after all individuals have been read.
        for index in families.indices {
            families[index].parents.removeAll { people[$0] == nil }
            families[index].children.removeAll { people[$0] == nil }
            let family = families[index]
            for parent in family.parents {
                for partner in family.parents
                    where partner != parent && people[parent]?.partners.contains(partner) == false
                {
                    people[parent]?.partners.append(partner)
                }
                for child in family.children
                    where child != parent && people[parent]?.children.contains(child) == false
                {
                    people[parent]?.children.append(child)
                    people[child]?.parents.append(parent)
                }
            }
        }
        for index in events.indices {
            events[index].participants.removeAll { people[$0] == nil }
        }
        self.people = people
        self.families = families
        self.events = events
    }
}
