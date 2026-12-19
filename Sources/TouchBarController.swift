import AppKit

/// Shows our bar as a "system modal" Touch Bar so it stays up in every app,
/// with a ♪ button in the Control Strip to bring it back after closing.
final class TouchBarController: NSObject, NSTouchBarDelegate {
    static let stripID = NSTouchBarItem.Identifier("com.touchbarlyrics.strip")
    static let mainID = NSTouchBarItem.Identifier("com.touchbarlyrics.nowplaying")

    let barView: NowPlayingBarView
    private let touchBar = NSTouchBar()
    private let stripItem = NSCustomTouchBarItem(identifier: TouchBarController.stripID)

    /// true: take the whole Touch Bar (Control Strip hidden while shown).
    var hidesControlStrip = UserDefaults.standard.object(forKey: "hidesControlStrip") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(hidesControlStrip, forKey: "hidesControlStrip")
            applyWidth()
            present()
        }
    }

    init(view: NowPlayingBarView) {
        barView = view
        super.init()
        touchBar.delegate = self
        touchBar.defaultItemIdentifiers = [Self.mainID]

        let icon = NSImage(systemSymbolName: "music.note", accessibilityDescription: "Lyrics")!
        stripItem.view = NSButton(image: icon, target: self, action: #selector(present))
        NSTouchBarItem.addSystemTrayItem(stripItem)
        DFR.setControlStripPresence(Self.stripID.rawValue, true)
        DFR.showsCloseBoxWhenFrontmost(true)
        applyWidth()
    }

    @objc func present() {
        NSTouchBar.presentSystemModalTouchBar(touchBar, placement: hidesControlStrip ? 1 : 0,
                                              systemTrayItemIdentifier: Self.stripID)
    }

    func minimize() { NSTouchBar.minimizeSystemModalTouchBar(touchBar) }

    func teardown() {
        NSTouchBar.dismissSystemModalTouchBar(touchBar)
        DFR.setControlStripPresence(Self.stripID.rawValue, false)
        NSTouchBarItem.removeSystemTrayItem(stripItem)
    }

    private func applyWidth() {
        // 13" Touch Bar is 1085 pt; leave room for the close button (+ collapsed Control Strip).
        barView.barWidth = hidesControlStrip ? 1085 : 694
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard id == Self.mainID else { return nil }
        let item = NSCustomTouchBarItem(identifier: id)
        item.view = barView
        return item
    }
}

/// C functions from the private DFRFoundation framework, loaded at runtime.
enum DFR {
    private static let handle = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_LAZY)

    static func setControlStripPresence(_ id: String, _ on: Bool) {
        typealias F = @convention(c) (CFString, Bool) -> Void
        guard let sym = dlsym(handle, "DFRElementSetControlStripPresenceForIdentifier") else { return }
        unsafeBitCast(sym, to: F.self)(id as CFString, on)
    }

    static func showsCloseBoxWhenFrontmost(_ on: Bool) {
        typealias F = @convention(c) (Bool) -> Void
        guard let sym = dlsym(handle, "DFRSystemModalShowsCloseBoxWhenFrontMost") else { return }
        unsafeBitCast(sym, to: F.self)(on)
    }
}
