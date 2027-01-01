// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI

@Observable @MainActor
final class ChartState {
    enum Mode: String, CaseIterable {
        case pedigree = "Pedigree", ancestors = "Ancestor fan", descendants = "Descendant fan", both = "Two-way fan"
    }

    var mode = Mode.pedigree
    var zoom = 1.0
    var direction = 0
    var style = 0
    var levels = [Mode.pedigree: 4, .ancestors: 4, .descendants: 4, .both: 3]
    var lower = 3
    var extent = 360
    var outline = false
    var showID = false
    var unknown = false
    var weighted = true

    var pan = CGSize.zero

    func fit() {
        zoom = 1
        pan = .zero
    }
}

struct ChartView: View {
    let tree: Tree
    let focus: String
    @Bindable var chart: ChartState
    let activate: (String) -> Void

    @GestureState private var magnification = 1.0

    private var depth: Int {
        chart.levels[chart.mode] ?? 4
    }

    private var limit: Int {
        switch chart.mode {
        case .pedigree: chart.style == 1 ? 5 : 9
        case .both: 11
        default: 16
        }
    }

    @Environment(\.colorScheme) private var scheme
    @GestureState private var drag = CGSize.zero
    @State private var settings = false

    private var dark: Bool { scheme == .dark }

    var body: some View {
        let plot = makePlot()
        Group {
            if chart.outline || ChartGPU.shared == nil {
                List(plot.nodes.indices, id: \.self) { index in
                    let node = plot.nodes[index]
                    personButton(node)
                        .disabled(node.id.isEmpty)
                        .padding(.leading, CGFloat(node.level) * 16)
                }
            } else if let gpu = ChartGPU.shared {
                GeometryReader { proxy in
                    canvas(plot, gpu: gpu, size: proxy.size)
                }
                .overlay(alignment: .bottom) { zoomTools }
            }
        }
        .toolbar {
            ToolbarItem {
                Picker("Chart", selection: $chart.mode) {
                    ForEach(ChartState.Mode.allCases, id: \.self) { Text($0.rawValue) }
                }.pickerStyle(.menu).labelsHidden().fixedSize()
            }
            ToolbarItem {
                Button("Chart layout", systemImage: "slider.horizontal.3") { settings.toggle() }
                    .popover(isPresented: $settings) { options }
            }
        }
        .onChange(of: chart.style) { chart.levels[.pedigree] = min(chart.levels[.pedigree] ?? 4, chart.style == 1 ? 5 : 9) }
        .onChange(of: chart.mode) { chart.fit() }
        .onChange(of: chart.direction) { chart.fit() }
        .onChange(of: depth) { chart.fit() }
        .onChange(of: chart.lower) { chart.fit() }
        .onChange(of: chart.extent) { chart.fit() }
    }

    private var options: some View {
        Form {
            Section("Chart layout") {
                Stepper(chart.mode == .both ? "Ancestors \(depth)" : "\(depth) generations",
                        value: Binding(get: { depth }, set: { chart.levels[chart.mode] = $0 }),
                        in: (chart.mode == .pedigree || chart.mode == .descendants ? 2 : 1) ... limit)
                if chart.mode == .both {
                    Stepper("Descendants \(chart.lower)", value: $chart.lower, in: 1 ... 11)
                }
                if chart.mode == .pedigree {
                    Picker("Style", selection: $chart.style) {
                        Text("Standard").tag(0)
                        Text("Compact").tag(1)
                        Text("Expanded").tag(2)
                    }
                    Picker("Direction", selection: $chart.direction) {
                        Text("Right").tag(0)
                        Text("Left").tag(1)
                        Text("Down").tag(2)
                        Text("Up").tag(3)
                    }
                    Toggle("Unknown parents", isOn: $chart.unknown)
                } else if chart.mode != .both {
                    Picker("Shape", selection: $chart.extent) {
                        Text("Full circle").tag(360)
                        Text("Half circle").tag(180)
                        Text("Quadrant").tag(90)
                    }
                }
                if chart.mode == .descendants || chart.mode == .both {
                    Toggle("Weight by branch size", isOn: $chart.weighted)
                }
            }
            Section {
                Toggle("Record IDs", isOn: $chart.showID)
                Toggle("Text outline", isOn: $chart.outline)
            }
        }
        .formStyle(.grouped)
        .frame(idealWidth: 350, idealHeight: 400)
        .presentationDetents([.medium, .large])
    }

