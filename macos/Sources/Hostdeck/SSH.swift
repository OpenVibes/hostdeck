import Foundation

struct SSHResult {
    let out: String
    let err: String
    let code: Int32
    var ok: Bool { code == 0 }
}

/// Runs a bash script on a host by piping it to `ssh <target> bash -s`, or to a local
/// bash for the `local` target. It uses the user's own ~/.ssh/config (aliases, keys,
/// ports, jump hosts all apply) and a shared control connection per host, which makes
/// repeat calls fast.
enum SSH {
    static func isValidTarget(_ target: String) -> Bool {
        target.range(of: #"^[A-Za-z0-9][A-Za-z0-9._@-]*$"#, options: .regularExpression) != nil
    }

    static func run(target: String, script: String, timeout: TimeInterval = 15) async -> SSHResult {
        if let demo = Demo.answer(target: target, script: script) { return demo }
        guard isValidTarget(target) else {
            return SSHResult(out: "", err: "\"\(target)\" is not a valid SSH host.", code: 255)
        }
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(returning: runSync(target: target, script: script, timeout: timeout))
            }
        }
    }

    private static func runSync(target: String, script: String, timeout: TimeInterval) -> SSHResult {
        let p = Process()
        if target == "local" {
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = ["-s"]
        } else {
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
            p.arguments = [
                "-o", "BatchMode=yes",
                "-o", "ConnectTimeout=6",
                "-o", "ServerAliveInterval=5",
                "-o", "ServerAliveCountMax=2",
                "-o", "ControlMaster=auto",
                "-o", "ControlPath=\(NSHomeDirectory())/.ssh/hostdeck-%C",
                "-o", "ControlPersist=120",
                target, "bash -s",
            ]
        }
        // stderr goes to a file, not a pipe: the background control connection keeps stderr
        // open, and reading a pipe to the end would then hang.
        let errURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("hostdeck-\(UUID().uuidString).err")
        FileManager.default.createFile(atPath: errURL.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: errURL) }
        let inPipe = Pipe(), outPipe = Pipe()
        p.standardInput = inPipe
        p.standardOutput = outPipe
        p.standardError = try? FileHandle(forWritingTo: errURL)
        do { try p.run() } catch {
            return SSHResult(out: "", err: "Could not start ssh: \(error.localizedDescription)", code: 255)
        }
        var timedOut = false
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            if p.isRunning { timedOut = true; p.terminate() }
        }
        inPipe.fileHandleForWriting.write(Data(script.utf8))
        try? inPipe.fileHandleForWriting.close()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let err = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
        return SSHResult(
            out: String(decoding: outData, as: UTF8.self),
            err: timedOut ? "Timed out after \(Int(timeout)) seconds." : err.trimmingCharacters(in: .whitespacesAndNewlines),
            code: timedOut ? 124 : p.terminationStatus
        )
    }
}

/// Single-quotes a value for the remote shell.
func shq(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

/// Builds the scripts sent to a host from the shared agent files.
enum AgentScript {
    static func env(_ host: HostConfig) -> String {
        var s = "export HOSTDECK_SERVICES=\(shq(host.services.joined(separator: " ")))\n"
        if let data = try? JSONEncoder().encode(host.checks), let json = String(data: data, encoding: .utf8) {
            s += "export HOSTDECK_CHECKS=\(shq(json))\n"
        }
        return s
    }

    /// `hd <command> <args…>` on the host's control agent.
    static func control(_ host: HostConfig, os: String, _ command: [String]) -> String {
        env(host) + (AgentFiles.files["\(os)/control.sh"] ?? "") + "\nhd " + command.map(shq).joined(separator: " ") + "\n"
    }

    /// A monitoring view: health, network or usb. nil when the host's OS has no such view.
    static func monitor(_ host: HostConfig, os: String, _ name: String) -> String? {
        if let py = AgentFiles.files["\(os)/\(name).py"] {
            return env(host) + "python3 - <<'HOSTDECK_EOF'\n" + py + "\nHOSTDECK_EOF\n"
        }
        if let js = AgentFiles.files["\(os)/\(name).js"] {
            return env(host) + "osascript -l JavaScript - <<'HOSTDECK_EOF'\n" + js + "\nHOSTDECK_EOF\n"
        }
        return nil
    }

    static let detect = "uname -s\n"
}

extension AgentScript {
    static let storagePoll = "cat \"$HOME/.cache/hostdeck/storage/job.json\" 2>/dev/null || echo '{}'\n"

    static func storage(_ request: StorageRequest) throws -> String {
        guard let source = AgentFiles.files["linux/storage.py"] else {
            throw StorageError("Storage agent is missing.")
        }
        let json = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        return """
        umask 077; d="$HOME/.cache/hostdeck/storage"; mkdir -p "$d"; chmod 700 "$d"
        cat > "$d/storage.py.$$" <<'HOSTDECK_EOF'
        \(source)
        HOSTDECK_EOF
        mv -f "$d/storage.py.$$" "$d/storage.py"
        export HOSTDECK_STORAGE=\(shq(json))
        exec python3 -I "$d/storage.py"

        """
    }
}
