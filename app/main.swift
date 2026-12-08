// Latte Night v3.1 - menu-bar coffee cup for the claude-lid-awake watcher.
// Pull a glass coffee cup down from the menu bar to choose a time. While that time runs, the Mac may stay
// awake with the lid closed: only while an AI you chose (Claude, GPT) is actually working (the default),
// or for the whole timer, whatever the AI does (the mode cards at the top of the menu).
//
// State: the armed window (its end, or "inf") lives in user defaults; which AIs to listen to is two
// separate preferences. The root watcher reads one flag file per AI, each carrying the window's end
// (epoch seconds, or "inf"), so a timer still ends on time if this app is closed or crashes.
// The AI switches only choose which flags exist. They never change the time and never arm or disarm.
// Whole timer adds one more flag, "whole", with the same end; the watcher then ignores the AI.
import AppKit
import ServiceManagement

let env = ProcessInfo.processInfo.environment
let home = FileManager.default.homeDirectoryForCurrentUser.path
/// Developer demos (AWAKE_DEMO) never touch the real flags or settings unless pointed at them on purpose.
let demoRun = env["AWAKE_DEMO"] != nil
var flagDir = env["AWAKE_FLAGDIR"] ?? (demoRun ? NSTemporaryDirectory() + "latte-night-demo-flags"
                                               : home + "/Library/Application Support/ClaudeLidAwake")
let daemonPlist = "/Library/LaunchDaemons/com.elyagol.claude-lid-awake.plist"
/// Read only (to learn what the installed watcher supports). AWAKE_WATCHER points a developer run at another copy.
var daemonScript = env["AWAKE_WATCHER"] ?? "/usr/local/libexec/claude-lid-awake.sh"
let statePath = "/var/run/claude-lid-awake.state"
/// Developer runs can keep their settings apart from the installed app's (AWAKE_DEFAULTS=<suite name>).
var defaults: UserDefaults = env["AWAKE_DEFAULTS"].flatMap { UserDefaults(suiteName: $0) }
    ?? (demoRun ? UserDefaults(suiteName: "latte-night-demo")! : .standard)

func run(_ cmd: String, _ args: [String]) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: cmd)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = Pipe()
    do { try p.run() } catch { return "" }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(data: data, encoding: .utf8) ?? ""
}

struct Target {
    let key: String        // flag file name, and the preference "watch.<key>"
    let title: String      // shown in the menu
    let short: String      // in status lines: "while Claude works"
    let processes: String  // regex of process names as pmset prints them
    let defaultOn: Bool
}
let claude = Target(key: "claude", title: "Claude", short: "Claude", processes: "Claude", defaultOn: true)
let gpt = Target(key: "gpt", title: "GPT (ChatGPT, Codex)", short: "GPT", processes: "ChatGPT|Codex", defaultOn: false)
/// Not an AI: the Whole timer flag. Same file format (the window's end), read by a v3.1+ watcher.
let wholeFlag = Target(key: "whole", title: "Whole timer", short: "", processes: "", defaultOn: false)

// MARK: menu controls

/// Glass toggle: frosted capsule, espresso inner track when on, a clear glass knob.
final class GlassSwitch: NSView {
    var isOn: Bool { didSet { update(animated: true) } }
    var isEnabledSwitch = true { didSet { alphaValue = isEnabledSwitch ? 1 : 0.4 } }
    var onChange: ((Bool) -> Void)?
    private let outer = CALayer(), track = CAGradientLayer(), knob = CAGradientLayer()

    init(frame: NSRect, on: Bool) {
        isOn = on
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        let tw: CGFloat = 50, th: CGFloat = 28
        outer.frame = CGRect(x: (frame.width - tw) / 2, y: (frame.height - th) / 2, width: tw, height: th)
        outer.cornerRadius = th / 2
        outer.borderWidth = 0.5
        track.frame = outer.bounds.insetBy(dx: 4, dy: 4); track.cornerRadius = 10
        knob.frame = CGRect(x: 0, y: 0, width: 34, height: th); knob.cornerRadius = th / 2
        knob.colors = [CGColor(gray: 1, alpha: 0.95), CGColor(gray: 1, alpha: 0.7)]
        knob.borderColor = CGColor(gray: 1, alpha: 0.9); knob.borderWidth = 1
        knob.shadowColor = rgba(40, 20, 8, 1); knob.shadowOpacity = 0.25; knob.shadowRadius = 4; knob.shadowOffset = CGSize(width: 0, height: -3)
        outer.addSublayer(track); outer.addSublayer(knob)
        layer?.addSublayer(outer)
        update(animated: false)
        setAccessibilityElement(true)
        setAccessibilityRole(.checkBox)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func update(animated: Bool) {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? 0.28 : 0)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.3, 1.3, 0.5, 1))
        outer.backgroundColor = CGColor(gray: dark ? 1 : 0.5, alpha: dark ? 0.14 : 0.16)
        outer.borderColor = CGColor(gray: 1, alpha: dark ? 0.3 : 0.7)
        knob.frame.origin.x = isOn ? 16 : 0
        track.colors = isOn ? [hex(0x5A3926), hex(0x3B2418)] : [CGColor(gray: 0.5, alpha: 0.34), CGColor(gray: 0.5, alpha: 0.34)]
        CATransaction.commit()
        setAccessibilityValue(isOn ? 1 : 0)
    }
    override func viewDidChangeEffectiveAppearance() { update(animated: false) }
    override func mouseUp(with e: NSEvent) {
        guard isEnabledSwitch else { return }
        isOn.toggle()
        onChange?(isOn)
    }
    override func mouseDown(with e: NSEvent) {}
    override func accessibilityPerformPress() -> Bool {
        guard isEnabledSwitch else { return false }
        isOn.toggle(); onChange?(isOn); return true
    }
}

/// One duration chip in the menu. A real button for VoiceOver.
final class Chip: NSView {
    let title: String
    let current: Bool
    var onPick: (() -> Void)?
    private var hover = false { didSet { needsDisplay = true } }
    private let font = NSFont.systemFont(ofSize: 12)
    private let fontCur = NSFont.systemFont(ofSize: 12, weight: .semibold)

