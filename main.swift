import AppKit
import SwiftUI
import IOKit

// StayAwake: menu bar app with two toggles:
//   Stay Awake      -> `pmset -a disablesleep 1/0`
//   Keep Screen On  -> `pmset -c/-b displaysleep 0` / previous values (adapter + battery);
//                      turns itself off when the lid closes while Stay Awake is on,
//                      and back on when the lid opens (only if the lid turned it off)
// Left-click the icon: opens a small panel with the two 3D toggles.
// Right-click the icon: menu with Quit.

// MARK: - Power settings

enum Power {
    /// Toggle 1: `pmset -a disablesleep` (never sleep, lid open or closed).
    static func isSleepDisabled() -> Bool {
        let out = run("/usr/bin/pmset", ["-g"]).output
        for line in out.split(separator: "\n") where line.contains("SleepDisabled") {
            return line.trimmingCharacters(in: .whitespaces).hasSuffix("1")
        }
        return false
    }

    static func setSleepDisabled(_ on: Bool) -> Bool {
        pmset([["-a", "disablesleep", on ? "1" : "0"]])
    }

    /// Toggle 2: the display never turns off, on power adapter AND battery.
    /// Same as System Settings → Lock Screen → "Turn display off … when inactive" = Never
    /// for both power sources.
    private struct Source { let section: String; let flag: String; let key: String; let fallback: Int }
    private static let sources = [
        Source(section: "AC",      flag: "-c", key: "savedACDisplaySleep",   fallback: 10),
        Source(section: "Battery", flag: "-b", key: "savedBattDisplaySleep", fallback: 2),
    ]

    /// Minutes before the display turns off for a power source ("AC" or "Battery"). 0 = never.
    static func displaySleep(_ section: String) -> Int? {
        let out = run("/usr/bin/pmset", ["-g", "custom"]).output
        var inSection = false
        for raw in out.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasSuffix("Power:") { inSection = line.hasPrefix(section); continue }
            if inSection, line.hasPrefix("displaysleep") {
                return Int(line.split(separator: " ").last ?? "")
            }
        }
        return nil
    }

    static func isScreenAlwaysOn() -> Bool {
        sources.allSatisfy { displaySleep($0.section) == 0 }
    }

    /// On: remember each source's timer, then set Never. Off: put the remembered timers back.
    static func setScreenAlwaysOn(_ on: Bool) -> Bool {
        let defaults = UserDefaults.standard
        var commands: [[String]] = []
        for s in sources {
            if on {
                if let current = displaySleep(s.section), current != 0 {
                    defaults.set(current, forKey: s.key)
                }
                commands.append([s.flag, "displaysleep", "0"])
            } else {
                let saved = defaults.object(forKey: s.key) as? Int ?? s.fallback
                commands.append([s.flag, "displaysleep", String(saved)])
            }
        }
        return pmset(commands)
    }

    /// True while the laptop lid is closed.
    static func isLidClosed() -> Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        let value = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString,
                                                    kCFAllocatorDefault, 0)?.takeRetainedValue()
        return (value as? Bool) ?? false
    }

    /// Runs pmset with each argument list. Returns true on success.
    private static func pmset(_ commands: [[String]]) -> Bool {
        // Passwordless path (sudoers rule for /usr/bin/pmset).
        if commands.allSatisfy({ run("/usr/bin/sudo", ["-n", "/usr/bin/pmset"] + $0).status == 0 }) {
            return true
        }
        // Fallback: standard macOS admin password prompt.
        let shell = commands.map { "/usr/bin/pmset " + $0.joined(separator: " ") }.joined(separator: "; ")
        var result = false
        DispatchQueue.main.sync {
            let script = "do shell script \"\(shell)\" with administrator privileges"
            var error: NSDictionary?
            NSAppleScript(source: script)?.executeAndReturnError(&error)
            result = (error == nil)
        }
        return result
    }

    @discardableResult
    static func run(_ path: String, _ args: [String]) -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do { try p.run() } catch { return (-1, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }
}

