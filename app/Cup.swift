// The glass coffee cup on its saucer: geometry, the liquid (a few springs per frame), and the drawing.
// Line-by-line port of the approved prototype (files/02-Design/v3-coffee-glass/src/prototype-src.html:
// const C, profile(), physics(), drawGlass(), drawRivulets()). Same numbers; where the prototype and
// spec.md disagree, the prototype wins (it is what was approved by hand) and the difference is noted.
//
// Cup space: origin at the rim centre, y down, handle on the +x side. Container space: the 280 x 200
// box the prototype's #glass element uses, knot at (KX, KY). Mirroring (MIR = -1) flips the handle side.
import AppKit
import QuartzCore

@inline(__always) func clampf(_ v: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat { return max(a, min(b, v)) }
@inline(__always) func lerpf(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { return a + (b - a) * t }
@inline(__always) func sstep(_ a: CGFloat, _ b: CGFloat, _ v: CGFloat) -> CGFloat { let t = clampf((v - a) / (b - a), 0, 1); return t * t * (3 - 2 * t) }
@inline(__always) func fin(_ v: CGFloat, _ d: CGFloat = 0) -> CGFloat { return v.isFinite ? v : d }

func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    return CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
}
func hex(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
    return CGColor(srgbRed: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
}
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
func grad(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    return CGGradient(colorsSpace: sRGB, colors: stops.map { $0.1 } as CFArray, locations: stops.map { $0.0 })!
}

// MARK: geometry

enum Cup {
    static let W: CGFloat = 42, H: CGFloat = 84, B: CGFloat = 17, wall: CGFloat = 2.6, baseT: CGFloat = 6.5
    static let KXc: CGFloat = 69.5, KYc: CGFloat = 28, SW: CGFloat = 66
    static let KX: CGFloat = 140, KY: CGFloat = 104, GW: CGFloat = 280, GH: CGFloat = 200
    static let BASE: CGFloat = 1.3          // on-screen size, 1 = the drawn geometry
    static let Yi = H - baseT, Y1o = H - 9, Y1i = H - baseT - 8
    static let knot = CGPoint(x: W + 27.5, y: KYc)   // tied to the handle; the cursor holds it

    static func hwC(_ y: CGFloat) -> CGFloat { return lerpf(B, W, pow(1 - clampf(y / H, 0, 1), 0.85)) }
    static func hwOut(_ y: CGFloat) -> CGFloat {
        return y <= Y1o ? hwC(y) : hwC(Y1o) * sqrt(max(0, 1 - pow((y - Y1o) / 9, 2)))
    }
    static func hwIn(_ y: CGFloat) -> CGFloat {
        return y <= Y1i ? hwC(y) - wall : (hwC(Y1i) - wall) * sqrt(max(0, 1 - pow((y - Y1i) / 8, 2)))
    }
    static func profile(_ f: (CGFloat) -> CGFloat, _ yEnd: CGFloat, _ ry: CGFloat, _ step: CGFloat) -> [CGPoint] {
        let y1 = yEnd - ry
        var pts: [CGPoint] = []
        var y: CGFloat = 0
        while y <= y1 { pts.append(CGPoint(x: f(y), y: y)); y += step }
        pts.append(CGPoint(x: f(y1), y: y1))
        let w1 = f(y1)
        for k in 1...7 { let a = CGFloat(k) * .pi / 14; pts.append(CGPoint(x: w1 * cos(a), y: y1 + ry * sin(a))) }
        return pts
    }
    static let OUTER = profile(hwOut, H, 9, 3)
    static let INNER = profile(hwIn, Yi, 8, 3)

    static func bowl(_ pts: [CGPoint], yTop: CGFloat? = nil, into p: CGMutablePath = CGMutablePath()) -> CGMutablePath {
        let t = yTop ?? pts[0].y
        p.move(to: CGPoint(x: -pts[0].x, y: t))
        for q in pts { p.addLine(to: CGPoint(x: -q.x, y: q.y)) }
        for q in pts.reversed() { p.addLine(to: q) }
        p.addLine(to: CGPoint(x: pts[0].x, y: t))
        p.closeSubpath()
        return p
    }
    static let outer: CGPath = bowl(OUTER)
    static let inner0: CGPath = bowl(INNER, yTop: 0)
    static let innerClip: CGPath = bowl(INNER, yTop: -18)   // reaches above the rim so the overflow dome shows
    static let saucer: CGPath = {
        let p = CGMutablePath(), y = H + 7, sw = SW
        p.move(to: CGPoint(x: -sw, y: y - 1))
        p.addCurve(to: CGPoint(x: sw, y: y - 1), control1: CGPoint(x: -sw, y: y - 5.5), control2: CGPoint(x: sw, y: y - 5.5))
        p.addCurve(to: CGPoint(x: sw - 30, y: y + 8.5), control1: CGPoint(x: sw - 1, y: y + 4), control2: CGPoint(x: sw - 14, y: y + 8.5))
        p.addLine(to: CGPoint(x: -sw + 30, y: y + 8.5))
        p.addCurve(to: CGPoint(x: -sw, y: y - 1), control1: CGPoint(x: -sw + 14, y: y + 8.5), control2: CGPoint(x: -sw + 1, y: y + 4))
        p.closeSubpath()
        return p
    }()
    static let foot: CGPath = {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: -B + 2, y: H - 3)); p.addLine(to: CGPoint(x: -B + 1, y: H + 6.5))
        p.addLine(to: CGPoint(x: B - 1, y: H + 6.5)); p.addLine(to: CGPoint(x: B - 2, y: H - 3)); p.closeSubpath()
        return p
    }()
    static let handle: CGPath = {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: hwOut(11) - 1, y: 11))
        p.addCurve(to: CGPoint(x: hwOut(53) - 0.5, y: 53), control1: CGPoint(x: W + 30, y: 5), control2: CGPoint(x: W + 34, y: 46))
        return p
    }()
    /// Outline of cup + saucer, for the cast shadow.
    static let silhouette: CGPath = { let p = CGMutablePath(); p.addPath(outer); p.addPath(saucer); return p }()

    /// Level ladder: position 0...8 (15 min ... 4 hr) to fill 0.10...0.90, then to 1.0 (brim) at infinity.
    static func FR(_ p: CGFloat) -> CGFloat { return p <= 8 ? 0.10 + 0.80 * max(p, 0) / 8 : 0.90 + 0.10 * (p - 8) }

    /// Cup space -> container space (y down).
    static func toC(_ p: CGPoint, mir: CGFloat) -> CGPoint { return CGPoint(x: KX + mir * (p.x - KXc), y: KY + (p.y - KYc)) }
    /// Cup space -> G (screen, y down), given the knot position, the swing angle and the scale.
    static func toG(_ p: CGPoint, mir: CGFloat, kx: CGFloat, ky: CGFloat, th: CGFloat, sc: CGFloat) -> CGPoint {
        let x = mir * (p.x - KXc), y = p.y - KYc, c = cos(th), s = sin(th)
        return CGPoint(x: kx + (x * c - y * s) * sc, y: ky + (x * s + y * c) * sc)
    }
}

