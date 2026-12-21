import SwiftUI

@MainActor
struct StorageView: View {
    @EnvironmentObject private var m: DeckModel
    @StateObject private var store: StorageController
    @State private var settings = false
    @State private var pending: StorageSelection?
    @State private var purge = false
    @State private var deleting: StorageTrash?
    let host: HostConfig

    init(host: HostConfig) {
        self.host = host
        _store = StateObject(wrappedValue: StorageController(target: host.target))
    }

    var body: some View {
        VStack(spacing: 0) {
            if let job = store.job, store.running {
                HStack {
                    VStack(alignment: .leading) {
                        Text(job.status).lineLimit(1).truncationMode(.middle)
                        ProgressView(value: job.progress)
                    }
                    Button("Cancel") { Task { await store.start(StorageRequest(op: "cancel")) } }
                        .disabled(store.busy)
                }
                .padding()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let info = store.info { header(info) }
                    if let error = store.error {
                        HStack {
                            Text(error).foregroundStyle(.red)
                            Button("Retry") { Task { await store.refresh() } }
                        }
                    }
                    if let job = store.outcome { outcome(job) }
                    if let message = store.restored { Text(message) }
                    if store.info == nil && store.busy { ProgressView("Loading storage…") }
                    switch store.page {
                    case .overview:
                        if let scan = store.scan { overview(scan) }
                    case .trash: trash
                    case .history: history
                    }
                }
                .padding(16)
            }
            if store.page == .overview, store.scan != nil { footer }
        }
        .task(id: m.storageRefresh) { await store.refresh() }
        .task(id: store.running) { await store.poll() }
        .sheet(item: $pending) { selection in
            StorageReview(host: host.name, items: selection.items, days: store.info?.trash_days ?? 7) { accepted in
                let request = StorageRequest(op: "clean", ids: selection.items.map(\.id), caution_ok: accepted)
                Task { await store.start(request) }
            }
        }
        .sheet(isPresented: $settings) {
            StoragePreferences(settings: host.storage ?? StorageSettings(), defaults: store.info?.defaults ?? StorageSettings()) { value in
                if let i = m.hosts.firstIndex(where: { $0.id == host.id }) {
                    m.hosts[i].storage = value
                    m.save()
                }
            }
        }
        .confirmationDialog(deleting.map { "Delete \($0.display)?" } ?? "Empty Hostdeck’s trash?",
                            isPresented: $purge, titleVisibility: .visible) {
            Button("Delete now", role: .destructive) {
                let ids = deleting.map { [$0.id] }
                Task { await store.start(StorageRequest(op: "purge", ids: ids)) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Permanently delete \(storageSize(deleting?.size ?? store.info?.trash.size ?? 0)) on \(host.name). This cannot be undone.")
        }
    }

    private func header(_ info: StorageInfo) -> some View {
        Card(title: "Storage", icon: "internaldrive") {
            HStack {
                Button("Overview") { Task { await store.show(.overview) } }
                Button("Trash · \(info.trash.count)") { Task { await store.show(.trash) } }
                Button("History") { Task { await store.show(.history) } }
                Spacer()
                Button("Settings") { settings = true }.disabled(store.running)
            }
            .disabled(store.busy)
            ForEach(info.disks, id: \.mount) { disk in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(disk.mount).fontWeight(.semibold)
                        Text("\(disk.device) · \(disk.fs)").foregroundStyle(.secondary)
                        Spacer()
                        Text("\(storageSize(disk.used)) used of \(storageSize(disk.size)) · \(storageSize(disk.free)) free")
                            .monospacedDigit()
                    }
                    ProgressView(value: Double(disk.used), total: Double(max(1, disk.size)))
                }
            }
            HStack {
                if let last = info.last {
                    Text("Last scanned \(storageAge(last.scanned_at)) · took \(Int(last.took.rounded())) s")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Scan folder sizes, build files, caches and models. No file contents leave the host.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Scan") {
                    let request = StorageRequest(op: "scan", settings: host.storage ?? StorageSettings())
                    Task { await store.start(request) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.busy || store.running)
            }
        }
    }

