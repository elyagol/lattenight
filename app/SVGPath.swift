// Minimal SVG path-data parser -> CGPath. Lets the app draw from the same path strings
// as the design's SVG sources, so the shapes cannot drift from the design.
// Supports M L H V C S Q T A Z, absolute and relative. Coordinates are SVG (y down);
// draw into a y-down context.
import CoreGraphics
import Foundation

enum SVGPath {
    private static var cache: [String: CGPath] = [:]

    static func path(_ d: String, cached: Bool = false) -> CGPath {
        if cached, let p = cache[d] { return p }
        let p = parse(d)
        if cached { cache[d] = p }
        return p
    }

    private static func tokens(_ d: String) -> [Any] {
        var out: [Any] = []
        let chars = Array(d.utf8)
        var i = 0
        func isCmd(_ c: UInt8) -> Bool { return "MmLlHhVvCcSsQqTtAaZz".utf8.contains(c) }
        while i < chars.count {
            let c = chars[i]
            if isCmd(c) { out.append(Character(UnicodeScalar(c))); i += 1; continue }
            if c == 44 || c == 32 || c == 10 || c == 9 || c == 13 { i += 1; continue }   // , space
            // number: sign? digits? (. digits)? (e sign? digits)?
            var j = i
            if chars[j] == 43 || chars[j] == 45 { j += 1 }
            var seenDot = false
            while j < chars.count {
                let ch = chars[j]
                if ch >= 48 && ch <= 57 { j += 1 }
                else if ch == 46 && !seenDot { seenDot = true; j += 1 }
                else if (ch == 101 || ch == 69) && j > i {
                    j += 1
                    if j < chars.count && (chars[j] == 43 || chars[j] == 45) { j += 1 }
                } else { break }
            }
            if j == i { i += 1; continue }
            let s = String(decoding: chars[i..<j], as: UTF8.self)
            out.append(CGFloat(Double(s) ?? 0))
            i = j
        }
        return out
    }

    private static func parse(_ d: String) -> CGPath {
        let p = CGMutablePath()
        let t = tokens(d)
        var k = 0
        var cmd: Character = "M"
        var cur = CGPoint.zero, start = CGPoint.zero
        var lastCtrl: CGPoint? = nil      // for S
        var lastQ: CGPoint? = nil         // for T
        func num() -> CGFloat { let v = t[k] as! CGFloat; k += 1; return v }
        func hasNum() -> Bool { return k < t.count && t[k] is CGFloat }
        while k < t.count {
            if let c = t[k] as? Character { cmd = c; k += 1 }
            else if !hasNum() { k += 1; continue }
            let rel = cmd.isLowercase
            let base = rel ? cur : .zero
            switch cmd {
            case "M", "m":
                let pt = CGPoint(x: base.x + num(), y: base.y + num())
                p.move(to: pt); cur = pt; start = pt
                cmd = rel ? "l" : "L"   // implicit lineto after the first pair
                lastCtrl = nil; lastQ = nil
            case "L", "l":
                let pt = CGPoint(x: base.x + num(), y: base.y + num())
                p.addLine(to: pt); cur = pt; lastCtrl = nil; lastQ = nil
            case "H", "h":
                let x = (rel ? cur.x : 0) + num()
                cur = CGPoint(x: x, y: cur.y); p.addLine(to: cur); lastCtrl = nil; lastQ = nil
            case "V", "v":
                let y = (rel ? cur.y : 0) + num()
                cur = CGPoint(x: cur.x, y: y); p.addLine(to: cur); lastCtrl = nil; lastQ = nil
            case "C", "c":
                let c1 = CGPoint(x: base.x + num(), y: base.y + num())
                let c2 = CGPoint(x: base.x + num(), y: base.y + num())
                let pt = CGPoint(x: base.x + num(), y: base.y + num())
                p.addCurve(to: pt, control1: c1, control2: c2); cur = pt; lastCtrl = c2; lastQ = nil
            case "S", "s":
                let c1 = lastCtrl.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                let c2 = CGPoint(x: base.x + num(), y: base.y + num())
                let pt = CGPoint(x: base.x + num(), y: base.y + num())
                p.addCurve(to: pt, control1: c1, control2: c2); cur = pt; lastCtrl = c2; lastQ = nil
            case "Q", "q":
                let c = CGPoint(x: base.x + num(), y: base.y + num())
                let pt = CGPoint(x: base.x + num(), y: base.y + num())
                p.addQuadCurve(to: pt, control: c); cur = pt; lastQ = c; lastCtrl = nil
            case "T", "t":
                let c = lastQ.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                let pt = CGPoint(x: base.x + num(), y: base.y + num())
                p.addQuadCurve(to: pt, control: c); cur = pt; lastQ = c; lastCtrl = nil
            case "A", "a":
                let rx = num(), ry = num(), rot = num(), large = num() != 0, sweep = num() != 0
                let pt = CGPoint(x: base.x + num(), y: base.y + num())
                addArc(p, from: cur, to: pt, rx: rx, ry: ry, phiDeg: rot, large: large, sweep: sweep)
                cur = pt; lastCtrl = nil; lastQ = nil
            case "Z", "z":
                p.closeSubpath(); cur = start; lastCtrl = nil; lastQ = nil
                // a number right after Z is invalid; skip to the next command
                while hasNum() { k += 1 }
            default:
                k += 1
            }
        }
        return p
    }