final class AwakeState: ObservableObject {
    @Published var sleepDisabled: Bool = Power.isSleepDisabled()
    @Published var screenAlwaysOn: Bool = Power.isScreenAlwaysOn()
    @Published var busy = false
    var onChange: (() -> Void)?

    func refresh() {
        sleepDisabled = Power.isSleepDisabled()
        screenAlwaysOn = Power.isScreenAlwaysOn()
        onChange?()
    }

    func toggleSleep() {
        flip(\.sleepDisabled, apply: Power.setSleepDisabled)
    }

    /// Called when the user clicks the Keep Screen On switch.
    func toggleScreen() {
        turnedOffByLid = false // the user's choice wins over any pending lid restore
        flip(\.screenAlwaysOn, apply: Power.setScreenAlwaysOn)
    }

    /// Lid closes while both toggles are on → turn Keep Screen On off
    /// (screen goes dark, timers come back, Mac stays awake).
    /// Lid opens → turn it back on, but only if the lid is what turned it off.
    private var lidWasClosed = Power.isLidClosed()
    private(set) var turnedOffByLid = false

    func checkLid() {
        guard !busy else { return } // try again on the next tick, so no change is missed
        let closed = Power.isLidClosed()
        guard closed != lidWasClosed else { return }
        lidWasClosed = closed

        if closed {
            if Power.isSleepDisabled() && Power.isScreenAlwaysOn() {
                turnedOffByLid = true
                screenAlwaysOn = true
                flip(\.screenAlwaysOn, apply: Power.setScreenAlwaysOn) // → off
            }
        } else if turnedOffByLid {
            turnedOffByLid = false
            if !Power.isScreenAlwaysOn() {
                screenAlwaysOn = false
                flip(\.screenAlwaysOn, apply: Power.setScreenAlwaysOn) // → back on
            }
        }
    }

    private func flip(_ key: ReferenceWritableKeyPath<AwakeState, Bool>, apply: @escaping (Bool) -> Bool) {
        guard !busy else { return }
        let target = !self[keyPath: key]
        busy = true
        self[keyPath: key] = target // animate immediately, roll back if it fails
        onChange?()
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = apply(target)
            DispatchQueue.main.async {
                self.busy = false
                if !ok { self[keyPath: key] = !target }
                self.refresh()
            }
        }
    }
}

// MARK: - 3D toggle

struct Toggle3D: View {
    var isOn: Bool
    var action: () -> Void

    private let w: CGFloat = 58, h: CGFloat = 32
    private var knob: CGFloat { h - 6 }
    private let onColor = Color(red: 0.20, green: 0.84, blue: 0.47)

    var body: some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            // Track: recessed groove
            Capsule()
                .fill(
                    LinearGradient(
                        colors: isOn
                            ? [onColor.opacity(0.75), onColor]
                            : [Color(white: 0.10), Color(white: 0.22)],
                        startPoint: .top, endPoint: .bottom)
                )
                .overlay(
                    // inner shadow at top edge
                    Capsule()
                        .stroke(Color.black.opacity(0.55), lineWidth: 2)
                        .blur(radius: 2)
                        .offset(y: 1.5)
                        .mask(Capsule())
                )
                .overlay(
                    // bottom rim highlight
                    Capsule()
                        .stroke(
                            LinearGradient(colors: [.clear, Color.white.opacity(0.18)],
                                           startPoint: .top, endPoint: .bottom),
                            lineWidth: 1)
                )
                .shadow(color: isOn ? onColor.opacity(0.55) : .clear, radius: 8)
                .frame(width: w, height: h)

            // Knob: raised sphere
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color.white, Color(white: 0.86), Color(white: 0.62)],
                        center: UnitPoint(x: 0.35, y: 0.28),
                        startRadius: 1, endRadius: knob * 0.75)
                )
                .overlay(
                    Circle().stroke(
                        LinearGradient(colors: [Color.white.opacity(0.9), Color.black.opacity(0.25)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.8)
                )
                .shadow(color: .black.opacity(0.45), radius: 3, x: 0, y: 2.5)
                .shadow(color: .black.opacity(0.25), radius: 0.5, x: 0, y: 0.5)
                .frame(width: knob, height: knob)
                .padding(3)
        }
        .frame(width: w, height: h)
        .contentShape(Capsule())
        .onTapGesture(perform: action)
        .animation(.spring(response: 0.32, dampingFraction: 0.68), value: isOn)
    }
}

