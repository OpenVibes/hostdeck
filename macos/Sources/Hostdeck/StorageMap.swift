import AppKit
import SwiftUI

private struct StorageTile {
    let node: StorageNode
    let rect: CGRect

    static func layout(_ nodes: [StorageNode], in size: CGSize) -> [StorageTile] {
        // "(other)" always goes last, whatever its size, so the big folders lead.
        let queue = nodes.filter { $0.s > 0 }.sorted {
            ($0.other == true ? 1 : 0, -$0.s) < ($1.other == true ? 1 : 0, -$1.s)
        }
        guard !queue.isEmpty, size.width > 0, size.height > 0 else { return [] }
        let total = queue.reduce(CGFloat.zero) { $0 + CGFloat($1.s) }
        let scale = size.width * size.height / total
        var space = CGRect(origin: .zero, size: size)
        var tiles: [StorageTile] = []
        var start = 0
        while start < queue.count {
            let vertical = space.width >= space.height
            let side = min(space.width, space.height)
            guard side > 0 else { break }
            var area: CGFloat = 0
            var best = CGFloat.infinity
            var end = start
            // Stop the row when adding another block makes its worst aspect ratio worse.
            while end < queue.count {
                let next = area + CGFloat(queue[end].s) * scale
                let depth = next / side
                let largest = CGFloat(queue[start].s) * scale
                let smallest = CGFloat(queue[end].s) * scale
                let ratio = max(largest / (depth * depth), depth * depth / smallest)
                if end > start && ratio > best { break }
                best = ratio
                area = next
                end += 1
            }
            let depth = area / side
            var offset: CGFloat = 0
            for node in queue[start..<end] {
                let span = CGFloat(node.s) * scale / depth
                let rect = vertical
                    ? CGRect(x: space.minX, y: space.minY + offset, width: depth, height: span)
                    : CGRect(x: space.minX + offset, y: space.minY, width: span, height: depth)
                tiles.append(StorageTile(node: node, rect: rect))
                offset += span
            }
            if vertical {
                space.origin.x += depth
                space.size.width -= depth
            } else {
                space.origin.y += depth
                space.size.height -= depth
            }
            start = end
        }
        return tiles
    }
}

/// Muted hues that stay readable with white text in light and dark mode.
private let mapHues: [Double] = [0.53, 0.60, 0.36, 0.77, 0.07, 0.68, 0.94, 0.14]

private func mapColor(_ index: Int) -> Color {
    Color(hue: mapHues[index % mapHues.count], saturation: 0.48, brightness: 0.58)
}

/// Which bytes of a folder the last scan could free: items whose path is the folder or inside it.
struct StorageCleanable {
    private let entries: [(path: String, bytes: Int)]

    init(_ items: [StorageItem]) {
        var list: [(String, Int)] = []
        for item in items where !item.blocked && item.action != "purge" {
            if let path = item.path {
                list.append((path, item.amount))
            } else if let paths = item.paths, !paths.isEmpty {
                let share = item.amount / paths.count
                list += paths.map { ($0, share) }
            }
        }
        entries = list
    }

    func bytes(under folder: String) -> Int {
        let prefix = folder.hasSuffix("/") ? folder : folder + "/"
        return entries.reduce(0) { $0 + ($1.path == folder || $1.path.hasPrefix(prefix) ? $1.bytes : 0) }
    }
}

struct StorageMap: View {
    let roots: [StorageNode]
    let cleanable: StorageCleanable
    let disk: Int?
    let locked: StorageScan.Locked?
    @State private var trail: [StorageNode]
    @State private var hover: String?

    init(roots: [StorageNode], items: [StorageItem], disk: Int?, locked: StorageScan.Locked?) {
        self.roots = roots
        self.cleanable = StorageCleanable(items)
        self.disk = disk
        self.locked = locked
        _trail = State(initialValue: roots.count == 1 && roots.first?.c != nil ? roots : [])
    }

    private var startsAtRoot: Bool { roots.count == 1 && roots.first?.c != nil }
    private var current: [StorageNode] { trail.last?.c ?? roots }
    private var currentSize: Int { trail.last?.s ?? roots.reduce(0) { $0 + $1.s } }

    private func path(of node: StorageNode) -> String {
        if let p = node.p { return p }
        guard let base = trail.first?.p else { return node.n }
        return ([base] + trail.dropFirst().map(\.n) + [node.n]).joined(separator: "/")
    }

    private func display(_ path: String) -> String {
        guard let home = roots.first(where: { $0.n == "~" })?.p, path.hasPrefix(home) else { return path }
        return "~" + path.dropFirst(home.count)
    }

