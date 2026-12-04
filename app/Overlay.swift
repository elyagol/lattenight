// The pull. A cream string runs from the menu bar to the cursor; the cursor holds a glass coffee cup by
// its handle. The further you pull, the fuller the cup and the longer the Mac may stay awake.
// Port of the approved prototype (files/02-Design/v3-coffee-glass/src/prototype-src.html, frame()).
// Scene math runs in one global y-down space ("G": origin at the top-left of the primary screen), like the
// prototype's page coordinates; each screen's overlay converts G to its own layers.
import AppKit
import QuartzCore

// MARK: tokens (spec section 2, prototype const T)

struct LadderStep { let minutes: Double; let d: CGFloat }
enum Tok {
    static let slop: CGFloat = 4, dead: CGFloat = 24, anchorY: CGFloat = 56, hyst: CGFloat = 4
    static let steps: [LadderStep] = [
        .init(minutes: 15, d: 24), .init(minutes: 20, d: 52), .init(minutes: 25, d: 80), .init(minutes: 30, d: 108),
        .init(minutes: 45, d: 140), .init(minutes: 60, d: 176), .init(minutes: 120, d: 224), .init(minutes: 180, d: 272),
        .init(minutes: 240, d: 320), .init(minutes: .infinity, d: 376),
    ]
    static let sagK: CGFloat = 260, sagC: CGFloat = 16, sagGain: CGFloat = 0.035, sagMax: CGFloat = 38
    static let relK: CGFloat = 300, relC: CGFloat = 22
    static let growK: CGFloat = 300, growC: CGFloat = 20

    /// Menu chip names.
    static func name(_ m: Double) -> String {
        switch m { case 15: return "15 min"; case 20: return "20 min"; case 25: return "25 min"; case 30: return "30 min"
        case 45: return "45 min"; case 60: return "1 hr"; case 120: return "2 hr"; case 180: return "3 hr"; case 240: return "4 hr"
        default: return "∞" }
    }
    /// Ladder numerals beside the string.
    static func short(_ m: Double) -> String {
        switch m { case 15: return "15"; case 20: return "20"; case 25: return "25"; case 30: return "30"; case 45: return "45"
        case 60: return "1h"; case 120: return "2h"; case 180: return "3h"; case 240: return "4h"; default: return "∞" }
    }
    /// Menu-bar text during a pull: 15m ... 45m, 1h ... 4h, ∞.
    static func barShort(_ m: Double) -> String {
        let s = short(m)
        return s.allSatisfy(\.isNumber) ? s + "m" : s
    }
    /// The capsule's first line.
    static func label(_ m: Double) -> String { return m.isInfinite ? "No limit" : "Up to " + name(m) }

    /// Step with hysteresis: entered at start + 4 going up, left at start - 4 going down.
    static func stepFor(_ d: CGFloat, _ cur: Int) -> Int {
        var i = cur
        if i < 0 { if d < dead { return -1 }; i = 0 }
        while i < steps.count - 1 && d >= steps[i + 1].d + hyst { i += 1 }
        while i >= 0 && d < steps[i].d - hyst { i -= 1 }
        return i
    }
    /// Continuous position 0...9.
    static func posFor(_ d: CGFloat) -> CGFloat {
        if d < dead { return 0 }
        for i in 0..<(steps.count - 1) where d < steps[i + 1].d {
            return CGFloat(i) + (d - steps[i].d) / (steps[i + 1].d - steps[i].d)
        }
        return CGFloat(steps.count - 1)
    }
}

// MARK: coordinate helpers

enum GSpace {
    static var primaryTop: CGFloat { return NSScreen.screens.first?.frame.maxY ?? 0 }
    static func fromCocoa(_ p: CGPoint) -> CGPoint { return CGPoint(x: p.x, y: primaryTop - p.y) }
    static func rect(of s: NSScreen) -> CGRect {
        let f = s.frame
        return CGRect(x: f.minX, y: primaryTop - f.maxY, width: f.width, height: f.height)
    }
}

/// No implicit animations anywhere in the overlay: every frame sets every value.
final class NoAnim: NSObject, CALayerDelegate {
    static let shared = NoAnim()
    func action(for layer: CALayer, forKey event: String) -> CAAction? { return NSNull() }
}

// MARK: text art

enum Palette {
    static let cream = hex(0xF3E4CC), creamL = hex(0xFBF2E2), esp = hex(0x3B2418), espD = hex(0x2A1810)
    static let nsCreamL = NSColor(srgbRed: 0xFB / 255.0, green: 0xF2 / 255.0, blue: 0xE2 / 255.0, alpha: 1)
}

enum TextArt {
    /// Ladder numeral: cream fill with a soft dark outline.
    static func numeral(_ s: String, size: CGFloat, weight: NSFont.Weight) -> NSImage {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        let base: [NSAttributedString.Key: Any] = [.font: font]
        let sz = (s as NSString).size(withAttributes: base)
        let pad: CGFloat = 3
        return NSImage(size: NSSize(width: ceil(sz.width + pad * 2), height: ceil(sz.height + pad * 2)), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setLineJoin(.round)
            let r = NSRect(x: pad, y: pad, width: sz.width, height: sz.height)
            var st = base; st[.strokeColor] = NSColor(srgbRed: 40 / 255, green: 22 / 255, blue: 12 / 255, alpha: 0.6); st[.strokeWidth] = 3.4 / size * 100
            (s as NSString).draw(in: r, withAttributes: st)
            var fl = base; fl[.foregroundColor] = Palette.nsCreamL
            (s as NSString).draw(in: r, withAttributes: fl)
            return true
        }
    }