// MARK: the liquid

struct Drop { var x, y, vx, vy, r, age: CGFloat }
struct Rivulet {
    var side: CGFloat, off: CGFloat
    var st = 0                // 0 wait, 1 run, 2 tail
    var t: CGFloat = 0, wait: CGFloat = 0, head: CGFloat = 0, tail: CGFloat = 0
    var dur: CGFloat = 3, spd: CGFloat = 70, w: CGFloat = 2.4, ph: CGFloat = 0, L: CGFloat = 80
}

/// Prototype const T.pend / T.level / T.slosh. spec.md section 3 lists the swing as zeta .2, gain .003, max .42;
/// the approved prototype runs zeta .22, gain .0026, max .32. The prototype is what was tried and approved.
enum Liquid {
    static let pendW: CGFloat = 8.5, pendZ: CGFloat = 0.22, pendKd: CGFloat = 0.0026, pendMax: CGFloat = 0.32
    static let levelK: CGFloat = 70, levelC: CGFloat = 14
    static let ws: CGFloat = 10, zs: CGFloat = 0.1, w1: CGFloat = 15, z1: CGFloat = 0.08, k1: CGFloat = 0.05, w2: CGFloat = 19, z2: CGFloat = 0.1
}

final class CupSim {
    var th: CGFloat = 0, thv: CGFloat = 0, lv: CGFloat = 0, lvv: CGFloat = 0, s: CGFloat = 0, sv: CGFloat = 0
    var w1: CGFloat = 0, w1v: CGFloat = 0, w2: CGFloat = 0, w2v: CGFloat = 0, rip: CGFloat = 0
    var ofl: CGFloat = 0, oflv: CGFloat = 0, pool: CGFloat = 0
    var pkx: CGFloat? = nil, pky: CGFloat = 0
    var svx: CGFloat = 0, psvx: CGFloat = 0, ax: CGFloat = 0, svy: CGFloat = 0, psvy: CGFloat = 0, ay: CGFloat = 0
    var drops: [Drop] = []
    var riv: [Rivulet] = []
    var sd: [(t: CGFloat, n: CGFloat)] = [(0, 0.4), (0.2, 0.5)]
    var t: CGFloat = 0, pourI: CGFloat = 0
    /// Where a drop leaves the saucer, set by the engine each frame: cup space -> G.
    var spawnAt: ((CGFloat) -> (CGPoint, CGFloat))? = nil

