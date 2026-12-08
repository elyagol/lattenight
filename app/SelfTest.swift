// Developer self-test: `LatteNight --selftest <outdir>`.
// Logic checks (ladder, hysteresis, level mapping, labels, the AI switches never touching the time,
// the mode (While AI works / Whole timer) and its flag, every caption, commit/cancel, physics staying finite) plus frozen frames of the real overlay layers rendered to PNG,
// and the menu-bar icon set. Never runs in normal use.
import AppKit

final class TestHost: DragHost {
    var committed: [Double] = []
    var began = 0, ended = 0
    var lastPreview: (CGFloat, Int, Bool) = (0, -1, false)
    func dragBegan() { began += 1 }
    func dragEnded() { ended += 1 }
    func dragCommitted(minutes: Double) { committed.append(minutes) }
    func dragPreview(level: CGFloat, step: Int, steam: Bool) { lastPreview = (level, step, steam) }
    var aiName: String { return "Claude" }
}

enum SelfTest {
    static var fails = 0
    static func check(_ ok: Bool, _ what: String) {
        print((ok ? "PASS " : "FAIL ") + what)
        if !ok { fails += 1 }
    }

    static func run(_ args: [String]) {
        _ = NSApplication.shared
        let out = args.drop(while: { $0 != "--selftest" }).dropFirst().first ?? "/tmp/awake-selftest"
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        // The self-test never reads or writes the real app's settings or flags: a built copy shares the
        // installed app's bundle id, so the whole run gets its own defaults suite and flag folder.
        let realID = Bundle.main.bundleIdentifier ?? Brand.bundleID
        let before = UserDefaults.standard.persistentDomain(forName: realID) as NSDictionary?
        let suite = "awake-selftest-run-\(getpid())"
        let runDefaults = UserDefaults(suiteName: suite)!
        runDefaults.removePersistentDomain(forName: suite)
        defaults = runDefaults
        flagDir = out + "/flags-run"
        try? FileManager.default.createDirectory(atPath: flagDir, withIntermediateDirectories: true)
        defer { runDefaults.removePersistentDomain(forName: suite) }
        logic()
        switches(out)
        modes(out)
        captions()
        modeLayout(out)
        statusRow()
        drags(out)
        icons(out)
        check(defaults === runDefaults && flagDir == out + "/flags-run", "self-test stayed on its own defaults suite and flag folder")
        let after = UserDefaults.standard.persistentDomain(forName: realID) as NSDictionary?
        check(before == after, "the real app's settings (\(realID)) are byte-for-byte as before the run")
        print(fails == 0 ? "ALL PASS" : "\(fails) FAILED")
    }

    /// The menu's status row keeps room for two lines, so text that grows while the menu is open never clips.
    static func statusRow() {
        let a = AppDelegate()
        let v = a.statusRow("Off - your Mac sleeps as usual")
        let h0 = v.frame.height
        a.setStatus("Claude and GPT are working - your Mac stays awake, with no time limit")
        guard let l = a.statusLabel else { check(false, "status row has a label"); return }
        check(v.frame.height == h0, "status row keeps its height when the text changes")
        check(l.frame.height >= ceil(l.fittingSize.height) && l.frame.minY >= 0 && l.frame.maxY <= v.bounds.height,
              "two-line status fits its row (\(l.frame.height) of \(v.bounds.height))")
        a.setStatus("Off - your Mac sleeps as usual")
        check(l.frame.minY > 4, "one-line status is centred in the row")
    }

    static func logic() {
        for (i, s) in Tok.steps.enumerated() {
            check(Tok.stepFor(s.d + 4, i == 0 ? -1 : i - 1) == i, "enter step \(i) at d=\(s.d)+4")
            if i > 0 { check(Tok.stepFor(s.d + 3, i - 1) == i - 1, "not yet step \(i) at d=\(s.d)+3") }
            if i > 0 { check(Tok.stepFor(s.d - 3, i) == i, "hold step \(i) at d=\(s.d)-3 going down") }
            check(Tok.stepFor(s.d - 4.5, i) == i - 1, "leave step \(i) at d=\(s.d)-4.5")
        }
        check(Tok.stepFor(10, -1) == -1, "dead zone d=10")
        check(Tok.stepFor(500, -1) == 9, "far pull = infinity")
        check(abs(Cup.FR(0) - 0.10) < 1e-6 && abs(Cup.FR(8) - 0.90) < 1e-6 && abs(Cup.FR(9) - 1) < 1e-6, "level ladder .10 / .90 / brim")
        check(abs(CupIcon.frac(minutes: 240) - 0.9) < 1e-6 && abs(CupIcon.frac(minutes: 60) - Cup.FR(5)) < 1e-6 && CupIcon.frac(minutes: 0) == 0, "minutes to level")
        check(abs(CupIcon.frac(minutes: 90) - Cup.FR(5.5)) < 1e-6, "90 min sits half way between 1 hr and 2 hr")
        check(Tok.label(15) == "Up to 15 min" && Tok.label(240) == "Up to 4 hr" && Tok.label(.infinity) == "No limit", "capsule labels")
        check(Tok.steps.map { Tok.barShort($0.minutes) } == ["15m", "20m", "25m", "30m", "45m", "1h", "2h", "3h", "4h", "∞"], "bar text during a pull")
        check(Tok.steps.map { Tok.name($0.minutes) } == ["15 min", "20 min", "25 min", "30 min", "45 min", "1 hr", "2 hr", "3 hr", "4 hr", "∞"], "menu chips")
        // no em dash anywhere in the user-facing words
        let words = Tok.steps.map { Tok.label($0.minutes) + Tok.name($0.minutes) }.joined() + Brand.name
        check(!words.contains("\u{2014}"), "no em dash")
    }

