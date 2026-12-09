// MacMon menu bar app.
// Runs the bundled server.py in the background, shows live stats in the
// menu bar, and opens the full dashboard in a popover on click.
import AppKit
import ServiceManagement
import WebKit

let port = 8777
let baseURL = URL(string: "http://127.0.0.1:\(port)")!

enum Pref: String, CaseIterable {
    case graph = "showGraph", cpu = "showCPU", mem = "showMem", gpu = "showGPU", net = "showNet"
    var title: String {
        switch self {
        case .graph: return "CPU Graph"
        case .cpu: return "CPU %"
        case .mem: return "Memory"
        case .gpu: return "GPU %"
        case .net: return "Network Speed"
        }
    }
    var on: Bool {
        get { UserDefaults.standard.object(forKey: rawValue) as? Bool ?? (self == .graph) }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: rawValue) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let popover = NSPopover()
    var server: Process?
    var quitting = false
    var timer: Timer?
    var cpuHistory: [Double] = []
    var last: [String: Any] = [:]
    lazy var webView: WKWebView = {
        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 820, height: 860))
        wv.setValue(false, forKey: "drawsBackground")
        return wv
    }()

    func applicationDidFinishLaunching(_ note: Notification) {
        startServer()

        let vc = NSViewController()
        vc.view = webView
        popover.contentViewController = vc
        popover.contentSize = webView.frame.size
        popover.behavior = .transient
        popover.appearance = NSAppearance(named: .darkAqua)

        if let button = statusItem.button {
            button.title = ""
            button.image = sparkline([])
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in self?.poll() }
        timer?.tolerance = 0.2
        // Load the dashboard once the server is up.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { self.webView.load(URLRequest(url: baseURL)) }
    }

    func applicationWillTerminate(_ note: Notification) {
        quitting = true
        server?.terminate()
    }

    // MARK: Server

    func startServer() {
        guard !quitting, let script = Bundle.main.path(forResource: "server", ofType: "py") else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = ["-u", script]
        var env = ProcessInfo.processInfo.environment
        env["MACMON_PORT"] = String(port)
        env["MACMON_WATCH_PARENT"] = "1"  // server exits if the app goes away
        p.environment = env
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] _ in
            // Restart if it dies unexpectedly.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                guard let self = self, !self.quitting else { return }
                self.startServer()
            }
        }
        do { try p.run(); server = p } catch { NSLog("MacMon: could not start server: \(error)") }
    }

    // MARK: Polling + menu bar rendering

    func poll() {
        var req = URLRequest(url: baseURL.appendingPathComponent("api/stats"))
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 2
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let data = data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let latest = obj["latest"] as? [String: Any], !latest.isEmpty else { return }
            DispatchQueue.main.async { self?.update(latest) }
        }.resume()
    }

    func update(_ latest: [String: Any]) {
        last = latest
        let cpu = (latest["cpu"] as? [String: Any])?["total"] as? Double ?? 0
        cpuHistory.append(cpu)
        if cpuHistory.count > 30 { cpuHistory.removeFirst(cpuHistory.count - 30) }
        render()
    }

    func render() {
        guard let button = statusItem.button else { return }
        let cpu = (last["cpu"] as? [String: Any])?["total"] as? Double ?? 0
        let mem = last["mem"] as? [String: Any] ?? [:]
        let used = mem["used"] as? Double ?? 0, total = mem["total"] as? Double ?? 1
        let gpu = (last["gpu"] as? [String: Any])?["util"] as? Double
        let net = last["net"] as? [String: Any] ?? [:]

        // Every number is padded to a fixed number of characters and the font is
        // fully monospaced, so the item keeps the same width as values change.
        var parts: [String] = []
        if Pref.cpu.on { parts.append("CPU" + pct(cpu)) }
        if Pref.mem.on { parts.append("MEM" + pct(100 * used / total)) }
        if Pref.gpu.on { parts.append("GPU" + pct(gpu ?? 0)) }
        if Pref.net.on {
            parts.append("↓\(short(net["rx"] as? Double ?? 0)) ↑\(short(net["tx"] as? Double ?? 0))")
        }
        let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)
        let text = parts.isEmpty ? "" : (Pref.graph.on ? " " : "") + parts.joined(separator: "  ")
        button.attributedTitle = NSAttributedString(string: text, attributes: [.font: font, .baselineOffset: 0.5])
        button.image = Pref.graph.on || parts.isEmpty ? sparkline(cpuHistory) : nil
        button.toolTip = "MacMon — CPU \(Int(cpu))%, Memory \(bytes(used)) of \(bytes(total))"
    }

    func sparkline(_ values: [Double]) -> NSImage {
        let size = NSSize(width: 42, height: 16)
        let img = NSImage(size: size, flipped: false) { rect in
            let frame = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
            NSColor.black.withAlphaComponent(0.35).setStroke()
            frame.lineWidth = 1
            frame.stroke()
            let inner = rect.insetBy(dx: 2, dy: 2)
            let n = 30, bw = inner.width / CGFloat(n)
            let vals = Array(repeating: 0.0, count: max(0, n - values.count)) + values.suffix(n)
            NSColor.black.setFill()
            for (i, v) in vals.enumerated() where v > 0 {
                let h = max(1, inner.height * CGFloat(min(v, 100) / 100))
                NSRect(x: inner.minX + CGFloat(i) * bw, y: inner.minY, width: bw, height: h).fill()
            }
            return true
        }
        img.isTemplate = true  // adapts to light/dark menu bar
        return img
    }

    /// " 7%", " 42%", "100%" - always 4 characters.
    func pct(_ v: Double) -> String {
        let s = String(Int(min(max(v, 0), 100).rounded())) + "%"
        return String(repeating: " ", count: max(0, 4 - s.count)) + s
    }

    /// Network rate, always 4 characters: "  0B", "1.2K", " 34M".
    func short(_ b: Double) -> String {
        let units = ["B", "K", "M", "G"]
        var v = b, i = 0
        while v >= 1000 && i < units.count - 1 { v /= 1024; i += 1 }
        let s = (v < 10 && i > 0 ? String(format: "%.1f", v) : String(Int(v))) + units[i]
        return String(repeating: " ", count: max(0, 4 - s.count)) + s
    }

    func bytes(_ b: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .memory)
    }

    // MARK: Clicks + menu

    @objc func clicked() {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showMenu()
        } else {
            togglePopover()
        }
    }

    func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            if webView.url == nil { webView.load(URLRequest(url: baseURL)) }
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    func showMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Dashboard", action: #selector(openPopover), keyEquivalent: "")
        menu.addItem(withTitle: "Open in Browser", action: #selector(openBrowser), keyEquivalent: "")
        menu.addItem(withTitle: "Open Activity Monitor", action: #selector(openActivityMonitor), keyEquivalent: "")
        menu.addItem(.separator())
        let header = NSMenuItem(title: "Show in Menu Bar", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        for p in Pref.allCases {
            let item = NSMenuItem(title: p.title, action: #selector(togglePref(_:)), keyEquivalent: "")
            item.representedObject = p.rawValue
            item.state = p.on ? .on : .off
            item.indentationLevel = 1
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin(_:)), keyEquivalent: "")
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit MacMon", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for item in menu.items where item.action != #selector(NSApplication.terminate(_:)) { item.target = self }

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc func openPopover() { if !popover.isShown { togglePopover() } }
    @objc func openBrowser() { NSWorkspace.shared.open(baseURL) }
    @objc func openActivityMonitor() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
    }

    @objc func togglePref(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let p = Pref(rawValue: raw) else { return }
        p.on.toggle()
        render()
    }

    @objc func toggleLogin(_ item: NSMenuItem) {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change Launch at Login"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }
}

// Command-line helpers: MacMon --login-on | --login-off | --login-status
let args = CommandLine.arguments
if let flag = args.first(where: { ["--login-on", "--login-off", "--login-status"].contains($0) }) {
    do {
        if flag == "--login-on" && SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
        if flag == "--login-off" && SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
    } catch {
        print("error: \(error.localizedDescription)")
        exit(1)
    }
    let names: [SMAppService.Status: String] = [.notRegistered: "not registered", .enabled: "enabled",
                                                .requiresApproval: "requires approval", .notFound: "not found"]
    print("Launch at Login: \(names[SMAppService.mainApp.status] ?? "unknown")")
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
