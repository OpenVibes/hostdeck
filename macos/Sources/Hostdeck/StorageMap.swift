import SwiftUI

private struct StorageTile {
    let node: StorageNode
    let rect: CGRect

    static func layout(_ nodes: [StorageNode], in size: CGSize) -> [StorageTile] {
        let queue = nodes.filter { $0.s > 0 }.sorted { $0.s > $1.s }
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

struct StorageMap: View {
    let roots: [StorageNode]
    @State private var trail: [StorageNode]
    private let colors: [Color] = [.teal, .blue, .green, .purple, .orange, .indigo]

    init(roots: [StorageNode]) {
        self.roots = roots
        _trail = State(initialValue: roots.count == 1 && roots.first?.c != nil ? roots : [])
    }

    var body: some View {
        Card(title: "Space map", icon: "square.grid.2x2") {
            ScrollView(.horizontal) {
                HStack {
                    Button("All folders") { trail = [] }
                    ForEach(trail.indices, id: \.self) { i in
                        Text("/").foregroundStyle(.secondary)
                        Button(trail[i].n) { trail = Array(trail.prefix(i + 1)) }
                    }
                    if let current = trail.last { Text(storageSize(current.s)).foregroundStyle(.secondary) }
                }
            }
            GeometryReader { proxy in
                let tiles = StorageTile.layout(trail.last?.c ?? roots, in: proxy.size)
                ZStack(alignment: .topLeading) {
                    ForEach(tiles.indices, id: \.self) { i in
                        tile(tiles[i], index: i)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            }
            .frame(height: 320)
        }
    }

    private func tile(_ tile: StorageTile, index: Int) -> some View {
        let node = tile.node
        let rect = tile.rect
        let other = node.other == true
        let tint: Color = other ? .gray : colors[index % colors.count]
        let path = (trail.map(\.n) + [node.n]).joined(separator: "/")
        return Button {
            if !other, let children = node.c, !children.isEmpty { trail.append(node) }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(tint.opacity(other ? 0.16 : 0.32))
                if rect.width > 52 && rect.height > 21 {
                    VStack(spacing: 2) {
                        Text(node.n).font(.caption.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                        if rect.height > 42 { Text(storageSize(node.s)).font(.caption2).lineLimit(1) }
                    }
                    .padding(.horizontal, 4)
                }
            }
            .frame(width: max(0, rect.width - 3), height: max(0, rect.height - 3))
            .clipped()
        }
        .buttonStyle(.plain)
        .help("\(path) · \(storageSize(node.s))")
        .position(x: rect.midX, y: rect.midY)
    }
}
