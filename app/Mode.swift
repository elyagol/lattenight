// What keeps the Mac awake: only while the AI works (the original behaviour, the default), or for the
// whole timer whatever the AI does. The choice is two cards at the top of the menu, each with a cup, and
// the live status line sits under them as their caption.
import AppKit

enum Mode: String {
    case ai, whole
}

/// The caption under the mode cards. Pure, so the self-test can walk every state.
/// `watched` and `busy` are the short AI names ("Claude", "GPT"), in menu order.
enum Caption {
    static func text(installed: Bool, armed: Bool, end: Double?, mode: Mode,
                     watched: [String], busy: [String], hhmm: (Double) -> String) -> String {
        if !installed { return "Not installed yet" }
        guard armed, let end else { return "Off - your Mac sleeps as usual" }
        if mode == .whole {
            return end.isInfinite ? "Awake with no time limit, whatever the AI does"
                                  : "Awake until \(hhmm(end)), whatever the AI does"
        }
        if watched.isEmpty { return "No AI selected - your Mac sleeps as usual" }
        if !busy.isEmpty {
            let who = busy.joined(separator: " and ") + (busy.count > 1 ? " are" : " is")
            // the time only for one AI with a timed limit; every other line is fixed
            if busy.count == 1 && end.isFinite { return "\(who) working - Mac stays awake until \(hhmm(end))" }
            return "\(who) working - your Mac stays awake"
        }
        let who = watched.joined(separator: " and ") + (watched.count > 1 ? " are" : " is")
        return "\(who) waiting - your Mac sleeps as usual"
    }
}

// MARK: the two cards

/// Colours of the cards, from the design tokens.
enum CardInk {
    static let esp = hex(0x3B2418), espD = hex(0x2A1810), cream = hex(0xF3E4CC), creamL = hex(0xFBF2E2)
    /// Reduce Transparency menu surfaces: the translucent card is drawn as it would look on them, opaque.
    static let solidLight = hex(0xF5EEE4), solidDark = hex(0x2B1D16)

    /// `top` over an opaque `base` (white at `alpha`), as one opaque colour.
    static func whiteOver(_ base: CGColor, _ alpha: CGFloat) -> CGColor {
        let c = base.converted(to: sRGB, intent: .defaultIntent, options: nil)?.components ?? [0, 0, 0, 1]
        return CGColor(srgbRed: c[0] + (1 - c[0]) * alpha, green: c[1] + (1 - c[1]) * alpha, blue: c[2] + (1 - c[2]) * alpha, alpha: 1)
    }
}

/// One card: a cup, a title and a subline. A radio button for VoiceOver.
final class ModeCard: NSView {
    let mode: Mode
    let title: String, sub: String
    let level: CGFloat, steam: Bool
    var selected: Bool { didSet { needsDisplay = true; setAccessibilityValue(selected ? 1 : 0) } }
    var onPick: (() -> Void)?
    /// Test hook: draw as with Reduce Transparency without changing the system. (Dark: set `appearance`.)
    var forceSolid: Bool? = nil

    static let height: CGFloat = 104
    static let titleFont = NSFont.systemFont(ofSize: 14, weight: .semibold)
    static let subFont = NSFont.systemFont(ofSize: 11)

    static let BOWL = "M8 7H32L29 26.5Q28.4 30 25 30H15Q11.6 30 11 26.5Z"
    static let HANDLE = "M31.4 11Q40 11 39 18Q38 24.5 29.4 23.6"
    static let SAUCER = "M4 34Q23 37.4 42 34"
    static let WISPS = "M15 4.5q-2.4-2 0-4t0-4M22 4.5q-2.4-2 0-4t0-4M29 4.5q-2.4-2 0-4t0-4"
    static let CHECK = "M2.4 6.4l2.4 2.4 4.8-5.2"

    init(mode: Mode, title: String, sub: String, level: CGFloat, steam: Bool, selected: Bool) {
        self.mode = mode; self.title = title; self.sub = sub; self.level = level; self.steam = steam; self.selected = selected
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel("\(title). \(sub).")
        setAccessibilityValue(selected ? 1 : 0)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func mouseDown(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) { if bounds.contains(convert(e.locationInWindow, from: nil)) { onPick?() } }
    override func accessibilityPerformPress() -> Bool { onPick?(); return true }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }

    var dark: Bool { effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
    var solid: Bool { forceSolid ?? NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }

    /// Text and cup stroke colour, coffee colour.
    var ink: (text: CGColor, coffee: CGColor) {
        if selected { return dark ? (CardInk.espD, hex(0x5E3A27)) : (CardInk.creamL, hex(0xD9B88B)) }
        return (NSColor.labelColor.cgColor, dark ? hex(0xD9B88B) : hex(0x5E3A27))
    }

    override func draw(_ dirty: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        var textColor = CGColor(gray: 0, alpha: 1)
        effectiveAppearance.performAsCurrentDrawingAppearance { textColor = ink.text }
        let coffee = ink.coffee
        let r = bounds.insetBy(dx: 3, dy: 3)       // room for the drop shadow inside the view
        let shape = CGPath(roundedRect: r, cornerWidth: 17, cornerHeight: 17, transform: nil)

        // drop shadow, painted only outside the card so a translucent card stays see-through
        c.saveGState()
        let outside = CGMutablePath(); outside.addRect(bounds.insetBy(dx: -20, dy: -20)); outside.addPath(shape)
        c.addPath(outside); c.clip(using: .evenOdd)
        if selected {
            c.setShadow(offset: CGSize(width: 0, height: -3), blur: 8, color: dark ? CGColor(gray: 0, alpha: 0.4) : rgba(40, 20, 8, 0.28))
        } else if !dark {
            c.setShadow(offset: CGSize(width: 0, height: -1), blur: 3, color: rgba(40, 20, 8, 0.12))
        }
        c.addPath(shape); c.setFillColor(CGColor(gray: dark ? 0.3 : 1, alpha: 1)); c.fillPath()   // only its shadow lands
        c.restoreGState()
        // card body
        c.saveGState()
        c.addPath(shape); c.clip()
        let top: CGColor, bottom: CGColor
        if selected {
            (top, bottom) = dark ? (hex(0xFFF7E8), CardInk.cream) : (hex(0x58382A), CardInk.esp)
        } else if solid {
            let base = dark ? CardInk.solidDark : CardInk.solidLight
            (top, bottom) = dark ? (CardInk.whiteOver(base, 0.18), CardInk.whiteOver(base, 0.05)) : (CardInk.whiteOver(base, 0.34), CardInk.whiteOver(base, 0.10))
        } else {
            (top, bottom) = dark ? (CGColor(gray: 1, alpha: 0.18), CGColor(gray: 1, alpha: 0.05)) : (CGColor(gray: 1, alpha: 0.34), CGColor(gray: 1, alpha: 0.10))
        }
        c.drawLinearGradient(grad([(0, top), (1, bottom)]), start: CGPoint(x: 0, y: r.minY), end: CGPoint(x: 0, y: r.maxY), options: [])
        if selected && !dark {   // inner crema glow
            let hole = CGMutablePath(); hole.addRect(r.insetBy(dx: -30, dy: -30)); hole.addPath(shape)
            c.setShadow(offset: .zero, blur: 10, color: rgba(217, 184, 139, 0.2))
            c.addPath(hole); c.setFillColor(CGColor(gray: 0, alpha: 1)); c.fillPath(using: .evenOdd)
            c.setShadow(offset: .zero, blur: 0, color: nil)
        }
        // top highlight line and the hairline rim
        let hi: CGColor = selected ? (dark ? CGColor(gray: 1, alpha: 1) : rgba(255, 244, 222, 0.45)) : CGColor(gray: 1, alpha: dark ? 0.3 : 0.8)
        c.setStrokeColor(hi); c.setLineWidth(1)
        c.move(to: CGPoint(x: r.minX + 14, y: r.minY + 0.5)); c.addLine(to: CGPoint(x: r.maxX - 14, y: r.minY + 0.5)); c.strokePath()
        if !(selected && dark) {
            let rim: CGColor = selected ? CGColor(gray: 1, alpha: 0.3) : CGColor(gray: 1, alpha: dark ? 0.3 : 0.7)
            c.addPath(CGPath(roundedRect: r.insetBy(dx: 0.25, dy: 0.25), cornerWidth: 16.75, cornerHeight: 16.75, transform: nil))
            c.setStrokeColor(rim); c.setLineWidth(0.5); c.strokePath()
        }
        c.restoreGState()

        // the cup: 42 x 42 at (-3, -2) from the 12 / 10 padding, viewBox 0 -5 46 44 (meet)
        let s: CGFloat = 42 / 46
        c.saveGState()
        c.translateBy(x: r.minX + 12 - 3, y: r.minY + 10 - 2 + (42 - 44 * s) / 2)
        c.scaleBy(x: s, y: s)
        c.translateBy(x: 0, y: 5)
        let bowl = SVGPath.path(ModeCard.BOWL, cached: true)
        c.saveGState()
        c.addPath(bowl); c.clip()
        c.setFillColor(coffee); c.fill(CGRect(x: 0, y: 30 - 24 * level, width: 46, height: 30))
        c.restoreGState()
        c.setLineWidth(1.6); c.setStrokeColor(textColor); c.setLineJoin(.round); c.setLineCap(.round)
        c.addPath(bowl); c.strokePath()
        c.addPath(SVGPath.path(ModeCard.HANDLE, cached: true)); c.strokePath()
        c.addPath(SVGPath.path(ModeCard.SAUCER, cached: true)); c.strokePath()
        if steam {
            c.saveGState()
            c.translateBy(x: -1, y: 4)
            c.setLineWidth(1.5); c.setStrokeColor(textColor.copy(alpha: textColor.alpha * 0.75) ?? textColor)
            c.addPath(SVGPath.path(ModeCard.WISPS, cached: true)); c.strokePath()
            c.restoreGState()
        }
        c.restoreGState()

        // title and subline, bottom of the card (10 pt padding)
        let tc = NSColor(cgColor: textColor) ?? .labelColor
        let subA: CGFloat = selected ? 0.85 : 0.72
        let tA: [NSAttributedString.Key: Any] = [.font: ModeCard.titleFont, .foregroundColor: tc]
        let sA: [NSAttributedString.Key: Any] = [.font: ModeCard.subFont, .foregroundColor: tc.withAlphaComponent(tc.alphaComponent * subA)]
        let subH = ceil(ModeCard.subFont.pointSize * 1.25), titleH = ceil(ModeCard.titleFont.pointSize * 1.15)
        let subY = r.maxY - 10 - subH, titleY = subY - 2 - titleH
        (title as NSString).draw(with: NSRect(x: r.minX + 12, y: titleY + (titleH - ModeCard.titleFont.boundingRectForFont.height) / 2, width: r.width - 24, height: titleH + 4),
                                 options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: tA)
        (sub as NSString).draw(with: NSRect(x: r.minX + 12, y: subY + (subH - ModeCard.subFont.boundingRectForFont.height) / 2, width: r.width - 24, height: subH + 4),
                               options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: sA)

        // checkmark badge, top right, selected card only
        if selected {
            let b = CGRect(x: r.maxX - 9 - 18, y: r.minY + 9, width: 18, height: 18)
            c.setFillColor(dark ? CardInk.esp : CardInk.cream); c.fillEllipse(in: b)
            c.saveGState()
            c.translateBy(x: b.minX + 3.5, y: b.minY + 3.5); c.scaleBy(x: 11 / 12, y: 11 / 12)
            c.addPath(SVGPath.path(ModeCard.CHECK, cached: true))
            c.setStrokeColor(dark ? CardInk.cream : CardInk.esp); c.setLineWidth(1.8); c.setLineCap(.round); c.setLineJoin(.round); c.strokePath()
            c.restoreGState()
        }
    }

    /// Widest text this card needs, for the layout check in the self-test.
    var textWidthNeeded: CGFloat {
        max((title as NSString).size(withAttributes: [.font: ModeCard.titleFont]).width,
            (sub as NSString).size(withAttributes: [.font: ModeCard.subFont]).width) + 24
    }
}

/// The radio group of two cards. Left and right arrows switch when it has keyboard focus.
final class ModeCards: NSView {
    let ai: ModeCard, whole: ModeCard
    var onPick: ((Mode) -> Void)?