    var body: some View {
        Card(title: "Space map", icon: "square.grid.2x2") {
            breadcrumbs
            GeometryReader { proxy in
                let tiles = StorageTile.layout(current, in: proxy.size)
                ZStack(alignment: .topLeading) {
                    ForEach(tiles.indices, id: \.self) { i in
                        tile(tiles[i], index: i)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            }
            .frame(height: 340)
            .id(trail.map(\.n).joined(separator: "/"))
            .transition(.opacity)
            inspector
        }
    }

    private var breadcrumbs: some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    trail.removeLast()
                    hover = nil
                }
            } label: {
                Image(systemName: "chevron.left")
            }
            .help("Back up one folder")
            .disabled(trail.count <= (startsAtRoot ? 1 : 0))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    if !startsAtRoot {
                        crumb("All folders", last: trail.isEmpty) { trail = [] }
                    }
                    ForEach(trail.indices, id: \.self) { i in
                        if i > 0 || !startsAtRoot {
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        }
                        crumb(trail[i].n, last: i == trail.count - 1) { trail = Array(trail.prefix(i + 1)) }
                    }
                }
            }
            Spacer(minLength: 8)
            Text(summary(currentSize, of: disk, label: "of disk"))
                .font(.callout).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    private func crumb(_ name: String, last: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) {
                action()
                hover = nil
            }
        } label: {
            Label(name == "~" ? "Home" : name, systemImage: name == "~" ? "house" : "folder")
                .labelStyle(.titleAndIcon)
                .font(.callout.weight(last ? .semibold : .regular))
                .foregroundStyle(last ? .primary : .secondary)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(last)
    }

    private var inspector: some View {
        HStack(spacing: 8) {
            if let hover, let node = current.first(where: { tileID($0) == hover }) {
                let full = path(of: node)
                let free = node.other == true ? 0 : cleanable.bytes(under: full)
                Image(systemName: node.other == true ? "ellipsis.rectangle" : (node.c == nil ? "doc" : "folder"))
                    .foregroundStyle(.secondary)
                Text(node.other == true ? "Smaller folders and files" : display(full))
                    .lineLimit(1).truncationMode(.middle)
                Text(summary(node.s, of: currentSize, label: "of this folder"))
                    .foregroundStyle(.secondary).monospacedDigit()
                if free > 0 {
                    Text("\(storageSize(free)) can go").foregroundStyle(.green).monospacedDigit()
                }
            } else if let locked, locked.count > 0 {
                Image(systemName: "lock").foregroundStyle(.secondary)
                Text("Includes \(storageSize(locked.size)) in \(locked.count) files this user can’t remove: counted, not listed.")
                    .foregroundStyle(.secondary)
            } else {
                Image(systemName: "hand.point.up.left").foregroundStyle(.secondary)
                Text("Click a folder to look inside.").foregroundStyle(.secondary)
            }
            Spacer()
        }
        .font(.callout)
        .frame(height: 18)
    }

    private func tileID(_ node: StorageNode) -> String { node.p ?? node.n }

    private func summary(_ bytes: Int, of total: Int?, label: String) -> String {
        guard let total, total > 0 else { return storageSize(bytes) }
        let share = Double(bytes) / Double(total) * 100
        let text = share >= 1 ? "\(Int(share.rounded()))%" : "<1%"
        return "\(storageSize(bytes)) · \(text) \(label)"
    }

    private func tile(_ tile: StorageTile, index: Int) -> some View {
        let node = tile.node
        let rect = tile.rect
        let other = node.other == true
        let opens = !other && !(node.c ?? []).isEmpty
        let id = tileID(node)
        let lit = hover == id
        let tint = other ? Color.gray : mapColor(index)
        let free = other ? 0 : cleanable.bytes(under: path(of: node))
        let width = max(0, rect.width - 4), height = max(0, rect.height - 4)
        return Button {
            guard opens else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                trail.append(node)
                hover = nil
            }
        } label: {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7)
                    .fill(LinearGradient(colors: [tint.opacity(other ? 0.30 : 0.95), tint.opacity(other ? 0.18 : 0.72)],
                                         startPoint: .top, endPoint: .bottom))
                if other { Stripes().stroke(.white.opacity(0.08), lineWidth: 1).clipShape(RoundedRectangle(cornerRadius: 7)) }
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(.white.opacity(lit ? 0.85 : 0.10), lineWidth: lit ? 2 : 1)
                if width > 56 && height > 24 {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            if !other && node.c == nil && width > 90 {
                                Image(systemName: "doc").font(.caption2)
                            }
                            Text(other ? "Other" : node.n).font(.callout.weight(.semibold))
                                .lineLimit(1).truncationMode(.middle)
                        }
                        if height > 44 {
                            Text(storageSize(node.s)).font(.caption).monospacedDigit().opacity(0.85)
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 6)
                }
                if free > 0, width > 110, height > 72 {
                    Label(storageSize(free) + " can go", systemImage: "sparkles")
                        .font(.caption2.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Color.green.opacity(0.55), in: Capsule())
                        .padding(7)
                        .frame(width: width, height: height, alignment: .bottomLeading)
                }
            }
            .frame(width: width, height: height)
            .contentShape(Rectangle())
            .brightness(lit && opens ? 0.06 : 0)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hover = id } else if hover == id { hover = nil }
            if opens { inside ? NSCursor.pointingHand.push() : NSCursor.pop() }
        }
        .contextMenu {
            if !other {
                Button("Copy path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(path(of: node), forType: .string)
                }
            }
        }
        .position(x: rect.midX, y: rect.midY)
    }
}

private struct Stripes: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        var x = -rect.height
        while x < rect.width {
            path.move(to: CGPoint(x: x, y: rect.height))
            path.addLine(to: CGPoint(x: x + rect.height, y: 0))
            x += 9
        }
        return path
    }
}