    init() { reset() }

    func reset() {
        th = 0; thv = 0; lv = 0; lvv = 0; s = 0; sv = 0; w1 = 0; w1v = 0; w2 = 0; w2v = 0; rip = 0
        ofl = 0; oflv = 0; pool = 0; pkx = nil; pky = 0; svx = 0; psvx = 0; ax = 0; svy = 0; psvy = 0; ay = 0
        drops = []; pourI = 0; t = 0
        sd = [(0, 0.4), (0.2, 0.5)]
        riv = [(-1, 0), (1, 0), (-1, 3.2), (1, 3.2), (-1, 0), (1, 0)].enumerated().map { i, o in
            Rivulet(side: o.0, off: o.1, wait: CGFloat(i) * 0.25)
        }
    }

    private func sane() {
        for kp in [\CupSim.th, \.thv, \.lv, \.lvv, \.s, \.sv, \.w1, \.w1v, \.w2, \.w2v, \.rip, \.ofl, \.oflv, \.pool,
                   \.svx, \.psvx, \.ax, \.svy, \.psvy, \.ay, \.pourI] where !self[keyPath: kp].isFinite {
            self[keyPath: kp] = 0
        }
    }

    func step(dt: CGFloat, kx kx0: CGFloat, ky ky0: CGFloat, level lvT: CGFloat, inf: Bool, reduce: Bool) {
        t += dt
        let kx = fin(kx0), ky = fin(ky0)
        if pkx == nil { pkx = kx; pky = ky }
        let vx = (kx - pkx!) / dt, vy = (ky - pky) / dt; pkx = kx; pky = ky
        let a1 = min(1, dt / 0.045); svx += (vx - svx) * a1; svy += (vy - svy) * a1
        let axr = (svx - psvx) / dt, ayr = (svy - psvy) / dt; psvx = svx; psvy = svy
        let a2 = min(1, dt / 0.05); ax += (clampf(axr, -30000, 30000) - ax) * a2; ay += (clampf(ayr, -30000, 30000) - ay) * a2
        let k: CGFloat = reduce ? 0 : 1
        let L = Liquid.self
        thv += (-L.pendW * L.pendW * th - 2 * L.pendZ * L.pendW * thv + L.pendKd * ax * k) * dt; th += thv * dt; th = clampf(th, -L.pendMax, L.pendMax)
        let thEq = clampf(L.pendKd * ax / (L.pendW * L.pendW), -L.pendMax, L.pendMax) * k
        lvv += (-L.levelK * (lv - lvT) - L.levelC * lvv) * dt; lv += lvv * dt
        sv += (-L.ws * L.ws * (s - (-(th - thEq))) - 2 * L.zs * L.ws * sv) * dt; s += sv * dt; s = clampf(s, -0.5, 0.5)
        w1v += (-L.w1 * L.w1 * w1 - 2 * L.z1 * L.w1 * w1v + L.k1 * ax * k) * dt; w1 += w1v * dt; w1 = clampf(w1, -5, 5)
        w2v += (-L.w2 * L.w2 * w2 - 2 * L.z2 * L.w2 * w2v + 0.012 * ay * k + 5 * lvv * k) * dt; w2 += w2v * dt; w2 = clampf(w2, -3, 3)
        let ripT = reduce ? 0 : min(1.9, abs(lvv) * 1.6 + abs(thv) * 0.6 + abs(w1v) * 0.04)
        rip = max(ripT, rip - dt * 1.6); if inf && !reduce { rip = max(rip, 0.6) }
        oflv += (-60 * (ofl - (inf ? 1 : 0)) - 10 * oflv) * dt; ofl += oflv * dt; ofl = clampf(ofl, 0, 1.15)
        pourI = clampf(lvv / 1.1, 0, 1)
        sane()

        // overflow: rivulets run down the outside forever while it is full and held; they feed the saucer, the saucer drips
        let flowing = ofl > 0.7 && inf, bl = Cup.H - 10
        var fed = false
        let sp: CGFloat = reduce ? 0.35 : 1
        for i in riv.indices {
            var r = riv[i]
            switch r.st {
            case 0:
                if flowing {
                    r.t += dt
                    if r.t >= r.wait {
                        r.st = 1; r.t = 0; r.head = 0; r.tail = 0
                        r.dur = .random(in: 2.4...4.8); r.spd = .random(in: 40...78); r.w = .random(in: 1.8...3.0); r.ph = .random(in: 0...6)
                        r.L = bl * (Bool.random() ? 1 : .random(in: 0.35...0.85))
                    }
                }
            case 1:
                r.t += dt; r.head = min(r.L, r.head + r.spd * sp * dt)
                if r.head >= bl - 0.5 { fed = true }
                if r.t > r.dur || !flowing { r.st = 2 }
            default:
                r.tail += r.spd * 1.5 * sp * dt
                if r.head >= bl - 0.5 { fed = true }
                if r.tail >= r.head { r.st = 0; r.t = 0; r.wait = .random(in: 0.05...0.5) }
            }
            riv[i] = r
        }
        let poolT: CGFloat = (inf && flowing && (fed || pool > 0.3)) ? 1 : 0
        pool += (poolT - pool) * min(1, dt * (poolT > 0 ? 0.55 : 0.9))
        for i in sd.indices {
            if pool > 0.85 && !reduce {
                sd[i].t += dt
                if sd[i].t >= sd[i].n { sd[i].t = 0; sd[i].n = .random(in: 0.35...0.8); spawnDrop(i == 0 ? -1 : 1) }
            } else { sd[i].t = min(sd[i].t, 0.2) }
        }
        for i in drops.indices { drops[i].vy += 1900 * dt; drops[i].y += drops[i].vy * dt; drops[i].x += drops[i].vx * dt; drops[i].age += dt }
        drops.removeAll { $0.age >= 0.62 }
    }

