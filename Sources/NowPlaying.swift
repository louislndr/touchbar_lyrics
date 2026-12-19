import AppKit
import QuartzCore

enum PlayerApp: String, CaseIterable {
    case music = "com.apple.Music"
    case spotify = "com.spotify.client"

    var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: rawValue).isEmpty
    }
}

struct Track: Equatable {
    let id: String
    /// The player's own ID for the song (Music persistent ID / Spotify URI).
    let playerID: String
    let title: String
    let artist: String
    let album: String
    let duration: Double
    let artworkURL: String?
}

struct PlaybackState {
    let player: PlayerApp
    let track: Track
    let isPlaying: Bool
    let position: Double
    let sampledAt: CFTimeInterval

    /// Position interpolated from the last sample, so lyrics stay smooth between polls.
    func currentPosition(now: CFTimeInterval = CACurrentMediaTime()) -> Double {
        let p = isPlaying ? position + (now - sampledAt) : position
        return track.duration > 0 ? min(p, track.duration) : p
    }
}

/// Reads now-playing info from Music / Spotify via AppleScript
/// (MediaRemote is locked down for third-party apps since macOS 15.4).
final class NowPlayingService {
    var onUpdate: ((PlaybackState?) -> Void)?

    private let queue = DispatchQueue(label: "touchbarlyrics.nowplaying", qos: .userInitiated)
    private var scripts: [String: NSAppleScript] = [:]   // only touched on `queue`
    private var busy = false
    private var lastPlayer: PlayerApp?
    private static let sep = "\u{1E}"

    func poll() {
        guard !busy else { return }
        let running = PlayerApp.allCases.filter(\.isRunning)
        busy = true
        queue.async {
            let states = running.compactMap { self.query($0) }
            DispatchQueue.main.async {
                self.busy = false
                let chosen = states.first(where: \.isPlaying)
                    ?? states.first(where: { $0.player == self.lastPlayer })
                    ?? states.first
                if let chosen { self.lastPlayer = chosen.player }
                self.onUpdate?(chosen)
            }
        }
    }

    func playPause(_ player: PlayerApp) { send("playpause", to: player) }
    func restartTrack(_ player: PlayerApp) { send("set player position to 0", to: player) }

    /// Plays a specific Music library song by persistent ID; completion(false) if it can't be found.
    func playMusicTrack(persistentID pid: String, completion: @escaping (Bool) -> Void) {
        let safe = pid.filter(\.isHexDigit)
        queue.async {
            let ok = self.run("""
            tell application id "com.apple.Music"
                try
                    play (some track of library playlist 1 whose persistent ID is "\(safe)")
                    return "ok"
                end try
            end tell
            return "fail"
            """, cacheKey: "playid-\(safe)")?.stringValue == "ok"
            DispatchQueue.main.async { completion(ok) }
        }
    }
    func nextTrack(_ player: PlayerApp) { send("next track", to: player) }
    /// Same as Music's own back button: restart the song if you're a few seconds in, otherwise go to
    /// the song that actually played before. ("previous track" follows the playlist order, which
    /// with shuffle/autoplay is a song you never heard.)
    func previousTrack(_ player: PlayerApp) { send(player == .music ? "back track" : "previous track", to: player) }

    private func send(_ command: String, to player: PlayerApp) {
        queue.async {
            _ = self.run("""
            if application id "\(player.rawValue)" is running then
                tell application id "\(player.rawValue)" to \(command)
            end if
            """, cacheKey: "\(command)-\(player.rawValue)")
        }
    }