    /// The Liquid Glass capsule (spec 5): espresso-tinted, bright 1 pt rim, inner glow, faint prismatic ring,
    /// and the cream bridge toward the cup. `bridgeRight`: the cup is to the capsule's right.
    /// Returns the image and the capsule rect inside it (the bridge sits outside that rect).
    static func capsule(size: CGSize, bridgeRight: Bool, solid: Bool) -> (NSImage, CGRect) {
        let bw: CGFloat = 11, W = size.width + bw, H = size.height
        let cap = CGRect(x: bridgeRight ? 0 : bw, y: 0, width: size.width, height: H)
        let img = NSImage(size: NSSize(width: W, height: H), flipped: true) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            let rr = min(24, H / 2)
            let path = CGPath(roundedRect: cap, cornerWidth: rr, cornerHeight: rr, transform: nil)
            c.saveGState(); c.addPath(path); c.clip()
            if solid { c.setFillColor(Palette.espD); c.fill(cap) }
            else {
                c.drawLinearGradient(grad([(0, rgba(70, 45, 31, 0.80)), (1, rgba(40, 24, 16, 0.88))]),
                                     start: CGPoint(x: 0, y: cap.minY), end: CGPoint(x: 0, y: cap.maxY), options: [])
                // inner glow
                c.setShadow(offset: .zero, blur: 18, color: rgba(255, 236, 210, 0.16))
                c.addRect(cap.insetBy(dx: -30, dy: -30)); c.addPath(path); c.setFillColor(CGColor(gray: 0, alpha: 1)); c.fillPath(using: .evenOdd)
                c.setShadow(offset: .zero, blur: 0, color: nil)
            }
            // top inner highlight, bottom inner shade
            c.setFillColor(rgba(255, 244, 222, 0.55)); c.fill(CGRect(x: cap.minX, y: cap.minY, width: cap.width, height: 1))
            c.setFillColor(CGColor(gray: 0, alpha: 0.3)); c.fill(CGRect(x: cap.minX, y: cap.maxY - 1, width: cap.width, height: 1))
            c.restoreGState()
            // 1 pt gradient rim, white top-left to cream bottom-right
            let ring = CGPath(roundedRect: cap.insetBy(dx: 0.5, dy: 0.5), cornerWidth: rr - 0.5, cornerHeight: rr - 0.5, transform: nil)
            CupArt.strokeLinear(c, ring, 1, grad([(0, CGColor(gray: 1, alpha: 0.95)), (0.36, CGColor(gray: 1, alpha: 0.05)), (0.6, CGColor(gray: 1, alpha: 0)), (1, rgba(255, 244, 222, 0.5))]),
                                CGPoint(x: cap.minX, y: cap.minY), CGPoint(x: cap.maxX, y: cap.maxY))
            if !solid {
                c.saveGState(); c.setAlpha(0.55)
                CupArt.strokeLinear(c, ring, 1.2, grad([(0, CGColor(gray: 1, alpha: 0)), (0.62, CGColor(gray: 1, alpha: 0)), (0.78, rgba(140, 170, 255, 0.9)), (0.9, rgba(255, 160, 190, 0.9)), (1, rgba(255, 225, 150, 0.9))]),
                                    CGPoint(x: cap.minX, y: cap.minY), CGPoint(x: cap.maxX, y: cap.maxY))
                c.restoreGState()
            }
            // bridge, 11 x 2, bright at the capsule end
            let by = H / 2 - 1
            let br = CGRect(x: bridgeRight ? cap.maxX : 0, y: by, width: bw, height: 2)
            let bp = CGPath(roundedRect: br, cornerWidth: 1, cornerHeight: 1, transform: nil)
            CupArt.fillLinear(c, bp, grad([(0, rgba(255, 244, 222, 0.9)), (1, rgba(255, 244, 222, 0.3))]),
                              CGPoint(x: bridgeRight ? br.minX : br.maxX, y: 0), CGPoint(x: bridgeRight ? br.maxX : br.minX, y: 0))
            return true
        }
        return (img, cap)
    }

    static let mainFont = NSFont.monospacedDigitSystemFont(ofSize: 17, weight: .semibold)
    static let infFont = NSFont.systemFont(ofSize: 21, weight: .semibold)
    static let subFont = NSFont.systemFont(ofSize: 10.5, weight: .regular)
    static let capFont = NSFont.systemFont(ofSize: 12.5, weight: .medium)

    static func mainLine(_ m: Double) -> NSAttributedString {
        let col = Palette.nsCreamL
        let s = NSMutableAttributedString()
        if m.isInfinite {
            s.append(NSAttributedString(string: "∞ ", attributes: [.font: infFont, .foregroundColor: col, .baselineOffset: -1]))
            s.append(NSAttributedString(string: "No limit", attributes: [.font: mainFont, .foregroundColor: col, .kern: -0.2]))
        } else {
            s.append(NSAttributedString(string: Tok.label(m), attributes: [.font: mainFont, .foregroundColor: col, .kern: -0.2]))
        }
        return s
    }
    static func subLine(_ ai: String) -> NSAttributedString {
        return NSAttributedString(string: "while \(ai) works", attributes: [.font: subFont, .foregroundColor: Palette.nsCreamL.withAlphaComponent(0.9)])
    }

    /// Text block image (both lines, left aligned), transparent background.
    static func text(_ lines: [NSAttributedString], gap: CGFloat) -> NSImage {
        let sizes = lines.map { $0.size() }
        let w = ceil(sizes.map { $0.width }.max() ?? 0), h = ceil(sizes.reduce(0) { $0 + $1.height } + gap * CGFloat(max(0, lines.count - 1)))
        return NSImage(size: NSSize(width: w, height: h), flipped: true) { _ in
            var y: CGFloat = 0
            for (l, s) in zip(lines, sizes) { l.draw(at: NSPoint(x: 0, y: y)); y += s.height + gap }
            return true
        }
    }
}

