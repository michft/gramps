// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI

struct Records: View {
    let tree: Tree
    @Bindable var model: Library
    let query: String
    @AppStorage("GroupBySurname") private var grouped = false
    @State private var order = [KeyPathComparator(\Person.name)]

    var body: some View {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        switch model.page {
        case .families:
            let families = tree.families.filter {
                terms.isEmpty || matches(terms, $0.id, names($0.parents + $0.children), $0.marriage, $0.place)
            }
            List(families) { family in
                DisclosureGroup(isExpanded: expansion(.families, family.id)) {
                    FamilyLinks(tree: tree, family: family, select: visit)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(family.parents.isEmpty ? String(localized: "Unknown parents") : names(family.parents))
                            .font(.headline)
                        Text(summary(family.id, family.marriage, family.place))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 5)
                }
            }
            .overlay {
                if families.isEmpty {
                    if terms.isEmpty {
                        ContentUnavailableView("No family records", systemImage: "house")
                    } else {
                        ContentUnavailableView.search(text: query)
                    }
                }
            }
        case .events:
            let events = tree.events.filter {
                terms.isEmpty || matches(terms, $0.kind, $0.date, $0.place, names($0.participants))
            }
            List(events) { event in
                DisclosureGroup(isExpanded: expansion(.events, event.id)) {
                    ForEach(event.participants, id: \.self) { id in
                        if let person = tree.people[id] {
                            RelativeLink(person: person, select: visit)
                        }
                    }
                } label: {
                    EventRow(event: event, participants: names(event.participants))
                }
            }
            .overlay {
                if events.isEmpty {
                    if terms.isEmpty {
                        ContentUnavailableView("No events", systemImage: "calendar")
                    } else {
                        ContentUnavailableView.search(text: query)
                    }
                }
            }
        default:
            let people = tree.people.values.filter {
                terms.isEmpty || matches(terms, $0.name, $0.surname, $0.id, $0.birth, $0.death)
            }.sorted(using: order)
            peopleView(people)
                .contextMenu(forSelectionType: String.self) { ids in
                    if let id = ids.first {
                        Button("Show Relationships", systemImage: "person.2") { visit(id) }
                        Button("Show Chart", systemImage: "point.3.connected.trianglepath.dotted") {
                            model.select(id)
                            model.page = .charts
                        }
                    }
                } primaryAction: { ids in
                    if let id = ids.first { visit(id) }
                }
                .overlay { if people.isEmpty { ContentUnavailableView.search(text: query) } }
                .toolbar {
                    Picker("View", selection: $grouped) {
                        Label("List", systemImage: "list.bullet").tag(false)
                        Label("By surname", systemImage: "list.triangle").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelStyle(.iconOnly)
                }
                .safeAreaInset(edge: .bottom) {
                    Text("\(people.count) of \(tree.people.count) people")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .glassEffect().padding(.bottom, 8)
                }
        }
    }

    private func expansion(_ page: SectionID, _ id: String) -> Binding<Bool> {
        Binding(get: { model.expandedRows[page]?.contains(id) == true }, set: { show in
            if show { model.expandedRows[page, default: []].insert(id) }
            else { model.expandedRows[page]?.remove(id) }
        })
    }

    @ViewBuilder private func peopleView(_ people: [Person]) -> some View {
        if grouped {
            let groups = Dictionary(grouping: people, by: \.surname)
            List(selection: $model.inspection) {
                ForEach(groups.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }, id: \.self) { surname in
                    let expanded = expansion(.people, surname)
                    DisclosureGroup(isExpanded: expanded) {
                        ForEach(groups[surname] ?? []) { person in
                            personRow(person).tag(person.id)
                        }
                    } label: {
                        let title = surname.isEmpty ? String(localized: "Unknown surname") : surname
                        #if os(iOS)
                        Button {
                            expanded.wrappedValue.toggle()
                        } label: {
                            Text(title).frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .badge(groups[surname]?.count ?? 0)
                        #else
                        Text(title).badge(groups[surname]?.count ?? 0)
                        #endif
                    }
                }
            }
        } else {
            #if os(macOS)
            Table(people, selection: $model.inspection, sortOrder: $order) {
                TableColumn("Name", value: \.name) { person in
                    Label {
                        Text(person.name).fontWeight(.medium)
                    } icon: {
                        Image(systemName: model.focus == person.id ? "scope" : "person.crop.circle")
                            .foregroundStyle(model.focus == person.id ? Color.accentColor : Color.secondary)
                    }
                }.width(min: 132, ideal: 235)
                TableColumn("ID", value: \.id).width(min: 50, ideal: 72, max: 115)
                TableColumn("Born", value: \.birth)
                TableColumn("Died", value: \.death)
            }
            .alternatingRowBackgrounds(.enabled)
            #else
            List(people, selection: $model.inspection) { person in
                personRow(person).tag(person.id)
            }
            .listStyle(.plain)
            #endif
        }
    }

