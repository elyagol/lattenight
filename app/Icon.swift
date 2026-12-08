// Menu-bar cup icon, 18 x 18 pt template images, drawn from the design's SVG path strings:
// same paths, same level mapping, same steam wisps.
import AppKit

enum CupIcon {
    static let BOWL = "M2.4 4.7C2.9 8.2 4.6 11.4 5.8 12.5Q7.4 13.6 9 12.5C10.2 11.4 11.9 8.2 12.4 4.7"
    static let HANDLE = "M11.8 6C14.9 5.3 16.5 7 15.5 8.9C14.7 10.3 13 10.4 11.1 10.2"
    static let SAUCER = "M1.5 15.3Q7.4 17.3 13.3 15.3"
    static let FOOT = "M6.3 13.4L5.6 14.9H9.2L8.5 13.4"
    static let INN = "M3.35 4.4C3.75 7.8 5.2 10.8 6.2 11.7Q7.4 12.6 8.6 11.7C9.6 10.8 11.05 7.8 11.45 4.4Z"
    static let YB: CGFloat = 11.9, YT: CGFloat = 5.5
    static func ys(_ f: CGFloat) -> CGFloat { return YB - max(0, min(1, f)) * (YB - YT) }

    /// Wisps for steam phase 0..<1 (three, a third apart, so the loop never shows a restart).
    static func steam(_ ph: CGFloat) -> [(CGPath, CGFloat)] {
        var out: [(CGPath, CGFloat)] = []
        for (i, (x0, o)) in [(CGFloat(5.6), CGFloat(0)), (7.5, 0.34), (9.4, 0.67)].enumerated() {
            let u = ((ph + o).truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1)
            let y = 3.9 - u * 3.4, sway = sin((u + o) * 6.283) * 0.6, a = pow(sin(.pi * u), 0.85)
            if a < 0.04 { continue }
            let x = x0 + sway, h = 2.2 + 0.5 * CGFloat(i % 2)
            let p = CGMutablePath(); p.move(to: CGPoint(x: x, y: y))
            p.addCurve(to: CGPoint(x: x, y: y - h), control1: CGPoint(x: x - 0.8, y: y - h * 0.3), control2: CGPoint(x: x + 0.8, y: y - h * 0.65))
            out.append((p, a))
        }
        return out
    }

    private static var cache: [String: NSImage] = [:]

    /// The saucer line in Whole timer when no time text sits beside the cup (the time's underline is
    /// the cue otherwise). Above 2.0 the saucer reads as a rocker.
    static let saucerHeavy: CGFloat = 2.0

    /// frac: coffee level 0...1. alpha: coffee opacity. steam: phase, or nil for none.
    /// saucerWidth: stroke of the saucer line alone; every other line stays 1.2.
    static func image(frac f0: CGFloat, alpha: CGFloat = 1, steam ph: CGFloat? = nil, saucerWidth: CGFloat = 1.2) -> NSImage {
        let f = max(0, min(1, f0.isFinite ? f0 : 0))
        let key = "\(Int((f * 60).rounded()))|\(alpha)|\(ph.map { String(Int(($0 * 24).rounded())) } ?? "-")|\(saucerWidth)"
        if let i = cache[key] { return i }
        let qf = CGFloat(Int((f * 60).rounded())) / 60
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            let black = CGColor(gray: 0, alpha: 1)
            if qf > 0.004 {
                let y = ys(qf), amp: CGFloat = qf > 0.985 ? 0.4 : 0.8
                c.saveGState()
                c.addPath(SVGPath.path(INN, cached: true)); c.clip()
                let p = CGMutablePath()
                p.move(to: CGPoint(x: 1, y: y))
                p.addCurve(to: CGPoint(x: 8, y: y), control1: CGPoint(x: 4, y: y - amp), control2: CGPoint(x: 6, y: y + amp))
                // S11 (y-amp) 14 y: first control mirrors the previous second control (6, y+amp) about (8, y)
                p.addCurve(to: CGPoint(x: 14, y: y), control1: CGPoint(x: 10, y: y - amp), control2: CGPoint(x: 11, y: y - amp))
                p.addLine(to: CGPoint(x: 14, y: 14)); p.addLine(to: CGPoint(x: 1, y: 14)); p.closeSubpath()
                c.addPath(p); c.setFillColor(CGColor(gray: 0, alpha: alpha)); c.fillPath()
                c.restoreGState()
            }
            c.setStrokeColor(black); c.setLineWidth(1.2); c.setLineCap(.round); c.setLineJoin(.round)
            for d in [BOWL, HANDLE, FOOT] { c.addPath(SVGPath.path(d, cached: true)) }
            c.strokePath()
            c.setLineWidth(saucerWidth)
            c.addPath(SVGPath.path(SAUCER, cached: true)); c.strokePath()
            if let ph {
                c.setLineWidth(1)
                for (p, a) in steam(ph) { c.addPath(p); c.setStrokeColor(CGColor(gray: 0, alpha: a)); c.strokePath() }
            }
            return true
        }
        img.isTemplate = true
        if cache.count > 400 { cache.removeAll() }
        cache[key] = img
        return img
    }

    // MARK: minutes -> level

    static let MINS: [CGFloat] = [15, 20, 25, 30, 45, 60, 120, 180, 240]
    static func pos(minutes m: CGFloat) -> CGFloat {
        if m >= 240 { return 8 }
        if m < 15 { return -1 + m / 15 }
        var i = 0
        while i < 8 && m >= MINS[i + 1] { i += 1 }
        return CGFloat(i) + (m - MINS[i]) / (MINS[i + 1] - MINS[i])
    }
    static func frac(minutes m: CGFloat) -> CGFloat {
        return m < 15 ? Cup.FR(0) * (m / 15) : Cup.FR(pos(minutes: m))
    }
}
