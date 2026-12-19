import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let service = NowPlayingService()
    private let lyricsProvider = LyricsProvider()
    private let barView = NowPlayingBarView()
    private var touchBar: TouchBarController!
    private var statusItem: NSStatusItem!
    private var state: PlaybackState?
    private var trackID: String?
    /// Songs actually heard, oldest first (Music only), and songs to return to after going back.
    private var history: [String] = []
    private var forward: [String] = []
    private var navigatingTo: String?
    private var currentPID: String?
    private var censor = UserDefaults.standard.object(forKey: "censor") as? Bool ?? true
    private let censorItem = NSMenuItem(title: "Censor Explicit Words", action: #selector(toggleCensor), keyEquivalent: "")
    private var timers: [Timer] = []

    func applicationDidFinishLaunching(_ note: Notification) {
        touchBar = TouchBarController(view: barView)
        touchBar.present()
        setupStatusItem()

        barView.lyrics.leadTime = UserDefaults.standard.object(forKey: "leadTime") as? Double ?? 0.2
        barView.setTrack(title: "Not Playing", artist: "")
        barView.onTapArtwork = { [weak self] in
            guard let self, let s = self.state else { return }
            self.service.playPause(s.player)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.service.poll() }
        }

        barView.onControl = { [weak self] control in
            guard let self else { return }
            let player = self.state?.player ?? (PlayerApp.music.isRunning ? .music : .spotify)
            switch control {
            case .previous: self.goBack(player)
            case .playPause: self.service.playPause(player)
            case .next: self.goForward(player)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.service.poll() }
        }

        service.onUpdate = { [weak self] in self?.handle($0) }
        service.poll()

        let poll = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.service.poll() } }
        let frame = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        for t in [poll, frame] { RunLoop.main.add(t, forMode: .common) }
        timers = [poll, frame]

        let dnc = DistributedNotificationCenter.default()
        for name in ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged"] {
            dnc.addObserver(self, selector: #selector(playerChanged), name: .init(name), object: nil)
        }
    }

    func applicationWillTerminate(_ note: Notification) {
        touchBar.teardown()
    }

    @objc private func playerChanged() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.service.poll() }
    }

    private func tick() {
        guard let s = state else { return }
        barView.lyrics.update(position: s.currentPosition(), isPlaying: s.isPlaying)
    }


    private func handle(_ new: PlaybackState?) {
        var s = new
        // Keep our smooth clock unless the player really drifted (seek); AppleScript
        // samples lag a little, and resyncing to them makes lines flicker back and forth.
        if let n = new, let old = state, n.track.id == old.track.id, n.isPlaying, old.isPlaying,
           abs(n.currentPosition() - old.currentPosition()) < 0.5 {
            // New play state, old clock.
            s = PlaybackState(player: n.player, track: n.track, isPlaying: n.isPlaying,
                              position: old.position, sampledAt: old.sampledAt)
        }
        state = s
        barView.setPlaying(s?.isPlaying ?? false)
        guard let s else {
            if trackID != nil || barView.lyrics.window == nil {
                trackID = nil
                barView.setTrack(title: "Not Playing", artist: "")
                barView.setArtwork(nil)
                barView.lyrics.setContent(.empty)
            }
            return
        }
        guard s.track.id != trackID else { return }

        let id = s.track.id
        trackID = id
        recordHistory(s)
        barView.setTrack(title: s.track.title, artist: s.track.artist)
        barView.lyrics.setContent(.loading)
        service.fetchArtwork(for: s) { [weak self] img in
            guard self?.trackID == id else { return }
            self?.barView.setArtwork(img)
        }
        Task { @MainActor in
            let result = await lyricsProvider.fetch(s.track)
            guard self.trackID == id else { return }
            switch result {
            case .synced(let lines) where !lines.isEmpty:
                let shown = self.censor ? lines.map { LyricLine(time: $0.time, text: Censor.clean($0.text), words: $0.words) } : lines
                self.barView.lyrics.setContent(.synced(shown))
            case .instrumental: self.barView.lyrics.setContent(.message("Instrumental"))
            case .plainOnly: self.barView.lyrics.setContent(.message("Lyrics aren't time-synced for this song"))
            default: self.barView.lyrics.setContent(.message("No lyrics found"))
            }
        }
    }

    // MARK: - Back / forward through what was actually heard

    private func recordHistory(_ s: PlaybackState) {
        guard s.player == .music, !s.track.playerID.isEmpty else { return }
        let pid = s.track.playerID
        if pid == navigatingTo {
            navigatingTo = nil            // our own back/forward jump; stacks already updated
        } else {
            if let cur = currentPID, cur != pid { history.append(cur) }
            if history.count > 200 { history.removeFirst(history.count - 200) }
            forward.removeAll()           // a new song started on its own: no "forward" anymore
            navigatingTo = nil
        }
        currentPID = pid
    }

    private func goBack(_ player: PlayerApp) {
        guard player == .music else { return service.previousTrack(player) }
        // Like every music app: a few seconds in, back restarts the song.
        if let s = state, s.currentPosition() > 3 { return service.restartTrack(.music) }
        guard let prev = history.popLast() else { return service.restartTrack(.music) }
        if let cur = currentPID { forward.append(cur) }
        jump(to: prev)
    }

    private func goForward(_ player: PlayerApp) {
        guard player == .music, let next = forward.popLast() else { return service.nextTrack(player) }
        if let cur = currentPID { history.append(cur) }
        jump(to: next)
    }

    private func jump(to pid: String) {
        navigatingTo = pid
        service.playMusicTrack(persistentID: pid) { [weak self] ok in
            guard let self, !ok else { return }
            // Song no longer in the library: fall back to Music's own command.
            self.navigatingTo = nil
            self.service.previousTrack(.music)
        }
    }

    // MARK: - Menu bar

    private let nowPlayingItem = NSMenuItem(title: "Not Playing", action: nil, keyEquivalent: "")
    private let hideStripItem = NSMenuItem(title: "Use Full Touch Bar (hide Control Strip)", action: #selector(toggleStrip), keyEquivalent: "")
    private let timingItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "music.note.list", accessibilityDescription: "Touch Bar Lyrics")
        let menu = NSMenu()
        menu.delegate = self
        nowPlayingItem.isEnabled = false
        timingItem.isEnabled = false
        let items: [NSMenuItem] = [
            nowPlayingItem, .separator(),
            NSMenuItem(title: "Show on Touch Bar", action: #selector(showBar), keyEquivalent: "l"),
            NSMenuItem(title: "Hide from Touch Bar", action: #selector(hideBar), keyEquivalent: ""),
            hideStripItem, censorItem, .separator(),
            timingItem,
            NSMenuItem(title: "Lyrics Earlier", action: #selector(earlier), keyEquivalent: "["),
            NSMenuItem(title: "Lyrics Later", action: #selector(later), keyEquivalent: "]"),
            .separator(),
            NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"),
        ]
        for i in items where i.action != nil && i.action != #selector(NSApplication.terminate(_:)) { i.target = self }
        items.forEach(menu.addItem)
        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        nowPlayingItem.title = state.map { "\($0.track.title) — \($0.track.artist)" } ?? "Not Playing"
        hideStripItem.state = touchBar.hidesControlStrip ? .on : .off
        censorItem.state = censor ? .on : .off
        timingItem.title = String(format: "Lyrics offset: %+.1fs", barView.lyrics.leadTime)
    }

    @objc private func showBar() { touchBar.present() }
    @objc private func hideBar() { touchBar.minimize() }
    @objc private func toggleCensor() {
        censor.toggle()
        UserDefaults.standard.set(censor, forKey: "censor")
        trackID = nil   // reload this song's lyrics with the new setting
        handle(state)
    }
    @objc private func toggleStrip() { touchBar.hidesControlStrip.toggle() }
    @objc private func earlier() { setLead(barView.lyrics.leadTime + 0.1) }
    @objc private func later() { setLead(barView.lyrics.leadTime - 0.1) }
    private func setLead(_ v: Double) {
        barView.lyrics.leadTime = (v * 10).rounded() / 10
        UserDefaults.standard.set(barView.lyrics.leadTime, forKey: "leadTime")
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
