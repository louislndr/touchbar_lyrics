import AppKit
import QuartzCore

/// [ art + title ] [ centered lyrics ] [ ☆ ⏮ ⏯ ⏭ ] floating on a wash of the artwork's color.
/// The two ends are mirror images: same width, same outer margin.
final class NowPlayingBarView: NSView {
    let lyrics = LyricsView()
    enum Control { case previous, playPause, next }
    var onTapArtwork: (() -> Void)?
    var onControl: ((Control) -> Void)?

    var barWidth: CGFloat = 760 { didSet { invalidateIntrinsicContentSize(); needsLayout = true } }

    // Each end block is as wide as four 64 pt Touch Bar buttons plus gaps (272 pt incl. edge).
    private let buttonWidth: CGFloat = 64, gap: CGFloat = 2, groupGap: CGFloat = 8, edge: CGFloat = 4
    /// Width of each end block (excluding the outer edge margin).
    private var blockWidth: CGFloat { buttonWidth * 4 + gap * 2 + groupGap }
    private var sideWidth: CGFloat { edge + blockWidth }
    private let art = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let artist = NSTextField(labelWithString: "")
    private let tint = CAGradientLayer()
    private lazy var prevButton = button("backward.fill", #selector(prevTapped))
    private lazy var playButton = button("play.fill", #selector(playTapped))
    private lazy var nextButton = button("forward.fill", #selector(nextTapped))

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        tint.zPosition = -2
        tint.cornerRadius = 6
        tint.startPoint = CGPoint(x: 0, y: 0.5)
        tint.endPoint = CGPoint(x: 1, y: 0.5)
        tint.locations = [0, 0.28, 0.55, 0.78, 1]
        tint.colors = [NSColor](repeating: .clear, count: 5).map(\.cgColor)
        layer?.addSublayer(tint)

        art.imageScaling = .scaleProportionallyUpOrDown
        art.wantsLayer = true
        art.layer?.cornerRadius = 4
        art.layer?.masksToBounds = true
        art.layer?.backgroundColor = NSColor(white: 1, alpha: 0.12).cgColor

        title.font = .systemFont(ofSize: 12.5, weight: .semibold)
        title.textColor = .white
        artist.font = .systemFont(ofSize: 11, weight: .regular)
        artist.textColor = NSColor(white: 1, alpha: 0.6)
        for l in [title, artist] {
            l.lineBreakMode = .byTruncatingTail
            l.maximumNumberOfLines = 1
        }
        [art, title, artist, lyrics, prevButton, playButton, nextButton].forEach(addSubview)

        let click = NSClickGestureRecognizer(target: self, action: #selector(tapped(_:)))
        click.allowedTouchTypes = .direct
        addGestureRecognizer(click)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: barWidth, height: 30) }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tint.frame = bounds
        CATransaction.commit()
        // Left block: cover + title/artist, blockWidth wide.
        let left = NSRect(x: edge, y: 0, width: blockWidth, height: 30)
        art.frame = NSRect(x: left.minX + 3, y: 2, width: 26, height: 26)
        let lx = art.frame.maxX + 8, lw = left.maxX - lx - 4
        title.frame = NSRect(x: lx, y: 14, width: lw, height: 15)
        artist.frame = NSRect(x: lx, y: 1.5, width: lw, height: 13)

        // Right block: ⏮ ⏯ ⏭ as a tight group hugging the right edge, mirroring how the
        // cover + title hug the left edge. (The block keeps its width so lyrics stay centered.)
        let slot: CGFloat = 50
        let groupX = bounds.width - edge - slot * 3
        for (i, b) in [prevButton, playButton, nextButton].enumerated() {
            b.frame = NSRect(x: groupX + CGFloat(i) * slot, y: 0, width: slot, height: 30)
        }

        lyrics.frame = NSRect(x: sideWidth, y: 0, width: max(0, bounds.width - sideWidth * 2), height: bounds.height)
    }

    func setTrack(title t: String, artist a: String) {
        title.stringValue = t
        artist.stringValue = a
    }

    func setArtwork(_ image: NSImage?) {
        art.image = image
        // Two real colors from the cover, full strength: main color → second color → main, deeper.
        let colors: [CGColor]
        if let (a, b) = image?.gradientPalette {
            colors = NSColor.barGradient(a, b).map(\.cgColor)
        } else {
            colors = [NSColor](repeating: .clear, count: 5).map(\.cgColor)
        }
        let anim = CABasicAnimation(keyPath: "colors")
        anim.fromValue = tint.presentation()?.colors ?? tint.colors
        anim.toValue = colors
        anim.duration = 0.8
        tint.colors = colors
        tint.add(anim, forKey: "colors")
    }

    func setPlaying(_ playing: Bool) {
        playButton.image = Self.icon(playing ? "pause.fill" : "play.fill")
    }

    private func button(_ symbol: String, _ action: Selector) -> NSButton {
        // Borderless: just the white glyph floating on the gradient.
        let b = NSButton(image: Self.icon(symbol), target: self, action: action)
        b.isBordered = false
        b.imagePosition = .imageOnly
        return b
    }

    /// White SF Symbol baked into the image (the Touch Bar ignores tint colors).
    private static func icon(_ name: String, alpha: CGFloat = 1) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
            .applying(.init(paletteColors: [NSColor(white: 1, alpha: alpha)]))
        let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)!.withSymbolConfiguration(config)!
        img.isTemplate = false
        return img
    }

    @objc private func prevTapped() { onControl?(.previous) }
    @objc private func playTapped() { onControl?(.playPause) }
    @objc private func nextTapped() { onControl?(.next) }

    @objc private func tapped(_ g: NSClickGestureRecognizer) {
        if g.location(in: self).x < sideWidth { onTapArtwork?() }
    }
}

