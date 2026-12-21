import SwiftUI

@main
struct HostdeckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = DeckModel()

    var body: some Scene {
        Window("Hostdeck", id: "main") {
            MainView().environmentObject(model)
                .background(WindowOpenerCapture())
                .task { await Snapshot.runIfAsked(model) }
        }
        .defaultSize(width: 1100, height: 820)

        MenuBarExtra("Hostdeck", systemImage: "rectangle.connected.to.line.below") {
            MenuPanel().environmentObject(model)
                .background(WindowOpenerCapture())
        }
        .menuBarExtraStyle(.window)
    }
}

/// A single `Window` scene isn't reopened when the app is opened again (Dock, Finder,
/// Spotlight) after its window was closed: the running process just comes forward with
/// nothing on screen. The delegate brings the main window back on every reopen.
@MainActor
enum MainWindow {
    static var open: OpenWindowAction?

    /// The main window (the scene's id is "main"; the title follows the selected host).
    static var window: NSWindow? {
        NSApp.windows.first { ($0.identifier?.rawValue.hasPrefix("main") ?? false) && $0.canBecomeMain }
    }

    static func show() {
        if let w = window {
            if w.isMiniaturized { w.deminiaturize(nil) }
            w.makeKeyAndOrderFront(nil)
        } else {
            open?(id: "main")
        }
        NSApp.activate(ignoringOtherApps: true)
    }
}

private struct WindowOpenerCapture: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Color.clear.onAppear { MainWindow.open = openWindow }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let hasMain = MainWindow.window?.isVisible ?? false
        if !hasMain { Task { @MainActor in MainWindow.show() } }
        return true
    }
}

/// Development aid: `HOSTDECK_SNAPSHOT=/path/shot.png` saves a picture of the window once
/// the first status has loaded, then quits. It draws the app's own view, so it needs no
/// screen-recording permission. HOSTDECK_SNAPSHOT_TAB picks a tab (health, network, usb, storage),
/// HOSTDECK_SNAPSHOT_HOST a host by name.
@MainActor
enum Snapshot {
    static func runIfAsked(_ model: DeckModel) async {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["HOSTDECK_SNAPSHOT"] else { return }
        if let name = env["HOSTDECK_SNAPSHOT_HOST"], let h = model.hosts.first(where: { $0.name == name }) {
            model.selectedID = h.id
        }
        for _ in 0..<40 where !model.everLoaded { try? await Task.sleep(for: .milliseconds(500)) }
        try? await Task.sleep(for: .seconds(3.5))  // two samples, so CPU and network rates show
        if let tab = env["HOSTDECK_SNAPSHOT_TAB"] {
            switch tab {
            case "health": model.selectedTab = .serverCheck
            case "network": model.selectedTab = .packets
            case "usb": model.selectedTab = .usb
            case "storage": model.selectedTab = .storage
            default: break
            }
            await model.refreshActiveTab(force: true)
        }
        let w = MainWindow.window
        let size = (env["HOSTDECK_SNAPSHOT_SIZE"] ?? "1200x860").split(separator: "x").compactMap { Double($0) }
        w?.setFrame(NSRect(x: 40, y: 40, width: size.first ?? 1200, height: size.last ?? 860), display: true)
        try? await Task.sleep(for: .seconds(2))
        if let view = w?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        NSApp.terminate(nil)
    }
}
