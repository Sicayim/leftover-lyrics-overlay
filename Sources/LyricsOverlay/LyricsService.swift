import Foundation

/// Fetches synced lyrics from LRCLIB (free, no account needed).
actor LyricsService {
    private var cache: [String: Lyrics] = [:]
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 12
        c.httpAdditionalHeaders = ["User-Agent": "LyricsOverlay/1.0 (macOS lyrics overlay)"]
        return URLSession(configuration: c)
    }()

    func fetch(_ t: TrackInfo, force: Bool = false) async -> Lyrics? {
        let key = "\(t.artist)|\(t.title)".lowercased()
        if !force, let c = cache[key] { return c }
        var result = await getExact(t)
        if result == nil || result?.synced == false {
            if let s = await search(t), result == nil || s.synced { result = s }
        }
        if let result { cache[key] = result }
        return result
    }

    private struct Record: Decodable {
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    private func getExact(_ t: TrackInfo) async -> Lyrics? {
        var c = URLComponents(string: "https://lrclib.net/api/get")!
        c.queryItems = [
            URLQueryItem(name: "track_name", value: t.title),
            URLQueryItem(name: "artist_name", value: t.artist),
            URLQueryItem(name: "album_name", value: t.album),
            URLQueryItem(name: "duration", value: String(Int((t.durationMs / 1000).rounded()))),
        ]
        guard let url = c.url, let rec: Record = await load(url) else { return nil }
        return convert(rec)
    }

    private func search(_ t: TrackInfo) async -> Lyrics? {
        let title = Self.cleanTitle(t.title)
        let artist = t.artist.components(separatedBy: ",").first ?? t.artist
        var c = URLComponents(string: "https://lrclib.net/api/search")!
        c.queryItems = [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist)]
        if let url = c.url, let recs: [Record] = await load(url), let b = best(recs, t) { return b }
        var c2 = URLComponents(string: "https://lrclib.net/api/search")!
        c2.queryItems = [URLQueryItem(name: "q", value: "\(title) \(artist)")]
        if let url = c2.url, let recs: [Record] = await load(url) { return best(recs, t) }
        return nil
    }

    private func best(_ recs: [Record], _ t: TrackInfo) -> Lyrics? {
        let dur = t.durationMs / 1000
        var bestScore = Double.infinity
        var bestLyrics: Lyrics?
        for r in recs {
            guard let l = convert(r) else { continue }
            let dd = abs((r.duration ?? dur) - dur)
            if dd > 20 { continue }
            let score = dd + (l.synced ? 0 : 100)
            if score < bestScore { bestScore = score; bestLyrics = l }
        }
        return bestLyrics
    }

    private func convert(_ r: Record) -> Lyrics? {
        if let s = r.syncedLyrics, !s.isEmpty {
            let lines = LRCParser.parse(s)
            if !lines.isEmpty { return Lyrics(lines: lines, synced: true) }
        }
        if let p = r.plainLyrics, !p.isEmpty {
            let lines = p.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .map { LyricLine(time: 0, text: $0) }
            if !lines.isEmpty { return Lyrics(lines: lines, synced: false) }
        }
        if r.instrumental == true { return Lyrics(lines: [], synced: true, instrumental: true) }
        return nil
    }

    private func load<T: Decodable>(_ url: URL) async -> T? {
        do {
            let (data, resp) = try await session.data(from: url)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return try JSONDecoder().decode(T.self, from: data)
        } catch { return nil }
    }

    static func cleanTitle(_ s: String) -> String {
        var t = s
        for sep in [" - ", " (feat", " (with", " [", " (Remaster", " (From", " (Live"] {
            if let r = t.range(of: sep, options: .caseInsensitive) { t = String(t[..<r.lowerBound]) }
        }
        return t.trimmingCharacters(in: .whitespaces)
    }
}

enum LRCParser {
    private static let regex = try! NSRegularExpression(pattern: "\\[(\\d+):(\\d+(?:[.:]\\d+)?)\\]")

    static func parse(_ s: String) -> [LyricLine] {
        var out: [LyricLine] = []
        for raw in s.components(separatedBy: .newlines) {
            let ns = raw as NSString
            let matches = regex.matches(in: raw, range: NSRange(location: 0, length: ns.length))
            guard let last = matches.last else { continue }
            let text = ns.substring(from: last.range.location + last.range.length).trimmingCharacters(in: .whitespaces)
            for m in matches {
                let minutes = Double(ns.substring(with: m.range(at: 1))) ?? 0
                let secs = Double(ns.substring(with: m.range(at: 2)).replacingOccurrences(of: ":", with: ".")) ?? 0
                out.append(LyricLine(time: minutes * 60 + secs, text: text))
            }
        }
        return out.sorted { $0.time < $1.time }
    }
}
