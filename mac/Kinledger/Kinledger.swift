// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI
import UniformTypeIdentifiers

@main
struct KinledgerApp: App {
    @State private var model = Library()

    var body: some Scene {
        #if os(iOS)
        WindowGroup {
            Workspace(model: model)
                .onOpenURL { model.open($0) }
                .fileImporter(isPresented: $model.importing, allowedContentTypes: [.data]) { result in
                    switch result {
                    case .success(let url): model.open(url)
                    case .failure(let error): model.error = error.localizedDescription
                    }
                }
        }
        #else
        Window("Kinledger", id: "library") {
            Workspace(model: model)
                .frame(minWidth: 850, minHeight: 560)
                .onOpenURL { model.open($0) }
                .task { model.restore() }
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1280, height: 830)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Tree…") { model.choose() }.keyboardShortcut("o")
                Button("Close Tree") { model.close() }
                    .disabled(model.tree == nil && !model.loading)
            }
            CommandMenu("Navigate") {
                ForEach(SectionID.allCases) { section in
                    Button(section.title) { model.page = section }
                        .keyboardShortcut(section.key)
                }
                Divider()
                Button("Back") { model.back() }.keyboardShortcut("[")
                    .disabled(model.previous.isEmpty)
                Button("Forward") { model.forward() }.keyboardShortcut("]")
                    .disabled(model.next.isEmpty)
            }
        }
        #endif
    }
}

enum SectionID: Int, CaseIterable, Identifiable {
    case people, relationships, charts, families, events
    var id: Int { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .people: "People"
        case .relationships: "Relationships"
        case .charts: "Charts"
        case .families: "Families"
        case .events: "Events"
        }
    }
    var symbol: String {
        ["person.2", "person.2.wave.2", "point.3.connected.trianglepath.dotted", "house", "calendar"][rawValue]
    }
    var key: KeyEquivalent { KeyEquivalent(Character(String(rawValue + 1))) }
}

@Observable @MainActor
final class Library {
    var tree: Tree? {
        didSet {
            peopleQuery = ""
            familyQuery = ""
            eventQuery = ""
            expandedRows = [:]
            chart = ChartState()
        }
    }
    var title = ""
    var page: SectionID? = .people
    var peopleQuery = ""
    var familyQuery = ""
    var eventQuery = ""
    var expandedRows: [SectionID: Set<String>] = [:]
    var chart = ChartState()
    var focus = "" {
        didSet {
            if oldValue != focus { chart.fit() }
        }
    }
    var inspection: String?
    var previous: [String] = []
    var next: [String] = []
    var error: String?
    var loading = false
    private var generation = 0
    private let lastFile = "LastGEDCOM"

    func restore() {
        guard generation == 0, let url = UserDefaults.standard.url(forKey: lastFile),
              FileManager.default.isReadableFile(atPath: url.path) else { return }
        open(url)
    }

    var importing = false

    func choose() {
        #if os(iOS)
        importing = true
        #else
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["ged", "gedcom", "zed", "uzed", "paf", "gramps"].compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK, let url = panel.url { open(url) }
        #endif
    }

    func close() {
        generation += 1
        loading = false
        tree = nil
        title = ""
        focus = ""
        inspection = nil
        previous = []
        next = []
        UserDefaults.standard.removeObject(forKey: lastFile)
    }

    func open(_ url: URL) {
        guard url.isFileURL else { return }
        generation += 1
        let request = generation
        loading = true
        Task {
            defer { if generation == request { loading = false } }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try Tree(contentsOf: url)
                }.value
                guard generation == request else { return }
                guard let first = result.people.values.max(by: {
                    ($0.parents.count * $0.children.count, $0.id) <
                    ($1.parents.count * $1.children.count, $1.id)
                }) else { throw CocoaError(.fileReadCorruptFile) }
                previous = []
                next = []
                focus = first.id
                inspection = first.id
                title = url.deletingPathExtension().lastPathComponent
                page = .people
                tree = result
                #if os(macOS)
                UserDefaults.standard.set(url, forKey: lastFile)
                #endif
            } catch {
                if generation == request { self.error = error.localizedDescription }
            }
        }
    }

    func select(_ id: String) {
        guard tree?.people[id] != nil else { return }
        if focus != id {
            previous.append(focus)
            next = []
        }
        focus = id
        inspection = id
    }

    func activateChartPerson(_ id: String) {
        if id == focus {
            page = .relationships
        } else {
            select(id)
        }
    }

    func back() {
        guard let id = previous.popLast() else { return }
        next.append(focus)
        focus = id
        inspection = id
    }

    func forward() {
        guard let id = next.popLast() else { return }
        previous.append(focus)
        focus = id
        inspection = id
    }
}