    /// The AI switches choose which AI is listened to. They never change the time and never arm or disarm.
    static func switches(_ out: String) {
        let dir = out + "/flags"
        try? FileManager.default.removeItem(atPath: dir)
        let keepDir = flagDir, keepDefaults = defaults
        flagDir = dir
        let suite = "awake-selftest-\(getpid())"
        let d = UserDefaults(suiteName: suite)!
        d.removePersistentDomain(forName: suite)
        defaults = d
        // the app's own logic, against its own defaults object
        let a = SwitchProbe(defaults: d, dir: dir)
        a.arm(minutes: 45)
        let end0 = a.armedEnd
        check(end0 != nil && a.armed, "arm 45 min")
        check(a.flag("claude") != nil && a.flag("gpt") == nil, "Claude flag written, GPT not (default: listen to Claude)")
        a.setWatching("claude", false)
        check(a.armedEnd == end0 && a.armed, "Claude switch off: time unchanged, still on")
        check(a.flag("claude") == nil, "Claude switch off: Claude flag removed")
        a.setWatching("claude", true)
        check(a.armedEnd == end0 && a.flag("claude").map { abs($0 - end0!) < 1 } == true, "Claude switch on: same end time back in the flag")
        a.setWatching("gpt", true)
        if a.d.supportsGPT {
            check(a.armedEnd == end0 && a.flag("gpt").map { abs($0 - end0!) < 1 } == true, "GPT switch on: joins the same window")
        } else {   // this Mac's watcher predates GPT support: the GPT flag must not be written, the time still unchanged
            check(a.armedEnd == end0 && a.flag("gpt") == nil, "GPT switch on with a v1 watcher: time unchanged, no GPT flag")
        }
        a.off()
        a.setWatching("claude", false); a.setWatching("claude", true)
        check(!a.armed && a.flag("claude") == nil, "switch while off does not arm")
        a.arm(minutes: .infinity)
        check(a.armedEnd == .infinity && a.flag("claude") == .infinity, "infinity writes inf")
        d.removePersistentDomain(forName: suite)
        flagDir = keepDir; defaults = keepDefaults
    }