    init(width: CGFloat, mode: Mode) {
        ai = ModeCard(mode: .ai, title: "While AI works", sub: "Sleeps when it stops", level: 0.42, steam: false, selected: mode == .ai)
        whole = ModeCard(mode: .whole, title: "Whole timer", sub: "Awake until it ends", level: 0.86, steam: true, selected: mode == .whole)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: ModeCard.height + 6))
        // 18 pt from the row edges like every other row, 8 pt between the cards; each card view carries
        // 3 pt of room for its shadow on every side
        let gap: CGFloat = 8, inset: CGFloat = 18
        let cw = (width - 2 * inset - gap) / 2
        ai.frame = NSRect(x: inset - 3, y: 0, width: cw + 6, height: ModeCard.height + 6)
        whole.frame = NSRect(x: inset + cw + gap - 3, y: 0, width: cw + 6, height: ModeCard.height + 6)
        for card in [ai, whole] {
            card.onPick = { [weak self] in self?.pick(card.mode) }
            addSubview(card)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel("Stay awake")
        setAccessibilityChildren([ai, whole])
    }
    required init?(coder: NSCoder) { fatalError() }

    var mode: Mode { whole.selected ? .whole : .ai }
    func show(_ m: Mode) { ai.selected = m == .ai; whole.selected = m == .whole }
    func pick(_ m: Mode) {
        guard m != mode else { return }
        show(m)
        onPick?(m)
        NSAccessibility.post(element: m == .ai ? ai : whole, notification: .valueChanged)
    }
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with e: NSEvent) {
        if !handleArrow(e) { super.keyDown(with: e) }
    }
    /// Left = While AI works, right = Whole timer. Returns true if the key was an arrow it used.
    @discardableResult func handleArrow(_ e: NSEvent) -> Bool {
        switch e.keyCode {
        case 123: pick(.ai); return true      // left arrow
        case 124: pick(.whole); return true   // right arrow
        default: return false
        }
    }
}

// MARK: the menu-bar cue

enum BarTitle {
    /// The time beside the cup. In Whole timer it gets a thin line under it.
    static func make(_ txt: String, underline: Bool) -> NSAttributedString {
        var a: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)]
        if underline { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        return NSAttributedString(string: txt, attributes: a)
    }
}

/// Whole timer has one cue in the menu bar: a line under the time, or, with no time shown, a heavier
/// saucer line on the cup. Never both, and neither while pulling (the bar then shows a preview).
enum BarCue {
    static func decide(pulling: Bool, installed: Bool, armed: Bool, mode: Mode, text: String) -> (underline: Bool, saucerWidth: CGFloat) {
        let whole = !pulling && installed && armed && mode == .whole
        if !whole { return (false, 1.2) }
        return text.isEmpty ? (false, CupIcon.saucerHeavy) : (true, 1.2)
    }
}