struct PanelView: View {
    @ObservedObject var state: AwakeState

    var body: some View {
        VStack(spacing: 0) {
            row(isOn: state.sleepDisabled, action: state.toggleSleep,
                title: "Stay Awake",
                on: "On · never sleeps", off: "Off · normal sleep")
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)
                .padding(.horizontal, 18)
            row(isOn: state.screenAlwaysOn, action: state.toggleScreen,
                title: "Keep Screen On",
                on: "On · screen never turns off", off: "Off · screen turns off")
        }
        .padding(.vertical, 4)
        .frame(width: 250)
    }

    private func row(isOn: Bool, action: @escaping () -> Void,
                     title: String, on: String, off: String) -> some View {
        HStack(spacing: 14) {
            Toggle3D(isOn: isOn, action: action)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                Text(isOn ? on : off)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(isOn ? Color(red: 0.42, green: 0.88, blue: 0.62) : Color.white.opacity(0.5))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }
}

// MARK: - Floating panel

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var panel: FloatingPanel!
    private let state = AwakeState()
    private var clickMonitor: Any?
    private var timer: Timer?
    private var lidTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        state.onChange = { [weak self] in self?.updateIcon() }
        buildPanel()
        updateIcon()
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            guard let self = self, !self.state.busy else { return }
            self.state.refresh()
        }
        lidTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.state.checkLid()
        }
    }

    private func buildPanel() {
        panel = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 240, height: 70),
                              styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .transient]

        let blur = NSVisualEffectView()
        blur.material = .hudWindow
        blur.appearance = NSAppearance(named: .darkAqua)
        blur.state = .active
        blur.blendingMode = .behindWindow
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 18
        blur.layer?.masksToBounds = true

        let host = NSHostingView(rootView: PanelView(state: state))
        host.translatesAutoresizingMaskIntoConstraints = false
        blur.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: blur.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: blur.trailingAnchor),
            host.topAnchor.constraint(equalTo: blur.topAnchor),
            host.bottomAnchor.constraint(equalTo: blur.bottomAnchor),
        ])
        panel.contentView = blur
        panel.setContentSize(host.fittingSize)
    }

    private func updateIcon() {
        guard let button = statusItem.button else { return }
        // Icon follows the Stay Awake (sleep) toggle.
        let on = state.sleepDisabled
        let img = NSImage(systemSymbolName: on ? "cup.and.saucer.fill" : "moon.zzz",
                          accessibilityDescription: on ? "Stay Awake on" : "Stay Awake off")
        img?.isTemplate = true
        button.image = img
        button.toolTip = "Stay Awake: \(on ? "On" : "Off")  ·  Keep Screen On: \(state.screenAlwaysOn ? "On" : "Off")"
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showMenu()
        } else {
            panel.isVisible ? hidePanel() : showPanel()
        }
    }

    private func showPanel() {
        state.refresh()
        guard let button = statusItem.button, let win = button.window else { return }
        let r = win.convertToScreen(button.convert(button.bounds, to: nil))
        let size = panel.frame.size
        var x = r.midX - size.width / 2
        if let screen = win.screen {
            x = min(max(x, screen.visibleFrame.minX + 8), screen.visibleFrame.maxX - size.width - 8)
        }
        panel.setFrameOrigin(NSPoint(x: x, y: r.minY - size.height - 6))
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.makeKey()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = 1 }

        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.hidePanel()
        }
    }

    private func hidePanel() {
        if let m = clickMonitor { NSEvent.removeMonitor(m); clickMonitor = nil }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.12; panel.animator().alphaValue = 0 },
                                             completionHandler: { [weak self] in self?.panel.orderOut(nil) })
    }

    private func showMenu() {
        hidePanel()
        let menu = NSMenu()
        let quit = NSMenuItem(title: "Quit StayAwake", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