    /// The mode: default While AI works, persists, writes the "whole" flag with the window's end, never
    /// touches the time, survives the AI switches, ends with the timer and with Off.
    static func modes(_ out: String) {
        let dir = out + "/mode-flags"
        try? FileManager.default.removeItem(atPath: dir)
        let keepDir = flagDir, keepDefaults = defaults, keepScript = daemonScript
        flagDir = dir
        // the watcher shipped in this bundle (v3.1), so the result does not depend on what this Mac has installed
        daemonScript = Bundle.main.path(forResource: "watch", ofType: "sh") ?? FileManager.default.currentDirectoryPath + "/watch.sh"
        let suite = "awake-selftest-mode-\(getpid())"
        let d = UserDefaults(suiteName: suite)!
        d.removePersistentDomain(forName: suite)
        defaults = d
        defer { d.removePersistentDomain(forName: suite); flagDir = keepDir; defaults = keepDefaults; daemonScript = keepScript }
        let a = AppDelegate()
        let w = { a.flagExpiry(wholeFlag) }
        check(a.supportsWhole, "bundled watcher supports Whole timer (\(daemonScript))")
        check(a.mode == .ai && d.object(forKey: "mode") == nil, "default mode is While AI works (no setting written)")
        d.set("espresso", forKey: "mode")
        check(a.mode == .ai, "an unknown saved mode reads as While AI works")
        d.removeObject(forKey: "mode")

        a.setMode(.whole)
        check(!a.armed && w() == nil && a.flagExpiry(claude) == nil, "Whole timer while off: nothing armed, no flags")
        a.arm(minutes: 45)
        let end0 = a.armedEnd!
        check(w().map { abs($0 - end0) < 1 } == true, "Whole timer + 45 min: whole flag carries the same end")
        check(a.flagExpiry(claude).map { abs($0 - end0) < 1 } == true, "Whole timer keeps the Claude flag too (switch state kept)")
        check(AppDelegate().mode == .whole && d.string(forKey: "mode") == "whole", "mode persists (a new app instance reads Whole timer)")
        a.setWatching(claude, false); a.setWatching(gpt, false)
        check(a.armedEnd == end0 && w().map { abs($0 - end0) < 1 } == true, "Whole timer with both AI switches off: still awake until the end")
        check(Caption.text(installed: true, armed: true, end: end0, mode: a.effectiveMode, watched: [], busy: [], hhmm: { _ in "20:42" })
              == "Awake until 20:42, whatever the AI does", "Whole timer with no AI selected: no 'No AI selected' line")
        a.setWatching(claude, true)
        a.setMode(.ai)
        check(a.armedEnd == end0 && a.armed && w() == nil, "back to While AI works: time unchanged, whole flag removed")
        check(a.flagExpiry(claude).map { abs($0 - end0) < 1 } == true, "back to While AI works: Claude flag still there")
        a.setMode(.whole)
        check(a.armedEnd == end0 && w().map { abs($0 - end0) < 1 } == true, "mode switch never changes the time")
        a.allOff()
        check(!a.armed && w() == nil && a.flagExpiry(claude) == nil, "Off removes the whole flag")
        check(a.mode == .whole, "Off keeps the chosen mode")
        a.arm(minutes: .infinity)
        check(w() == .infinity && a.armedEnd == .infinity, "Whole timer + infinity: whole flag says inf (awake until Off)")
        a.allOff()
        // a window that ran out: the flags go even before the heartbeat cleans up
        a.arm(minutes: 15)
        d.set(Date().timeIntervalSince1970 - 1, forKey: "armedEnd")
        a.syncFlags()
        check(!a.armed && w() == nil, "an expired window drops the whole flag")
        a.allOff()

        // an installed watcher older than v3.1 cannot do Whole timer: stay on While AI works, write no whole flag
        if a.installed {
            let old = dir + "/old-watch.sh"
            try? "#!/bin/bash\n# claude-lid-awake v3 (gpt, expiry)\n".write(toFile: old, atomically: true, encoding: .utf8)
            daemonScript = old
            a.arm(minutes: 30)
            check(!a.supportsWhole && a.effectiveMode == .ai && w() == nil && a.mode == .whole,
                  "v3.0 watcher: Whole timer chosen but not written; behaves as While AI works")
            a.allOff()
        } else {
            print("SKIP v3.0 watcher check (watcher not installed on this Mac)")
        }

        // upgrading from v3.0: the renamed app's settings carry "mode" too, and a missing key stays While AI works
        let src = try? String(contentsOfFile: FileManager.default.currentDirectoryPath + "/app/main.swift", encoding: .utf8)
        if let src { check(src.contains("\"pourSound\", \"mode\"]"), "settings carry-over list includes mode") }
    }

    /// Every caption from the final labels table, word for word.
    static func captions() {
        let t: (Double) -> String = { _ in "20:42" }
        let end = Date().timeIntervalSince1970 + 3600
        func cap(_ inst: Bool = true, _ armed: Bool = true, _ e: Double? = nil, _ m: Mode = .ai, _ w: [String] = ["Claude"], _ b: [String] = []) -> String {
            Caption.text(installed: inst, armed: armed, end: e ?? end, mode: m, watched: w, busy: b, hhmm: t)
        }
        let table: [(String, String)] = [
            (cap(true, true, nil, .ai, ["Claude"], ["Claude"]), "Claude is working - Mac stays awake until 20:42"),
            (cap(true, true, nil, .ai, ["Claude", "GPT"], ["Claude", "GPT"]), "Claude and GPT are working - your Mac stays awake"),
            (cap(true, true, nil, .ai, ["Claude", "GPT"], ["GPT"]), "GPT is working - Mac stays awake until 20:42"),
            (cap(true, true, .infinity, .ai, ["Claude"], ["Claude"]), "Claude is working - your Mac stays awake"),
            (cap(true, true, nil, .ai, ["Claude"], []), "Claude is waiting - your Mac sleeps as usual"),
            (cap(true, true, nil, .ai, ["Claude", "GPT"], []), "Claude and GPT are waiting - your Mac sleeps as usual"),
            (cap(true, true, nil, .ai, [], []), "No AI selected - your Mac sleeps as usual"),
            (cap(true, true, nil, .whole, ["Claude"], ["Claude"]), "Awake until 20:42, whatever the AI does"),
            (cap(true, true, .infinity, .whole, ["Claude"], []), "Awake with no time limit, whatever the AI does"),
            (cap(true, false, nil, .ai), "Off - your Mac sleeps as usual"),
            (cap(true, false, nil, .whole), "Off - your Mac sleeps as usual"),
            (cap(false, true, nil, .whole), "Not installed yet"),
        ]
        for (got, want) in table { check(got == want, "caption: \(want)" + (got == want ? "" : " (got: \(got))")) }
        // one line under the cards, also with a 12-hour clock ("12:42 PM", the longest time)
        let probe = NSTextField(wrappingLabelWithString: "Ag"); probe.font = AppDelegate.captionFont
        probe.preferredMaxLayoutWidth = AppDelegate.rowW - 36
        let oneLine = ceil(probe.fittingSize.height)
        func oneLineAll(_ caps: [String]) -> [String] { caps.filter { probe.stringValue = $0; return ceil(probe.fittingSize.height) > oneLine } }
        check(oneLineAll(table.map { $0.0 }).isEmpty, "every caption is one line under the cards on a 24-hour clock")
        // 12-hour clock: the timed lines with the widest English times
        var long12: [String] = []
        for t in ["10:48 AM", "12:42 PM", "10:48 pm", "08:48 PM"] {
            for (w, b, m) in [(["Claude"], ["Claude"], Mode.ai), (["Claude", "GPT"], ["GPT"], .ai), ([], [], .whole)] {
                long12.append(Caption.text(installed: true, armed: true, end: end, mode: m, watched: w, busy: b, hhmm: { _ in t }))
            }
        }
        let wrapped12 = oneLineAll(long12)
        check(wrapped12.isEmpty, "every caption is one line under the cards on a 12-hour clock" + (wrapped12.isEmpty ? "" : " (wraps: \(wrapped12))"))
        probe.stringValue = long12[0]
        print("NOTE 12-hour clock: '\(long12[0])' is \(Int(ceil(probe.attributedStringValue.size().width))) pt for \(Int(AppDelegate.rowW - 36)) pt")
        let all = table.map { $0.0 }.joined() + "While AI worksSleeps when it stopsWhole timerAwake until it endsTimerStay awake"
        check(!all.contains("\u{2014}") && !all.contains("\u{2013}"), "no em or en dash in the new words")
        check(table.allSatisfy { $0.0.count <= 55 }, "every caption within 55 characters")
    }

