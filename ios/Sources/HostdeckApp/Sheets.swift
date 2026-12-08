import SwiftUI
import UIKit
#if canImport(HostdeckKit)
import HostdeckKit
#endif

// MARK: - Add / Edit Host Sheet

struct HostEditorSheet: View {
    @EnvironmentObject var m: DeckModel
    @Environment(\.dismiss) private var dismiss
    let host: HostConfig?

    @State private var name = ""
    @State private var target = ""
    @State private var services = ""
    @State private var checks = ""
    @State private var refreshInterval = 3.0
    @State private var testing = false
    @State private var testOutput: String?
    @State private var confirmRemove = false

    private var targetProblem: String? {
        let t = target.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return nil }
        return ParsedTarget.problem(t)
    }

    private var canSave: Bool {
        let trimmedTarget = target.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmedTarget.isEmpty && ParsedTarget.isValid(trimmedTarget)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Display Name (e.g. Studio PC)", text: $name)
                    TextField("user@192.168.1.20 or user@host:2222", text: $target)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.asciiCapable)
                        .font(.system(.body, design: .monospaced))

                    if let problem = targetProblem {
                        Text(problem)
                            .font(.caption)
                            .foregroundStyle(HDTheme.red)
                    }

                    HStack {
                        Button {
                            Task { await runTest() }
                        } label: {
                            HStack(spacing: 6) {
                                if testing { ProgressView().controlSize(.small) }
                                Text(testing ? "Testing…" : "Test SSH Connection")
                            }
                        }
                        .disabled(testing || !ParsedTarget.isValid(target))

                        Spacer()
                    }

                    if let out = testOutput {
                        Text(out)
                            .font(.caption)
                            .foregroundStyle(out.hasPrefix("Connected:") ? HDTheme.lime : HDTheme.red)
                            .textSelection(.enabled)
                    }
                } header: {
                    Text("Connection")
                } footer: {
                    Text("Connects directly over SSH-2 using this device's Keychain SSH key. You can also enter `demo-linux` or `demo-mac` to try canned hosts.")
                }

                Section {
                    TextField("user:syncthing system:docker", text: $services, axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.callout, design: .monospaced))
                        .lineLimit(1...4)
                } header: {
                    Text("Services to Watch")
                } footer: {
                    Text("Linux: systemd units (`user:name` or `system:name`). macOS: launchd labels. Separate with spaces.")
                }

                Section {
                    TextField("Jellyfin = http://127.0.0.1:8096/health", text: $checks, axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.callout, design: .monospaced))
                        .lineLimit(3...7)
                } header: {
                    Text("Health Checks")
                } footer: {
                    Text("One per line (`Name = URL`). Checked locally on the host: `http(s)://…`, `tcp://host:port`, `systemd://unit`, `systemd-user://unit`, or `launchd://label`.")
                }

                Section("Polling") {
                    Picker("Refresh Every", selection: $refreshInterval) {
                        Text("2 seconds").tag(2.0)
                        Text("3 seconds").tag(3.0)
                        Text("5 seconds").tag(5.0)
                        Text("10 seconds").tag(10.0)
                    }
                }

                if let existing = host {
                    Section {
                        Button(role: .destructive) {
                            confirmRemove = true
                        } label: {
                            HStack {
                                Spacer()
                                Label("Remove \(existing.name)", systemImage: "trash")
                                Spacer()
                            }
                        }
                    }
                }
            }
            .navigationTitle(host == nil ? "Add SSH Host" : "Edit Host")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(host == nil ? "Add" : "Save", action: save)
                        .fontWeight(.semibold)
                        .disabled(!canSave)
                }
            }
            .confirmationDialog("Remove \(host?.name ?? "this host")?", isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("Remove Host", role: .destructive) {
                    if let id = host?.id { m.removeHost(id) }
                    dismiss()
                }
            } message: {
                Text("Only removes this host from Hostdeck on this device. Nothing changes on the remote machine.")
            }
            .onAppear {
                refreshInterval = m.interval
                guard let h = host else { return }
                name = h.name
                target = h.target
                services = h.services.joined(separator: " ")
                checks = h.checks.map { "\($0.name) = \($0.url)" }.joined(separator: "\n")
            }
        }
    }

    private func runTest() async {
        testing = true
        testOutput = nil
        let t = target.trimmingCharacters(in: .whitespacesAndNewlines)
        testOutput = await m.testConnection(target: t)
        testing = false
    }

    private func save() {
        let cleanTarget = target.trimmingCharacters(in: .whitespacesAndNewlines)
        var cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanName.isEmpty {
            cleanName = ParsedTarget.parse(cleanTarget)?.host ?? cleanTarget
        }
        var h = host ?? HostConfig(name: cleanName, target: cleanTarget)
        h.name = cleanName
        h.target = cleanTarget
        h.services = services.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "," }).map(String.init)
        h.checks = HealthCheck.parseList(checks)
        m.interval = refreshInterval
        if host == nil { m.addHost(h) } else { m.updateHost(h) }
        dismiss()
    }
}