    private func spawnDrop(_ side: CGFloat) {
        guard let f = spawnAt else { return }
        let (p, sc) = f(side)
        drops.append(Drop(x: p.x, y: p.y, vx: .random(in: -6...6), vy: .random(in: 10...50), r: .random(in: 1.6...2.6) * sc, age: 0))
    }

    func surfaceAt(_ x: CGFloat, _ ys: CGFloat, _ hw: CGFloat, _ dome: CGFloat, _ rip: CGFloat) -> CGFloat {
        let u = x / hw
        var y = ys + tan(s) * x * 0.8 + w1 * u + w2 * cos(.pi * u) + rip * (sin(x * 0.42 - t * 10.5) * 0.55 + sin(x * 0.9 + t * 7.3) * 0.3)
        y -= dome * (1 - u * u)
        y -= 1.2 * exp(-max(0, hw - abs(x)) / 2.4)
        return y
    }
}

// MARK: drawing

enum CupArt {
    static let saucerFill = grad([(0, CGColor(gray: 1, alpha: 0.34)), (1, CGColor(gray: 1, alpha: 0.1))])
    static let saucerRim = grad([(0, CGColor(gray: 1, alpha: 0.98)), (0.5, CGColor(gray: 1, alpha: 0.5)), (1, CGColor(gray: 1, alpha: 0.9))])
    static let pool = grad([(0, hex(0x5E3A27)), (1, hex(0x2A170D))])
    static let bowl = grad([(0, CGColor(gray: 1, alpha: 0.08)), (1, CGColor(gray: 1, alpha: 0.14))])
    static let body = grad([(0, hex(0x5E3A27)), (0.2, hex(0x432818)), (0.62, hex(0x2E1A10)), (1, hex(0x1B0E08))])
    static let cyl = grad([(0, rgba(10, 4, 2, 0.45)), (0.22, rgba(10, 4, 2, 0)), (0.5, rgba(120, 76, 46, 0.10)), (0.78, rgba(10, 4, 2, 0)), (1, rgba(10, 4, 2, 0.4))])
    static let baseTint = grad([(0, rgba(150, 96, 58, 0)), (1, rgba(150, 96, 58, 0.36))])
    static let foam = grad([(0, hex(0xE6CBA0)), (0.4, hex(0xD3AC78)), (1, rgba(168, 121, 76, 0))])
    static let walls = grad([(0, CGColor(gray: 1, alpha: 0.4)), (0.5, CGColor(gray: 1, alpha: 0.12)), (1, CGColor(gray: 1, alpha: 0.26))])
    static let streak = grad([(0, CGColor(gray: 1, alpha: 0.7)), (0.55, CGColor(gray: 1, alpha: 0.2)), (1, CGColor(gray: 1, alpha: 0))])
    static let baseGlow = grad([(0, CGColor(gray: 1, alpha: 0.4)), (1, CGColor(gray: 1, alpha: 0))])
    static let rim = grad([(0, CGColor(gray: 1, alpha: 1)), (0.3, CGColor(gray: 1, alpha: 0.5)), (0.68, CGColor(gray: 1, alpha: 0.28)), (1, CGColor(gray: 1, alpha: 0.85))])
    static let prism = grad([(0, CGColor(gray: 0, alpha: 0)), (0.62, CGColor(gray: 0, alpha: 0)), (0.78, rgba(120, 160, 255, 0.5)), (0.9, rgba(255, 150, 190, 0.5)), (1, rgba(255, 225, 150, 0.5))])