// MARK: the cup layer

final class CupDrawer: NSObject, CALayerDelegate {
    weak var sim: CupSim?
    var mir: CGFloat = 1, reduce = false, dark = false
    static let pad: CGFloat = 60
    func action(for layer: CALayer, forKey event: String) -> CAAction? { return NSNull() }
    func draw(_ layer: CALayer, in c: CGContext) {
        guard let sim else { return }
        let P = CupDrawer.pad
        c.translateBy(x: 0, y: layer.bounds.height); c.scaleBy(x: 1, y: -1)   // y down
        c.translateBy(x: P + Cup.KX, y: P + Cup.KY)                          // knot
        c.translateBy(x: -mir * Cup.KXc, y: -Cup.KYc); c.scaleBy(x: mir, y: 1) // cup space
        CupArt.draw(c, sim: sim, reduce: reduce, dark: dark, px: layer.contentsScale)
    }
}

// MARK: one screen's layers

final class Scene {
    let screen: NSScreen
    let gRect: CGRect
    let window: OverlayPanel
    let root = CALayer()
    let scrim = CAGradientLayer()
    let beadsDark = CAShapeLayer(), beadsCream = CAShapeLayer(), aheadDots = CAShapeLayer()
    var numerals: [CALayer] = []
    let ropeUnder = CAShapeLayer(), ropeOver = CAShapeLayer(), pinShadow = CAShapeLayer(), pin = CAShapeLayer()
    let tether = CAShapeLayer(), ring1 = CAShapeLayer(), ring2 = CAShapeLayer()
    let cupShadow = CALayer(), cup = CALayer()
    let cupDrawer = CupDrawer()
    var dropBodies: [CAShapeLayer] = [], dropLights: [CAShapeLayer] = []
    let pillBg = CALayer(), pillText = CALayer(), capBg = CALayer(), capText = CALayer()
    var pillKey = "", capKey = ""
    var pillCap = CGRect.zero, capCap = CGRect.zero
    var toLocal: CGAffineTransform
    let scale: CGFloat

    init(screen: NSScreen, numeralImages: [NSImage]) {
        self.screen = screen
        gRect = GSpace.rect(of: screen)
        scale = screen.backingScaleFactor
        toLocal = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -gRect.minX, ty: gRect.height + gRect.minY)
        window = OverlayPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .popUpMenu
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        let v = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        v.wantsLayer = true
        window.contentView = v

        root.frame = CGRect(origin: .zero, size: screen.frame.size)
        root.delegate = NoAnim.shared
        v.layer?.addSublayer(root)

        scrim.type = .radial
        scrim.frame = root.bounds
        scrim.colors = [rgba(30, 16, 8, 0.04), rgba(30, 16, 8, 0.14), rgba(30, 16, 8, 0.22)]
        scrim.locations = [0, 0.55, 1]
        scrim.opacity = 0
        let all: [CALayer] = [scrim, beadsDark, beadsCream, aheadDots, ropeUnder, ropeOver, pinShadow, pin, tether, ring1, ring2,
                              cupShadow, cup, pillBg, pillText, capBg, capText]
        for l in all { l.delegate = NoAnim.shared; l.contentsScale = scale }
        cup.delegate = cupDrawer
        beadsDark.fillColor = rgba(40, 22, 12, 0.45)
        beadsCream.fillColor = Palette.cream
        aheadDots.fillColor = CGColor(gray: 1, alpha: 0.8)
        ropeUnder.strokeColor = rgba(40, 22, 12, 0.4); ropeUnder.fillColor = nil; ropeUnder.lineCap = .round
        ropeOver.strokeColor = Palette.cream; ropeOver.fillColor = nil; ropeOver.lineCap = .round
        pinShadow.fillColor = rgba(40, 22, 12, 0.4)
        pin.fillColor = Palette.cream; pin.strokeColor = CGColor(gray: 1, alpha: 1); pin.lineWidth = 1
        tether.strokeColor = rgba(251, 242, 226, 0.85); tether.lineWidth = 2; tether.lineDashPattern = [2, 5]; tether.lineCap = .round; tether.fillColor = nil
        ring1.fillColor = nil; ring2.fillColor = nil; ring2.lineWidth = 1
        // cup: drawn at BASE x screen scale so the layer's own scale never softens it
        let P = CupDrawer.pad
        cup.bounds = CGRect(x: 0, y: 0, width: Cup.GW + 2 * P, height: Cup.GH + 2 * P)
        cup.anchorPoint = CGPoint(x: (P + Cup.KX) / cup.bounds.width, y: 1 - (P + Cup.KY) / cup.bounds.height)
        cup.contentsScale = scale * Cup.BASE
        cup.needsDisplayOnBoundsChange = false
        cupShadow.frame = cup.bounds
        cupShadow.delegate = NoAnim.shared
        cup.addSublayer(cupShadow)
        for l in [pillBg, capBg] {
            l.shadowColor = rgba(30, 15, 5, 1); l.shadowOpacity = 0.26; l.shadowRadius = 14; l.shadowOffset = CGSize(width: 0, height: -12)
        }
        root.addSublayer(scrim)
        for l in [beadsDark, beadsCream, aheadDots] { root.addSublayer(l) }
        for img in numeralImages {
            let n = CALayer(); n.delegate = NoAnim.shared; n.contentsScale = scale
            n.contents = img.layerContents(forContentsScale: scale)
            n.bounds = CGRect(origin: .zero, size: img.size); n.isHidden = true
            root.addSublayer(n); numerals.append(n)
        }
        for l in [ropeUnder, ropeOver, pinShadow, pin, tether, ring1, ring2, cup] { root.addSublayer(l) }
        for _ in 0..<16 {
            let b = CAShapeLayer(), h = CAShapeLayer()
            for l in [b, h] { l.delegate = NoAnim.shared; l.contentsScale = scale; l.isHidden = true; root.addSublayer(l) }
            b.fillColor = hex(0x2F1B10); b.strokeColor = rgba(243, 228, 204, 0.6); b.lineWidth = 0.8
            h.fillColor = rgba(255, 250, 240, 0.85)
            dropBodies.append(b); dropLights.append(h)
        }
        for l in [pillBg, pillText, capBg, capText] { root.addSublayer(l) }
    }

    /// Cast shadow of cup and saucer, in the cup layer's own (y-up) space.
    func setShadow(mir: CGFloat, dark: Bool) {
        let P = CupDrawer.pad, H = cup.bounds.height
        var t = CGAffineTransform(a: mir, b: 0, c: 0, d: -1, tx: P + Cup.KX - mir * Cup.KXc, ty: H - (P + Cup.KY - Cup.KYc))
        cupShadow.shadowPath = Cup.silhouette.copy(using: &t)
        cupShadow.shadowColor = dark ? CGColor(gray: 0, alpha: 1) : rgba(50, 26, 10, 1)
        cupShadow.shadowOpacity = dark ? 0.5 : 0.2
        cupShadow.shadowRadius = 13
        cupShadow.shadowOffset = CGSize(width: 0, height: -18)
    }

    func local(_ p: CGPoint) -> CGPoint { return p.applying(toLocal) }
    func localPath(_ p: CGPath) -> CGPath { var t = toLocal; return p.copy(using: &t) ?? p }
    func show() { window.orderFrontRegardless() }
    func hide() { window.orderOut(nil) }
}