    /// SVG elliptical arc (endpoint parameterization, SVG 1.1 F.6) as cubic Beziers.
    private static func addArc(_ p: CGMutablePath, from p0: CGPoint, to p1: CGPoint, rx rxIn: CGFloat, ry ryIn: CGFloat,
                               phiDeg: CGFloat, large: Bool, sweep: Bool) {
        if p0 == p1 { return }
        var rx = abs(rxIn), ry = abs(ryIn)
        if rx == 0 || ry == 0 { p.addLine(to: p1); return }
        let phi = phiDeg * .pi / 180, cp = cos(phi), sp = sin(phi)
        let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
        let x1 = cp * dx + sp * dy, y1 = -sp * dx + cp * dy
        let lam = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lam > 1 { let s = sqrt(lam); rx *= s; ry *= s }
        let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var coef = den == 0 ? 0 : sqrt(max(0, num / den))
        if large == sweep { coef = -coef }
        let cxp = coef * rx * y1 / ry, cyp = -coef * ry * x1 / rx
        let cx = cp * cxp - sp * cyp + (p0.x + p1.x) / 2
        let cy = sp * cxp + cp * cyp + (p0.y + p1.y) / 2
        func ang(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let a = atan2(ux * vy - uy * vx, ux * vx + uy * vy)
            return a
        }
        let t1 = ang(1, 0, (x1 - cxp) / rx, (y1 - cyp) / ry)
        var dt = ang((x1 - cxp) / rx, (y1 - cyp) / ry, (-x1 - cxp) / rx, (-y1 - cyp) / ry)
        if !sweep && dt > 0 { dt -= 2 * .pi }
        if sweep && dt < 0 { dt += 2 * .pi }
        let segs = max(1, Int(ceil(abs(dt) / (.pi / 2))))
        let delta = dt / CGFloat(segs)
        let kappa = 4.0 / 3.0 * tan(delta / 4)
        var th = t1
        func pt(_ a: CGFloat) -> CGPoint {
            let x = rx * cos(a), y = ry * sin(a)
            return CGPoint(x: cx + cp * x - sp * y, y: cy + sp * x + cp * y)
        }
        func der(_ a: CGFloat) -> CGPoint {
            let x = -rx * sin(a), y = ry * cos(a)
            return CGPoint(x: cp * x - sp * y, y: sp * x + cp * y)
        }
        for _ in 0..<segs {
            let a0 = th, a1 = th + delta
            let s = pt(a0), e = pt(a1), d0 = der(a0), d1 = der(a1)
            p.addCurve(to: e, control1: CGPoint(x: s.x + kappa * d0.x, y: s.y + kappa * d0.y),
                       control2: CGPoint(x: e.x - kappa * d1.x, y: e.y - kappa * d1.y))
            th = a1
        }
    }
}
