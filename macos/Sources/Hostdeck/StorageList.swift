import SwiftUI

struct StorageList: View {
    @ObservedObject var store: StorageController
    let section: StorageScan.Section

    var body: some View {
        let rows = store.rows(section.id)
        let groups = Dictionary(grouping: rows, by: \.group)
        let names = groups.keys.sorted { (groups[$0]?.first?.amount ?? 0) > (groups[$1]?.first?.amount ?? 0) }
        Card(title: section.title, icon: "folder") {
            HStack {
                Button("Select all safe") {
                    store.selected.formUnion(rows.filter { !$0.blocked && $0.safety == "safe" }.map(\.id))
                }
                Button("Select none") { store.selected.subtract(rows.map(\.id)) }
            }
            if section.id == "docker", let docker = store.scan?.docker {
                Text("\(docker.volumes) volumes · \(storageSize(docker.volumes_size)) · \(docker.note)")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if section.id == "system", let info = store.info, info.trash.count > 0,
               !rows.contains(where: { $0.action == "purge" }) {
                Button("Hostdeck trash · \(storageSize(info.trash.size))") { Task { await store.show(.trash) } }
            }
            if rows.isEmpty { Text("No items found.").foregroundStyle(.secondary) }
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(names, id: \.self) { name in
                    Text(name).font(.subheadline.weight(.semibold)).padding(.top, 6)
                    ForEach(groups[name] ?? []) { item in
                        Divider()
                        StorageRow(item: item, selected: $store.selected)
                    }
                }
            }
        }
    }
}

struct StorageBadge: View {
    let safety: String

    var body: some View {
        let tint: Color = safety == "safe" ? .green : safety == "review" ? .orange : .red
        Text(safety.capitalized).font(.caption.weight(.medium))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .foregroundStyle(tint).background(tint.opacity(0.13), in: Capsule())
    }
}

private struct StorageRow: View {
    let item: StorageItem
    @Binding var selected: Set<String>
    @State private var expanded = false

    private var checked: Binding<Bool> {
        Binding(get: { selected.contains(item.id) && !item.blocked }, set: { value in
            if value && !item.blocked { selected.insert(item.id) }
            else { selected.remove(item.id) }
        })
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Toggle(item.title, isOn: checked).labelsHidden().toggleStyle(.checkbox).disabled(item.blocked)
            Button { expanded.toggle() } label: {
                Image(systemName: expanded ? "chevron.down" : "chevron.right").frame(width: 12)
            }
            .buttonStyle(.plain).help("Show details")
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Text(item.title).font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle).help(item.title)
                    StorageBadge(safety: item.safety)
                    ForEach(item.flags, id: \.self) { flag in
                        Text(flag).font(.caption2).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.13), in: Capsule())
                    }
                }
                if !item.location.isEmpty {
                    Text(item.location).font(.system(.caption, design: .monospaced))
                        .lineLimit(1).truncationMode(.middle).help(item.location).foregroundStyle(.secondary)
                }
                if let who = item.in_use {
                    Text("In use by \(who)").font(.caption).foregroundStyle(.orange)
                }
                if let linked = item.linked, linked > 0 {
                    Text("\(storageSize(item.size)) total · \(storageSize(linked)) shared by hard links. Frees about \(storageSize(item.amount)) alone, more when the other links go.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if expanded { details }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text(storageSize(item.amount)).fontWeight(.medium).monospacedDigit()
                Text("Last used \(storageAge(item.last_used))").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let detail = item.detail { Text(detail) }
            if let note = item.note { Text(note) }
            if let restore = item.restore, !restore.isEmpty { Text("Restore · \(restore)") }
            if let apps = item.used_by, !apps.isEmpty { Text("Used by \(apps.joined(separator: ", "))") }
            if let command = item.command { Text(command).font(.system(.caption, design: .monospaced)) }
            ForEach(item.sample ?? [], id: \.self) { Text($0) }
        }
        .font(.caption).textSelection(.enabled).padding(.vertical, 4)
    }
}