// MARK: - SSH Key & Trusted Hosts (TOFU) Sheet

struct SSHKeySheet: View {
    @EnvironmentObject var m: DeckModel
    @Environment(\.dismiss) private var dismiss

    @State private var showingImport = false
    @State private var importPEM = ""
    @State private var importError: String?
    @State private var confirmRegenerate = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(m.keyAlgorithm)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(HDTheme.lime)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(HDTheme.lime.opacity(0.14), in: Capsule())
                            Spacer()
                            Text("Stored in iOS Keychain")
                                .font(.caption2)
                                .foregroundStyle(HDTheme.muted)
                        }

                        Text(m.keyFingerprint)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(HDTheme.text)
                            .textSelection(.enabled)

                        Text(m.publicKeyLine)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(HDTheme.cyan)
                            .textSelection(.enabled)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(HDTheme.inputBg, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .padding(.vertical, 4)

                    Button {
                        m.copyToClipboard(m.publicKeyLine, message: "Copied SSH public key.")
                    } label: {
                        Label("Copy Public Key", systemImage: "doc.on.doc")
                    }

                    Button {
                        m.copyToClipboard(m.authorizedKeysCommand, message: "Copied authorized_keys shell command.")
                    } label: {
                        Label("Copy `authorized_keys` Setup Command", systemImage: "terminal")
                    }
                } header: {
                    Text("This Device's SSH Public Key")
                } footer: {
                    Text("Run the setup command once on your Linux or Mac host (or paste the public key into `~/.ssh/authorized_keys`) to grant passwordless SSH access.")
                }

                Section {
                    if showingImport {
                        VStack(alignment: .leading, spacing: 10) {
                            TextEditor(text: $importPEM)
                                .font(.system(size: 11.5, design: .monospaced))
                                .frame(minHeight: 130)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()

                            if let err = importError {
                                Text(err)
                                    .font(.caption)
                                    .foregroundStyle(HDTheme.red)
                            }

                            HStack {
                                Button("Paste Clipboard") {
                                    if let clip = UIPasteboard.general.string {
                                        importPEM = clip
                                    }
                                }
                                .buttonStyle(.borderless)

                                Spacer()

                                Button("Cancel") {
                                    showingImport = false
                                    importPEM = ""
                                    importError = nil
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(HDTheme.muted)

                                Button("Import") {
                                    Task { await performImport() }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(HDTheme.lime)
                                .foregroundStyle(HDTheme.limeInk)
                                .disabled(importPEM.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        }
                        .padding(.vertical, 4)
                    } else {
                        Button {
                            showingImport = true
                            importError = nil
                        } label: {
                            Label("Import Existing OpenSSH Private Key…", systemImage: "square.and.arrow.down")
                        }
                    }

                    Button(role: .destructive) {
                        confirmRegenerate = true
                    } label: {
                        Label("Generate New Ed25519 Key…", systemImage: "arrow.triangle.2.circlepath")
                    }
                } header: {
                    Text("Replace Key")
                } footer: {
                    Text("Supports unencrypted OpenSSH private keys (`ssh-ed25519` and `ecdsa-sha2-nistp256`).")
                }

                Section {
                    if m.knownHosts.isEmpty {
                        Text("No SSH hosts trusted yet. Hostdeck trusts a host's fingerprint on first connect (TOFU) and warns if it ever changes.")
                            .font(.caption)
                            .foregroundStyle(HDTheme.muted)
                    } else {
                        ForEach(m.knownHosts) { entry in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(entry.hostPort)
                                            .font(.subheadline.weight(.semibold))
                                        Text(entry.keyType)
                                            .font(.caption2)
                                            .foregroundStyle(HDTheme.muted)
                                    }
                                    Text(entry.displayFingerprint)
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundStyle(HDTheme.muted)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    Task { await m.forgetTrustedHost(entry.hostPort) }
                                } label: {
                                    Text("Forget")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                } header: {
                    Text("Trusted Hosts (\(m.knownHosts.count))")
                } footer: {
                    Text("If you reinstall a server and its SSH host key changes, forget its old fingerprint here to trust the new key.")
                }
            }
            .navigationTitle("SSH Keys & Trust")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Generate a new Ed25519 key?", isPresented: $confirmRegenerate, titleVisibility: .visible) {
                Button("Generate New Key", role: .destructive) {
                    Task { await m.regenerateSSHKey() }
                }
            } message: {
                Text("Replaces the current key in Keychain. You will need to add the new public key to `~/.ssh/authorized_keys` on your hosts.")
            }
            .onAppear {
                m.syncKeyMetadata()
            }
        }
    }

    private func performImport() async {
        do {
            try await m.importSSHKey(importPEM)
            importPEM = ""
            importError = nil
            showingImport = false
        } catch {
            importError = error.localizedDescription
        }
    }
}