    init(title: String, current: Bool) {
        self.title = title; self.current = current
        super.init(frame: .zero)
        let sz = (title as NSString).size(withAttributes: [.font: current ? fontCur : font])
        frame = NSRect(x: 0, y: 0, width: ceil(sz.width) + 18, height: 24)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title == "∞" ? "No limit" : title)
        if current { setAccessibilitySelected(true) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { hover = true }
    override func mouseExited(with e: NSEvent) { hover = false }
    override func mouseDown(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) { onPick?() }
    override func accessibilityPerformPress() -> Bool { onPick?(); return true }
    override func draw(_ r: NSRect) {
        let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let path = NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12)
        let fg: NSColor
        if current {
            // active chip: espresso with cream text, inverted on a dark menu
            let g = dark ? NSGradient(starting: NSColor(srgbRed: 1, green: 0xF7 / 255.0, blue: 0xE8 / 255.0, alpha: 1), ending: NSColor(cgColor: hex(0xF3E4CC))!)
                         : NSGradient(starting: NSColor(cgColor: hex(0x58382A))!, ending: NSColor(cgColor: hex(0x3B2418))!)
            g?.draw(in: path, angle: -90)
            fg = dark ? NSColor(cgColor: hex(0x2A1810))! : NSColor(cgColor: hex(0xF3E4CC))!
        } else {
            let a: CGFloat = hover ? 0.3 : 0.15
            (solid ? (dark ? NSColor(white: 0.30, alpha: 1) : NSColor(white: 0.86, alpha: 1)) : NSColor(white: 0.5, alpha: a)).setFill()
            path.fill()
            if !solid { NSColor(white: 1, alpha: 0.4).setStroke(); let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25), xRadius: 11.75, yRadius: 11.75); ring.lineWidth = 0.5; ring.stroke() }
            fg = .labelColor
        }
        let attrs: [NSAttributedString.Key: Any] = [.font: current ? fontCur : font, .foregroundColor: fg]
        let t = title as NSString
        let sz = t.size(withAttributes: attrs)
        t.draw(at: NSPoint(x: (bounds.width - sz.width) / 2, y: (bounds.height - sz.height) / 2), withAttributes: attrs)
    }
}

/// The press on the status item. Left press + move past the slop = the pull (the main interaction).
/// A left press that never moves only nudges (the cup shows how to pull). It never toggles anything.
/// Right-click or Control-click opens the menu.
/// Two input paths feed one state machine, because on some menu bars the item's own mouseDown only
/// arrives after the button is already up:
///  - the view's own mouseDown, which then owns the press with an event-tracking loop;
///  - a global mouse monitor, which sees the press in real time when the system routes it elsewhere first.
final class StatusTracker: NSView {
    weak var app: AppDelegate?
    private var downAt: CGPoint? = nil
    private var dragging = false
    private var viaMonitor = false
    private var lastFinish: TimeInterval = 0
    private var monitor: Any?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { return true }
    override func hitTest(_ p: NSPoint) -> NSView? { return frame.contains(p) ? self : nil }

    func installMonitor() {
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] e in
            self?.global(e)
        }
    }
    private func iconRectCocoa() -> NSRect? {
        guard let w = window else { return nil }
        return w.convertToScreen(convert(bounds, to: nil))
    }
    private func global(_ e: NSEvent) {
        guard let app, !app.demoPointer else { return }
        let p = NSEvent.mouseLocation
        switch e.type {
        case .leftMouseDown:
            guard downAt == nil, let r = iconRectCocoa(), r.insetBy(dx: -2, dy: -2).contains(p) else { return }
            if e.modifierFlags.contains(.control) || !app.installed { return }
            viaMonitor = true
            start(GSpace.fromCocoa(p))
        case .leftMouseDragged:
            if viaMonitor { track(GSpace.fromCocoa(p)) }
        case .leftMouseUp:
            if viaMonitor { track(GSpace.fromCocoa(p)); finishPress() }
        default: break
        }
    }
    private func start(_ g: CGPoint) {
        app?.drag.abortHint()            // a real press stops the hint at once
        downAt = g
        dragging = false
        app?.item.button?.highlight(true)
        SoundBox.shared.warm()
    }

    override func mouseDown(with e: NSEvent) {
        let age = ProcessInfo.processInfo.systemUptime - e.timestamp
        let held = (NSEvent.pressedMouseButtons & 1) != 0
        if viaMonitor { return }                                   // the monitor already owns this press
        if ProcessInfo.processInfo.systemUptime - lastFinish < 0.4 { return }   // late echo of a press the monitor finished
        if e.modifierFlags.contains(.control) || app?.installed == false { app?.openMenu(); return }
        start(GSpace.fromCocoa(NSEvent.mouseLocation))
        if app?.demoPointer == true { return }   // developer demo feeds mouseDragged/mouseUp itself
        // The button is already up: this press arrived late. Never start a pull from a released button,
        // or a pointer that moved after the release would commit a step nobody asked for.
        if !held { finishPress(); return }
        while downAt != nil && !viaMonitor {
            let ev = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: Date(timeIntervalSinceNow: 1.0 / 60),
                                     inMode: .eventTracking, dequeue: true)
            let up = ev?.type == .leftMouseUp || (NSEvent.pressedMouseButtons & 1) == 0
            track(GSpace.fromCocoa(NSEvent.mouseLocation))
            if up { finishPress() }
        }
    }
    private func track(_ g: CGPoint) {
        guard let d0 = downAt, let app else { return }
        if !dragging && hypot(g.x - d0.x, g.y - d0.y) > Tok.slop {
            dragging = true
            app.item.button?.highlight(false)
            app.drag.begin(iconG: app.iconCenterG(), mouseG: g)
        }
        if dragging { app.drag.move(to: g) }
    }
    private func finishPress() {
        guard downAt != nil, let app else { return }
        downAt = nil
        viaMonitor = false
        lastFinish = ProcessInfo.processInfo.systemUptime
        app.item.button?.highlight(false)
        if dragging {
            dragging = false
            app.drag.release()
        } else {
            DispatchQueue.main.async { app.showHint() }
        }
    }
    override func mouseDragged(with e: NSEvent) {
        guard let app, app.demoPointer else { return }
        track(GSpace.fromCocoa(app.demoMouse))
    }
    override func mouseUp(with e: NSEvent) {
        guard let app, app.demoPointer else { return }
        finishPress()
    }
    override func rightMouseDown(with e: NSEvent) { app?.openMenu() }
}

