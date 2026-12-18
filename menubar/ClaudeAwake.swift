// Claude Awake — menu bar switch for the claude-awake background service.
//
// The root daemon (claude-awake run) does the real work. This app only:
//   • reads  /var/run/claude-awake.status          (written by the daemon every 30 s)
//   • writes /Library/Application Support/claude-awake/mode   ("on" / "off")
//   • reads  ~/Library/Application Support/claude-awake/usage/*.json
//            (usage limits, saved by the Claude Code status line in usage/)
// so it never needs admin rights, and never touches your Claude logins.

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

// MARK: - Usage limits

private let usageDir = NSHomeDirectory() + "/Library/Application Support/claude-awake/usage"

struct UsageWindow {
    var percent: Double
    var resetsAt: Date
    var hasReset: Bool { resetsAt <= Date() }
}

struct AccountUsage {
    var label: String
    var updated: Date?
    var fiveHour: UsageWindow?
    var sevenDay: UsageWindow?
    var hasData: Bool { updated != nil }
}

private func parseWindow(_ any: Any?) -> UsageWindow? {
    guard let d = any as? [String: Any],
          let pct = (d["used_percentage"] as? NSNumber)?.doubleValue,
          let reset = (d["resets_at"] as? NSNumber)?.doubleValue else { return nil }
    return UsageWindow(percent: pct, resetsAt: Date(timeIntervalSince1970: reset))
}

/// Accounts listed in usage/accounts (in that order), then any other saved account.
func readUsage() -> [AccountUsage] {
    let fm = FileManager.default
    var labels = ((try? String(contentsOfFile: usageDir + "/accounts", encoding: .utf8)) ?? "")
        .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    let saved = ((try? fm.contentsOfDirectory(atPath: usageDir)) ?? [])
        .filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }
        .map { String($0.dropLast(5)) }.sorted()
    for label in saved where !labels.contains(label) { labels.append(label) }

    return labels.map { label in
        let path = "\(usageDir)/\(label).json"
        guard let data = fm.contents(atPath: path),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return AccountUsage(label: label) }
        let updated = (obj["updated"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
        return AccountUsage(label: label, updated: updated,
                            fiveHour: parseWindow(obj["five_hour"]), sevenDay: parseWindow(obj["seven_day"]))
    }
}

private func ago(_ date: Date) -> String {
    let s = Int(Date().timeIntervalSince(date))
    if s < 90 { return "just now" }
    if s < 3600 { return "\(s / 60)m ago" }
    if s < 86400 { return "\(s / 3600)h ago" }
    return "\(s / 86400)d ago"
}

private func until(_ date: Date) -> String {
    let s = Int(date.timeIntervalSinceNow)
    if s < 24 * 3600 {
        let h = s / 3600, m = (s % 3600) / 60
        return h > 0 ? "resets in \(h)h \(m)m" : "resets in \(max(m, 1))m"
    }
    let f = DateFormatter()
    f.setLocalizedDateFormatFromTemplate("EEE j:mm")
    return "resets \(f.string(from: date))"
}

private func usageColor(_ pct: Double) -> NSColor {
    pct >= 90 ? .systemRed : pct >= 75 ? .systemOrange : .labelColor
}

/// A disabled menu row with tab-aligned columns: "5-hour   23%   resets in 2h 14m".
private func usageRow(_ name: String, _ window: UsageWindow?) -> NSMenuItem {
    let item = NSMenuItem()
    item.isEnabled = false
    let style = NSMutableParagraphStyle()
    style.tabStops = [NSTextTab(textAlignment: .left, location: 70),
                      NSTextTab(textAlignment: .right, location: 120),
                      NSTextTab(textAlignment: .left, location: 132)]
    let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    let base: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: style,
                                               .foregroundColor: NSColor.labelColor]
    let secondary = base.merging([.foregroundColor: NSColor.secondaryLabelColor]) { $1 }
    let text = NSMutableAttributedString(string: "\t\(name)", attributes: secondary)
    if let w = window, !w.hasReset {
        text.append(NSAttributedString(string: "\t\(Int(w.percent.rounded()))%",
            attributes: base.merging([.foregroundColor: usageColor(w.percent)]) { $1 }))
        text.append(NSAttributedString(string: "\t\(until(w.resetsAt))", attributes: secondary))
    } else if let w = window {
        // The window ended after our last reading, so the old % no longer applies.
        let f = DateFormatter(); f.timeStyle = .short
        text.append(NSAttributedString(string: "\t—\treset at \(f.string(from: w.resetsAt))", attributes: secondary))
    } else {
        text.append(NSAttributedString(string: "\t—", attributes: secondary))
    }
    item.attributedTitle = text
    return item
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
    private let usageAnchor = NSMenuItem.separator()   // usage rows are inserted after this
    private var usageItems: [NSMenuItem] = []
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
        menu.addItem(usageAnchor)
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

        let accounts = readUsage()
        // Worst current 5-hour usage across accounts, shown next to the icon.
        let worst = accounts.compactMap { $0.fiveHour }.filter { !$0.hasReset }.map(\.percent).max()

        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: headline)
            image?.isTemplate = true       // follows light/dark menu bar automatically
            button.image = image
            button.imagePosition = .imageLeading
            if let worst {
                let color: NSColor = worst >= 75 ? usageColor(worst) : .controlTextColor
                button.attributedTitle = NSAttributedString(string: " \(Int(worst.rounded()))%", attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
                    .foregroundColor: color])
            } else {
                button.title = ""
            }
            button.toolTip = "Claude Awake: \(headline)"
        }
        rebuildUsage(accounts)
        headlineItem.title = headline
        reasonItem.title = reason.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? ""
        reasonItem.isHidden = (reason ?? "").isEmpty
        detailItem.title = snap.detail ?? ""
        detailItem.isHidden = snap.detail == nil
        toggleItem.state = snap.modeOn ? .on : .off
    }

    private func rebuildUsage(_ accounts: [AccountUsage]) {
        for item in usageItems { menu.removeItem(item) }
        usageItems = []
        guard !accounts.isEmpty else { return }

        for account in accounts {
            let header = NSMenuItem()
            header.isEnabled = false
            let title = NSMutableAttributedString(string: account.label, attributes: [
                .font: NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)])
            let note = account.updated.map { "  updated \(ago($0))" } ?? "  no data yet"
            title.append(NSAttributedString(string: note, attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor]))
            header.attributedTitle = title
            usageItems.append(header)

            if account.hasData {
                usageItems.append(usageRow("5-hour", account.fiveHour))
                usageItems.append(usageRow("Weekly", account.sevenDay))
            } else {
                let hint = NSMenuItem()
                hint.isEnabled = false
                let cmd = account.label == "Personal" ? "claude-personal" : "claude"
                hint.title = "    Start a \(cmd) session in a terminal"
                usageItems.append(hint)
            }
        }
        usageItems.append(.separator())

        var index = menu.index(of: usageAnchor) + 1
        for item in usageItems { menu.insertItem(item, at: index); index += 1 }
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