    static func fillLinear(_ c: CGContext, _ path: CGPath, _ g: CGGradient, _ p0: CGPoint, _ p1: CGPoint, evenOdd: Bool = false) {
        c.saveGState(); c.addPath(path); if evenOdd { c.clip(using: .evenOdd) } else { c.clip() }
        c.drawLinearGradient(g, start: p0, end: p1, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]); c.restoreGState()
    }
    static func strokeLinear(_ c: CGContext, _ path: CGPath, _ w: CGFloat, _ g: CGGradient, _ p0: CGPoint, _ p1: CGPoint) {
        c.saveGState(); c.addPath(path); c.setLineWidth(w); c.setLineJoin(.round); c.replacePathWithStrokedPath(); c.clip()
        c.drawLinearGradient(g, start: p0, end: p1, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]); c.restoreGState()
    }
    static func stroke(_ c: CGContext, _ path: CGPath, _ col: CGColor, _ w: CGFloat, cap: CGLineCap = .butt) {
        c.addPath(path); c.setStrokeColor(col); c.setLineWidth(w); c.setLineCap(cap); c.setLineJoin(.round); c.strokePath()
    }
    static func fill(_ c: CGContext, _ path: CGPath, _ col: CGColor) { c.addPath(path); c.setFillColor(col); c.fillPath() }
    static func ellipse(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat, rot: CGFloat = 0, from a0: CGFloat = 0, to a1: CGFloat = 2 * .pi) -> CGPath {
        let p = CGMutablePath()
        let t = CGAffineTransform(translationX: cx, y: cy).rotated(by: rot).scaledBy(x: rx, y: ry)
        p.addArc(center: .zero, radius: 1, startAngle: a0, endAngle: a1, clockwise: false, transform: t)
        if a1 - a0 >= 2 * .pi - 0.001 { p.closeSubpath() }
        return p
    }
    static func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGPath { return CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), transform: nil) }

    /// Draw the cup into a y-down context already in cup space (mirror applied). `px` = device pixels per cup unit,
    /// used for the glow blur, which CoreGraphics measures in device space.
    static func draw(_ c: CGContext, sim g: CupSim, reduce: Bool, dark: Bool, px: CGFloat) {
        let W = Cup.W, H = Cup.H, B = Cup.B, SW = Cup.SW, Yi = Cup.Yi, t = g.t
        let lv = clampf(g.lv, 0, 1), ys = Yi - lv * Yi, over = g.ofl, domeH = over * 8.5 * (1 + 0.06 * sin(t * 2.3))

        // saucer (behind the cup): clear glass dish with a pool of coffee in the well
        c.saveGState()
        fillLinear(c, Cup.saucer, saucerFill, CGPoint(x: 0, y: H), CGPoint(x: 0, y: H + 16))
        c.addPath(Cup.saucer); c.clip()
        if g.pool > 0.01 {
            let p = g.pool, rx = lerpf(B + 2, SW - 9, p), ry = 1.8 + 2.5 * p, cy = H + 6.2
            fillLinear(c, ellipse(0, cy, rx, ry), pool, CGPoint(x: 0, y: cy - ry), CGPoint(x: 0, y: cy + ry))
            stroke(c, ellipse(0, cy - 0.2, rx, ry, from: .pi * 1.05, to: .pi * 1.95), rgba(227, 199, 155, 0.75), 0.9)
        }
        c.restoreGState()
        stroke(c, Cup.saucer, rgba(50, 28, 14, 0.18), 2.4)
        strokeLinear(c, Cup.saucer, 1.1, saucerRim, CGPoint(x: -SW, y: 0), CGPoint(x: SW, y: 0))
        stroke(c, ellipse(0, H + 5.6, SW - 1.5, 4.1, from: .pi * 1.04, to: .pi * 1.96), CGColor(gray: 1, alpha: 0.7), 0.8)
        stroke(c, ellipse(0, H + 8, SW - 2, 3.8, from: 0.12, to: .pi - 0.12), CGColor(gray: 1, alpha: 0.4), 0.7)
        // foot
        fill(c, Cup.foot, CGColor(gray: 1, alpha: 0.2)); stroke(c, Cup.foot, CGColor(gray: 1, alpha: 0.75), 0.9)
        // bowl: clear in the middle, denser at the edges
        fillLinear(c, Cup.outer, bowl, CGPoint(x: 0, y: 0), CGPoint(x: 0, y: H))

        // coffee
        if lv > 0.003 {
            c.saveGState(); c.addPath(Cup.innerClip); c.clip()
            let hws = Cup.hwIn(clampf(ys, 0, Yi - 1)) + 5, N = 44
            var pts: [CGPoint] = []
            for i in 0...N {
                let x = -hws + 2 * hws * CGFloat(i) / CGFloat(N)
                pts.append(CGPoint(x: x, y: clampf(g.surfaceAt(x, ys, hws - 5, domeH, reduce ? 0 : g.rip), -14, Yi - 1)))
            }
            let topY = pts.map { $0.y }.min() ?? ys
            let liquid = CGMutablePath(); liquid.move(to: pts[0]); for p in pts { liquid.addLine(to: p) }
            liquid.addLine(to: CGPoint(x: hws, y: Yi + 8)); liquid.addLine(to: CGPoint(x: -hws, y: Yi + 8)); liquid.closeSubpath()
            fillLinear(c, liquid, body, CGPoint(x: 0, y: topY), CGPoint(x: 0, y: Yi))
            c.saveGState(); c.addPath(liquid); c.clip()   // shading stays inside the coffee
            c.drawLinearGradient(cyl, start: CGPoint(x: -hws, y: 0), end: CGPoint(x: hws, y: 0), options: [])
            c.saveGState(); c.clip(to: CGRect(x: -hws, y: Yi - 22, width: 2 * hws, height: 24))
            c.drawLinearGradient(baseTint, start: CGPoint(x: 0, y: Yi - 22), end: CGPoint(x: 0, y: Yi), options: [.drawsAfterEndLocation])
            c.restoreGState()
            c.restoreGState()
            // crema: golden-tan, thicker as the level rises, softening into the coffee
            let ft = 2.6 + 4.6 * lv + over * 2.2 + g.pourI * 1.6
            let crema = CGMutablePath(); crema.move(to: pts[0]); for p in pts { crema.addLine(to: p) }
            for i in stride(from: N, through: 0, by: -1) {
                let x = pts[i].x
                crema.addLine(to: CGPoint(x: x, y: pts[i].y + ft + sin(x * 0.55 + t * 1.7) * 1 + sin(x * 1.3 - t * 1.1) * 0.6))
            }
            crema.closeSubpath()
            fillLinear(c, crema, foam, CGPoint(x: 0, y: topY), CGPoint(x: 0, y: topY + ft + 3))
            let crest = CGMutablePath(); crest.move(to: pts[0]); for p in pts { crest.addLine(to: p) }
            stroke(c, crest, rgba(247, 226, 190, 0.95), 1.05)
            c.restoreGState()
        }

        // etched level ticks on the wall opposite the handle
        c.saveGState(); c.addPath(Cup.outer); c.clip()
        for i in 0..<9 {
            let y = Yi - Cup.FR(CGFloat(i)) * Yi, x0 = -(Cup.hwIn(y) - 1.5), len: CGFloat = (i % 4 == 3 || i == 8) ? 8 : 4.5
            let p = CGMutablePath(); p.move(to: CGPoint(x: x0, y: y)); p.addLine(to: CGPoint(x: x0 + len, y: y))
            stroke(c, p, CGColor(gray: 1, alpha: (i == 5 || i == 8) ? 0.6 : 0.38), 0.8)
        }
        c.restoreGState()

        // wall thickness, soft inner glow near the edge, specular streaks
        let wallPath = CGMutablePath(); wallPath.addPath(Cup.outer); wallPath.addPath(Cup.inner0)
        fillLinear(c, wallPath, walls, CGPoint(x: -W, y: 0), CGPoint(x: W, y: 0), evenOdd: true)
        c.saveGState(); c.addPath(Cup.outer); c.clip()
        stroke(c, Cup.outer, CGColor(gray: 1, alpha: 0.12), 9); stroke(c, Cup.outer, CGColor(gray: 1, alpha: 0.1), 4)
        let s1 = CGMutablePath()
        s1.move(to: CGPoint(x: -W + 7, y: 5))
        s1.addCurve(to: CGPoint(x: -B - 6, y: H - 14), control1: CGPoint(x: -W + 12, y: 26), control2: CGPoint(x: -B - 11, y: 52))
        s1.addLine(to: CGPoint(x: -B - 1, y: H - 17))
        s1.addCurve(to: CGPoint(x: -W + 11.5, y: 5), control1: CGPoint(x: -B - 5, y: 52), control2: CGPoint(x: -W + 17, y: 26))
        s1.closeSubpath()
        fillLinear(c, s1, streak, CGPoint(x: 0, y: 2), CGPoint(x: 0, y: H))
        let s2 = CGMutablePath(); s2.move(to: CGPoint(x: W - 10, y: 9))
        s2.addCurve(to: CGPoint(x: B + 5, y: H - 18), control1: CGPoint(x: W - 14, y: 30), control2: CGPoint(x: B + 9, y: 54))
        stroke(c, s2, CGColor(gray: 1, alpha: 0.28), 1.5, cap: .round)
        c.saveGState(); c.clip(to: CGRect(x: -24, y: H - 18, width: 48, height: 20))
        c.drawRadialGradient(baseGlow, startCenter: CGPoint(x: 0, y: H - 3), startRadius: 0, endCenter: CGPoint(x: 0, y: H - 3), endRadius: 22, options: [])
        c.restoreGState()
        c.restoreGState()

        // outline: dark hairline for light wallpapers, thin bright rim with a halo, faint prismatic fringe lower right
        stroke(c, Cup.outer, rgba(50, 28, 14, 0.2), 2.6)
        c.saveGState()
        c.setShadow(offset: .zero, blur: 3.5 * px, color: CGColor(gray: 1, alpha: 0.55))
        c.beginTransparencyLayer(auxiliaryInfo: nil)
        strokeLinear(c, Cup.outer, 1, rim, CGPoint(x: -W, y: 0), CGPoint(x: W, y: H))
        c.endTransparencyLayer()
        c.restoreGState()
        c.saveGState(); c.translateBy(x: 0.55, y: 0.35)
        strokeLinear(c, Cup.outer, 0.8, prism, CGPoint(x: -W, y: -10), CGPoint(x: W, y: H))
        c.restoreGState()
        let bl = CGMutablePath(); bl.move(to: CGPoint(x: -Cup.hwIn(Yi - 6) + 4, y: Yi)); bl.addLine(to: CGPoint(x: Cup.hwIn(Yi - 6) - 4, y: Yi))
        stroke(c, bl, CGColor(gray: 1, alpha: 0.5), 0.9)
        // rim lip
        stroke(c, ellipse(0, 0, W - 0.5, 2.6), CGColor(gray: 1, alpha: 0.65), 0.8)
        fill(c, circle(-W + 0.6, 0, 1), CGColor(gray: 1, alpha: 0.95)); fill(c, circle(W - 0.6, 0, 1), CGColor(gray: 1, alpha: 0.95))
        // handle: a glass tube joined to the bowl
        stroke(c, Cup.handle, rgba(50, 28, 14, 0.2), 7.6, cap: .round)
        stroke(c, Cup.handle, CGColor(gray: 1, alpha: 0.28), 6.2, cap: .round)
        // (the prototype translates after building these two paths, so they land on the tube itself; kept as approved)
        stroke(c, Cup.handle, CGColor(gray: 1, alpha: 0.9), 0.9, cap: .round)
        stroke(c, Cup.handle, CGColor(gray: 1, alpha: 0.55), 0.7, cap: .round)
        stroke(c, Cup.handle, CGColor(gray: 1, alpha: 0.2), 2, cap: .round)

        // overflow: crema lips over the rim first, then rivulets down the outside, the saucer fills
        if over > 0.05 {
            for sd: CGFloat in [-1, 1] {
                let a = clampf((over - 0.05) / 0.3, 0, 1), x = sd * (W + 0.4), y: CGFloat = 1
                c.saveGState(); c.setAlpha(a)
                let lip = ellipse(x, y, 4.2 + 2 * over, 3.4 + 1.6 * over)
                fill(c, lip, hex(0xD9B88B)); stroke(c, lip, rgba(50, 28, 14, 0.25), 0.7)
                fill(c, circle(x - sd * 1.3, y - 1.1, 1.1), rgba(255, 246, 225, 0.9))
                c.restoreGState()
            }
        }
        if over > 0.7 { drawRivulets(c, g, over: over, dark: dark) }
        if g.pool > 0.85 {
            for (i, d) in g.sd.enumerated() {
                let sd: CGFloat = i == 0 ? -1 : 1, k = clampf(d.t / d.n, 0, 1), rr = 0.9 + 2.2 * k * k, x = sd * SW * 0.88, y = H + 15.5
                let e = ellipse(x, y + rr * 0.8, rr * 0.8, rr * 1.05)
                fill(c, e, rgba(47, 27, 16, 0.9)); stroke(c, e, rgba(243, 228, 204, 0.5), 0.6)
                fill(c, circle(x - rr * 0.25, y + rr * 0.5, max(0.4, rr * 0.22)), rgba(255, 250, 240, 0.85))
            }
        }
        // steam: thin wisps over the cup, thicker once it is full
        let I = sstep(0.06, 0.5, lv) * (0.7 + 0.3 * clampf(over, 0, 1)) + 0.15 * over
        if I > 0.02 {
            for k in 0..<3 {
                let kf = CGFloat(k)
                let u = (t / 3.4 + kf * 0.34).truncatingRemainder(dividingBy: 1), y0 = -4 - domeH * 0.8
                let x0 = (kf - 1) * 11 + sin(t * 0.7 + kf * 2) * 2, amp: CGFloat = reduce ? 0 : 1
                let p = CGMutablePath()
                for i in 0...16 {
                    let q = CGFloat(i) / 16, yy = y0 - (u * 0.55 + q * 0.45) * 52 * (0.7 + 0.3 * I)
                    let xx = x0 + sin(q * 5 + t * 1.4 + kf * 2.1) * (2.2 + q * 4) * amp
                    if i == 0 { p.move(to: CGPoint(x: xx, y: yy)) } else { p.addLine(to: CGPoint(x: xx, y: yy)) }
                }
                let a = sin(.pi * u) * 0.5 * I
                stroke(c, p, rgba(255, 246, 230, a * 0.28), 4.2, cap: .round)
                stroke(c, p, rgba(255, 250, 240, a), 1.1, cap: .round)
            }
        }
        // the knot: a little cord wrap on the handle, the cursor holds it
        c.saveGState(); c.translateBy(x: Cup.knot.x, y: Cup.knot.y)
        fill(c, ellipse(0, 0, 4.2, 3.5, rot: 0.3), rgba(50, 28, 14, 0.3))
        let kn = ellipse(0, 0, 3.5, 2.9, rot: 0.3); fill(c, kn, hex(0xF3E4CC)); stroke(c, kn, CGColor(gray: 1, alpha: 1), 0.8)
        let wrap = CGMutablePath(); wrap.move(to: CGPoint(x: -3, y: -2)); wrap.addLine(to: CGPoint(x: 3, y: 2)); wrap.move(to: CGPoint(x: -3, y: 0)); wrap.addLine(to: CGPoint(x: 3, y: 3.2))
        stroke(c, wrap, rgba(120, 80, 50, 0.45), 0.5)
        c.restoreGState()
    }

    static func drawRivulets(_ c: CGContext, _ g: CupSim, over: CGFloat, dark: Bool) {
        let a = clampf((over - 0.7) / 0.3, 0, 1), BL = Cup.H - 10
        let core = dark ? rgba(96, 60, 38, 0.7) : rgba(47, 27, 16, 0.62)
        for r in g.riv {
            if r.st == 0 && r.head == 0 { continue }
            let h = r.head, tl = r.tail
            if h - tl < 1 { continue }
            func pt(_ s: CGFloat) -> CGPoint {
                let y = min(s, BL)
                return CGPoint(x: r.side * (Cup.hwOut(y) + r.off + r.w * 0.5 + 0.3) + sin(s * 0.05 + r.ph) * 0.3, y: y)
            }
            func wAt(_ s: CGFloat) -> CGFloat {
                return r.w * (1.25 - 0.5 * sstep(0, 30, s)) * (0.4 + 0.6 * sstep(tl, tl + 22, s)) * (1 + 0.22 * sin(s * 0.15 - g.t * 2.4 + r.ph))
            }
            let N = 26
            c.saveGState(); c.setAlpha(a * 0.92)
            for pass in 0..<3 {
                for i in 0..<N {
                    let s0 = lerpf(tl, h, CGFloat(i) / CGFloat(N)), s1 = lerpf(tl, h, CGFloat(i + 1) / CGFloat(N))
                    let p0 = pt(s0), p1 = pt(s1), w = max(0.7, wAt(s1))
                    let seg = CGMutablePath()
                    if pass == 2 {
                        seg.move(to: p0); seg.addLine(to: p1)   // prototype: the shift comes after the path, so none
                        stroke(c, seg, rgba(255, 246, 230, 0.6), max(0.4, w * 0.22), cap: .round)
                    } else {
                        seg.move(to: p0); seg.addLine(to: p1)
                        if pass == 0 { stroke(c, seg, rgba(243, 228, 204, 0.28), w + 1.6, cap: .round) }
                        else { stroke(c, seg, core, w, cap: .round) }
                    }
                }
            }
            let hp = pt(h), hr = r.w * 0.5
            fill(c, circle(hp.x, hp.y, hr + 0.7), rgba(243, 228, 204, 0.28))
            fill(c, circle(hp.x, hp.y, hr), core)
            fill(c, circle(hp.x - hr * 0.3, hp.y - hr * 0.3, max(0.4, hr * 0.24)), rgba(255, 250, 240, 0.85))
            c.restoreGState()
        }
    }
}