    @ViewBuilder
    private func overview(_ scan: StorageScan) -> some View {
        let sections = scan.sections ?? []
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 10)], spacing: 10) {
            ForEach(sections) { section in
                sectionButton(section)
            }
        }
        if let section = sections.first(where: { $0.id == store.section }) {
            StorageList(store: store, section: section)
        }
        if let nodes = scan.map, !nodes.isEmpty {
            StorageMap(roots: nodes).id(scan.scanned_at)
        }
        if let locked = scan.locked_files, locked.count > 0 {
            Text("\(locked.count) locked files · \(storageSize(locked.size)) counted only")
                .font(.caption).foregroundStyle(.secondary)
        }
        if let hints = scan.hints, !hints.isEmpty {
            Card(title: "Needs sudo", icon: "lock") {
                Text("Run it in a terminal on \(store.info?.host ?? host.name).").foregroundStyle(.secondary)
                ForEach(hints) { hint in
                    Divider()
                    Text("\(hint.title) · \(hint.size.map(storageSize) ?? "Unknown size")").fontWeight(.medium)
                    Text(hint.detail).font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Text(hint.command).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                        Spacer()
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(hint.command, forType: .string)
                        }
                    }
                }
            }
        }
    }

    private func sectionButton(_ section: StorageScan.Section) -> some View {
        let rows = store.rows(section.id)
        let total = rows.reduce(0) { $0 + $1.amount }
        let chosen = rows.filter { store.selected.contains($0.id) }.reduce(0) { $0 + $1.amount }
        let active = store.section == section.id
        return Button { store.section = section.id } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(section.title).font(.callout.weight(.medium))
                Text(storageSize(total)).font(.title2.weight(.semibold)).monospacedDigit()
                Text("\(storageSize(chosen)) selected").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.accentColor.opacity(active ? 0.15 : 0.04), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(active ? Color.accentColor : Color.secondary.opacity(0.25)))
        }
        .buttonStyle(.plain)
    }

    private var footer: some View {
        let items = store.chosen
        let totals = StorageTotals(items)
        return HStack {
            Text("\(items.count) items selected · frees \(storageSize(totals.now)) now · \(storageSize(totals.later)) to trash")
                .monospacedDigit()
            Spacer()
            Button("Review & clean…") {
                pending = StorageSelection(items: items)
            }
            .buttonStyle(.borderedProminent)
            .disabled(items.isEmpty || store.running || store.busy)
        }
        .padding(14)
        .background(.background.secondary)
    }

    private func outcome(_ job: StorageJob) -> some View {
        Card(title: "\(job.op.capitalized) · \(job.state)", icon: "internaldrive") {
            if let error = job.error { Text(error).foregroundStyle(.red) }
            if let result = job.result {
                if let count = result.items { Text("\(count) items found") }
                if let count = result.purged { Text("\(count) trash entries deleted") }
                StorageOutcomes(items: result.outcomes ?? [], freed: result.freed, trashed: result.trashed)
                ForEach(result.missing ?? [], id: \.self) { id in
                    Text("Skipped \(id) · Missing from the last scan").foregroundStyle(.orange)
                }
            }
            Button("Dismiss") { store.outcome = nil }
        }
    }

    private var trash: some View {
        Card(title: "Hostdeck trash", icon: "trash") {
            HStack {
                Text(storageSize(store.info?.trash.size ?? 0))
                Spacer()
                Button("Empty Hostdeck’s trash", role: .destructive) { deleting = nil; purge = true }
                    .disabled(store.trash.isEmpty)
            }
            if store.trash.isEmpty { Text("Trash is empty.").foregroundStyle(.secondary) }
            ForEach(store.trash) { entry in
                let days = max(0, Int(ceil((entry.expires - Date().timeIntervalSince1970) / 86400)))
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(entry.title) · \(storageSize(entry.size))")
                        Text(entry.display).lineLimit(1).truncationMode(.middle).help(entry.display)
                        Text("Frees in \(days) days").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Put back") { Task { await store.restore(entry) } }
                    Button("Delete now", role: .destructive) { deleting = entry; purge = true }
                }
            }
        }
        .disabled(store.running || store.busy)
    }

    private var history: some View {
        Card(title: "History", icon: "clock.arrow.circlepath") {
            if store.history.isEmpty { Text("No history yet.").foregroundStyle(.secondary) }
            ForEach(store.history.indices, id: \.self) { index in
                let entry = store.history[index]
                Divider()
                Text("\(entry.op.capitalized) · \(formatTime(entry.at))").fontWeight(.medium)
                StorageOutcomes(items: entry.items, freed: entry.freed, trashed: entry.trashed)
            }
        }
    }
}

private struct StorageOutcomes: View {
    let items: [StorageOutcome]
    let freed, trashed: Int?

    var body: some View {
        if let freed { Text("Freed \(storageSize(freed)) · \(storageSize(trashed ?? 0)) to trash") }
        ForEach(items.indices, id: \.self) { index in
            let item = items[index]
            let status = item.ok ? item.action?.capitalized ?? "Restored" : "Skipped"
            let details = [status, item.title ?? item.id, item.display, item.size.map(storageSize), item.reason]
            Text(details.compactMap { $0 }.joined(separator: " · "))
                .font(.callout).foregroundStyle(item.ok ? Color.secondary : Color.orange)
        }
    }
}