    func fetchArtwork(for state: PlaybackState, completion: @escaping (NSImage?) -> Void) {
        let finish: (NSImage?) -> Void = { img in DispatchQueue.main.async { completion(img) } }
        switch state.player {
        case .spotify:
            guard let s = state.track.artworkURL, let url = URL(string: s) else {
                return Self.searchArtwork(state.track, completion: finish)
            }
            URLSession.shared.dataTask(with: url) { data, _, _ in
                finish(data.flatMap(NSImage.init(data:)))
            }.resume()
        case .music:
            queue.async {
                let src = """
                if application id "com.apple.Music" is running then
                    tell application id "com.apple.Music"
                        try
                            return raw data of artwork 1 of current track
                        on error
                            return data of artwork 1 of current track
                        end try
                    end tell
                end if
                """
                if let d = self.run(src, cacheKey: "art-music")?.data, d.count > 64, let img = NSImage(data: d) {
                    finish(img)
                } else {
                    // Streaming tracks sometimes expose no artwork: ask the iTunes catalog.
                    Self.searchArtwork(state.track, completion: finish)
                }
            }
        }
    }

    // MARK: - Private

    private func query(_ player: PlayerApp) -> PlaybackState? {
        let id = player.rawValue
        let src: String
        switch player {
        case .music:
            src = """
            if application id "\(id)" is running then
                tell application id "\(id)"
                    set pState to player state as string
                    if pState is "stopped" then return "stopped"
                    try
                        set trk to current track
                    on error
                        return "stopped"
                    end try
                    set sepChar to character id 30
                    set trackPID to ""
                    try
                        set trackPID to persistent ID of trk
                    end try
                    return pState & sepChar & trackPID & sepChar & (name of trk) & sepChar & (artist of trk) & sepChar & (album of trk) & sepChar & ((duration of trk) as string) & sepChar & ((player position) as string) & sepChar & ""
                end tell
            end if
            return "stopped"
            """
        case .spotify:
            src = """
            if application id "\(id)" is running then
                tell application id "\(id)"
                    set pState to player state as string
                    if pState is "stopped" then return "stopped"
                    set trk to current track
                    set sepChar to character id 30
                    return pState & sepChar & (id of trk) & sepChar & (name of trk) & sepChar & (artist of trk) & sepChar & (album of trk) & sepChar & (((duration of trk) / 1000) as string) & sepChar & ((player position) as string) & sepChar & (artwork url of trk)
                end tell
            end if
            return "stopped"
            """
        }
        guard let out = run(src, cacheKey: "q-\(id)")?.stringValue else { return nil }
        let sampled = CACurrentMediaTime()
        let f = out.components(separatedBy: Self.sep)
        guard f.count >= 8 else { return nil }
        let num: (String) -> Double = { Double($0.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        let track = Track(
            id: "\(id)|\(f[1])|\(f[2])|\(f[3])",
            playerID: f[1],
            title: f[2], artist: f[3], album: f[4],
            duration: num(f[5]),
            artworkURL: f[7].isEmpty ? nil : f[7]
        )
        return PlaybackState(player: player, track: track, isPlaying: f[0] == "playing",
                             position: num(f[6]), sampledAt: sampled)
    }

    private func run(_ source: String, cacheKey: String) -> NSAppleEventDescriptor? {
        let script: NSAppleScript
        if let s = scripts[cacheKey] { script = s } else {
            guard let s = NSAppleScript(source: source) else { return nil }
            scripts[cacheKey] = s
            script = s
        }
        var err: NSDictionary?
        let result = script.executeAndReturnError(&err)
        if let err { NSLog("TouchBarLyrics AppleScript error (\(cacheKey)): \(err)"); return nil }
        return result
    }

    private static func searchArtwork(_ t: Track, completion: @escaping (NSImage?) -> Void) {
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [.init(name: "term", value: "\(t.artist) \(t.album.isEmpty ? t.title : t.album)"),
                        .init(name: "entity", value: t.album.isEmpty ? "song" : "album"),
                        .init(name: "limit", value: "1")]
        URLSession.shared.dataTask(with: c.url!) { data, _, _ in
            guard let data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let first = (obj["results"] as? [[String: Any]])?.first,
                  let small = first["artworkUrl100"] as? String,
                  let url = URL(string: small.replacingOccurrences(of: "100x100", with: "300x300"))
            else { return completion(nil) }
            URLSession.shared.dataTask(with: url) { d, _, _ in
                completion(d.flatMap(NSImage.init(data:)))
            }.resume()
        }.resume()
    }
}