    /// The cards fit their text, the caption is one 30 pt line, and frames of every look for the eye.
    static func modeLayout(_ out: String) {
        let cards = ModeCards(width: AppDelegate.rowW, mode: .ai)
        for c in [cards.ai, cards.whole] {
            let inner = c.frame.width - 6
            check(c.textWidthNeeded <= inner, "card '\(c.title)' text fits (\(Int(ceil(c.textWidthNeeded))) of \(Int(inner)) pt)")
            check(c.frame.minX >= 0 && c.frame.maxX <= AppDelegate.rowW, "card '\(c.title)' inside the row")
        }
        check(cards.ai.accessibilityRole() == .radioButton && cards.accessibilityRole() == .radioGroup && cards.accessibilityLabel() == "Stay awake",
              "VoiceOver: radio group 'Stay awake' of two radio buttons")
        check(cards.ai.accessibilityLabel() == "While AI works. Sleeps when it stops." && cards.whole.accessibilityLabel() == "Whole timer. Awake until it ends.",
              "VoiceOver labels read title and subline")
        var picked: [Mode] = []
        cards.onPick = { picked.append($0) }
        func key(_ code: UInt16) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                             characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
        }
        cards.keyDown(with: key(124)); cards.keyDown(with: key(124)); cards.keyDown(with: key(123))
        check(picked == [.whole, .ai] && cards.mode == .ai && cards.ai.accessibilityValue() as? Int == 1,
              "arrows: right picks Whole timer, left picks While AI works (repeat ignored)")
        _ = cards.whole.accessibilityPerformPress()
        check(cards.mode == .whole && cards.whole.accessibilityValue() as? Int == 1 && cards.ai.accessibilityValue() as? Int == 0, "VoiceOver press selects")

        // caption: the longest line fits its two-line area
        let a = AppDelegate()
        let v = a.modeRow("Claude and GPT are waiting - your Mac sleeps as usual")
        if let l = a.statusLabel {
            check(l.frame.minY >= 0 && l.frame.height >= ceil(l.fittingSize.height), "longest caption fits under the cards")
            // 30 pt, as drawn, on 24- and 12-hour English clocks; only a locale whose time wraps gets a second line
            check(abs((v.bounds.height - 4 - ModeCard.height) - 30) < 0.5, "caption block is 30 pt, as drawn (locale \(Locale.current.identifier))")
            check(l.frame.maxY <= v.bounds.height - 4 - ModeCard.height - 8 + 0.5, "caption hangs 8 pt under the cards")
        }

        // frames: light, dark, Reduce Transparency light / dark, each with both choices
        for (name, dark, solid) in [("light", false, false), ("dark", true, false), ("rt-light", false, true), ("rt-dark", true, true)] {
            for m in [Mode.ai, .whole] {
                let row = ModeCards(width: AppDelegate.rowW, mode: m)
                row.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                for c in [row.ai, row.whole] { c.forceSolid = solid }
                let bg = NSView(frame: NSRect(x: 0, y: 0, width: row.frame.width, height: row.frame.height + 12))
                bg.wantsLayer = true
                bg.appearance = row.appearance
                bg.layer?.backgroundColor = solid ? (dark ? CardInk.solidDark : CardInk.solidLight) : (dark ? hex(0x2F2621) : hex(0xF0EBE5))
                row.frame.origin = NSPoint(x: 0, y: 6); bg.addSubview(row)
                guard let rep = bg.bitmapImageRepForCachingDisplay(in: bg.bounds) else { continue }
                bg.cacheDisplay(in: bg.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/cards-\(name)-\(m.rawValue).png"))
            }
        }
    }