struct Workspace: View {
    @Bindable var model: Library
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var inspector = false
    @State private var query = ""
    #if os(iOS)
    @State private var profileOrigin: SectionID = .people
    #endif

    private var sidebarSelection: Binding<SectionID?> {
        #if os(iOS)
        // While inspecting a person, even the underlying list must be selectable again.
        Binding(get: { inspector ? nil : model.page }, set: { page in
            guard let page else { return }
            inspector = false
            model.page = page
        })
        #else
        $model.page
        #endif
    }

    @ViewBuilder private var sidebar: some View {
        if let tree = model.tree {
            List(selection: sidebarSelection) {
                Section("Library") {
                    destination(.people).badge(tree.people.count)
                    destination(.families).badge(tree.families.count)
                    destination(.events).badge(tree.events.count)
                }
                Section("Explore") {
                    destination(.relationships)
                    destination(.charts)
                }
                if let person = tree.people[model.focus] {
                    Section("Active person") {
                        Button {
                            model.inspection = person.id
                            model.page = .relationships
                        } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(person.name).fontWeight(.medium).lineLimit(2)
                                    Text(person.id).font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: { Image(systemName: "person.crop.circle.fill") }
                        }.buttonStyle(.plain)
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 225, max: 320)
            .safeAreaInset(edge: .bottom) {
                Menu {
                    Button("Open Tree…", systemImage: "folder", action: model.choose)
                    Button("Close Tree", systemImage: "xmark", action: model.close)
                } label: {
                    Label(model.title, systemImage: "tree.fill")
                        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }
                .menuStyle(.button)
                .buttonStyle(.glass)
                .help(model.title)
                .padding()
            }
        }
    }

    private func destination(_ page: SectionID) -> some View {
        #if os(iOS)
        NavigationLink(value: page) {
            Label(page.title, systemImage: page.symbol)
        }
        #else
        Label(page.title, systemImage: page.symbol).tag(page)
        #endif
    }

    private var welcome: some View {
        VStack(spacing: 14) {
            Image(systemName: "tree.fill")
                .font(.system(size: 64, weight: .medium))
                .foregroundStyle(.teal.gradient)
                .accessibilityHidden(true)
            Text("Kinledger").font(.largeTitle.bold())
            Text("Open a GEDCOM, MyHeritage (.zed or .uzed), PAF or Gramps XML file.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            VStack(spacing: 12) {
                Button("Open Tree…", systemImage: "folder", action: model.choose)
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                if let sample = Bundle.main.url(forResource: "Sample", withExtension: "ged") {
                    Button("Explore Sample Tree") { model.open(sample) }
                        .buttonStyle(.glass)
                }
            }.controlSize(.large).padding(.top, 10)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RadialGradient(colors: [.teal.opacity(0.09), .clear],
                           center: .center, startRadius: 0, endRadius: 430).ignoresSafeArea()
        }
    }

    var body: some View {
        Group {
            if let tree = model.tree {
                NavigationSplitView {
                    sidebar
                } detail: {
                    content(tree)
                        .navigationTitle((model.page ?? .people).title)
                        .navigationSubtitle(subtitle)
                        #if os(iOS)
                        .navigationBarTitleDisplayMode(.inline)
                        #endif
                        .toolbar {
                            navigationTools
                            if model.page != .relationships {
                                ToolbarItem(placement: .primaryAction) {
                                    Button("Inspector", systemImage: "sidebar.right") {
                                        inspector.toggle()
                                    }.help("Show or hide the person inspector")
                                }
                            }
                        }
                        .inspector(isPresented: $inspector) {
                            if let person = tree.people[model.inspection ?? model.focus] {
                                Profile(tree: tree, person: person, model: model)
                                    #if os(iOS)
                                    .safeAreaInset(edge: .top, alignment: .trailing) {
                                        Button("Done") { inspector = false }
                                            .buttonStyle(.glass)
                                            .controlSize(.large)
                                            .padding(.horizontal)
                                    }
                                    #endif
                                    .inspectorColumnWidth(min: 270, ideal: 320, max: 420)
                            }
                        }
                }
                .navigationSplitViewStyle(.balanced)
            } else {
                welcome
            }
        }
        .overlay { if model.loading { ProgressView("Reading family tree…").padding(24).glassEffect(in: .rect(cornerRadius: 22)) } }
        .onChange(of: model.page) { previous, current in
            query = ""
            model.inspection = model.focus
            #if os(iOS)
            if current == .relationships { profileOrigin = previous ?? .people }
            inspector = false
            #else
            inspector = sizeClass != .compact && model.page == .people
            #endif
        }
        .onChange(of: model.title) {
            query = ""
            #if os(iOS)
            inspector = false
            #else
            inspector = sizeClass != .compact && model.tree != nil
            #endif
        }
        #if os(macOS)
        .onChange(of: inspector) {
            if !inspector && sizeClass == .compact && model.page == .people {
                model.inspection = nil
            }
        }
        .onChange(of: model.inspection) {
            if model.page == .people && model.inspection != nil { inspector = true }
        }
        #endif
        .alert("Cannot open tree", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: { Text(model.error ?? "") }
    }

    private var subtitle: String {
        if model.page == .charts || model.page == .relationships {
            return model.tree?.people[model.focus]?.name ?? model.title
        }
        return model.title
    }

    @ToolbarContentBuilder private var navigationTools: some ToolbarContent {
        #if os(macOS)
        ToolbarItemGroup(placement: .navigation) {
            Button("Back", systemImage: "chevron.left", action: model.back)
                .disabled(model.previous.isEmpty).help("Previous person")
            Button("Forward", systemImage: "chevron.right", action: model.forward)
                .disabled(model.next.isEmpty).help("Next person")
        }
        #else
        if model.page == .relationships || model.page == .charts {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    model.page = .people
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.backward").accessibilityHidden(true)
                        Text("People")
                    }
                }
                .keyboardShortcut("1")
                .accessibilityHint("Return to the searchable people list")
            }
            if !model.previous.isEmpty || !model.next.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Person history", systemImage: "clock.arrow.circlepath") {
                        Button("Previous person", systemImage: "arrow.backward", action: model.back)
                            .disabled(model.previous.isEmpty)
                        Button("Next person", systemImage: "arrow.forward", action: model.forward)
                            .disabled(model.next.isEmpty)
                    }
                }
            }
            if model.page == .relationships {
                ToolbarItem(placement: .primaryAction) {
                    Button("Done") { model.page = profileOrigin }
                        .buttonStyle(.glassProminent)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityHint("Close the person and return to the previous page")
                }
            }
        }
        #endif
    }

    @ViewBuilder func content(_ tree: Tree) -> some View {
        switch model.page ?? .people {
        case .charts:
            ChartView(tree: tree, focus: model.focus, chart: model.chart, activate: model.activateChartPerson)
        case .relationships:
            if let person = tree.people[model.focus] {
                Profile(tree: tree, person: person, model: model, full: true)
            }
        #if os(iOS)
        case .people:
            Records(tree: tree, model: model, query: model.peopleQuery)
                .searchable(text: $model.peopleQuery, prompt: "Search people")
        case .families:
            Records(tree: tree, model: model, query: model.familyQuery)
                .searchable(text: $model.familyQuery, prompt: "Search families")
        case .events:
            Records(tree: tree, model: model, query: model.eventQuery)
                .searchable(text: $model.eventQuery, prompt: "Search events")
        #else
        default:
            Records(tree: tree, model: model, query: query)
                .searchable(text: $query, prompt: "Search records")
        #endif
        }
    }
}
