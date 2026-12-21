import SwiftUI

struct StorageSelection: Identifiable {
    let id = UUID()
    let items: [StorageItem]
}

struct StorageReview: View {
    @Environment(\.dismiss) private var dismiss
    @State private var accepted = false
    let host: String
    let items: [StorageItem]
    let days: Int
    let confirm: (Bool) -> Void

    var body: some View {
        let totals = StorageTotals(items)
        let caution = items.contains { $0.safety == "caution" }
        VStack(alignment: .leading, spacing: 14) {
            Text("Review & clean · \(host)").font(.title2.weight(.semibold))
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(items) { item in
                        Divider()
                        HStack {
                            Text(item.title).fontWeight(.medium)
                            StorageBadge(safety: item.safety)
                            Spacer()
                            Text(item.actionLabel)
                            Text(storageSize(item.amount)).monospacedDigit()
                        }
                        if !item.location.isEmpty {
                            Text(item.location).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        if let command = item.command {
                            Text(command).font(.system(.caption, design: .monospaced))
                        }
                    }
                }
            }
            Text("Frees \(storageSize(totals.now)) now · \(storageSize(totals.later)) to Hostdeck’s trash (restorable for \(days) days, then freed)")
                .fontWeight(.medium)
            if caution {
                Toggle("I understand these may not come back", isOn: $accepted).toggleStyle(.checkbox)
            }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Clean \(storageSize(totals.now + totals.later))", role: .destructive) {
                    dismiss()
                    confirm(accepted)
                }
                .disabled(items.isEmpty || (caution && !accepted))
            }
        }
        .padding(22).frame(width: 580, height: 490)
    }
}

struct StoragePreferences: View {
    @Environment(\.dismiss) private var dismiss
    @State private var roots: String
    @State private var exclude: String
    @State private var days: String
    @State private var mb: String
    private let settings: StorageSettings
    private let save: (StorageSettings) -> Void

    init(settings: StorageSettings, defaults: StorageSettings, save: @escaping (StorageSettings) -> Void) {
        self.settings = settings
        self.save = save
        _roots = State(initialValue: (settings.roots ?? defaults.roots ?? ["~"]).joined(separator: "\n"))
        _exclude = State(initialValue: (settings.exclude ?? defaults.exclude ?? []).joined(separator: "\n"))
        _days = State(initialValue: String(settings.stale_days ?? defaults.stale_days ?? 30))
        _mb = State(initialValue: String(settings.large_mb ?? defaults.large_mb ?? 500))
    }

    private func lines(_ text: String) -> [String] {
        text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Storage settings").font(.title2.weight(.semibold))
            Text("One folder per line. Use ~ for home. Changes apply to the next scan. Cleaning a parent folder can also remove skipped folders inside it.").foregroundStyle(.secondary)
            Form {
                TextField("Folders to scan", text: $roots, axis: .vertical).lineLimit(2...5)
                TextField("Folders to skip", text: $exclude, axis: .vertical).lineLimit(2...5)
                TextField("Stale after (days)", text: $days)
                TextField("Large files from (MB)", text: $mb)
            }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save") {
                    var value = settings
                    value.roots = lines(roots)
                    value.exclude = lines(exclude)
                    value.stale_days = Int(days)
                    value.large_mb = Int(mb)
                    save(value)
                    dismiss()
                }
                .disabled(lines(roots).isEmpty || (Int(days) ?? -1) < 0 || (Int(mb) ?? 0) < 1)
            }
        }
        .padding(22).frame(width: 490)
    }
}