    static func makeEngine(_ host: TestHost, clock: UnsafeMutablePointer<Double>, reduce: Bool = false, dark: Bool = false) -> DragEngine {
        let e = DragEngine()
        e.offscreen = true
        e.soundOn = false
        e.forceReduce = reduce
        e.forceSolid = false
        e.forceDark = dark
        e.host = host
        e.screensOverride = [NSScreen.main ?? NSScreen.screens[0]]
        e.clock = { clock.pointee }
        return e
    }

    /// Pull from the icon to (dist, angle) over `pullMs`, hold for `holdMs`.
    static func pull(_ e: DragEngine, clock: UnsafeMutablePointer<Double>, icon: CGPoint, dist: CGFloat, angleDeg: CGFloat, pullMs: Double, holdMs: Double,
                     wobble: ((Double) -> CGFloat)? = nil) {
        e.begin(iconG: icon, mouseG: CGPoint(x: icon.x, y: icon.y + 5))
        let a = angleDeg * .pi / 180
        let steps = max(1, Int(pullMs / 16))
        for k in 1...steps {
            clock.pointee += 16
            let d = dist * CGFloat(k) / CGFloat(steps)
            e.move(to: CGPoint(x: e.sx - sin(a) * d, y: e.sy + cos(a) * d))
            e.tick()
        }
        var held = 0.0
        while held < holdMs {
            clock.pointee += 16; held += 16
            if let w = wobble { e.move(to: CGPoint(x: e.sx - sin(a) * dist + w(held), y: e.sy + cos(a) * dist)) }
            e.tick()
        }
    }

