// Sounds for the pull (spec section 8): a soft struck-glass ping per step on a rising pentatonic ladder,
// a three-note chime at infinity, and an optional pour whisper (off by default).
// The pings are rendered once into PCM buffers with the prototype's recipes (WebAudio semantics) and
// played on AVAudioEngine. The engine is stopped again after a short idle: a running audio engine keeps
// the audio device busy, and an app that keeps a Mac awake by accident is the one bug this app must not have.
import AVFoundation
import AppKit

final class SoundBox {
    static let shared = SoundBox()
    private let sr: Double = 44100
    private let engine = AVAudioEngine()
    private var players: [AVAudioPlayerNode] = []
    private var next = 0
    private let format: AVAudioFormat
    private var ticks: [[AVAudioPCMBuffer]] = []   // [step 0...9][down=0 / up=1]
    private var chimeBuf: AVAudioPCMBuffer!
    private var lastTick: Double = 0
    private var stopWork: DispatchWorkItem?
    private var built = false

    // pour whisper: looped band-passed noise whose gain follows the level velocity (spec 8)
    private var pourNode: AVAudioSourceNode!
    private var pourTarget: Float = 0, pourGain: Float = 0, pourFc: Float = 1700, pourFcTarget: Float = 1700
    private var pourHold = false
    private var bp = (x1: Float(0), x2: Float(0), y1: Float(0), y2: Float(0)), hp = (x1: Float(0), y1: Float(0)), pink: Float = 0
    /// Off by default (decided 2026-12-03). `defaults write <bundle id> pourSound -bool true` turns it on.
    var pourEnabled: Bool { return UserDefaults.standard.bool(forKey: "pourSound") }

    static let PENTA: [Double] = [1046.5, 1174.7, 1318.5, 1568, 1760, 2093, 2349.3, 2637, 3136]

