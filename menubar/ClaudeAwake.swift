// Claude Awake — menu bar switch for the claude-awake background service.
//
// The root daemon (claude-awake run) does the real work. This app only:
//   • reads  /var/run/claude-awake.status          (written by the daemon every 30 s)
//   • writes /Library/Application Support/claude-awake/mode   ("on" / "off")
// so it never needs admin rights.

import AppKit

private let statusPath = "/var/run/claude-awake.status"
private let modePath = "/Library/Application Support/claude-awake/mode"
private let logPath = "/Library/Logs/claude-awake.log"
// The daemon rewrites the status file every 30 s; older than this means it isn't running.
private let staleAfter: TimeInterval = 90

enum ServiceState {
    case notRunning
    case off
    case watching(reason: String)
    case awake(reason: String)
}

struct Snapshot {
    var state: ServiceState
    var modeOn: Bool
    var detail: String?   // "Lid open · Battery 100% · 2 sessions"
}

func readSnapshot() -> Snapshot {
    let modeOn = (try? String(contentsOfFile: modePath, encoding: .utf8))?
        .trimmingCharacters(in: .whitespacesAndNewlines) != "off"

    let fm = FileManager.default
    guard let text = try? String(contentsOfFile: statusPath, encoding: .utf8),
          let modified = (try? fm.attributesOfItem(atPath: statusPath))?[.modificationDate] as? Date,
          Date().timeIntervalSince(modified) < staleAfter
    else { return Snapshot(state: .notRunning, modeOn: modeOn, detail: nil) }

    // Lines look like "awake:     yes".
    var fields: [String: String] = [:]
    for line in text.split(separator: "\n") {
        guard let colon = line.firstIndex(of: ":") else { continue }
        let key = line[..<colon].trimmingCharacters(in: .whitespaces)
        let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        fields[key] = value
    }

    let reason = fields["reason"] ?? ""
    let state: ServiceState
    if !modeOn || fields["mode"] == "off" { state = .off }
    else if fields["awake"] == "yes" { state = .awake(reason: reason) }
    else { state = .watching(reason: reason) }

    var parts: [String] = []
    if let lid = fields["lid"] { parts.append("Lid \(lid)") }
    if let power = fields["power"] { parts.append(power == "AC" ? "Plugged in" : power.capitalized) }
    if let claude = fields["claude"], let n = Int(claude.split(separator: " ").first ?? "") {
        parts.append(n == 1 ? "1 Claude session" : "\(n) Claude sessions")
    }
    return Snapshot(state: state, modeOn: modeOn, detail: parts.isEmpty ? nil : parts.joined(separator: " · "))
}

@main
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private let headlineItem = NSMenuItem()
    private let reasonItem = NSMenuItem()
    private let detailItem = NSMenuItem()
    private let toggleItem = NSMenuItem(title: "Keep Mac Awake While Claude Works",
                                        action: #selector(toggle), keyEquivalent: "t")
    private var timer: Timer?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)   // menu bar only, no Dock icon
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        for item in [headlineItem, reasonItem, detailItem] { item.isEnabled = false }
        toggleItem.target = self
        let logItem = NSMenuItem(title: "Open Log", action: #selector(openLog), keyEquivalent: "l")
        logItem.target = self
        let quitItem = NSMenuItem(title: "Quit Menu Bar App", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self

        menu.addItem(headlineItem)
        menu.addItem(reasonItem)
        menu.addItem(detailItem)
        menu.addItem(.separator())
        menu.addItem(toggleItem)
        menu.addItem(.separator())
        menu.addItem(logItem)
        menu.addItem(quitItem)
        menu.delegate = self
        statusItem.menu = menu

        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func menuWillOpen(_ menu: NSMenu) { refresh() }

    private func refresh() {
        let snap = readSnapshot()
        let symbol: String
        let headline: String
        var reason: String? = nil

        switch snap.state {
        case .notRunning:
            symbol = "exclamationmark.triangle"
            headline = "Background service not running"
            reason = "Run: sudo ./install.sh"
        case .off:
            symbol = "moon.zzz"
            headline = "Off — Mac sleeps normally"
        case .watching(let r):
            symbol = "cup.and.saucer"
            headline = "On — waiting for Claude to work"
            reason = r
        case .awake(let r):
            symbol = "cup.and.saucer.fill"
            headline = "On — keeping Mac awake"
            reason = r
        }

        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: headline)
            image?.isTemplate = true       // follows light/dark menu bar automatically
            button.image = image
            button.toolTip = "Claude Awake: \(headline)"
        }
        headlineItem.title = headline
        reasonItem.title = reason.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? ""
        reasonItem.isHidden = (reason ?? "").isEmpty
        detailItem.title = snap.detail ?? ""
        detailItem.isHidden = snap.detail == nil
        toggleItem.state = snap.modeOn ? .on : .off
    }

    @objc private func toggle() {
        let newValue = readSnapshot().modeOn ? "off" : "on"
        do {
            try (newValue + "\n").write(toFile: modePath, atomically: true, encoding: .utf8)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change the setting"
            alert.informativeText = "The control file isn't writable:\n\(modePath)\n\n"
                + "Re-run the installer to set it up:\nsudo ./install.sh"
            alert.alertStyle = .warning
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            return
        }
        refresh()
        // The daemon notices within ~2 s and rewrites its status; pick that up.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in self?.refresh() }
    }

    @objc private func openLog() {
        NSWorkspace.shared.open(URL(fileURLWithPath: logPath))
    }

    @objc private func quit() { NSApp.terminate(nil) }
}