extension NSImage {
    /// The cover's two most prominent distinct colors (by hue), made vivid but dark enough
    /// for white text. If the cover is basically one color, the second is a shifted shade of it.
    var gradientPalette: (NSColor, NSColor)? {
        guard let cg = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let n = 24
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))

        // Bucket pixels by hue (12 buckets) plus one for greys; weight colorful, visible pixels more.
        struct Bucket { var r = 0.0, g = 0.0, b = 0.0, w = 0.0 }
        var buckets = [Bucket](repeating: Bucket(), count: 13)
        for i in 0..<(n * n) {
            let r = CGFloat(px[i * 4]) / 255, g = CGFloat(px[i * 4 + 1]) / 255, b = CGFloat(px[i * 4 + 2]) / 255
            var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
            NSColor(srgbRed: r, green: g, blue: b, alpha: 1).getHue(&h, saturation: &s, brightness: &v, alpha: &a)
            let colorful = s > 0.18 && v > 0.15
            let idx = colorful ? min(11, Int(h * 12)) : 12
            let w = colorful ? Double(0.3 + s) * Double(0.4 + v) : 0.25
            buckets[idx].r += Double(r) * w; buckets[idx].g += Double(g) * w; buckets[idx].b += Double(b) * w
            buckets[idx].w += w
        }
        let ranked = buckets.enumerated().filter { $0.element.w > 0 }.sorted { $0.element.w > $1.element.w }
        func color(_ b: Bucket) -> NSColor {
            NSColor(srgbRed: CGFloat(b.r / b.w), green: CGFloat(b.g / b.w), blue: CGFloat(b.b / b.w), alpha: 1)
        }
        guard let first = ranked.first else { return nil }
        // Prefer a colorful main color if the cover has any real color at all.
        let main = ranked.first(where: { $0.offset != 12 && $0.element.w > first.element.w * 0.15 }) ?? first
        // Second: next bucket at least 2 hue-steps away, with some presence.
        let second = ranked.first(where: { e in
            e.offset != main.offset && e.offset != 12 && main.offset != 12 &&
            min(abs(e.offset - main.offset), 12 - abs(e.offset - main.offset)) >= 2 &&
            e.element.w > main.element.w * 0.12
        })
        let a = color(main.element).vivid()
        let b = second.map { color($0.element).vivid() } ?? a.shiftedHue(0.07).deeper(0.8)
        return (a, b)
    }
}

extension NSColor {
    /// Saturated, mid-dark version: clearly colored but white text stays readable.
    func vivid() -> NSColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        (usingColorSpace(.sRGB) ?? self).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        if s < 0.12 {
            // Black & white covers: a deep charcoal, not a washed-out light grey.
            return NSColor(hue: h, saturation: s, brightness: min(max(b * 0.6, 0.2), 0.3), alpha: 1)
        }
        return NSColor(hue: h, saturation: min(0.85, max(s * 1.1, 0.45)), brightness: min(max(b, 0.4), 0.58), alpha: 1)
    }

    func deeper(_ k: CGFloat) -> NSColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        (usingColorSpace(.sRGB) ?? self).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return NSColor(hue: h, saturation: s, brightness: b * k, alpha: 1)
    }

    /// Blend through hue (shortest way round) instead of RGB, so two colors never meet in grey mud.
    func hueBlend(to other: NSColor, _ t: CGFloat) -> NSColor {
        var h1: CGFloat = 0, s1: CGFloat = 0, b1: CGFloat = 0, h2: CGFloat = 0, s2: CGFloat = 0, b2: CGFloat = 0, a: CGFloat = 0
        (usingColorSpace(.sRGB) ?? self).getHue(&h1, saturation: &s1, brightness: &b1, alpha: &a)
        (other.usingColorSpace(.sRGB) ?? other).getHue(&h2, saturation: &s2, brightness: &b2, alpha: &a)
        if s1 < 0.12 { h1 = h2 }          // a grey has no real hue: take the other's
        if s2 < 0.12 { h2 = h1 }
        var dh = h2 - h1
        if dh > 0.5 { dh -= 1 } else if dh < -0.5 { dh += 1 }
        let h = (h1 + dh * t + 1).truncatingRemainder(dividingBy: 1)
        return NSColor(hue: h, saturation: s1 + (s2 - s1) * t, brightness: b1 + (b2 - b1) * t, alpha: 1)
    }

    /// The bar's gradient stops: main → second → main (deeper), blended through hue.
    static func barGradient(_ a: NSColor, _ b: NSColor) -> [NSColor] {
        let end = a.deeper(0.7)
        // Fades into the Touch Bar's black toward the right: present, not loud.
        let alphas: [CGFloat] = [0.8, 0.68, 0.58, 0.48, 0.4]
        return zip([a, a.hueBlend(to: b, 0.5), b, b.hueBlend(to: end, 0.5), end], alphas).map { $0.withAlphaComponent($1) }
    }

    func shiftedHue(_ d: CGFloat) -> NSColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        (usingColorSpace(.sRGB) ?? self).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return NSColor(hue: (h + d).truncatingRemainder(dividingBy: 1), saturation: s, brightness: b, alpha: 1)
    }
}