    static func snap(_ e: DragEngine, _ path: String, dark: Bool, crop: CGRect) {
        guard let s = e.scenes.first else { print("no scene"); return }
        let sc: CGFloat = 2
        let W = Int(crop.width * sc), H = Int(crop.height * sc)
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        // desktop stand-in, light and dark wallpapers
        let g = grad(dark ? [(0, hex(0x1B1511)), (1, hex(0x0F0C0A))] : [(0, hex(0xECE4DA)), (1, hex(0xCDBCA8))])
        ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: W, y: H), options: [])
        ctx.scaleBy(x: sc, y: sc)
        let localCropMinY = s.gRect.height - (crop.maxY - s.gRect.minY)
        ctx.setFillColor(dark ? CGColor(gray: 0.12, alpha: 0.8) : CGColor(gray: 0.93, alpha: 0.8))
        ctx.fill(CGRect(x: 0, y: crop.height - (24 - (crop.minY - s.gRect.minY)), width: crop.width, height: 24))
        ctx.translateBy(x: -(crop.minX - s.gRect.minX), y: -localCropMinY)
        func disp(_ l: CALayer) { l.displayIfNeeded(); l.sublayers?.forEach(disp) }
        disp(s.root)
        s.root.render(in: ctx)
        if let img = ctx.makeImage() {
            let rep = NSBitmapImageRep(cgImage: img)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }

    static func finite(_ e: DragEngine) -> Bool {
        let s = e.sim
        return [s.th, s.thv, s.lv, s.lvv, s.s, s.sv, s.w1, s.w2, s.rip, s.ofl, s.pool, e.sc, e.sagX, e.sagY].allSatisfy { $0.isFinite }
    }

    static func drags(_ out: String) {
        let scr = NSScreen.main ?? NSScreen.screens[0]
        let gr = GSpace.rect(of: scr)
        let icon = CGPoint(x: gr.maxX - 140, y: gr.minY + 12)
        let crop = CGRect(x: gr.maxX - 640, y: gr.minY, width: 640, height: 560)
        let clk = UnsafeMutablePointer<Double>.allocate(capacity: 1); clk.pointee = 100_000

        // 1) every step: pull, release, check the committed duration and the level it reached
        for (i, s) in Tok.steps.enumerated() {
            let host = TestHost(), e = makeEngine(host, clock: clk)
            pull(e, clock: clk, icon: icon, dist: s.d + 10, angleDeg: 25, pullMs: 400, holdMs: 900)
            check(e.step == i, "drag to d=\(s.d + 10) shows step \(i) (\(Tok.name(s.minutes)))")
            let want = Cup.FR(Tok.posFor(s.d + 10))
            check(abs(e.sim.lv - want) < 0.03, "level settles at \(String(format: "%.2f", want)) (got \(String(format: "%.3f", e.sim.lv)))")
            check(host.lastPreview.1 == i, "menu bar preview shows step \(i)")
            e.release()
            for _ in 0..<200 { clk.pointee += 16; e.tick() }
            check(host.committed == [s.minutes], "release commits \(Tok.name(s.minutes)), got \(host.committed)")
            check(host.ended == 1 && !e.active, "overlay closes after release")
        }
        // 2) dead zone, above the anchor, Esc
        do {
            let host = TestHost(), e = makeEngine(host, clock: clk)
            pull(e, clock: clk, icon: icon, dist: 15, angleDeg: 20, pullMs: 200, holdMs: 50)
            e.release(); for _ in 0..<100 { clk.pointee += 16; e.tick() }
            check(host.committed.isEmpty && host.ended == 1, "release in dead zone cancels")
            let h2 = TestHost(), e2 = makeEngine(h2, clock: clk)
            pull(e2, clock: clk, icon: icon, dist: 200, angleDeg: 35, pullMs: 300, holdMs: 50)
            e2.cancel(); for _ in 0..<100 { clk.pointee += 16; e2.tick() }
            check(h2.committed.isEmpty && h2.ended == 1, "Esc cancels with 1 hr showing")
            let h3 = TestHost(), e3 = makeEngine(h3, clock: clk)
            pull(e3, clock: clk, icon: icon, dist: 200, angleDeg: 35, pullMs: 300, holdMs: 50)
            e3.move(to: CGPoint(x: e3.sx, y: e3.sy - 30)); clk.pointee += 16; e3.tick()
            check(e3.step == -1, "pointer above the anchor drops to no step")
            e3.release(); for _ in 0..<100 { clk.pointee += 16; e3.tick() }
            check(h3.committed.isEmpty, "release above the anchor cancels")
        }
        // 3) the hint: runs 1.7 s, never commits; a real press stops it
        do {
            let host = TestHost(), e = makeEngine(host, clock: clk)
            e.hint(iconG: icon)
            var n = 0; while e.active && n < 400 { clk.pointee += 16; e.tick(); n += 1 }
            check(host.committed.isEmpty && !e.active && n > 100, "hint plays and lets go without committing (\(n) frames)")
            let h2 = TestHost(), e2 = makeEngine(h2, clock: clk)
            e2.hint(iconG: icon); for _ in 0..<20 { clk.pointee += 16; e2.tick() }
            e2.abortHint()
            check(!e2.active && h2.committed.isEmpty, "a real press stops the hint at once")
        }
        // 4) first frame with a timestamp before the last one (the NaN trap): stays finite
        do {
            let host = TestHost(), e = makeEngine(host, clock: clk)
            e.hint(iconG: icon)
            clk.pointee -= 5; e.tick(); clk.pointee += 5
            for _ in 0..<30 { clk.pointee += 16; e.tick() }
            check(finite(e), "negative first delta stays finite")
            e.abortHint()
        }
        // 5) a sideways shake swings the cup and sloshes, and it settles
        do {
            let host = TestHost(), e = makeEngine(host, clock: clk)
            var maxTh: CGFloat = 0, maxS: CGFloat = 0
            pull(e, clock: clk, icon: icon, dist: 200, angleDeg: 20, pullMs: 300, holdMs: 0)
            for k in 0..<90 {
                clk.pointee += 16
                let w = 70 * sin(Double(k) * 16 / 1000 * 2 * .pi * 1.6)
                e.move(to: CGPoint(x: e.sx - sin(0.35) * 200 + CGFloat(w), y: e.sy + cos(0.35) * 200)); e.tick()
                maxTh = max(maxTh, abs(e.sim.th)); maxS = max(maxS, abs(e.sim.s))
            }
            check(maxTh > 0.05 && maxTh <= Liquid.pendMax + 1e-6, "shake swings the cup (max \(String(format: "%.2f", maxTh)) rad, cap \(Liquid.pendMax))")
            check(maxS > 0.02, "surface sloshes (max \(String(format: "%.3f", maxS)))")
            for _ in 0..<120 { clk.pointee += 16; e.tick() }
            check(abs(e.sim.th) < 0.02, "swing settles within 2 s (\(String(format: "%.3f", e.sim.th)))")
            check(finite(e), "shake stays finite")
            e.cancel(); for _ in 0..<60 { clk.pointee += 16; e.tick() }
        }
        // 6) infinity overflows: rivulets run, the saucer pools and drips; Reduce Motion: no drops, no swing
        do {
            let host = TestHost(), e = makeEngine(host, clock: clk)
            pull(e, clock: clk, icon: icon, dist: 400, angleDeg: 20, pullMs: 400, holdMs: 2000)
            check(e.sim.ofl > 0.9, "infinity: dome over the rim (\(String(format: "%.2f", e.sim.ofl)))")
            check(e.sim.riv.contains { $0.st != 0 }, "infinity: rivulets running")
            var maxPool: CGFloat = 0, sawDrop = false, poolAt: Double = 0
            for k in 0..<(20_000 / 16) {
                clk.pointee += 16; e.tick(); maxPool = max(maxPool, e.sim.pool)
                if e.sim.pool > 0.85 && poolAt == 0 { poolAt = Double(k * 16 + 2400) }
                if !e.sim.drops.isEmpty { sawDrop = true }
            }
            check(maxPool > 0.85 && sawDrop, "infinity: saucer pools (at \(Int(poolAt)) ms) and drips")
            check(host.lastPreview.2, "infinity: menu bar steam on while held")
            e.release(); for _ in 0..<100 { clk.pointee += 16; e.tick() }
            check(host.committed == [.infinity], "infinity commits no limit")
            let h2 = TestHost(), e2 = makeEngine(h2, clock: clk, reduce: true)
            var maxTh: CGFloat = 0, drops = 0
            pull(e2, clock: clk, icon: icon, dist: 400, angleDeg: 20, pullMs: 200, holdMs: 6000) { t in CGFloat(60 * sin(t / 150)) }
            for _ in 0..<60 { clk.pointee += 16; e2.tick(); maxTh = max(maxTh, abs(e2.sim.th)); drops = max(drops, e2.sim.drops.count) }
            check(maxTh == 0 && drops == 0, "Reduce Motion: no swing, no drops")
            e2.cancel(); for _ in 0..<60 { clk.pointee += 16; e2.tick() }
        }

        // 7) frozen frames for the eye
        let shots: [(String, CGFloat, CGFloat, Double, Bool)] = [
            ("01-deadzone", 14, 25, 600, false),
            ("02-15min", 40, 25, 900, false),
            ("03-30min", 118, 25, 900, false),
            ("04-1hr", 186, 25, 900, false),
            ("05-2hr", 234, 25, 900, false),
            ("06-4hr", 330, 25, 900, false),
            ("07-infinity", 400, 25, 4000, false),
            ("08-infinity-dark", 400, 25, 4000, true),
            ("09-2hr-dark", 234, 25, 900, true),
            ("10-45min-left", 150, -40, 900, false),
        ]
        for (name, dist, ang, hold, dark) in shots {
            let host = TestHost(), e = makeEngine(host, clock: clk, dark: dark)
            pull(e, clock: clk, icon: icon, dist: dist, angleDeg: ang, pullMs: 300, holdMs: hold)
            snap(e, out + "/\(name).png", dark: dark, crop: crop)
        }
        do {   // mid-swing
            let host = TestHost(), e = makeEngine(host, clock: clk)
            pull(e, clock: clk, icon: icon, dist: 234, angleDeg: 25, pullMs: 300, holdMs: 0)
            for k in 0..<22 { clk.pointee += 16; e.move(to: CGPoint(x: e.sx - sin(0.436) * 234 + CGFloat(k) * 9, y: e.sy + cos(0.436) * 234)); e.tick() }
            snap(e, out + "/11-2hr-swing.png", dark: false, crop: crop)
        }
        do {   // release, flying in
            let host = TestHost(), e = makeEngine(host, clock: clk)
            pull(e, clock: clk, icon: icon, dist: 186, angleDeg: 25, pullMs: 300, holdMs: 900)
            e.release(); for _ in 0..<14 { clk.pointee += 16; e.tick() }
            snap(e, out + "/12-release.png", dark: false, crop: crop)
        }
        do {   // Reduce Transparency: solid capsule
            let host = TestHost(), e = makeEngine(host, clock: clk)
            e.forceSolid = true
            pull(e, clock: clk, icon: icon, dist: 186, angleDeg: 25, pullMs: 300, holdMs: 900)
            snap(e, out + "/13-reduce-transparency.png", dark: false, crop: crop)
        }
    }

    static func icons(_ out: String) {
        var list: [(String, NSImage)] = [("off", CupIcon.image(frac: 0))]
        for (i, m) in [15.0, 20, 25, 30, 45, 60, 120, 180, 240].enumerated() { list.append((Tok.barShort(m), CupIcon.image(frac: Cup.FR(CGFloat(i))))) }
        list.append(("90m left", CupIcon.image(frac: CupIcon.frac(minutes: 90))))
        list.append(("∞", CupIcon.image(frac: 1)))
        for k in [0, 4, 8] { list.append(("steam\(k)", CupIcon.image(frac: 1, steam: CGFloat(k) / 12))) }
        // Whole timer with the time hidden: heavier saucer, full / half level, with and without steam
        list.append(("whole 2h", CupIcon.image(frac: CupIcon.frac(minutes: 120), saucerWidth: CupIcon.saucerHeavy)))
        list.append(("whole 30m", CupIcon.image(frac: CupIcon.frac(minutes: 30), saucerWidth: CupIcon.saucerHeavy)))
        list.append(("whole ∞", CupIcon.image(frac: 1, steam: 0.3, saucerWidth: CupIcon.saucerHeavy)))
        saucer()
        let cell: CGFloat = 80, W = cell * CGFloat(list.count), H: CGFloat = 4 * cell
        let img = NSImage(size: NSSize(width: W, height: H), flipped: false) { _ in
            for (row, (bg, fg, sz)) in [(NSColor(srgbRed: 0xEC / 255.0, green: 0xE4 / 255.0, blue: 0xDA / 255.0, alpha: 1), NSColor(white: 0.08, alpha: 1), CGFloat(18)),
                                        (NSColor(srgbRed: 0x1C / 255.0, green: 0x16 / 255.0, blue: 0x13 / 255.0, alpha: 1), NSColor(white: 0.95, alpha: 1), 18),
                                        (NSColor(white: 0.91, alpha: 1), NSColor.black, 72), (NSColor(white: 0.17, alpha: 1), NSColor.white, 72)].enumerated() {
                bg.setFill(); NSRect(x: 0, y: H - CGFloat(row + 1) * cell, width: W, height: cell).fill()
                for (i, (_, im)) in list.enumerated() {
                    let r = NSRect(x: CGFloat(i) * cell + (cell - sz) / 2, y: H - CGFloat(row + 1) * cell + (cell - sz) / 2, width: sz, height: sz)
                    let tinted = NSImage(size: r.size, flipped: false) { rr in
                        im.draw(in: rr); fg.set(); rr.fill(using: .sourceAtop); return true
                    }
                    tinted.draw(in: r)
                }
            }
            return true
        }
        if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/icons.png"))
        }
        print("icons: " + list.map { $0.0 }.joined(separator: " "))
    }

    /// The Whole timer cue in the menu bar: underline with time text, heavier saucer without, never both.
    static func saucer() {
        func cue(_ pulling: Bool, _ inst: Bool, _ armed: Bool, _ m: Mode, _ t: String) -> (Bool, CGFloat) {
            let c = BarCue.decide(pulling: pulling, installed: inst, armed: armed, mode: m, text: t); return (c.underline, c.saucerWidth)
        }
        check(cue(false, true, true, .whole, "1:30") == (true, 1.2), "Whole timer, time shown: underline, normal saucer")
        check(cue(false, true, true, .whole, "") == (false, 2.0), "Whole timer, time hidden: saucer 2.0, no underline")
        check(cue(false, true, true, .ai, "") == (false, 1.2) && cue(false, true, true, .ai, "1:30") == (false, 1.2), "While AI works: no cue")
        check(cue(true, true, true, .whole, "") == (false, 1.2) && cue(true, true, true, .whole, "2h") == (false, 1.2), "pulling: no cue")
        check(cue(false, true, false, .whole, "") == (false, 1.2) && cue(false, false, true, .whole, "") == (false, 1.2), "off or not installed: no cue")
        let all: [(Bool, CGFloat)] = [true, false].flatMap { p in [true, false].flatMap { i in [true, false].flatMap { a in
            [Mode.ai, .whole].flatMap { m in ["", "2h"].map { t in cue(p, i, a, m, t) } } } } }
        check(!all.contains { $0.0 && $0.1 > 1.2 }, "underline and heavy saucer never together (all 32 states)")
        // pixels: the heavy saucer is its own image, thicker at the saucer only, and stays inside 18 x 18
        let thin = CupIcon.image(frac: 0.5), heavy = CupIcon.image(frac: 0.5, saucerWidth: CupIcon.saucerHeavy)
        check(thin !== heavy && heavy === CupIcon.image(frac: 0.5, saucerWidth: 2.0), "saucer width is in the image cache key")
        func alpha(_ im: NSImage) -> [[CGFloat]] {
            let px = 54
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                       isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = NSSize(width: 18, height: 18)
            NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            im.draw(in: NSRect(x: 0, y: 0, width: 18, height: 18)); NSGraphicsContext.restoreGraphicsState()
            return (0..<px).map { y in (0..<px).map { x in rep.colorAt(x: x, y: y)?.alphaComponent ?? 0 } }
        }
        let a = alpha(thin), b = alpha(heavy)
        // rows from the top of the image, 3 px per pt: the saucer lives below y = 15 pt, the cup above 14
        func ink(_ m: [[CGFloat]], _ rows: Range<Int>) -> CGFloat { rows.reduce(0) { $0 + m[$1].reduce(0, +) } }
        check(ink(b, 45..<54) > ink(a, 45..<54) * 1.4, "heavy saucer carries more ink at the saucer (\(Int(ink(a, 45..<54))) -> \(Int(ink(b, 45..<54))))")
        check(abs(ink(b, 0..<42) - ink(a, 0..<42)) < 0.5, "bowl, handle and foot unchanged")
        check(b[53].allSatisfy { $0 < 0.5 }, "heavy saucer stays inside the 18 pt image (bottom row clear)")
    }
}

/// The app's switch and timer logic, driven against a separate defaults suite and flag folder.
/// Uses the same AppDelegate code paths (arm, allOff, setWatching, syncFlags) through a delegate
/// instance that never starts the menu bar item's UI.
final class SwitchProbe {
    let d: AppDelegate
    init(defaults: UserDefaults, dir: String) { d = AppDelegate() }   // the globals already point at the test suite and folder
    var armedEnd: Double? { d.armedEnd }
    var armed: Bool { d.armed }
    func arm(minutes: Double) { d.arm(minutes: minutes) }
    func off() { d.allOff() }
    func setWatching(_ key: String, _ on: Bool) { d.setWatching(key == "gpt" ? gpt : claude, on) }
    func flag(_ key: String) -> Double? { d.flagExpiry(key == "gpt" ? gpt : claude) }
}