    private func personRow(_ person: Person) -> some View {
        HStack(spacing: 10) {
            Monogram(person: person, size: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(person.name).font(.headline)
                LifeDates(person: person)
            }
            Spacer()
            Text(person.id).monospacedDigit().font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }

    private func visit(_ id: String) {
        model.select(id)
        model.page = .relationships
    }

    private func matches(_ terms: [String], _ fields: String...) -> Bool {
        terms.allSatisfy { term in fields.contains { $0.localizedStandardContains(term) } }
    }

    private func names(_ ids: [String]) -> String {
        ids.compactMap { tree.people[$0]?.name }.joined(separator: ", ")
    }
}

private func summary(_ values: String...) -> String {
    values.filter { !$0.isEmpty }.joined(separator: " · ")
}

private struct Monogram: View {
    let person: Person
    let size: CGFloat

    var body: some View {
        let first = person.name.prefix(1)
        let last = person.surname == person.name ? "" : String(person.surname.prefix(1))
        Text((String(first) + last).uppercased())
            .font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
            .foregroundStyle(.tint)
            .frame(width: size, height: size)
            .background(.tint.opacity(0.13), in: Circle())
            .accessibilityHidden(true)
    }
}

private struct LifeDates: View {
    let person: Person

    var body: some View {
        Group {
            if !person.birth.isEmpty && !person.death.isEmpty {
                Text("\(person.birth) – \(person.death)")
            } else if !person.birth.isEmpty {
                Text("Born \(person.birth)")
            } else if !person.death.isEmpty {
                Text("Died \(person.death)")
            }
        }
        .font(.subheadline).foregroundStyle(.secondary)
    }
}

private struct EventRow: View {
    let event: Event
    var participants = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(event.kind).fontWeight(.medium)
                    Spacer(minLength: 8)
                    Text(event.date).monospacedDigit()
                }
                VStack(alignment: .leading) {
                    Text(event.kind).fontWeight(.medium)
                    Text(event.date)
                }
            }
            if !participants.isEmpty { Text(participants) }
            if !event.place.isEmpty {
                Label(event.place, systemImage: "mappin.and.ellipse")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct RelativeLink: View {
    let person: Person
    let select: (String) -> Void

    var body: some View {
        Button { select(person.id) } label: {
            HStack(spacing: 10) {
                Monogram(person: person, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(person.name).fontWeight(.medium).foregroundStyle(.primary)
                    LifeDates(person: person)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.tertiary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct FamilyLinks: View {
    let tree: Tree
    let family: Family
    var relativeTo: String?
    let select: (String) -> Void

    var body: some View {
        let isParent = relativeTo.map(family.parents.contains) ?? false
        let isChild = relativeTo.map(family.children.contains) ?? false
        links(isParent ? "Partners" : "Parents", family.parents)
        links(isChild ? "Siblings" : "Children", family.children)
    }

    @ViewBuilder private func links(_ label: LocalizedStringKey, _ ids: [String]) -> some View {
        let relatives = ids.filter { $0 != relativeTo }
        if !relatives.isEmpty {
            Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(relatives, id: \.self) { id in
                if let person = tree.people[id] {
                    RelativeLink(person: person, select: select)
                }
            }
        }
    }
}

struct Profile: View {
    let tree: Tree
    let person: Person
    let model: Library
    var full = false

    var body: some View {
        let families = tree.families.filter { $0.parents.contains(person.id) || $0.children.contains(person.id) }
        let events = tree.events.filter { $0.participants.contains(person.id) }
        Form {
            Section {
                VStack(spacing: 8) {
                    Monogram(person: person, size: full ? 76 : 56)
                    Text(person.name).font(full ? .largeTitle.bold() : .title2.bold())
                    LifeDates(person: person)
                    Text(person.id).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    HStack {
                        Button("Chart", systemImage: "point.3.connected.trianglepath.dotted") {
                            model.select(person.id)
                            model.page = .charts
                        }
                        .buttonStyle(.glassProminent)
                        if !full {
                            Button("Focus", systemImage: "scope") { model.select(person.id) }
                                .buttonStyle(.glass)
                                .disabled(model.focus == person.id)
                        }
                    }
                    .padding(.top, 4)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
            .listRowBackground(Color.clear)

            ForEach(families) { family in
                Section {
                    let marriage = summary(family.marriage, family.place)
                    if !marriage.isEmpty {
                        Label(marriage, systemImage: "heart").accessibilityLabel("Marriage, \(marriage)")
                    }
                    FamilyLinks(tree: tree, family: family, relativeTo: person.id) { id in
                        if full { model.select(id) } else { model.inspection = id }
                    }
                } header: { Text("Family · \(family.id)") }
            }

            if families.isEmpty {
                Section { Label("No linked families", systemImage: "person.2").foregroundStyle(.secondary) }
            }
            if !events.isEmpty {
                Section("Events") {
                    ForEach(events) { event in EventRow(event: event) }
                }
            }
        }
        .formStyle(.grouped)
        .textSelection(.enabled)
        .id(person.id)
    }
}