    private func setZoom(_ value: CGFloat) {
        let next = min(64, max(0.5, value))
        chart.pan = CGSize(width: chart.pan.width * next / chart.zoom, height: chart.pan.height * next / chart.zoom)
        chart.zoom = next
    }

    private var zoomTools: some View {
        HStack(spacing: 12) {
            Button("Zoom out", systemImage: "minus") { setZoom(chart.zoom / 1.3) }.labelStyle(.iconOnly)
            Button("Fit") { chart.fit() }
            Button("Zoom in", systemImage: "plus") { setZoom(chart.zoom * 1.3) }.labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .controlSize(.large)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .glassEffect().padding()
    }

    private func canvas(_ plot: Plot, gpu: ChartGPU, size: CGSize) -> some View {
        let bounds = plot.nodes.reduce(CGRect.null) { $0.union($1.path.boundingRect) }
        let factor = min(64, max(0.5, chart.zoom * magnification))
        let scale = max(0.001, min(1.55, (size.width - 48) / bounds.width,
                                    (size.height - 112) / bounds.height)) * factor
        let x = size.width / 2 - bounds.midX * scale + chart.pan.width * factor / chart.zoom + drag.width
        let y = (size.height - 64) / 2 - bounds.midY * scale + chart.pan.height * factor / chart.zoom + drag.height
        let visible = CGRect(x: -x / scale, y: -y / scale, width: size.width / scale, height: size.height / scale)
        let indices = plot.nodes.indices.filter { plot.nodes[$0].path.boundingRect.intersects(visible) }
        let items = plot.links + indices.map { primitive(plot.nodes[$0]) }
        return MetalChart(gpu: gpu, items: items, camera: .init(Float(x), Float(y), Float(scale), 0), dark: dark) { delta in
            chart.pan.width += delta.width
            chart.pan.height += delta.height
        }
        .frame(width: size.width, height: size.height)
        .overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ForEach(indices, id: \.self) { i in
                    let node = plot.nodes[i]
                    if node.width * scale > 30 && node.labelSpace * scale > 23 {
                        label(node, scale: scale)
                            .position(x: node.center.x * scale + x, y: node.center.y * scale + y)
                    }
                }
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture { point in
            let hit = CGPoint(x: (point.x - x) / scale, y: (point.y - y) / scale)
            if let i = indices.last(where: { plot.nodes[$0].path.contains(hit) }),
               !plot.nodes[i].id.isEmpty { activate(plot.nodes[i].id) }
        }
        .simultaneousGesture(DragGesture().updating($drag) { value, state, _ in
            state = value.translation
        }.onEnded { value in
            chart.pan.width += value.translation.width
            chart.pan.height += value.translation.height
        })
        .simultaneousGesture(MagnifyGesture()
            .updating($magnification) { value, state, _ in state = value.magnification }
            .onEnded { value in setZoom(chart.zoom * value.magnification) })
        .accessibilityRepresentation {
            ForEach(indices, id: \.self) { i in
                let node = plot.nodes[i]
                if !node.id.isEmpty { personButton(node) }
            }
        }
    }

    private func personButton(_ node: Node) -> some View {
        Button(node.title) { activate(node.id) }
            .accessibilityHint(node.id == focus ? "Open relationships" : "Center the chart on this person")
    }

    private func label(_ node: Node, scale: CGFloat) -> some View {
        let person = tree.people[node.id]
        let dates = [person?.birth, person?.death].compactMap { $0 }.filter { !$0.isEmpty }
        let lifespan = dates.count == 1 ? (person?.birth.isEmpty == true ? "† " : "* ") + dates[0]
                                       : dates.joined(separator: " – ")
        let detail = chart.mode == .pedigree && chart.style != 1 && !dates.isEmpty
        let font = min(25, node.font * scale, node.labelSpace * scale / 2.6)
        return VStack(spacing: 2 * scale) {
            HStack(spacing: 3 * scale) {
                Text(node.title)
                    .lineLimit(detail ? 1 : 2).minimumScaleFactor(0.72)
                if node.id == focus { Image(systemName: "chevron.forward").imageScale(.small) }
            }
            .font(.system(size: font, weight: .semibold))
            if detail {
                Text(lifespan)
                    .font(.system(size: font * 0.8)).opacity(0.78)
                    .lineLimit(1).minimumScaleFactor(0.65)
            }
        }
        .foregroundStyle(node.level == 0 ? Color.white : .primary)
        .multilineTextAlignment(.center)
        .frame(width: node.width * scale)
        .rotationEffect(.radians(node.angle))
    }

    private func primitive(_ node: Node) -> ChartPrimitive {
        let tint: SIMD4<Float>
        if node.level == 0 {
            tint = .init(0.09, 0.35, 0.80, 1)
        } else if chart.mode == .pedigree {
            tint = node.id.isEmpty ? .init(0.5,0.5,0.52,0.14) :
                (dark ? .init(0.19,0.21,0.25,1) : .init(1,1,1,1))
        } else {
            let resolved = node.tint.resolve(in: EnvironmentValues())
            tint = .init(resolved.red, resolved.green, resolved.blue, dark ? 0.44 : 0.23)
        }
        return ChartPrimitive(node.path.boundingRect, color: tint, radius: chart.mode == .pedigree ? 12 : 74,
                              border: 0.18, sector: node.sector, polar: node.polar)
    }

    private struct Node {
        let id: String
        let title: String
        let level: Int
        let center: CGPoint
        let width: CGFloat
        let path: Path
        let tint: Color
        var angle = 0.0
        var font = 13.0
        var labelSpace = CGFloat.infinity
        var sector = SIMD4<Float>.zero
        var polar = SIMD4<Float>.zero
    }

    private struct Plot {
        var nodes: [Node] = []
        var links: [ChartPrimitive] = []

        mutating func connect(_ a: CGPoint, _ b: CGPoint) {
            let rect = CGRect(x: min(a.x,b.x) - 1, y: min(a.y,b.y) - 1,
                              width: abs(b.x-a.x) + 2, height: abs(b.y-a.y) + 2)
            links.append(ChartPrimitive(rect, color: .init(0.51,0.58,0.7,0.8), radius: 1))
        }
    }

    private func title(_ id: String) -> String {
        guard let p = tree.people[id] else { return String(localized: "Unknown") }
        return p.name + (chart.showID ? " · " + id : "")
    }

    private func makePlot() -> Plot {
        if chart.mode == .pedigree {
            return pedigree()
        }
        let radius = CGFloat(max(depth, chart.mode == .both ? chart.lower : 0) + 1) * 96
        let center = CGPoint(x: radius, y: radius)
        var plot = Plot()
        plot.nodes.append(Node(id: focus, title: title(focus), level: 0, center: center, width: 120,
                               path: Path(ellipseIn: CGRect(x: radius - 74, y: radius - 74, width: 148, height: 148)), tint: .accentColor))

        var weights: [String: Int] = [:]
        func weight(_ id: String, _ left: Int) -> Int {
            guard chart.weighted, left > 0 else { return 1 }
            let key = "\(left):\(id)"
            if let saved = weights[key] {
                return saved
            }
            let count = tree.people[id]?.children.reduce(0) { min(100_000, $0 + weight($1, left - 1)) } ?? 0
            weights[key] = max(count, 1)
            return max(count, 1)
        }

        func ring(_ id: String, _ up: Bool, _ level: Int, _ maxLevel: Int, _ start: Double, _ span: Double) {
            guard level <= maxLevel, let person = tree.people[id] else { return }
            let ids = up ? person.parents : person.children
            let sizes = ids.map { up ? 1 : weight($0, maxLevel - level) }
            let total = Double(max(up ? 2 : 1, sizes.reduce(0, +)))
            var a = start
            for (child, size) in zip(ids, sizes) {
                let b = a + span * Double(size) / total
                defer { a = b }
                let inner = CGFloat(level) * 96 - 20
                guard (b - a) * inner > 1, tree.people[child] != nil else { continue }
                var path = Path()
                path.addArc(center: center, radius: inner, startAngle: .radians(a), endAngle: .radians(b), clockwise: false)
                path.addArc(center: center, radius: inner + 94, startAngle: .radians(b), endAngle: .radians(a), clockwise: true)
                path.closeSubpath()
                let mid = (a + b) / 2
                let point = CGPoint(x: radius + cos(mid) * (inner + 47), y: radius + sin(mid) * (inner + 47))
                let tint = Color(hue: up ? 0.58 + Double(level % 4) * 0.035 : 0.4 + Double(level % 4) * 0.025, saturation: 0.75, brightness: 0.78)
                plot.nodes.append(Node(id: child, title: title(child), level: level, center: point,
                                       width: 86, path: path, tint: tint,
                                       angle: cos(mid) < 0 ? mid + .pi : mid, font: 11,
                                       labelSpace: (b - a) * inner,
                                       sector: .init(Float(a),Float(b-a),0,0),
                                       polar: .init(Float(radius),Float(radius),Float(inner),Float(inner+94))))
                ring(child, up, level + 1, maxLevel, a, b - a)
            }
        }
        if chart.mode == .both {
            ring(focus, true, 1, depth, -.pi, .pi)
            ring(focus, false, 1, chart.lower, 0, .pi)
        } else {
            let span = Double(chart.extent) * .pi / 180
            ring(focus, chart.mode == .ancestors, 1, depth, -.pi / 2 - span / 2, span)
        }
        return plot
    }

    private func pedigree() -> Plot {
        let vertical = chart.direction >= 2
        let width: CGFloat = [178, 120, 218][chart.style]
        let height: CGFloat = [60, 42, 74][chart.style]
        let step = (vertical ? height : width) + 36
        let breadth = (vertical ? width : height) + 10
        let slots = CGFloat(1 << (depth - 1))
        let across = slots * breadth
        let along = CGFloat(depth) * step
        var plot = Plot()
        func branch(_ id: String, _ level: Int, _ offset: CGFloat, _ previous: CGPoint?) {
            let x = (CGFloat(level) + 0.5) * step
            let axis = chart.direction.isMultiple(of: 2) ? x : along - x
            let p = vertical ? CGPoint(x: offset, y: axis) : CGPoint(x: axis, y: offset)
            if let q = previous {
                let middle = CGPoint(x: (q.x + p.x) / 2, y: (q.y + p.y) / 2)
                let first = vertical ? CGPoint(x: q.x, y: middle.y) : CGPoint(x: middle.x, y: q.y)
                let last = vertical ? CGPoint(x: p.x, y: middle.y) : CGPoint(x: middle.x, y: p.y)
                plot.connect(q, first)
                plot.connect(first, last)
                plot.connect(last, p)
            }
            let box = CGRect(x: p.x - width / 2, y: p.y - height / 2, width: width, height: height)
            plot.nodes.append(Node(id: id, title: title(id), level: level, center: p, width: width - 18,
                                   path: Path(roundedRect: box, cornerRadius: 12), tint: id.isEmpty ? .gray : .teal))
            guard level + 1 < depth, let person = tree.people[id] else { return }
            let ids = person.parents
            let count = max(chart.unknown ? 2 : 0, ids.count)
            let space = across / CGFloat(1 << level)
            for i in 0 ..< count {
                let delta = ((CGFloat(i) + 0.5) / CGFloat(count) - 0.5) * space
                branch(i < ids.count ? ids[i] : "", level + 1, offset + delta, p)
            }
        }
        branch(focus, 0, across / 2, nil)
        return plot
    }
}