    private init() {
        format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1)!
        for _ in 0..<8 {
            let p = AVAudioPlayerNode()
            engine.attach(p)
            engine.connect(p, to: engine.mainMixerNode, format: format)
            players.append(p)
        }
        pourNode = AVAudioSourceNode(format: format) { [unowned self] _, _, frames, abl -> OSStatus in
            let buf = UnsafeMutableAudioBufferListPointer(abl)[0]
            let d = buf.mData!.assumingMemoryBound(to: Float.self)
            self.renderPour(d, Int(frames))
            return noErr
        }
        engine.attach(pourNode)
        engine.connect(pourNode, to: engine.mainMixerNode, format: format)
    }

    private func build() {
        if built { return }
        built = true
        ticks = (0...9).map { i in [render(0.2) { self.glassTick($0, i, false, 0) }, render(0.36) { self.glassTick($0, i, true, 0) }] }
        chimeBuf = render(0.75) { buf in
            let notes: [Double] = [2093, 2637, 3136]   // C7 E7 G7
            for k in 0..<3 {
                let f = notes[k]
                self.tone(buf, f, 0.55, 0.055, Double(k) * 0.07)
                self.tone(buf, f * 2.76, 0.12, 0.012, Double(k) * 0.07)
            }
        }
    }

    /// Synthesize the buffers ahead of the first press, without starting audio.
    func prepare() { build() }

    /// Call on mouse-down so the first tick is not late.
    func warm() { build(); startEngine() }

    private func startEngine() {
        stopWork?.cancel()
        if !engine.isRunning {
            do { try engine.start() } catch { return }
            for p in players { p.play() }
        }
        scheduleStop()
    }
    private func scheduleStop() {
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.pourHold { self.scheduleStop(); return }
            for p in self.players { p.stop() }
            self.engine.stop()
        }
        stopWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: w)
    }

    private func play(_ b: AVAudioPCMBuffer?) {
        guard let b else { return }
        startEngine()
        guard engine.isRunning else { return }
        let p = players[next]; next = (next + 1) % players.count
        if !p.isPlaying { p.play() }
        p.scheduleBuffer(b, at: nil, options: [], completionHandler: nil)
    }

    /// One ping per step change, rate limited to 30 ms (spec 8).
    func tick(step: Int, up: Bool) {
        build()
        let now = CACurrentMediaTime()
        if now - lastTick < 0.03 { return }
        lastTick = now
        play(ticks[max(0, min(9, step))][up ? 1 : 0])
    }
    func infinity() { build(); play(chimeBuf) }
    func glass() { NSSound(named: "Glass")?.play() }
    func pop() { NSSound(named: "Pop")?.play() }

    /// rate: level velocity (prototype pourUpdate). active false = fade to silence.
    func pour(rate r0: CGFloat, inf: Bool, active: Bool) {
        let rate = Float(r0.isFinite ? r0 : 0)
        let on = active && pourEnabled
        var g: Float = on ? min(0.034, rate * 0.045) : 0
        if on && inf { g = max(g, 0.016 + 0.006 * Float(sin(CACurrentMediaTime() * 1000 / 260))) }
        pourTarget = g.isFinite ? g : 0
        pourFcTarget = 1500 + rate * 900 + (inf ? 300 : 0)
        if on && !pourHold { pourHold = true; startEngine() }
        if !on { pourHold = false }
    }

    private func renderPour(_ d: UnsafeMutablePointer<Float>, _ n: Int) {
        // gain smoothed with a 60 ms time constant, centre frequency with 80 ms, as WebAudio setTargetAtTime
        let ag = 1 - expf(-1 / (Float(sr) * 0.06)), af = 1 - expf(-1 / (Float(sr) * 0.08))
        for i in 0..<n {
            pourGain += (pourTarget - pourGain) * ag
            pourFc += (pourFcTarget - pourFc) * af
            if pourGain < 0.00002 && pourTarget == 0 { d[i] = 0; continue }
            pink = pink * 0.6 + Float.random(in: -1...1) * 0.4
            // RBJ band-pass, Q 0.8
            let w0 = 2 * Float.pi * min(pourFc, Float(sr) * 0.45) / Float(sr), al = sinf(w0) / (2 * 0.8), a0 = 1 + al
            let x = pink
            var y = (al / a0) * x + (-al / a0) * bp.x2 - (-2 * cosf(w0) / a0) * bp.y1 - ((1 - al) / a0) * bp.y2
            if !y.isFinite { y = 0; bp = (0, 0, 0, 0) }
            bp = (x, bp.x1, y, bp.y1)
            // one-pole high-pass at 700 Hz
            let rc = 1 / (2 * Float.pi * 700), dtt = 1 / Float(sr), k = rc / (rc + dtt)
            let h = k * (hp.y1 + y - hp.x1)
            hp = (y, h.isFinite ? h : 0)
            d[i] = hp.y1 * pourGain
        }
    }

    // MARK: offline synthesis (WebAudio semantics)

    private func render(_ seconds: Double, _ fill: (UnsafeMutablePointer<Float>) -> Void) -> AVAudioPCMBuffer {
        let n = AVAudioFrameCount(seconds * sr)
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n)!
        b.frameLength = n
        let d = b.floatChannelData![0]
        for i in 0..<Int(n) { d[i] = 0 }
        fill(d)
        for i in 0..<Int(n) { d[i] = tanhf(d[i]) }
        return b
    }

    /// Prototype tone(): sine, gain 0.0001 -> g in 4 ms -> 0.0001 at dur (exponential ramps).
    private func tone(_ d: UnsafeMutablePointer<Float>, _ f: Double, _ dur: Double, _ g: Double, _ t0: Double) {
        let start = Int(t0 * sr), len = Int((dur + 0.02) * sr)
        for i in 0..<len {
            let t = Double(i) / sr
            let env: Double
            if t < 0.004 { env = 0.0001 * pow(g / 0.0001, t / 0.004) }
            else if t < dur { env = g * pow(0.0001 / g, (t - 0.004) / (dur - 0.004)) }
            else { env = 0 }
            d[start + i] += Float(sin(2 * .pi * f * t) * env)
        }
    }

    /// Struck glass: sine plus two quick partials at 2.76x and 5.4x; hour steps add a fifth after 75 ms.
    private func glassTick(_ d: UnsafeMutablePointer<Float>, _ i: Int, _ up: Bool, _ t0: Double) {
        let f = SoundBox.PENTA[max(0, min(8, i))], g = up ? 0.075 : 0.045
        tone(d, f, 0.16, g, t0); tone(d, f * 2.76, 0.07, g * 0.22, t0); tone(d, f * 5.4, 0.04, g * 0.08, t0)
        if up && i >= 5 { tone(d, f * 1.5, 0.22, g * 0.4, t0 + 0.075) }
    }
}
