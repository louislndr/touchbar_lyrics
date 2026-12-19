import Foundation

struct LyricLine {
    let time: Double
    let text: String
    /// Word-level timing (enhanced LRC): (start time, UTF-16 offset of the word in `text`).
    var words: [(time: Double, offset: Int)] = []
}

enum LyricsResult {
    case synced([LyricLine])
    case plainOnly
    case instrumental
    case notFound
}

/// Synced lyrics from LRCLIB (https://lrclib.net), cached in memory and on disk.
@MainActor
final class LyricsProvider {
    private var cache: [String: LyricsResult] = [:]
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 10
        c.httpAdditionalHeaders = ["User-Agent": "TouchBarLyrics/1.0 (macOS Touch Bar lyrics viewer)"]
        return URLSession(configuration: c)
    }()
    private let cacheDir: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TouchBarLyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    func fetch(_ t: Track) async -> LyricsResult {
        if let hit = cache[t.id] { return hit }
        let file = cacheDir.appendingPathComponent("\(Self.stableHash("\(t.artist)|\(t.title)|\(t.album)")).lrc")
        if let lrc = try? String(contentsOf: file, encoding: .utf8) {
            let r = LyricsResult.synced(Self.parse(lrc))
            cache[t.id] = r
            return r
        }

        var sawPlain = false
        var found: String?
        var instrumental = false

        // 1. Exact match (LRCLIB matches duration within ~2 s).
        var params = ["artist_name": t.artist, "track_name": t.title, "album_name": t.album]
        if t.duration > 0 { params["duration"] = String(Int(t.duration.rounded())) }
        if let obj = await json("get", params) as? [String: Any] {
            found = Self.nonEmpty(obj["syncedLyrics"])
            sawPlain = Self.nonEmpty(obj["plainLyrics"]) != nil
            instrumental = (obj["instrumental"] as? Bool) == true
        }

        // 2. Fuzzy search with a cleaned-up title / primary artist.
        if found == nil && !instrumental {
            let title = Self.cleanTitle(t.title), artist = Self.primaryArtist(t.artist)
            for q in [["track_name": title, "artist_name": artist], ["q": "\(title) \(artist)"]] {
                guard let arr = await json("search", q) as? [[String: Any]] else { continue }
                let candidates: [(lrc: String, delta: Double)] = arr.compactMap { d in
                    if Self.nonEmpty(d["plainLyrics"]) != nil { sawPlain = true }
                    guard let s = Self.nonEmpty(d["syncedLyrics"]) else { return nil }
                    let dur = (d["duration"] as? Double) ?? 0
                    return (s, t.duration > 0 ? abs(dur - t.duration) : 0)
                }
                if let best = candidates.filter({ $0.delta <= 8 }).min(by: { $0.delta < $1.delta }) {
                    found = best.lrc
                    break
                }
            }
        }

        let result: LyricsResult
        if let found {
            try? found.write(to: file, atomically: true, encoding: .utf8)
            result = .synced(Self.parse(found))
        } else if instrumental {
            result = .instrumental
        } else {
            result = sawPlain ? .plainOnly : .notFound
        }
        cache[t.id] = result
        return result
    }

    private func json(_ endpoint: String, _ params: [String: String]) async -> Any? {
        var c = URLComponents(string: "https://lrclib.net/api/\(endpoint)")!
        c.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = c.url,
              let (data, resp) = try? await session.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    // MARK: - Parsing

    private static let lineTag = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{1,2}(?:[.:]\d{1,3})?)\]"#)
    private static let wordTag = try! NSRegularExpression(pattern: #"<(\d{1,3}):(\d{1,2}(?:[.:]\d{1,3})?)>"#)

    static func parse(_ lrc: String) -> [LyricLine] {
        var out: [LyricLine] = []
        for raw in lrc.components(separatedBy: .newlines) {
            let ns = raw as NSString
            // Only consecutive tags at the start of the line count as timestamps.
            var tags: [Double] = []
            var cursor = 0
            while let m = lineTag.firstMatch(in: raw, range: NSRange(location: cursor, length: ns.length - cursor)),
                  m.range.location == cursor {
                tags.append(seconds(ns, m))
                cursor = m.range.location + m.range.length
            }
            guard !tags.isEmpty else { continue }
            let body = ns.substring(from: cursor)
            let (text, words) = parseWords(body)
            let clean = text.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "♪♫")))
            for t in tags { out.append(LyricLine(time: t, text: clean, words: clean.isEmpty ? [] : words)) }
        }
        return out.sorted { $0.time < $1.time }
    }

    /// Strips enhanced-LRC `<mm:ss.xx>` word tags, keeping where each word starts.
    private static func parseWords(_ body: String) -> (String, [(time: Double, offset: Int)]) {
        let ns = body as NSString
        let matches = wordTag.matches(in: body, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return (body, []) }
        var text = ""
        var raw: [(Double, Int)] = []
        var last = 0
        for m in matches {
            text += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            raw.append((seconds(ns, m), text.utf16.count))
            last = m.range.location + m.range.length
        }
        text += ns.substring(from: last)
        let leading = text.prefix(while: { $0 == " " }).utf16.count
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let words = raw.map { (time: $0.0, offset: min(max(0, $0.1 - leading), trimmed.utf16.count)) }
        return (trimmed, words)
    }

    private static func seconds(_ ns: NSString, _ m: NSTextCheckingResult) -> Double {
        let mm = Double(ns.substring(with: m.range(at: 1))) ?? 0
        let ss = Double(ns.substring(with: m.range(at: 2)).replacingOccurrences(of: ":", with: ".")) ?? 0
        return mm * 60 + ss
    }

    private static func nonEmpty(_ v: Any?) -> String? {
        guard let s = v as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return s
    }

    static func cleanTitle(_ s: String) -> String {
        var t = s
        for p in [#"\s*[\(\[](feat|ft|with)\.?\s[^\)\]]*[\)\]]"#,
                  #"\s*[\(\[][^\)\]]*(remaster|version|edit|mix|live|mono|stereo)[^\)\]]*[\)\]]"#,
                  #"\s+-\s+.*(remaster|version|edit|mix|live|mono|stereo).*$"#] {
            t = t.replacingOccurrences(of: p, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return t.trimmingCharacters(in: .whitespaces)
    }

    static func primaryArtist(_ s: String) -> String {
        let r = s.range(of: #"\s*(,|&| feat\.?| ft\.?| x | and )\s*"#, options: [.regularExpression, .caseInsensitive])
        return r.map { String(s[..<$0.lowerBound]) } ?? s
    }

    private static func stableHash(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 16)
    }
}