// MARK: the app

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, DragHost {
    lazy var item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let menu = NSMenu()
    let drag = DragEngine()
    var timer: Timer?
    var steamTimer: Timer?
    var tracker: StatusTracker!
    var flourishing = false
    var dragUp = false
    var knownOn = false
    var keyMonitor: Any?
    var statusItemRow: NSMenuItem?
    var preview: (level: CGFloat, step: Int, steam: Bool)? = nil

    var installed: Bool { FileManager.default.fileExists(atPath: daemonPlist) }
    private var scriptText: String { (try? String(contentsOfFile: daemonScript, encoding: .utf8)) ?? "" }
    /// v2+ watcher understands the GPT switch; v1 only reads the old "enabled" file.
    var supportsGPT: Bool { scriptText.contains("(gpt") }
    /// v3 watcher honours the expiry inside each flag file.
    var supportsTimer: Bool { scriptText.contains("expiry") }
    /// v3.1 watcher keeps the Mac awake for the whole timer when the "whole" flag is live.
    var supportsWhole: Bool { scriptText.contains("expiry, whole") }
    var holding: Bool { (try? String(contentsOfFile: statePath, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) == "1" }
    var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    // MARK: which AIs to listen to (never touches the time)

    func watching(_ t: Target) -> Bool {
        if defaults.object(forKey: "watch." + t.key) == nil { return t.defaultOn }
        return defaults.bool(forKey: "watch." + t.key)
    }
    func setWatching(_ t: Target, _ on: Bool) { defaults.set(on, forKey: "watch." + t.key); syncFlags() }
    /// Targets this watcher can serve.
    var targets: [Target] { supportsGPT || !installed ? [claude, gpt] : [claude] }
    var watched: [Target] { targets.filter { watching($0) } }
    var aiName: String {
        let w = watched
        if w.count == 2 { return "Claude or GPT" }
        return w.first?.short ?? "Claude"
    }

    // MARK: the mode (While AI works / Whole timer). Never touches the time.

    var mode: Mode { Mode(rawValue: defaults.string(forKey: "mode") ?? "") ?? .ai }
    func setMode(_ m: Mode) { defaults.set(m.rawValue, forKey: "mode"); syncFlags() }
    /// What the installed watcher will actually do. An older watcher cannot do Whole timer, so it stays
    /// on While AI works until it is updated.
    var effectiveMode: Mode { mode == .whole && (supportsWhole || !installed) ? .whole : .ai }

    // MARK: the armed window

    /// The window's end: nil = off, .infinity = no cap.
    var armedEnd: Double? {
        guard let v = defaults.object(forKey: "armedEnd") as? Double, v != 0 else { return nil }
        return v < 0 ? .infinity : v
    }
    var armed: Bool {
        guard let e = armedEnd else { return false }
        return e.isInfinite || e > Date().timeIntervalSince1970
    }
    var timerTotalSec: Double { defaults.double(forKey: "timerTotalSec") }

    /// Arm a new window of `minutes` from now (a new total, never an add-on).
    func arm(minutes: Double) {
        let end = minutes.isInfinite ? Double.infinity : Date().timeIntervalSince1970 + minutes * 60
        defaults.set(end.isInfinite ? -1 : end, forKey: "armedEnd")
        defaults.set(minutes.isInfinite ? 0 : minutes * 60, forKey: "timerTotalSec")
        defaults.set(minutes.isInfinite ? "inf" : String(Int(minutes)), forKey: "lastDuration")
        syncFlags()
        dbg("armed \(minutes) end \(end) flags \(watched.map { flagPath($0) })")
        knownOn = true
    }
    func allOff() {
        defaults.set(0, forKey: "armedEnd")
        for t in [claude, gpt, wholeFlag] { removeFlag(t) }
        if installed && !supportsGPT { try? FileManager.default.removeItem(atPath: flagDir + "/claude") }
        knownOn = false
    }

    // MARK: flag files (what the root watcher reads)

    func flagPath(_ t: Target) -> String {
        if t.key == "claude" && installed && !supportsGPT { return flagDir + "/enabled" }
        return flagDir + "/" + t.key
    }
    /// Expiry in a flag: nil = no flag, .infinity = no cap.
    func flagExpiry(_ t: Target) -> Double? {
        guard let data = FileManager.default.contents(atPath: flagPath(t)) else { return nil }
        let s = String(decoding: data.prefix(32), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty || s == "inf" { return .infinity }
        return Double(s) ?? 0
    }
    func writeFlag(_ t: Target, end: Double) {
        try? FileManager.default.createDirectory(atPath: flagDir, withIntermediateDirectories: true)
        let s = end.isInfinite ? "inf" : String(Int(end.rounded()))
        FileManager.default.createFile(atPath: flagPath(t), contents: (s + "\n").data(using: .utf8))
    }
    func removeFlag(_ t: Target) { try? FileManager.default.removeItem(atPath: flagPath(t)) }
    /// Make the flag files match the armed window, the AI switches and the mode. Writes only on a difference.
    func syncFlags() {
        let end = armed ? armedEnd : nil
        for t in [claude, gpt, wholeFlag] {
            let serve = t.key == wholeFlag.key ? effectiveMode == .whole : targets.contains { $0.key == t.key } && watching(t)
            if let end, serve {
                let cur = flagExpiry(t)
                let same = cur.map { $0.isInfinite ? end.isInfinite : (end.isFinite && abs($0 - end) < 1) } ?? false
                if !same { writeFlag(t, end: end) }
            } else if FileManager.default.fileExists(atPath: flagPath(t)) {
                removeFlag(t)
            }
        }
    }
    /// The app was called Claude Awake (bundle com.elyagol.claude-awake) up to v3. On the first run under the
    /// new name, carry its settings over, so a renamed app keeps the user's choices.
    func migratePrefs() {
        guard defaults === UserDefaults.standard, Brand.bundleID != Brand.legacyBundleID,
              !defaults.bool(forKey: "prefsMigrated"), let old = UserDefaults(suiteName: Brand.legacyBundleID) else { return }
        for k in ["armedEnd", "timerTotalSec", "lastDuration", "watch.claude", "watch.gpt", "showRemaining", "pourSound", "mode"]
            where defaults.object(forKey: k) == nil {
            if let v = old.object(forKey: k) { defaults.set(v, forKey: k) }
        }
        defaults.set(true, forKey: "prefsMigrated")
    }
    /// First run after v2: adopt a window and switch choices that v2 left in the flag files.
    func migrateFromFlags() {
        guard defaults.object(forKey: "armedEnd") == nil else { return }
        let now = Date().timeIntervalSince1970
        var ends: [Double] = []
        var any = false
        for t in targets {
            guard let e = flagExpiry(t) else { continue }
            any = true
            defaults.set(true, forKey: "watch." + t.key)
            if e > now { ends.append(e) }
        }
        if any { for t in targets where flagExpiry(t) == nil { defaults.set(false, forKey: "watch." + t.key) } }
        if let e = ends.max() { defaults.set(e.isInfinite ? -1 : e, forKey: "armedEnd") } else { defaults.set(0, forKey: "armedEnd") }
    }

    // MARK: lifecycle

    func applicationDidFinishLaunching(_ n: Notification) {
        menu.delegate = self
        drag.host = self
        // developer runs: AWAKE_APPEARANCE=dark|light draws the app (and its menu) in that look
        if let ap = env["AWAKE_APPEARANCE"] { NSApp.appearance = NSAppearance(named: ap == "dark" ? .darkAqua : .aqua) }
        defaults.register(defaults: ["showRemaining": true])
        if let b = item.button {
            b.imagePosition = .imageLeft
            tracker = StatusTracker(frame: b.bounds)
            tracker.autoresizingMask = [.width, .height]
            tracker.app = self
            b.addSubview(tracker)
            tracker.installMonitor()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { SoundBox.shared.prepare() }
        }
        migratePrefs()
        // set up once by the installer when the old app opened at login: the new name takes its place
        if CommandLine.arguments.contains("--open-at-login") && SMAppService.mainApp.status != .enabled {
            try? SMAppService.mainApp.register()
        }
        migrateFromFlags()
        // A timer found already expired at launch ends silently.
        if !armed { allOff() } else { syncFlags() }
        knownOn = armed
        refreshIcon()
        timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.heartbeat() }
        RunLoop.main.add(timer!, forMode: .common)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if e.keyCode == 53, let self, self.drag.active { self.drag.cancel(); return nil }
            return e
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refreshIcon(force: true)
        }
        if let demo = env["AWAKE_DEMO"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.runDemo(demo) }
        }
        let args = CommandLine.arguments
        if !defaults.bool(forKey: "v3HintShown") && !args.contains("--no-hint") && env["AWAKE_DEMO"] == nil {
            defaults.set(true, forKey: "v3HintShown")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in self?.showHint() }
        }
    }

    func heartbeat() {
        let on = armed
        if knownOn && !on && !dragUp {
            // the window ran out: clean up, Pop, the cup drains
            allOff()
            SoundBox.shared.pop()
            flourish([0.12, 0.04, 0])
        } else {
            syncFlags()
        }
        knownOn = on
        refreshIcon()
    }

    /// Centre of the cup image in G.
    func iconCenterG() -> CGPoint {
        guard let b = item.button, let w = b.window else { return .zero }
        let ir = (b.cell as? NSButtonCell)?.imageRect(forBounds: b.bounds) ?? NSRect(x: 4, y: (b.bounds.height - 18) / 2, width: 18, height: 18)
        let r = w.convertToScreen(b.convert(ir, to: nil))
        return GSpace.fromCocoa(CGPoint(x: r.midX, y: r.midY))
    }

    // MARK: clicks

    func openMenu() {
        if drag.active { drag.abortHint(); if drag.active { return } }
        item.menu = menu
        dbg("menu opened")
        item.button?.performClick(nil)
    }
    func menuDidClose(_ m: NSMenu) {
        item.menu = nil; statusItemRow = nil; statusLabel = nil; statusTopY = nil; modeCards = nil; switchRows = []; wholeUpdateItems = []; durationItem = nil
        if let k = menuKeyMonitor { NSEvent.removeMonitor(k); menuKeyMonitor = nil }
    }
    func menuWillOpen(_ m: NSMenu) {
        // left and right arrows switch the mode while the menu is open (the menu keeps up and down)
        guard menuKeyMonitor == nil else { return }
        menuKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if let cards = self?.modeCards, e.modifierFlags.intersection([.command, .control, .option]).isEmpty, cards.handleArrow(e) { return nil }
            return e
        }
    }

    func showHint() {
        guard !drag.active, item.button?.window != nil, installed else { return }
        drag.hint(iconG: iconCenterG())
    }

    // MARK: DragHost

    func dbg(_ m: String) { if env["AWAKE_DEMO"] != nil { FileHandle.standardError.write((m + "\n").data(using: .utf8)!) } }
    func dragBegan() { dbg("began"); dragUp = true }
    func dragEnded() { dbg("ended"); dragUp = false; preview = nil; refreshIcon(force: true) }
    func dragCommitted(minutes: Double) {
        dbg("committed \(minutes)")
        arm(minutes: minutes)
        preview = nil
        refreshIcon(force: true)
    }
    func dragPreview(level: CGFloat, step: Int, steam: Bool) {
        preview = (level, step, steam)
        refreshIcon()
    }

    // MARK: icon

    func flourish(_ fracs: [CGFloat]) {
        flourishing = true
        for (i, f) in fracs.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.095 * Double(i)) { self.item.button?.image = CupIcon.image(frac: f) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.095 * Double(fracs.count) + 0.04) {
            self.flourishing = false; self.refreshIcon(force: true)
        }
    }

    func hhmm(_ t: Double) -> String {
        let f = DateFormatter(); f.timeStyle = .short; f.dateStyle = .none
        return f.string(from: Date(timeIntervalSince1970: t))
    }
    var untilText: String {
        guard let end = armedEnd else { return "" }
        return end.isInfinite ? "with no time limit" : "until " + hhmm(end)
    }
    var remainingMinutes: Double? {
        guard armed, let end = armedEnd else { return nil }
        if end.isInfinite { return .infinity }
        return max(0, end - Date().timeIntervalSince1970) / 60
    }
    /// Menu-bar text: 42m, 1:42, 2h, ∞.
    func remainingShort() -> String {
        guard let m0 = remainingMinutes else { return "" }
        if m0.isInfinite { return "∞" }
        let m = Int(ceil(m0))
        if m >= 60 { return m % 60 == 0 ? "\(m / 60)h" : "\(m / 60):" + String(format: "%02d", m % 60) }
        return "\(m)m"
    }

    /// Infinity steam: 12 frames at 10 fps on the status button. Off with Reduce Motion, and while the
    /// menu bar cannot be seen.
    func updateSteamTimer(_ want: Bool) {
        if want && steamTimer == nil {
            let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.refreshIcon() }
            RunLoop.main.add(t, forMode: .common); steamTimer = t
        } else if !want, let t = steamTimer { t.invalidate(); steamTimer = nil }
    }
    var barVisible: Bool { item.button?.window?.occlusionState.contains(.visible) ?? true }

    func refreshIcon(force: Bool = false) {
        guard let b = item.button else { return }
        if flourishing { return }
        let image: NSImage
        var tip: String, ax: String
        var steamOn = false
        let now = CACurrentMediaTime()
        // the time beside the cup: live step while pulling, else time left
        var txt = ""
        if let p = preview, p.step >= 0 { txt = Tok.barShort(Tok.steps[p.step].minutes) }
        else if installed && defaults.bool(forKey: "showRemaining") { txt = remainingShort() }
        let cue = BarCue.decide(pulling: preview != nil, installed: installed, armed: armed, mode: effectiveMode, text: txt)
        let saucer = cue.saucerWidth
        if let p = preview {
            image = CupIcon.image(frac: p.level, steam: p.steam && !reduceMotion ? CGFloat((now / 3.6).truncatingRemainder(dividingBy: 1)) : nil)
            tip = Brand.name; ax = Brand.name
        } else if !installed {
            image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil) ?? CupIcon.image(frac: 0)
            tip = "\(Brand.name) - not installed"; ax = "\(Brand.name), not installed"
        } else if !armed {
            image = CupIcon.image(frac: 0)
            tip = "\(Brand.name) - off, normal sleep\nDrag: pick a time · Right-click: menu"
            ax = "\(Brand.name), off"
        } else {
            let end = armedEnd ?? .infinity
            if end.isInfinite {
                steamOn = !reduceMotion && barVisible
                image = CupIcon.image(frac: 1, steam: reduceMotion ? 0.3 : (steamOn ? CGFloat((now / 3.6).truncatingRemainder(dividingBy: 1)) : 0.3),
                                      saucerWidth: saucer)
            } else {
                // the level burns down: the remaining time on the same ladder as the pull
                image = CupIcon.image(frac: CupIcon.frac(minutes: CGFloat(remainingMinutes ?? 0)), saucerWidth: saucer)
            }
            if effectiveMode == .whole {
                tip = end.isInfinite ? "\(Brand.name) - awake with no time limit, whatever the AI does"
                                     : "\(Brand.name) - awake until \(hhmm(end)), whatever the AI does"
            } else {
                tip = end.isInfinite ? "\(Brand.name) - on with no time limit, awake only while \(aiName) works"
                                     : "\(Brand.name) - on until \(hhmm(end)), awake only while \(aiName) works"
            }
            ax = end.isInfinite ? "\(Brand.name), on with no time limit" : "\(Brand.name), on until \(hhmm(end))"
            if effectiveMode == .whole { ax += ", Whole timer" }
        }
        updateSteamTimer(steamOn || (preview?.steam ?? false))
        if b.image !== image || force { b.image = image }
        if txt.isEmpty {
            if b.attributedTitle.length > 0 { b.attributedTitle = NSAttributedString(string: "") }
        } else {
            // Whole timer: a thin line under the time (not while pulling, where the text is a preview)
            let a = BarTitle.make(txt, underline: cue.underline)
            if !b.attributedTitle.isEqual(to: a) { b.attributedTitle = a }
        }
        if b.toolTip != tip { b.toolTip = tip }
        b.setAccessibilityLabel(ax)
        b.setAccessibilityHelp("Drag down to pick a time. Right-click for the menu.")
    }

    // MARK: menu

    func statusLine(_ assertions: String) -> String {
        Caption.text(installed: installed, armed: armed, end: armedEnd, mode: effectiveMode,
                     watched: watched.map { $0.short }, busy: watched.filter { working($0, assertions) }.map { $0.short },
                     hhmm: hhmm)
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        let a = run("/usr/bin/pmset", ["-g", "assertions"])
        let s = NSMenuItem()
        // the mode cards come first, with the status line under them as their caption
        s.view = installed ? modeRow(statusLine(a)) : statusRow(statusLine(a))
        statusItemRow = s
        m.addItem(s)
        m.addItem(.separator())

        if installed {
            let r1 = NSMenuItem(); r1.view = switchRow(claude, enabled: true, note: "Even with the lid closed")
            m.addItem(r1)
            let r2 = NSMenuItem()
            r2.view = switchRow(gpt, enabled: supportsGPT, note: supportsGPT ? "While ChatGPT or Codex work" : "Needs a small update - see below")
            m.addItem(r2)
            switchRows = [r1.view, r2.view].compactMap { $0 }
            dimSwitches()
            m.addItem(.separator())
            let d = NSMenuItem(); d.view = durationRow()
            m.addItem(d); durationItem = d
            m.addItem(.separator())
            if !supportsTimer {
                let u = NSMenuItem(title: "Update to turn on the timer and GPT (asks for your password once)", action: #selector(install), keyEquivalent: "")
                u.target = self; m.addItem(u)
                m.addItem(.separator())
            } else {
                updateWholeRow(in: m)
            }
        } else {
            let i = NSMenuItem(title: "Install (once, asks for your password)", action: #selector(install), keyEquivalent: "")
            i.target = self; m.addItem(i)
            m.addItem(.separator())
        }

        let login = NSMenuItem(title: "Open automatically when the Mac starts", action: #selector(toggleLogin), keyEquivalent: "")
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off; login.target = self
        m.addItem(login)
        let rem = NSMenuItem(title: "Show time left in the menu bar", action: #selector(toggleRemaining), keyEquivalent: "")
        rem.state = defaults.bool(forKey: "showRemaining") ? .on : .off; rem.target = self
        m.addItem(rem)
        m.addItem(.separator())
        if installed {
            let r = NSMenuItem(title: "Remove tool", action: #selector(uninstall), keyEquivalent: "")
            r.target = self; m.addItem(r)
        }
        let q = NSMenuItem(title: "Close widget", action: #selector(quit), keyEquivalent: "q")
        q.target = self; m.addItem(q)
    }

    func working(_ t: Target, _ assertions: String) -> Bool {
        assertions.range(of: "\\((\(t.processes))\\).*(NoIdleSleepAssertion|PreventUserIdleSystemSleep|PreventSystemSleep)",
                         options: .regularExpression) != nil
    }

    static let rowW: CGFloat = 352   // the menu width the v3.1 design is drawn at

    /// Captions and sub-captions use the normal label colour: secondaryLabelColor measured about 3.9:1 at
    /// 11 pt on the light menu, and a disabled menu item about 1.9:1.
    static let captionColor = NSColor.labelColor
    var statusLabel: NSTextField?
    /// The status line at the top of the menu: plain text, not a disabled item, so it stays readable.
    func statusRow(_ text: String) -> NSView {
        let W = AppDelegate.rowW
        let l = NSTextField(wrappingLabelWithString: text)
        l.font = .systemFont(ofSize: 13); l.textColor = AppDelegate.captionColor
        l.preferredMaxLayoutWidth = W - 36
        // always room for two lines: the text can grow while the menu is open (a switch, an AI starting)
        l.stringValue = "Ag\nAg"
        let two = ceil(l.fittingSize.height)
        let v = NSView(frame: NSRect(x: 0, y: 0, width: W, height: two + 8))
        v.addSubview(l); statusLabel = l; statusTopY = nil
        setStatus(text)
        v.setAccessibilityElement(false)
        return v
    }

    /// Sets the status text: centred vertically in its own two-line row, or hung from the top of the
    /// caption area under the mode cards.
    func setStatus(_ text: String) {
        guard let l = statusLabel, let v = l.superview else { return }
        l.stringValue = text
        if let top = statusTopY {
            let h = min(top, ceil(l.fittingSize.height))
            l.frame = NSRect(x: 18, y: top - h, width: v.bounds.width - 36, height: h)
            return
        }
        let h = min(v.bounds.height - 8, ceil(l.fittingSize.height))
        l.frame = NSRect(x: 18, y: (v.bounds.height - h) / 2, width: v.bounds.width - 36, height: h)
    }

    // MARK: mode cards

    var statusTopY: CGFloat?
    var modeCards: ModeCards?
    var switchRows: [NSView] = []
    var wholeUpdateItems: [NSMenuItem] = []
    var durationItem: NSMenuItem?
    var menuKeyMonitor: Any?
    static let captionFont = NSFont.systemFont(ofSize: 12)

    /// The two cards, then the status line under them as their caption: 12 pt at 72%, 8 pt under the
    /// cards, a 30 pt block. Every final caption is one line at this width (the self-test checks it).
    func modeRow(_ text: String) -> NSView {
        let W = AppDelegate.rowW
        let l = NSTextField(wrappingLabelWithString: "Ag")
        l.font = AppDelegate.captionFont
        l.textColor = AppDelegate.captionColor
        l.alphaValue = 0.72          // on the view, so the colour stays dynamic (light / dark)
        l.preferredMaxLayoutWidth = W - 36
        let padTop: CGFloat = 4, cardH = ModeCard.height, capTop: CGFloat = 8, capBottom: CGFloat = 2
        let one = ceil(l.fittingSize.height)
        // Every caption is one line with a 24- or 12-hour English clock ("10:48 AM" is the widest, 292 of
        // 316 pt). A few locales write the time with long day-period words and would still wrap; only on
        // such a Mac the block reserves a second line, so the text never clips.
        var lineArea = one
        for h in [10, 12, 22] {
            var c = DateComponents(); c.hour = h; c.minute = 48
            l.stringValue = Caption.text(installed: true, armed: true, end: Calendar.current.date(from: c)?.timeIntervalSince1970 ?? 0,
                                         mode: .ai, watched: ["Claude"], busy: ["Claude"], hhmm: hhmm)
            lineArea = max(lineArea, ceil(l.fittingSize.height))
        }
        lineArea = max(20, lineArea)
        let H = padTop + cardH + capTop + lineArea + capBottom
        let v = NSView(frame: NSRect(x: 0, y: 0, width: W, height: H))
        let cards = ModeCards(width: W, mode: mode)
        cards.frame.origin = NSPoint(x: 0, y: H - padTop - cardH - 3)
        cards.onPick = { [weak self] m in self?.modeChanged(m) }
        v.addSubview(cards); modeCards = cards
        v.addSubview(l); statusLabel = l
        statusTopY = H - padTop - cardH - capTop
        setStatus(text)
        return v
    }

    /// Whole timer ignores the AI: the AI switches dim to 45% there, still clickable, their state kept.
    func dimSwitches() {
        for r in switchRows { r.alphaValue = mode == .whole ? 0.45 : 1 }
    }

    /// An older watcher cannot do Whole timer: offer the update while Whole timer is chosen.
    func updateWholeRow(in m: NSMenu) {
        let want = installed && supportsTimer && !supportsWhole && mode == .whole
        if want && wholeUpdateItems.isEmpty {
            let u = NSMenuItem(title: "Update for Whole timer (asks password once)", action: #selector(install), keyEquivalent: "")
            u.target = self
            // right after the timer chips and their separator
            let at = (durationItem.flatMap { m.items.firstIndex(of: $0) } ?? (m.items.count - 2)) + 2
            let sep = NSMenuItem.separator()
            m.insertItem(u, at: min(at, m.items.count)); m.insertItem(sep, at: min(at + 1, m.items.count))
            wholeUpdateItems = [u, sep]
        } else if !want && !wholeUpdateItems.isEmpty {
            for it in wholeUpdateItems where it.menu === m { m.removeItem(it) }
            wholeUpdateItems = []
        }
    }

    /// A card was picked. Never changes the time, never arms or disarms.
    func modeChanged(_ m: Mode) {
        let before = armedEnd
        setMode(m)
        dbg("mode -> \(m.rawValue); armedEnd before \(String(describing: before)) after \(String(describing: armedEnd)); whole flag \(String(describing: flagExpiry(wholeFlag)))")
        dimSwitches()
        if let menu = statusItemRow?.menu { updateWholeRow(in: menu) }
        setStatus(statusLine(run("/usr/bin/pmset", ["-g", "assertions"])))
        refreshIcon(force: true)
    }

    func switchRow(_ t: Target, enabled: Bool, note: String) -> NSView {
        let W = AppDelegate.rowW
        let v = NSView(frame: NSRect(x: 0, y: 0, width: W, height: 44))
        let sw = GlassSwitch(frame: NSRect(x: W - 74, y: 0, width: 62, height: 44), on: enabled && watching(t))
        sw.isEnabledSwitch = enabled
        sw.setAccessibilityLabel(t.title)
        sw.onChange = { [weak self] on in self?.switchChanged(t, on) }
        let title = NSTextField(labelWithString: t.title)
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        title.textColor = enabled ? .labelColor : .disabledControlTextColor
        title.frame = NSRect(x: 18, y: 20, width: W - 100, height: 18)
        let sub = NSTextField(labelWithString: note)
        sub.font = .systemFont(ofSize: 11); sub.textColor = AppDelegate.captionColor
        sub.lineBreakMode = .byTruncatingTail
        sub.frame = NSRect(x: 18, y: 4, width: W - 100, height: 15)
        v.addSubview(title); v.addSubview(sub); v.addSubview(sw)
        return v
    }

    /// An AI switch: chooses which AI the tool listens to. Never changes the time, never arms or disarms.
    func switchChanged(_ t: Target, _ on: Bool) {
        let before = armedEnd
        setWatching(t, on)
        if on { SoundBox.shared.glass() } else { SoundBox.shared.pop() }
        dbg("switch \(t.key) -> \(on); armedEnd before \(String(describing: before)) after \(String(describing: armedEnd))")
        setStatus(statusLine(run("/usr/bin/pmset", ["-g", "assertions"])))
        refreshIcon(force: true)
    }

    /// Caption + ten chips + Off, left to right. The accessible route to every duration.
    func durationRow() -> NSView {
        let width = AppDelegate.rowW, padX: CGFloat = 14, gap: CGFloat = 5
        let on = armed
        let curTotal: Double? = on ? (armedEnd?.isInfinite == true ? .infinity : (timerTotalSec > 0 ? timerTotalSec / 60 : nil)) : nil
        let chips = Tok.steps.map { s -> Chip in
            let c = Chip(title: Tok.name(s.minutes), current: curTotal != nil && (curTotal!.isInfinite ? s.minutes.isInfinite : abs(curTotal! - s.minutes) < 0.5))
            c.onPick = { [weak self] in self?.pickDuration(s.minutes) }
            return c
        } + [{
            // "Off" right after infinity: the off switch lives in the same list
            let c = Chip(title: "Off", current: !on)
            c.onPick = { [weak self] in self?.pickOff() }
            return c
        }()]
        var rows: [[Chip]] = [[]]; var rowW: CGFloat = 0
        for c in chips {
            if rowW + c.frame.width > width - 2 * padX && !rows[rows.count - 1].isEmpty { rows.append([]); rowW = 0 }
            rows[rows.count - 1].append(c); rowW += c.frame.width + gap
        }
        let capH: CGFloat = 20, rowH: CGFloat = 24
        let h = 4 + capH + CGFloat(rows.count) * rowH + CGFloat(rows.count - 1) * gap + 6
        let v = NSView(frame: NSRect(x: 0, y: 0, width: width, height: h))
        let cap = NSTextField(labelWithString: "Timer")
        cap.font = .systemFont(ofSize: 11); cap.textColor = AppDelegate.captionColor
        cap.frame = NSRect(x: padX + 2, y: h - 4 - capH + 2, width: width - 2 * padX - 2, height: 16)
        v.addSubview(cap)
        var y = h - 4 - capH - rowH
        for r in rows {
            var x = padX
            for c in r { c.frame.origin = NSPoint(x: x, y: y); v.addSubview(c); x += c.frame.width + gap }
            y -= rowH + gap
        }
        return v
    }
    func pickDuration(_ minutes: Double) {
        menu.cancelTracking()
        arm(minutes: minutes)
        SoundBox.shared.glass()
        refreshIcon(force: true)
    }
    func pickOff() {
        menu.cancelTracking()
        if armed { allOff(); SoundBox.shared.pop(); flourish([0.5, 0.2, 0]) }
    }

    @objc func toggleRemaining() {
        defaults.set(!defaults.bool(forKey: "showRemaining"), forKey: "showRemaining"); refreshIcon(force: true)
    }

    func openInTerminal(_ file: String) {
        // The .command files sit next to the app bundle. If they are not there (app moved to
        // /Applications, or run from a translocated path), use the copies inside the bundle.
        let dir = Bundle.main.bundleURL.deletingLastPathComponent()
        var url = dir.appendingPathComponent(file)
        if !FileManager.default.fileExists(atPath: url.path),
           let bundled = Bundle.main.url(forResource: (file as NSString).deletingPathExtension, withExtension: "command") {
            url = bundled
        }
        NSWorkspace.shared.open(url)
    }
    @objc func install() { openInTerminal("install.command") }
    @objc func uninstall() { openInTerminal("uninstall.command") }

    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            let a = NSAlert(); a.messageText = "Could not change opening at login"
            a.informativeText = error.localizedDescription; a.runModal()
        }
    }
    @objc func quit() { NSApp.terminate(nil) }

    // MARK: developer demos (never used by the app itself; AWAKE_DEMO=...)

    var demoPointer = false
    var demoMouse = NSPoint.zero

    /// "<distance>,<angleDeg>,<holdMs>,<commit 0|1>": scripted pointer through the real overlay.
    /// "shake,<distance>,<holdMs>": pull, then swing the cup left and right, then let go without committing.
    /// "events-click" / "events-menu" / "events-menu-arrow" / "events-drag,<dist>,<angleDeg>,<steps>": real NSEvents through the status item.
    /// "switch": toggle the Claude switch off and on through its handler and log the window before and after.
    func runDemo(_ spec: String) {
        let c = iconCenterG()
        FileHandle.standardError.write("icon centre G \(c)\n".data(using: .utf8)!)
        if spec.hasPrefix("events") { eventsDemo(spec); return }
        if spec.hasPrefix("menu-png") { menuPNG(spec); return }
        if spec.hasPrefix("bar-png") {   // "bar-png,<path>": the status button (cup + time) drawn offscreen, then quit
            refreshIcon(force: true)
            if let b = item.button, let rep = b.bitmapImageRepForCachingDisplay(in: b.bounds) {
                b.cacheDisplay(in: b.bounds, to: rep)
                let path = spec.split(separator: ",").dropFirst().first.map(String.init) ?? "/tmp/bar.png"
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                let u = b.attributedTitle.length > 0 ? b.attributedTitle.attribute(.underlineStyle, at: 0, effectiveRange: nil) : nil
                dbg("bar title '\(b.attributedTitle.string)' underline=\(String(describing: u)) mode=\(effectiveMode.rawValue)")
            }
            NSApp.terminate(nil); return
        }
        if spec == "switch" {
            dbg("armed=\(armed) end=\(String(describing: armedEnd)) watch claude=\(watching(claude)) gpt=\(watching(gpt))")
            switchChanged(claude, false)
            dbg("flags after off: claude=\(String(describing: flagExpiry(claude))) gpt=\(String(describing: flagExpiry(gpt)))")
            switchChanged(claude, true)
            dbg("flags after on: claude=\(String(describing: flagExpiry(claude))) gpt=\(String(describing: flagExpiry(gpt)))")
            switchChanged(gpt, true)
            dbg("flags after gpt on: claude=\(String(describing: flagExpiry(claude))) gpt=\(String(describing: flagExpiry(gpt)))")
            switchChanged(gpt, false)
            dbg("final armed=\(armed) end=\(String(describing: armedEnd))")
            return
        }
        let parts = spec.split(separator: ",").map(String.init)
        if parts.first == "shake" {
            let dist = CGFloat(Double(parts[1]) ?? 200), hold = Double(parts[2]) ?? 3000, ang: CGFloat = 25 * .pi / 180
            drag.scripted(iconG: c, commit: false) { t, a in
                if t > 500 + hold { return nil }
                let d = dist * CGFloat(min(1, t / 500))
                let wob: CGFloat = t > 700 ? 70 * CGFloat(sin((t - 700) / 1000 * 2 * .pi * 1.6)) * CGFloat(t < 700 + 1800 ? 1 : 0) : 0
                return CGPoint(x: a.x - sin(ang) * d + wob, y: a.y + cos(ang) * d)
            }
            return
        }
        let v = parts.map { Double($0) ?? 0 }
        guard v.count >= 4 else { return }
        let dist = CGFloat(v[0]), ang = CGFloat(v[1]) * .pi / 180, hold = v[2], pullMs = 600.0
        drag.scripted(iconG: c, commit: v[3] != 0) { t, a in
            if t > pullMs + hold { return nil }
            let e = CGFloat(min(1, t / pullMs)), d = dist * (1 - (1 - e) * (1 - e))
            return CGPoint(x: a.x - sin(ang) * d, y: a.y + cos(ang) * d)
        }
    }

    /// "menu-png,<path>,<dark 0|1>": the menu's own rows drawn offscreen on a plain menu-coloured card,
    /// for docs and contrast checks when the screen cannot be captured. Not pixel-identical to the system menu.
    func menuPNG(_ spec: String) {
        let parts = spec.split(separator: ",").map(String.init)
        guard parts.count >= 2 else { return }
        let dark = parts.count > 2 && parts[2] == "1"
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let m = NSMenu(); menuNeedsUpdate(m)
        let font = NSFont.menuFont(ofSize: 13)
        let textW = m.items.filter { $0.view == nil && !$0.isSeparatorItem }.map { ($0.title as NSString).size(withAttributes: [.font: font]).width + 48 }.max() ?? 0
        let W = max(AppDelegate.rowW, ceil(textW)), pad: CGFloat = 6
        var rows: [(NSMenuItem, CGFloat)] = []
        for it in m.items { rows.append((it, it.isSeparatorItem ? 11 : (it.view?.frame.height ?? 22))) }
        let H = rows.reduce(0) { $0 + $1.1 } + 2 * pad
        let s: CGFloat = 2
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * s), pixelsHigh: Int(H * s), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = NSSize(width: W, height: H)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
            (dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.95, alpha: 1)).setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: W, height: H), xRadius: 10, yRadius: 10).fill()
            var y = H - pad
            for (it, h) in rows {
                y -= h
                if it.isSeparatorItem {
                    NSColor.separatorColor.setFill(); NSRect(x: 14, y: y + 5, width: W - 28, height: 1).fill()
                } else if let v = it.view {
                    v.appearance = NSApp.effectiveAppearance
                    v.layoutSubtreeIfNeeded()
                    let ctx = NSGraphicsContext.current!
                    ctx.saveGraphicsState()
                    let t = NSAffineTransform(); t.translateX(by: 0, yBy: y); t.concat()
                    v.displayIgnoringOpacity(v.bounds, in: ctx)
                    ctx.restoreGraphicsState()
                } else {
                    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor]
                    if it.state == .on { ("\u{2713}" as NSString).draw(at: NSPoint(x: 8, y: y + 3), withAttributes: attrs) }
                    (it.title as NSString).draw(at: NSPoint(x: 24, y: y + 3), withAttributes: attrs)
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: parts[1]))
        dbg("menu png written")
        NSApp.terminate(nil)
    }

    func menuWindowNumber() -> Int { modeCards?.window?.windowNumber ?? 0 }
    func eventsDemo(_ spec: String) {
        guard let b = item.button, let w = b.window else { return }
        let parts = spec.split(separator: ",").map(String.init)
        let ir = (b.cell as? NSButtonCell)?.imageRect(forBounds: b.bounds) ?? b.bounds
        let local = b.convert(NSPoint(x: ir.midX, y: ir.midY), to: nil)
        func ev(_ t: NSEvent.EventType, _ p: NSPoint, mods: NSEvent.ModifierFlags = []) -> NSEvent {
            return NSEvent.mouseEvent(with: t, location: p, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                      windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        let hold = Double(env["AWAKE_MENU_HOLD"] ?? "3") ?? 3
        switch parts[0] {
        case "events-click":
            demoPointer = true
            w.sendEvent(ev(.leftMouseDown, local)); w.sendEvent(ev(.leftMouseUp, local))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.dbg("after click: hint active=\(self.drag.active) armed=\(self.armed) menuOpen=\(self.statusItemRow != nil)") }
        case "events-menu-arrow":
            // a right arrow, then a left arrow, posted into the open menu's event queue; logs the mode after each
            // timers in the common modes: the menu's tracking loop does not run the main dispatch queue
            func later(_ t: Double, _ f: @escaping () -> Void) { RunLoop.main.add(Timer(timeInterval: t, repeats: false) { _ in f() }, forMode: .common) }
            for (i, code) in [UInt16(124), 123].enumerated() {
                later(1.0 + Double(i)) {
                    let k = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: self.menuWindowNumber(), context: nil, characters: code == 124 ? "\u{F703}" : "\u{F702}",
                                             charactersIgnoringModifiers: code == 124 ? "\u{F703}" : "\u{F702}", isARepeat: false, keyCode: code)!
                    NSApp.postEvent(k, atStart: false)
                    later(0.4) { self.dbg("after key \(code): mode=\(self.mode.rawValue) cards=\(String(describing: self.modeCards?.mode.rawValue))") }
                }
            }
            later(3.2) { self.menu.cancelTracking() }
            w.sendEvent(ev(.rightMouseDown, local))
            dbg("menu closed")
        case "events-menu":
            RunLoop.main.add(Timer(timeInterval: hold, repeats: false) { _ in self.menu.cancelTracking() }, forMode: .common)
            w.sendEvent(ev(.rightMouseDown, local))
            dbg("menu closed")
        default:   // events-drag
            let dist = CGFloat(Double(parts[1]) ?? 150), ang = CGFloat(Double(parts[2]) ?? 35) * .pi / 180, n = Int(parts[3]) ?? 30
            demoPointer = true; drag.externalPointer = true
            w.sendEvent(ev(.leftMouseDown, local))
            for k in 1...n {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.016 * Double(k)) {
                    let d = dist * CGFloat(k) / CGFloat(n)
                    let p = NSPoint(x: local.x - sin(ang) * d, y: local.y - cos(ang) * d)
                    self.demoMouse = w.convertPoint(toScreen: p)
                    w.sendEvent(ev(.leftMouseDragged, p))
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.016 * Double(n) + 1.5) {
                let p = NSPoint(x: local.x - sin(ang) * dist, y: local.y - cos(ang) * dist)
                w.sendEvent(ev(.leftMouseUp, p))
            }
        }
    }
}

if CommandLine.arguments.contains("--selftest") {
    SelfTest.run(CommandLine.arguments)
    exit(SelfTest.fails == 0 ? 0 : 1)
}
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
