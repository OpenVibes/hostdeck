import SwiftUI

private struct StorageMessage: Decodable {
    let error: String?
    let state: String?
    let job: StorageJob?
}

private struct StorageEntries<Entry: Decodable>: Decodable {
    let entries: [Entry]
}

@MainActor
final class StorageController: ObservableObject {
    enum Page { case overview, trash, history }

    @Published var info: StorageInfo?
    @Published var scan: StorageScan?
    @Published var job: StorageJob?
    @Published var outcome: StorageJob?
    @Published var page = Page.overview
    @Published var section = "projects"
    @Published var selected = Set<String>()
    @Published var trash: [StorageTrash] = []
    @Published var history: [StorageHistory] = []
    @Published var error: String?
    @Published var restored: String?
    @Published var busy = false
    private var checked: Double?
    private let target: String

    init(target: String) { self.target = target }

    var running: Bool { job?.state == "running" }
    var items: [StorageItem] { scan?.items ?? [] }
    var chosen: [StorageItem] {
        let rows = items.filter { selected.contains($0.id) && !$0.blocked }
        // Purging last would also delete the items just moved to trash.
        return rows.filter { $0.action == "purge" } + rows.filter { $0.action != "purge" }
    }

    func rows(_ id: String) -> [StorageItem] {
        items.filter { $0.section == id }.sorted { $0.amount > $1.amount }
    }

    private func read(_ script: String) async throws -> Data {
        let reply = await SSH.run(target: target, script: script, timeout: 30)
        let data = Data(reply.out.utf8)
        let decoder = JSONDecoder()
        if let message = try? decoder.decode(StorageMessage.self, from: data),
           message.state == nil, let reason = message.error {
            throw StorageError(reason)
        }
        guard reply.ok, !reply.out.isEmpty else {
            throw StorageError(reply.err.isEmpty ? "No answer from \(target)." : reply.err)
        }
        return data
    }

    private func fetch<T: Decodable>(_ request: StorageRequest, as type: T.Type) async throws -> T {
        let data = try await read(AgentScript.storage(request))
        return try JSONDecoder().decode(type, from: data)
    }

    private func perform(_ work: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do { try await work() }
        catch { self.error = error.localizedDescription }
    }

    func refresh() async {
        await perform { try await load(reset: false) }
    }

    private func load(reset: Bool) async throws {
        let current = try await fetch(StorageRequest(op: "info"), as: StorageInfo.self)
        info = current
        job = current.job
        if let job, !running, outcome == nil, job.op != "scan" || job.error != nil {
            outcome = job
        }
        if reset || current.last != nil {
            var data = try await fetch(StorageRequest(op: "result"), as: StorageScan.self)
            // Restore does not rewrite the last scan's Hostdeck trash entry.
            if var rows = data.items {
                if current.trash.count == 0 {
                    rows.removeAll { $0.action == "purge" }
                } else if let i = rows.firstIndex(where: { $0.action == "purge" }) {
                    rows[i].size = current.trash.size
                    rows[i].frees = current.trash.size
                }
                if reset || data.scanned_at != scan?.scanned_at || data.cleaned_at != scan?.cleaned_at {
                    selected = Set(rows.filter { $0.selected && !$0.blocked }.map(\.id))
                }
                data.items = rows
            }
            scan = data.items == nil ? nil : data
        } else {
            scan = nil
        }
        try await readPage()
    }

    func show(_ next: Page) async {
        await perform {
            page = next
            try await readPage()
        }
    }

    private func readPage() async throws {
        switch page {
        case .overview: break
        case .trash:
            trash = try await fetch(StorageRequest(op: "trash"), as: StorageEntries<StorageTrash>.self).entries
        case .history:
            history = try await fetch(StorageRequest(op: "history", limit: 50), as: StorageEntries<StorageHistory>.self).entries
        }
    }

    func restore(_ item: StorageTrash) async {
        guard !running else { return }
        await perform {
            let reply = try await fetch(StorageRequest(op: "restore", ids: [item.id]), as: StorageRestore.self)
            restored = reply.restored.contains(item.id) ? "Put back \(item.display)." : nil
            try await load(reset: false)
            outcome = nil
            if let failure = reply.failed.first { error = failure.reason }
        }
    }

    func start(_ request: StorageRequest) async {
        guard !running || request.op == "cancel" else { return }
        await perform {
            checked = nil
            outcome = nil
            restored = nil
            let reply = try await fetch(request, as: StorageMessage.self)
            try await accept(reply.job)
        }
    }

    private func accept(_ next: StorageJob?) async throws {
        job = next
        if !running {
            outcome = next
            scan = nil
            try await load(reset: true)
        }
    }

    // SwiftUI cancels this task when the tab leaves the view hierarchy.
    func poll() async {
        while running && !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard running, !busy, !Task.isCancelled else { continue }
            if let window = MainWindow.window, !window.isVisible || window.isMiniaturized { continue }
            await perform {
                let data = try await read(AgentScript.storagePoll)
                guard !Task.isCancelled else { return }
                let response = try JSONDecoder().decode(StorageMessage.self, from: data)
                if response.state == nil {
                    let reply = try await fetch(StorageRequest(op: "job"), as: StorageMessage.self)
                    try await accept(reply.job)
                    return
                }
                let value = try JSONDecoder().decode(StorageJob.self, from: data)
                if value.state == "running", Date().timeIntervalSince1970 - value.updated > 20,
                   checked != value.updated {
                    let reply = try await fetch(StorageRequest(op: "job"), as: StorageMessage.self)
                    checked = reply.job?.updated
                    try await accept(reply.job)
                } else {
                    try await accept(value)
                }
            }
        }
    }
}