final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { return true }
    override var canBecomeMain: Bool { return false }
}

// MARK: the engine

protocol DragHost: AnyObject {
    func dragBegan()
    func dragEnded()
    func dragCommitted(minutes: Double)
    /// Live menu-bar preview while the overlay is up: coffee level, step (-1 none), steam on.
    func dragPreview(level: CGFloat, step: Int, steam: Bool)
    var aiName: String { get }
}

final class DragEngine {
    weak var host: DragHost?
    var clock: () -> Double = { CACurrentMediaTime() * 1000 }
    var reduceMotion: Bool { return forceReduce ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var reduceTransparency: Bool { return forceSolid ?? NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    var forceReduce: Bool? = nil, forceSolid: Bool? = nil, forceDark: Bool? = nil
    var soundOn = true
    var offscreen = false
    var externalPointer = false   // developer demo feeds the pointer itself
    var screensOverride: [NSScreen]? = nil

    private(set) var active = false
    var phase = ""           // drag / release / cancel
    var virtualDrag = false
    var ix: CGFloat = 0, iy: CGFloat = 0, sx: CGFloat = 0, sy: CGFloat = 0
    var mx: CGFloat = 0, my: CGFloat = 0, kx0: CGFloat = 0, ky0: CGFloat = 0
    var ux: CGFloat = 0, uy: CGFloat = 1
    var step = -1, commitStep = -1
    var sc: CGFloat = 0.5, scv: CGFloat = 0, q: CGFloat = 1, qv: CGFloat = 0
    var sagX: CGFloat = 0, sagY: CGFloat = 0, sagVX: CGFloat = 0, sagVY: CGFloat = 0
    var pulseT: Double = -10000, swapT: Double = -10000, last: Double = 0, rT: Double = 0, startT: Double = 0
    var posKeep: CGFloat = 0, lvKeep: CGFloat = 0, strA: CGFloat = 0
    var side: CGFloat = 1, mir: CGFloat = 1
    var dEff: CGFloat = 0
    let sim = CupSim()
    var scenes: [Scene] = []
    var lastFrame: (kx: CGFloat, ky: CGFloat, th: CGFloat, sc: CGFloat) = (0, 0, 0, 1)
    var frames = 0
    private var timer: Timer?
    private var hintT0: Double = 0, hintX0: CGFloat = 0
    private var commitWork: DispatchWorkItem?
    private var numeralImages: [NSImage] = []

    init() {
        numeralImages = Tok.steps.enumerated().map { i, s in
            TextArt.numeral(Tok.short(s.minutes), size: i == 9 ? 18 : 12, weight: i == 9 ? .bold : .semibold)
        }
    }

    // MARK: input

    func begin(iconG: CGPoint, mouseG: CGPoint, virtual: Bool = false) {
        if active { return }
        ix = iconG.x; iy = iconG.y
        let scr = screenRect(containing: iconG)
        sx = ix; sy = max(iy, scr.minY + Tok.anchorY)
        side = sx > scr.midX ? -1 : 1
        mir = -side                                  // the handle on the side away from the capsule
        active = true; phase = "drag"; step = -1; commitStep = -1
        sc = reduceMotion ? Cup.BASE : 0.5; scv = 0; q = 1; qv = 0
        pulseT = -10000; swapT = -10000
        mx = mouseG.x; my = mouseG.y; kx0 = mx; ky0 = my; posKeep = 0; strA = 0; lvKeep = 0
        sagX = 0; sagY = 0; sagVX = 0; sagVY = 0
        sim.reset()
        sim.spawnAt = { [weak self] sd in
            guard let self else { return (.zero, 1) }
            let f = self.lastFrame
            return (Cup.toG(CGPoint(x: sd * Cup.SW * 0.88, y: Cup.H + 16), mir: self.mir, kx: f.kx, ky: f.ky, th: f.th, sc: f.sc), f.sc)
        }
        virtualDrag = virtual
        last = clock(); startT = last; frames = 0
        buildScenes()
        host?.dragBegan()
        if !offscreen {
            for s in scenes { s.show() }
            if let s = scenes.first(where: { $0.gRect.contains(iconG) }) ?? scenes.first { s.window.makeKey() }
            let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        tick()
    }

    func move(to g: CGPoint) {
        guard active, phase == "drag", !virtualDrag else { return }
        mx = g.x; my = g.y
    }

    /// Mouse up. Commits if a step is chosen, else cancels.
    func release() {
        guard active, phase == "drag", !virtualDrag else { return }
        endDrag(commit: step >= 0)
    }
    func cancel() {
        guard active, phase == "drag" else { return }
        virtualDrag = false; scriptPath = nil
        endDrag(commit: false)
    }
    /// A real press during the hint stops the hint at once.
    func abortHint() {
        guard active, virtualDrag else { return }
        virtualDrag = false; scriptPath = nil
        finish()
    }

    /// Developer demo (AWAKE_DEMO): a scripted pointer path through the real overlay. Returns nil to release.
    var scriptPath: ((Double) -> CGPoint?)? = nil
    var scriptCommits = false
    func scripted(iconG: CGPoint, commit: Bool, path: @escaping (Double, CGPoint) -> CGPoint?) {
        if active { return }
        // set the script before begin(): begin() runs the first frame at once
        hintT0 = clock()
        scriptCommits = commit
        scriptPath = { [weak self] t in
            guard let self else { return nil }
            return path(t, CGPoint(x: self.sx, y: self.sy))
        }
        begin(iconG: iconG, mouseG: CGPoint(x: iconG.x, y: iconG.y + 2), virtual: true)
    }

    /// The nudge: the cup pulls its own string out a little and lets go.
    func hint(iconG: CGPoint) {
        if active { return }
        hintT0 = clock(); hintX0 = iconG.x; scriptPath = nil   // before begin(): it runs the first frame at once
        begin(iconG: iconG, mouseG: CGPoint(x: iconG.x, y: iconG.y + 2), virtual: true)
    }

    // MARK: internals

    func screenRect(containing p: CGPoint) -> CGRect {
        let list = screensOverride ?? NSScreen.screens
        for s in list { let r = GSpace.rect(of: s); if r.contains(p) { return r } }
        // a point on the menu bar's top edge (y == minY) counts for the screen below it
        for s in list { let r = GSpace.rect(of: s); if p.x >= r.minX && p.x <= r.maxX && p.y >= r.minY - 2 && p.y <= r.maxY { return r } }
        return list.first.map { GSpace.rect(of: $0) } ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    }

    private func buildScenes() {
        scenes.forEach { $0.hide() }
        let list = screensOverride ?? NSScreen.screens
        let dark = forceDark ?? (NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        scenes = list.map { s in
            let sc = Scene(screen: s, numeralImages: numeralImages)
            sc.cupDrawer.sim = sim; sc.cupDrawer.mir = mir; sc.cupDrawer.dark = dark
            sc.setShadow(mir: mir, dark: dark)
            return sc
        }
    }

    private func endDrag(commit: Bool) {
        rT = clock()
        kx0 = mx; ky0 = my
        q = 1; qv = commit ? -1.5 : -0.8
        SoundBox.shared.pour(rate: 0, inf: false, active: false)
        if commit {
            phase = "release"; commitStep = step
            let minutes = Tok.steps[max(0, step)].minutes
            if soundOn && !offscreen { SoundBox.shared.glass() }
            let w = DispatchWorkItem { [weak self] in self?.host?.dragCommitted(minutes: minutes) }
            commitWork = w
            if offscreen { host?.dragCommitted(minutes: minutes) }
            else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w) }
        } else {
            phase = "cancel"; commitStep = -1
        }
    }

    private func finish() {
        active = false; phase = ""
        timer?.invalidate(); timer = nil
        for s in scenes { s.hide() }
        scenes = []
        SoundBox.shared.pour(rate: 0, inf: false, active: false)
        host?.dragEnded()
    }

    private func onStep(_ i: Int) {
        let prev = step, now = clock()
        step = i; pulseT = now
        if i >= 0 { swapT = now }
        if soundOn {
            if i > prev { SoundBox.shared.tick(step: i, up: true); if i == 9 { SoundBox.shared.infinity() } }
            else if i < prev { SoundBox.shared.tick(step: max(i, 0), up: false) }
        }
        if !virtualDrag && !offscreen {
            let hp = NSHapticFeedbackManager.defaultPerformer
            if i == 5 || i == 8 { hp.perform(.levelChange, performanceTime: .now) }
            else if i == 9 {
                hp.perform(.levelChange, performanceTime: .now)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { hp.perform(.generic, performanceTime: .now) }
            } else { hp.perform(.generic, performanceTime: .now) }
            if i >= 0 && NSWorkspace.shared.isVoiceOverEnabled {
                NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                     userInfo: [.announcement: Tok.label(Tok.steps[i].minutes), .priority: NSAccessibilityPriorityLevel.high.rawValue])
            }
        }
    }

    /// One frame. Public so the self-test can drive it with a synthetic clock.
    func tick() {
        guard active else { return }
        let now = clock()
        // never trust the first timestamp delta: clamp dt to [1 ms, 33 ms] (spec 12)
        let dt = clampf(CGFloat((now - last) / 1000), 0.001, 0.033)
        last = max(now, last)
        frames += 1
        let reduce = reduceMotion
        if virtualDrag, let script = scriptPath {
            if let g = script(max(0, now - hintT0)) { mx = g.x; my = g.y }
            else { virtualDrag = false; scriptPath = nil; endDrag(commit: scriptCommits && step >= 0) }
        } else if virtualDrag {
            let p = max(0, (now - hintT0) / 1700)
            if p >= 1 { virtualDrag = false; endDrag(commit: false) }
            else {
                let dd = 104 * CGFloat(pow(sin(p * .pi), 0.85)) + 3
                mx = hintX0 - 0.35 * dd; my = sy + 0.94 * dd
            }
        } else if phase == "drag" && !offscreen && !externalPointer {
            let g = GSpace.fromCocoa(NSEvent.mouseLocation); mx = g.x; my = g.y
            NSCursor.closedHand.set()
        }
        let dx = mx - sx, dy = my - sy, d = hypot(dx, dy)
        if phase == "drag" && d > 1 { ux = dx / d; uy = dy / d }
        dEff = (phase == "drag" && my < sy - 6) ? 0 : d
        if phase == "drag" { let ns = Tok.stepFor(dEff, step); if ns != step { onStep(ns) } }
        var kx: CGFloat, ky: CGFloat, ax = sx, ay = sy
        if phase == "drag" { kx = mx; ky = my; kx0 = kx; ky0 = ky }
        else {
            qv += (-Tok.relK * q - Tok.relC * qv) * dt; q += qv * dt; q = max(q, -0.05)
            let qq = reduce ? 0 : q
            kx = lerpf(ix, kx0, qq); ky = lerpf(iy, ky0, qq); ax = lerpf(ix, sx, qq); ay = lerpf(iy, sy, qq)
        }
        let drag = phase == "drag"
        let dead = drag && dEff < Tok.dead
        let pos = drag ? Tok.posFor(dEff) : posKeep
        if drag { posKeep = pos }
        let isInf = drag ? step == 9 : commitStep == 9
        let lvT: CGFloat = drag ? (step < 0 ? 0 : Cup.FR(pos) * sstep(Tok.dead, Tok.dead + 14, dEff)) : lvKeep
        if drag { lvKeep = lvT }
        let BASE = Cup.BASE
        if phase == "release" {
            let p = CGFloat(max(0, (now - rT) / 1000))
            sc = p < 0.2 ? BASE * (1 + 0.04 * sin(p / 0.2 * .pi)) : lerpf(BASE, 0.36, sstep(0.26, 0.5, p))
        } else if phase == "cancel" {
            let p = CGFloat((now - rT) / 1000)
            sc = lerpf(BASE, 0.36, sstep(0.12, 0.34, p))
        } else {
            scv += ((BASE - sc) * Tok.growK - scv * Tok.growC) * dt; sc += scv * dt
        }
        sim.step(dt: dt, kx: kx, ky: ky, level: lvT, inf: isInf && (phase == "drag" || phase == "release"), reduce: reduce)
        if soundOn && !offscreen {
            SoundBox.shared.pour(rate: abs(sim.lvv) * (sim.lvv > 0 ? 1 : 0.3), inf: isInf && drag, active: drag && !virtualDrag)
        }
        let th = reduce ? 0 : sim.th
        lastFrame = (kx, ky, th, sc)
        let tx = reduce ? 0 : clampf(-sim.svx * Tok.sagGain, -Tok.sagMax, Tok.sagMax), ty = reduce ? 0 : clampf(-sim.svy * Tok.sagGain, -Tok.sagMax, Tok.sagMax)
        sagVX += ((tx - sagX) * Tok.sagK - sagVX * Tok.sagC) * dt; sagVY += ((ty - sagY) * Tok.sagK - sagVY * Tok.sagC) * dt
        sagX = fin(sagX + sagVX * dt); sagY = fin(sagY + sagVY * dt)
        strA += (((drag && !dead) || !drag ? 1 : 0) - strA) * min(1, dt / 0.09)
        let op: CGFloat = phase == "release" ? clampf(1 - CGFloat(now - rT - 300) / 320, 0, 1) : (phase == "cancel" ? clampf(1 - CGFloat(now - rT - 160) / 200, 0, 1) : 1)
        draw(now: now, d: d, kx: kx, ky: ky, ax: ax, ay: ay, dead: dead, th: th, op: op)
        host?.dragPreview(level: clampf(sim.lv, 0, 1), step: drag ? step : -1, steam: isInf && drag)
        if phase != "drag" {
            let p = now - rT, end: Double = phase == "release" ? 680 : 420
            if p >= end { finish(); return }
        }
    }

    // MARK: drawing

    private func draw(now: Double, d: CGFloat, kx: CGFloat, ky: CGFloat, ax: CGFloat, ay: CGFloat, dead: Bool, th: CGFloat, op: CGFloat) {
        let drag = phase == "drag", reduce = reduceMotion
        let nx = -uy, ny = ux

        // ladder: passed rungs are cream beads; the next two and every hour rung show a dot and their time
        let beadD = CGMutablePath(), beadC = CGMutablePath(), dots = CGMutablePath()
        var numPos: [CGPoint?] = Array(repeating: nil, count: 10)
        if drag && !dead && strA > 0.05 {
            for (i, s) in Tok.steps.enumerated() {
                let px = sx + ux * s.d, py = sy + uy * s.d
                let passed = d >= s.d - 0.5, near = i <= step + 2 || i >= 5
                if passed {
                    beadD.addEllipse(in: CGRect(x: px - 3.2, y: py - 3.2, width: 6.4, height: 6.4))
                    beadC.addEllipse(in: CGRect(x: px - 2.5, y: py - 2.5, width: 5, height: 5))
                } else if near {
                    let ns: CGFloat = (nx * side > 0) ? -1 : 1
                    let lx = px + nx * ns * 66, ly = py + ny * ns * 66
                    let gw = (Cup.W + Cup.SW) * 0.5 * sc + 34
                    if abs(lx - kx) < gw + 40 && ly > ky - 20 && ly < ky + 130 * sc + 24 { continue }
                    dots.addEllipse(in: CGRect(x: px - 2, y: py - 2, width: 4, height: 4))
                    numPos[i] = CGPoint(x: lx, y: ly)
                }
            }
        }
        // the string, with its pin at the anchor
        var rope: CGPath? = nil, pinP: CGPath? = nil, pinS: CGPath? = nil, ropeW: CGFloat = 2
        if strA > 0.02 {
            let p = CGMutablePath(); p.move(to: CGPoint(x: ax, y: ay))
            p.addQuadCurve(to: CGPoint(x: kx, y: ky), control: CGPoint(x: (ax + kx) / 2 + sagX, y: (ay + ky) / 2 + sagY))
            rope = p
            ropeW = lerpf(2.4, 1.3, clampf(Tok.posFor(d) / 9, 0, 1))
            pinS = CGPath(ellipseIn: CGRect(x: ax - 4.4, y: ay - 4.4, width: 8.8, height: 8.8), transform: nil)
            pinP = CGPath(ellipseIn: CGRect(x: ax - 3.4, y: ay - 3.4, width: 6.8, height: 6.8), transform: nil)
        }
        var tetherP: CGPath? = nil
        if drag && dead { let t = CGMutablePath(); t.move(to: CGPoint(x: ix, y: iy + 8)); t.addLine(to: CGPoint(x: kx, y: ky)); tetherP = t }
        // release ring at the icon
        var r1: CGPath? = nil, r2: CGPath? = nil, rp: CGFloat = 0
        if phase == "release" && !reduce {
            rp = clampf(CGFloat(now - rT - 330) / 520, 0, 1)
            if rp > 0 && rp < 1 {
                let a = 10 + 34 * rp, b = 6 + 18 * rp
                r1 = CGPath(ellipseIn: CGRect(x: ix - a, y: iy - a, width: 2 * a, height: 2 * a), transform: nil)
                r2 = CGPath(ellipseIn: CGRect(x: ix - b, y: iy - b, width: 2 * b, height: 2 * b), transform: nil)
            }
        }
        // capsule placement: attach point on the bowl wall on the capsule side, 40 pt below the rim
        let showCap = drag && dead
        let showPill = !dead && (step >= 0 || !drag)
        let attach = Cup.toG(CGPoint(x: -Cup.hwOut(40), y: 40), mir: mir, kx: kx, ky: ky, th: th, sc: sc)
        let pop = 1 + (reduce ? 0 : 0.05 * clampf(CGFloat(1 - (now - pulseT) / 220), 0, 1))
        let pd: CGFloat = drag ? 1 : op
        let swapP = reduce ? 1 : clampf(CGFloat((now - swapT) / 200), 0, 1), swapE = 1 - pow(1 - swapP, 3)

        // scrim
        var scrimA = clampf(CGFloat((now - startT) / 150), 0, 1) * (reduce ? 0.6 : 1)
        if phase != "drag" {
            let end: Double = phase == "release" ? 680 : 420
            scrimA *= clampf(CGFloat(end - (now - rT)) / 150, 0, 1)
        }

        CATransaction.begin(); CATransaction.setDisableActions(true)
        let solid = reduceTransparency
        let ai = host?.aiName ?? "Claude"
        for s in scenes {
            s.scrim.opacity = Float(scrimA)
            let c = s.local(CGPoint(x: sx, y: sy))
            let W = s.root.bounds.width, H = s.root.bounds.height
            let far = [CGPoint(x: 0, y: 0), CGPoint(x: W, y: 0), CGPoint(x: 0, y: H), CGPoint(x: W, y: H)].map { hypot($0.x - c.x, $0.y - c.y) }.max() ?? 1000
            s.scrim.startPoint = CGPoint(x: c.x / W, y: c.y / H)
            s.scrim.endPoint = CGPoint(x: (c.x + far) / W, y: (c.y + far) / H)
            s.beadsDark.path = s.localPath(beadD); s.beadsCream.path = s.localPath(beadC); s.aheadDots.path = s.localPath(dots)
            for (i, n) in s.numerals.enumerated() {
                if let np = numPos[i] { n.isHidden = false; n.position = s.local(np) } else { n.isHidden = true }
            }
            s.ropeUnder.path = rope.map { s.localPath($0) }; s.ropeOver.path = s.ropeUnder.path
            s.ropeUnder.lineWidth = ropeW + 2.6; s.ropeOver.lineWidth = ropeW
            s.pinShadow.path = pinS.map { s.localPath($0) }; s.pin.path = pinP.map { s.localPath($0) }
            for l in [s.ropeUnder, s.ropeOver, s.pinShadow, s.pin] { l.opacity = Float(strA) }
            s.tether.path = tetherP.map { s.localPath($0) }
            s.ring1.path = r1.map { s.localPath($0) }; s.ring2.path = r2.map { s.localPath($0) }
            s.ring1.strokeColor = rgba(243, 228, 204, 0.65 * (1 - rp)); s.ring1.lineWidth = 3 * (1 - rp) + 0.6
            s.ring2.strokeColor = CGColor(gray: 1, alpha: 0.4 * (1 - rp))
            // cup: redraw only on the screen it is on
            let box = CGRect(x: kx - 260 * sc, y: ky - 200 * sc, width: 520 * sc, height: 420 * sc)
            if s.gRect.intersects(box) {
                s.cup.isHidden = false
                s.cup.position = s.local(CGPoint(x: kx, y: ky))
                s.cup.transform = CATransform3DConcat(CATransform3DMakeScale(sc, sc, 1), CATransform3DMakeRotation(-th, 0, 0, 1))
                s.cup.opacity = Float(op)
                s.cupDrawer.reduce = reduce
                s.cup.setNeedsDisplay()
            } else { s.cup.isHidden = true }
            // drops leave the saucer lip and fall in screen space
            for k in 0..<s.dropBodies.count {
                let b = s.dropBodies[k], h = s.dropLights[k]
                if k < sim.drops.count {
                    let dd = sim.drops[k], a = clampf(1 - (dd.age - 0.28) / 0.34, 0, 1), st = 1 + clampf(dd.vy / 1500, 0, 0.9)
                    let lp = s.local(CGPoint(x: dd.x, y: dd.y))
                    b.path = CGPath(ellipseIn: CGRect(x: lp.x - dd.r * 0.82, y: lp.y - dd.r * st, width: dd.r * 1.64, height: dd.r * st * 2), transform: nil)
                    let hr = max(0.4, dd.r * 0.25)
                    h.path = CGPath(ellipseIn: CGRect(x: lp.x - dd.r * 0.3 - hr, y: lp.y + dd.r * 0.35 - hr, width: 2 * hr, height: 2 * hr), transform: nil)
                    b.opacity = Float(a); h.opacity = Float(a); b.isHidden = false; h.isHidden = false
                } else { b.isHidden = true; h.isHidden = true }
            }
            // the time capsule and the dead-zone caption
            placeCapsule(s, bg: s.capBg, text: s.capText, show: showCap, key: "cap" + (solid ? "s" : "") + "\(side)",
                         make: { TextArt.text([NSAttributedString(string: "Pull to choose a time", attributes: [.font: TextArt.capFont, .foregroundColor: Palette.nsCreamL])], gap: 0) },
                         padX: 15, padY: 7, minW: 0, attach: attach, pop: 1, alpha: 1, rise: 0, solid: solid, isCap: true)
            let m = step >= 0 ? Tok.steps[step].minutes : (commitStep >= 0 ? Tok.steps[commitStep].minutes : 15)
            placeCapsule(s, bg: s.pillBg, text: s.pillText, show: showPill && (step >= 0 || commitStep >= 0), key: "\(m)|\(ai)|\(solid)|\(side)",
                         make: { TextArt.text([TextArt.mainLine(m), TextArt.subLine(ai)], gap: 1) },
                         padX: 19, padY: 9, minW: 136, attach: attach, pop: pop * (drag ? 1 : lerpf(0.9, 1, pd)), alpha: pd,
                         rise: 7 * (1 - swapE), textAlpha: 0.1 + 0.9 * swapE, solid: solid, isCap: false)
        }
        CATransaction.commit()
    }

    /// Sets a capsule's two layers: the glass background (with its bridge) and the text above it.
    private func placeCapsule(_ s: Scene, bg: CALayer, text: CALayer, show: Bool, key: String, make: () -> NSImage,
                              padX: CGFloat, padY: CGFloat, minW: CGFloat, attach: CGPoint, pop: CGFloat, alpha: CGFloat,
                              rise: CGFloat, textAlpha: CGFloat = 1, solid: Bool, isCap: Bool) {
        guard show, alpha > 0.001 else { bg.isHidden = true; text.isHidden = true; return }
        let bridgeRight = side < 0   // capsule left of the cup: the bridge points right
        if (isCap ? s.capKey : s.pillKey) != key {
            let ti = make()
            let size = CGSize(width: max(minW, ceil(ti.size.width + 2 * padX)), height: ceil(ti.size.height + 2 * padY + (isCap ? 0 : 1)))
            let (img, cap) = TextArt.capsule(size: size, bridgeRight: bridgeRight, solid: solid)
            bg.contents = img.layerContents(forContentsScale: s.scale); bg.bounds = CGRect(origin: .zero, size: img.size)
            text.contents = ti.layerContents(forContentsScale: s.scale); text.bounds = CGRect(origin: .zero, size: ti.size)
            if isCap { s.capKey = key; s.capCap = cap } else { s.pillKey = key; s.pillCap = cap }
        }
        let cap = isCap ? s.capCap : s.pillCap
        let w = cap.width, h = cap.height, gap: CGFloat = 12
        let scr = s.gRect
        var x = side > 0 ? attach.x + gap : attach.x - gap - w
        x = clampf(x, scr.minX + 8, scr.maxX - w - 8)
        let y = clampf(attach.y - h / 2, scr.minY + 36, scr.maxY - h - 8)
        // scale about the edge that faces the cup
        let ox = side > 0 ? x : x + w, oy = y + h / 2
        func sp(_ p: CGPoint) -> CGPoint { return CGPoint(x: ox + (p.x - ox) * pop, y: oy + (p.y - oy) * pop) }
        let imgMinX = x - cap.minX
        bg.isHidden = false; text.isHidden = false
        bg.position = s.local(sp(CGPoint(x: imgMinX + bg.bounds.width / 2, y: y + h / 2)))
        bg.transform = CATransform3DMakeScale(pop, pop, 1)
        let tx = x + padX, ty = y + (h - text.bounds.height) / 2 + rise
        text.position = s.local(sp(CGPoint(x: tx + text.bounds.width / 2, y: ty + text.bounds.height / 2)))
        text.transform = CATransform3DMakeScale(pop, pop, 1)
        bg.opacity = Float(alpha); text.opacity = Float(alpha * textAlpha)
    }
}
