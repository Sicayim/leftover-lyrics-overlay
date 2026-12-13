import AppKit

/// Reads the current track straight from the Spotify app on this Mac (works with free and Premium).
final class SpotifyDesktopSource: @unchecked Sendable {
    static let bundleID = "com.spotify.client"
    private let queue = DispatchQueue(label: "lyricsoverlay.applescript")
    private var script: NSAppleScript?

    private static let source = """
    tell application id "com.spotify.client"
        set pState to player state as string
        if pState is "stopped" then return "stopped"
        set trk to current track
        set delim to "|~|"
        return pState & delim & (id of trk) & delim & (name of trk) & delim & (artist of trk) & delim & (album of trk) & delim & ((duration of trk) as string) & delim & ((player position) as string)
    end tell
    """

    static var isRunning: Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleID }
    }

    func poll() async -> PlaybackSnapshot {
        guard Self.isRunning else {
            return PlaybackSnapshot(track: nil, isPlaying: false, position: 0, status: "Spotify app is not running")
        }
        return await withCheckedContinuation { cont in
            queue.async { cont.resume(returning: self.run()) }
        }
    }

    private func run() -> PlaybackSnapshot {
        if script == nil {
            let s = NSAppleScript(source: Self.source)
            var e: NSDictionary?
            s?.compileAndReturnError(&e)
            script = s
        }
        var err: NSDictionary?
        guard let out = script?.executeAndReturnError(&err).stringValue else {
            let code = (err?[NSAppleScript.errorNumber] as? Int) ?? 0
            let msg = code == -1743
                ? "Allow Lyrics Overlay to control Spotify: System Settings › Privacy & Security › Automation"
                : "Couldn't read Spotify (\((err?[NSAppleScript.errorMessage] as? String) ?? "error \(code)"))"
            return PlaybackSnapshot(track: nil, isPlaying: false, position: 0, status: msg)
        }
        if out == "stopped" {
            return PlaybackSnapshot(track: nil, isPlaying: false, position: 0, status: "Spotify is stopped")
        }
        let p = out.components(separatedBy: "|~|")
        guard p.count >= 7 else {
            return PlaybackSnapshot(track: nil, isPlaying: false, position: 0, status: "Unexpected reply from Spotify")
        }
        func num(_ s: String) -> Double {
            Double(s.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) ?? 0
        }
        let track = TrackInfo(id: p[1], title: p[2], artist: p[3], album: p[4], durationMs: num(p[5]))
        return PlaybackSnapshot(track: track, isPlaying: p[0] == "playing", position: num(p[6]),
                                status: "Connected to the Spotify app")
    }
}
