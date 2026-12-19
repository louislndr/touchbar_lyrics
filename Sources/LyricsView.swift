import AppKit
import QuartzCore

/// Apple Music–style synced lyrics, sized for the 30 pt tall Touch Bar.
/// - The active line is bold; a bright "fill" sweeps across it as it's sung
///   (word-accurate when the LRC has word timing, estimated otherwise).
/// - Lines spring in from below and drift up / fade out.
/// - Instrumental gaps show the three breathing dots that fill up until the next line.
final class LyricsView: NSView {
    enum Content {
        case empty
        case message(String)
        case loading
        case synced([LyricLine])
    }

    static let lyricFontSize: CGFloat = 16

    /// Show each line slightly before its timestamp, like Apple Music does.
    var leadTime: Double = 0.2

    private enum Key: Equatable { case none, message(String), loading, line(Int), dots(Int) }
    private struct Shown: Equatable { let gen: Int; let key: Key }

    private let stage = CALayer()
    private let edgeFade = CAGradientLayer()
    private var content: Content = .empty
    private var gen = 0
    private var shown: Shown?
    private var current: CALayer?
    private var lastPos: Double = -1
    private var playing = false
    private let padX: CGFloat = 8

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        stage.masksToBounds = true
        edgeFade.startPoint = CGPoint(x: 0, y: 0.5)
        edgeFade.endPoint = CGPoint(x: 1, y: 0.5)
        edgeFade.colors = [NSColor.clear, .black, .black, .clear].map(\.cgColor)
        stage.mask = edgeFade
        layer?.addSublayer(stage)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stage.frame = bounds
        edgeFade.frame = bounds
        let f = Double(padX * 0.6 / max(bounds.width, 1))
        edgeFade.locations = [0, NSNumber(value: f), NSNumber(value: 1 - f), 1]
        CATransaction.commit()
        shown = nil   // rebuild at the new size on next tick
    }

    func setContent(_ c: Content) {
        content = c
        gen += 1
        update(position: max(lastPos, 0), isPlaying: playing)
    }

    /// Call every frame with the interpolated playback position.
    func update(position: Double, isPlaying: Bool) {
        let jumped = lastPos >= 0 && abs(position - lastPos) > 1.0
        let playChanged = isPlaying != playing
        lastPos = position
        playing = isPlaying
        let next = Shown(gen: gen, key: computeKey(position + leadTime))
        if next != shown {
            let newContent = next.gen != shown?.gen
            show(next, p: position + leadTime, animated: newContent || !jumped)
        } else if jumped || playChanged {
            // Seek / pause / resume: rebuild in place at the right progress, no transition.
            show(next, p: position + leadTime, animated: false)
        }
    }

    // MARK: - Timeline

    private var lines: [LyricLine] {
        if case .synced(let l) = content { return l }
        return []
    }

    private struct Timing { let start: Double; let fillEnd: Double; let end: Double; let next: Double? }

    private func timing(_ i: Int) -> Timing {
        let l = lines[i]
        let next = i + 1 < lines.count ? lines[i + 1].time : nil
        let est = min(max(Double(l.text.count) * 0.075, 1.2), 7.0)
        var fill = est
        if let n = next {
            let gap = n - l.time
            fill = gap <= est * 1.5 ? max(0.3, gap * 0.92) : est
        }
        if let lastWord = l.words.last {
            let avg = l.words.count > 1 ? (lastWord.time - l.words[0].time) / Double(l.words.count - 1) : 0.5
            var e = lastWord.time + min(max(avg, 0.35), 1.2)
            if let n = next { e = min(e, n) }
            fill = max(0.2, e - l.time)
        }
        return Timing(start: l.time, fillEnd: l.time + fill, end: l.time + fill + 1.0, next: next)
    }

    private func computeKey(_ p: Double) -> Key {
        switch content {
        case .empty: return .none
        case .message(let s): return .message(s)
        case .loading: return .loading
        case .synced(let lines):
            guard let first = lines.first else { return .none }
            if p < first.time { return first.time >= 3 ? .dots(-1) : .none }
            var lo = 0, hi = lines.count - 1
            while lo < hi {
                let mid = (lo + hi + 1) / 2
                if lines[mid].time <= p { lo = mid } else { hi = mid - 1 }
            }
            let t = timing(lo)
            if lines[lo].text.isEmpty {
                if let n = t.next, n - t.start >= 3 { return .dots(lo) }
                return .none
            }
            if let n = t.next, n - t.end >= 4, p >= t.end { return .dots(lo) }
            return .line(lo)
        }
    }

    private func dotsSpan(_ i: Int) -> (Double, Double)? {
        let lines = self.lines
        if i == -1 { return lines.first.map { (0, $0.time) } }
        let t = timing(i)
        guard let n = t.next else { return nil }
        return (lines[i].text.isEmpty ? t.start : t.end, n)
    }

    // MARK: - Layers

    private func show(_ s: Shown, p: Double, animated: Bool) {
        shown = s
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let newLayer: CALayer?
        switch s.key {
        case .none: newLayer = nil
        case .message(let m): newLayer = messageLayer(m)
        case .loading: newLayer = dotsLayer(span: nil, p: p)
        case .line(let i): newLayer = lineLayer(i, p: p)
        case .dots(let i): newLayer = dotsLayer(span: dotsSpan(i), p: p)
        }
        // Drop anything still lingering besides the line that's about to animate out.
        for l in stage.sublayers ?? [] where l !== current { l.removeFromSuperlayer() }
        if let old = current {
            if animated { animateOut(old) } else { old.removeFromSuperlayer() }
        }
        if let newLayer {
            stage.addSublayer(newLayer)
            if animated { animateIn(newLayer) }
        }
        current = newLayer
        CATransaction.commit()
    }

    private func lineLayer(_ i: Int, p: Double) -> CALayer {
        let line = lines[i]
        let t = timing(i)
        let container = CALayer()
        container.frame = bounds

        let maxW = bounds.width - padX * 2
        // One fixed size for every line (no shrinking); lines that don't fit scroll instead.
        let font = NSFont.systemFont(ofSize: Self.lyricFontSize, weight: .bold)
        let sz = measure(line.text, font)
        let w = ceil(sz.width), h = ceil(sz.height)

        let holder = CALayer()
        holder.anchorPoint = .zero
        // Centered like Apple Music; lines too long to fit start at the left edge and scroll.
        let x = w <= maxW ? floor((bounds.width - w) / 2) : padX
        holder.frame = CGRect(x: x, y: floor((bounds.height - h) / 2), width: w, height: h)

        let base = textLayer(line.text, font: font, color: NSColor(white: 1, alpha: 0.32), size: CGSize(width: w, height: h))
        let bright = textLayer(line.text, font: font, color: .white, size: CGSize(width: w, height: h))
        bright.shadowColor = NSColor.white.cgColor
        bright.shadowRadius = 3
        bright.shadowOpacity = 0.45
        bright.shadowOffset = .zero

        // Mask whose soft edge marks how far the line has been sung.
        let soft = min(16, max(6, w * 0.12))
        let half = w + soft
        let mask = CAGradientLayer()
        mask.startPoint = CGPoint(x: 0, y: 0.5)
        mask.endPoint = CGPoint(x: 1, y: 0.5)
        mask.colors = [NSColor.black, .black, .clear, .clear].map(\.cgColor)
        let e = Double(soft / (2 * half))
        mask.locations = [0, NSNumber(value: 0.5 - e), NSNumber(value: 0.5 + e), 1]
        mask.bounds = CGRect(x: 0, y: 0, width: 2 * half, height: h + 8)
        mask.position = CGPoint(x: 0, y: h / 2)
        bright.mask = mask

        // Fill keyframes: (time, x of the bright edge).
        var points: [(Double, CGFloat)] = [(t.start, -soft)]
        if !line.words.isEmpty {
            let ns = line.text as NSString
            for wd in line.words where wd.time > t.start && wd.time < t.fillEnd {
                let prefix = ns.substring(to: min(wd.offset, ns.length))
                points.append((wd.time, measure(prefix, font).width))
            }
        }
        points.append((t.fillEnd, w + soft))
        animate(mask, keyPath: "position.x", points: points, p: p)

        holder.addSublayer(base)
        holder.addSublayer(bright)
        container.addSublayer(holder)

        // Too long even at the smallest size: scroll it along with the fill.
        if w > maxW {
            let over = w - maxW
            let a = t.start + (t.fillEnd - t.start) * 0.15, b = t.start + (t.fillEnd - t.start) * 0.9
            animate(holder, keyPath: "position.x", points: [(a, padX), (b, padX - over)], p: p,
                    timing: CAMediaTimingFunction(name: .easeInEaseOut))
        }
        return container
    }

    /// Runs a time-based animation positioned on the song timeline; if paused, just sets the value at `p`.
    private func animate(_ layer: CALayer, keyPath: String, points: [(Double, CGFloat)], p: Double,
                         timing: CAMediaTimingFunction? = nil) {
        guard let first = points.first, let last = points.last else { return }
        let valueAt: (Double) -> CGFloat = { t in
            if t <= first.0 { return first.1 }
            if t >= last.0 { return last.1 }
            for k in 1..<points.count where t <= points[k].0 {
                let (t0, v0) = points[k - 1], (t1, v1) = points[k]
                return v0 + (v1 - v0) * CGFloat((t - t0) / max(t1 - t0, 0.0001))
            }
            return last.1
        }
        let total = last.0 - first.0
        guard playing, p < last.0, total > 0 else {
            layer.setValue(valueAt(p), forKeyPath: keyPath)
            return
        }
        layer.setValue(last.1, forKeyPath: keyPath)
        let anim = CAKeyframeAnimation(keyPath: keyPath)
        anim.values = points.map(\.1)
        anim.keyTimes = points.map { NSNumber(value: ($0.0 - first.0) / total) }
        if let timing { anim.timingFunctions = Array(repeating: timing, count: points.count - 1) }
        anim.calculationMode = .linear
        anim.duration = total
        anim.beginTime = CACurrentMediaTime() + (first.0 - p)   // may be in the past: starts mid-way
        anim.fillMode = .backwards
        layer.add(anim, forKey: keyPath)
    }

    private func dotsLayer(span: (Double, Double)?, p: Double) -> CALayer {
        let container = CALayer()
        container.frame = bounds
        let d: CGFloat = 7, gap: CGFloat = 5
        let group = CALayer()
        let gw = d * 3 + gap * 2
        group.frame = CGRect(x: floor((bounds.width - gw) / 2), y: floor((bounds.height - d) / 2), width: gw, height: d)
        container.addSublayer(group)

        for i in 0..<3 {
            let dot = CALayer()
            dot.frame = CGRect(x: CGFloat(i) * (d + gap), y: 0, width: d, height: d)
            dot.cornerRadius = d / 2
            dot.backgroundColor = NSColor.white.cgColor
            dot.opacity = 0.3
            group.addSublayer(dot)
            if let (s, e) = span {
                let seg = (e - s) / 3
                let ds = s + seg * Double(i)
                animate(dot, keyPath: "opacity", points: [(ds, 0.3), (ds + seg, 1.0)], p: p)
            } else {
                let pulse = CABasicAnimation(keyPath: "opacity")
                pulse.fromValue = 0.25
                pulse.toValue = 0.8
                pulse.duration = 0.6
                pulse.autoreverses = true
                pulse.repeatCount = .infinity
                pulse.beginTime = CACurrentMediaTime() + Double(i) * 0.2
                pulse.fillMode = .backwards
                dot.add(pulse, forKey: "pulse")
            }
        }
        if playing || span == nil {
            let breathe = CABasicAnimation(keyPath: "transform.scale")
            breathe.fromValue = 0.9
            breathe.toValue = 1.15
            breathe.duration = 1.5
            breathe.autoreverses = true
            breathe.repeatCount = .infinity
            breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            group.add(breathe, forKey: "breathe")
        }
        return container
    }

    private func messageLayer(_ s: String) -> CALayer {
        let container = CALayer()
        container.frame = bounds
        let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let sz = measure(s, font)
        let t = textLayer(s, font: font, color: NSColor(white: 1, alpha: 0.45),
                          size: CGSize(width: min(ceil(sz.width), bounds.width - padX * 2), height: ceil(sz.height)))
        t.truncationMode = .end
        t.frame.origin = CGPoint(x: floor((bounds.width - t.frame.width) / 2), y: floor((bounds.height - sz.height) / 2))
        container.addSublayer(t)
        return container
    }

    private func animateIn(_ l: CALayer) {
        let y = l.position.y
        let spring = CASpringAnimation(keyPath: "position.y")
        spring.fromValue = y - 16
        spring.toValue = y
        spring.mass = 1
        spring.stiffness = 210
        spring.damping = 19
        spring.duration = spring.settlingDuration
        l.add(spring, forKey: "in.y")
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.35
        l.add(fade, forKey: "in.o")
    }

    private func animateOut(_ l: CALayer) {
        let y = l.position.y
        l.position.y = y + 14
        l.opacity = 0
        let move = CABasicAnimation(keyPath: "position.y")
        move.fromValue = y
        move.toValue = y + 14
        move.duration = 0.4
        move.timingFunction = CAMediaTimingFunction(name: .easeIn)
        l.add(move, forKey: "out.y")
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = 0.3
        l.add(fade, forKey: "out.o")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { l.removeFromSuperlayer() }
    }

    private func textLayer(_ s: String, font: NSFont, color: NSColor, size: CGSize) -> CATextLayer {
        let l = CATextLayer()
        l.contentsScale = 2
        l.frame = CGRect(origin: .zero, size: size)
        l.string = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color])
        l.isWrapped = false
        l.truncationMode = .none
        l.alignmentMode = .left
        return l
    }

    private func measure(_ s: String, _ font: NSFont) -> CGSize {
        NSAttributedString(string: s, attributes: [.font: font]).size()
    }
}
