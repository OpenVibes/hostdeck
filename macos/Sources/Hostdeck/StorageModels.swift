import Foundation

struct StorageSettings: Codable, Hashable {
    var roots: [String]?
    var exclude: [String]?
    var stale_days: Int?
    var large_mb: Int?
    var model_mb: Int?
    var bundle_mb: Int?
    var docker: Bool?
    var ollama_url: String?
}

struct StorageRequest: Codable {
    let op: String
    var settings: StorageSettings?
    var ids: [String]?
    var caution_ok: Bool?
    var limit: Int?
}

struct StorageError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct StorageInfo: Decodable {
    struct Disk: Decodable {
        let mount, device, fs: String
        let size, used, free: Int
    }
    struct Last: Decodable {
        let scanned_at, took: Double
    }
    struct Trash: Decodable {
        let count, size: Int
    }
    let host: String
    let disks: [Disk]
    let last: Last?
    let defaults: StorageSettings
    let trash: Trash
    let trash_days: Int
    let job: StorageJob?
}

struct StorageJob: Decodable {
    struct Result: Decodable {
        let outcomes: [StorageOutcome]?
        let freed, trashed, items, purged: Int?
        let missing: [String]?
    }
    let id, op, state, phase: String
    let progress, updated: Double
    let current, error: String?
    let files, done, total: Int?
    let result: Result?

    var status: String {
        switch phase {
        case "walk":
            let count = files ?? 0
            let label = count >= 1_000_000 ? String(format: "%.1f M", Double(count) / 1e6) : "\(count)"
            return "Reading \(current ?? "folders") · \(label) files"
        case "clean": return "Cleaning \(current ?? "") · \(done ?? 0) of \(total ?? 0) done"
        case "purge": return "Deleting \(current ?? "trash")"
        case "docker": return "Checking Docker"
        case "checks": return "Checking usage"
        case "models": return "Checking models"
        case "hints": return "Checking system caches"
        default: return phase.capitalized
        }
    }
}

struct StorageOutcome: Decodable {
    let id, title, display, action, reason: String?
    let size: Int?
    let ok: Bool
}

struct StorageHistory: Decodable {
    let at: Double
    let op: String
    let freed, trashed: Int?
    let items: [StorageOutcome]
}

struct StorageTrash: Decodable, Identifiable {
    let id, title, display: String
    let size: Int
    let expires: Double
}

struct StorageRestore: Decodable {
    struct Failure: Decodable { let id, reason: String }
    let restored: [String]
    let failed: [Failure]
}

struct StorageNode: Decodable {
    let n: String
    let p: String?
    let s: Int
    let c: [StorageNode]?
    let other: Bool?
}

struct StorageScan: Decodable {
    struct Section: Decodable, Identifiable {
        let id, title: String
    }
    struct Hint: Decodable, Identifiable {
        let id, title, command, detail: String
        let size: Int?
    }
    struct Docker: Decodable {
        let volumes, volumes_size: Int
        let note: String
    }
    struct Locked: Decodable { let count, size: Int }
    let scanned_at, cleaned_at: Double?
    var items: [StorageItem]?
    let sections: [Section]?
    let map: [StorageNode]?
    let hints: [Hint]?
    let docker: Docker?
    let locked_files: Locked?
}

struct StorageItem: Decodable, Identifiable {
    let id, section, group, title, safety, action: String
    let flags: [String]
    let selected: Bool
    let path, display, detail, restore, note, in_use, command: String?
    let paths, sample, used_by: [String]?
    let last_used: Double?
    let linked: Int?
    var size: Int
    var frees: Int?

    var amount: Int { frees ?? size }
    var blocked: Bool { in_use != nil || flags.contains("in-use") }
    var location: String { display ?? paths?.joined(separator: " · ") ?? path ?? "" }
    var actionLabel: String {
        switch action {
        case "delete": return "Delete permanently"
        case "trash": return "Move to trash"
        case "purge": return "Empty trash first"
        case "command": return "Run Docker command"
        default: return action
        }
    }
}

struct StorageTotals {
    let now, later: Int

    init(_ items: [StorageItem]) {
        now = items.filter { $0.action != "trash" }.reduce(0) { $0 + $1.amount }
        later = items.filter { $0.action == "trash" }.reduce(0) { $0 + $1.amount }
    }
}

func storageSize(_ bytes: Int) -> String {
    let units = ["B", "KB", "MB", "GB", "TB", "PB"]
    var amount = Double(bytes), index = 0
    while amount >= 1000 && index < units.count - 1 {
        amount /= 1000
        index += 1
    }
    return String(format: index < 2 || amount >= 100 ? "%.0f" : "%.1f", amount) + " " + units[index]
}

func storageAge(_ at: Double?) -> String {
    guard let at, at > 0 else { return "unknown" }
    let seconds = Int(Date().timeIntervalSince1970 - at)
    for (label, length) in [("year", 31536000), ("month", 2592000), ("day", 86400), ("hour", 3600), ("minute", 60)] {
        let n = seconds / length
        if n > 0 { return "\(n) \(label)\(n == 1 ? "" : "s") ago" }
    }
    return "just now"
}
