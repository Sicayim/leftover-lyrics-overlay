import AppKit
import Combine
import QuartzCore
import os

let appLog = Logger(subsystem: "com.sicayim.lyricsoverlay", category: "app")

@MainActor
final class AppModel: ObservableObject {
    @Published var track: TrackInfo?
    @Published var isPlaying = false
    @Published var lyrics: Lyrics?
    @Published var lyricsStatus = "Waiting for Spotify…"
    @Published var sourceStatus = "Starting…"
    @Published var bassStatus = "Off"
    @Published var settingsOpen = false

    let store: SettingsStore
    let beat: BeatState
    let bass: BassDetector
    let web = SpotifyWebSource()
    private let desktop = SpotifyDesktopSource()
    private let lyricsService = LyricsService()
    private var anchorPos: Double = 0
    private var anchorTime: CFTimeInterval = CACurrentMediaTime()
    private var pollTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    struct Frame {
        var prev: String? = nil
        var current: String? = nil
        var next: String? = nil
        var key: Int = -1
        var progress: Double? = nil
        var header: String? = nil
    }

    init(store: SettingsStore) {
        self.store = store
        let b = BeatState()
        beat = b
        bass = BassDetector(beat: b)
        bass.onStatus = { [weak self] s in appLog.notice("bass status: \(s, privacy: .public)"); Task { @MainActor in self?.bassStatus = s } }
        web.clientID = store.s.spotifyClientID

        store.$s.sink { [weak self] s in
            guard let self else { return }
            self.web.clientID = s.spotifyClientID
            self.bass.setParams(threshold: s.bassThreshold, cutoff: s.bassCutoffHz, cooldown: s.flashCooldown)
        }.store(in: &cancellables)

        store.$s.map { [$0.flashEnabled ? 1 : 0, $0.bassSpotifyOnly ? 1 : 0] }.removeDuplicates().dropFirst()
            .sink { [weak self] v in
                guard let self else { return }
                if v[0] == 1 { self.restartBass(spotifyOnly: v[1] == 1) } else { self.stopBass() }
            }.store(in: &cancellables)

        store.$s.map(\.source).removeDuplicates().dropFirst().sink { [weak self] _ in
            self?.track = nil; self?.lyrics = nil; self?.isPlaying = false
        }.store(in: &cancellables)

        // When Spotify launches, re-target audio capture to it.
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)
            .sink { [weak self] n in
                guard let self,
                      let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.bundleIdentifier == SpotifyDesktopSource.bundleID,
                      self.store.s.flashEnabled, self.store.s.bassSpotifyOnly else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.restartBass() }
            }.store(in: &cancellables)
    }

    func start() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let useWeb = self.store.s.source == .webAPI
                let snap = useWeb ? await self.web.poll() : await self.desktop.poll()
                self.apply(snap)
                try? await Task.sleep(nanoseconds: useWeb ? 1_200_000_000 : 400_000_000)
            }
        }
        if store.s.flashEnabled { restartBass() }
    }

    func restartBass(spotifyOnly: Bool? = nil) {
        let only = spotifyOnly ?? store.s.bassSpotifyOnly
        bassStatus = "Starting…"
        let b = bass
        Task { await b.start(spotifyOnly: only) }
    }

    func stopBass() {
        let b = bass
        Task { await b.stop(); self.bassStatus = "Off" }
    }

    func testFlash() { beat.trigger(1) }

    // MARK: playback

    func rawPosition() -> Double {
        isPlaying ? anchorPos + (CACurrentMediaTime() - anchorTime) : anchorPos
    }

    private func anchor(_ p: Double) { anchorPos = p; anchorTime = CACurrentMediaTime() }

    private func apply(_ snap: PlaybackSnapshot) {
        if sourceStatus != snap.status { sourceStatus = snap.status; appLog.notice("source status: \(snap.status, privacy: .public)") }
        guard let t = snap.track else {
            if track != nil { track = nil; lyrics = nil; lyricsStatus = "Waiting for Spotify…" }
            if isPlaying { isPlaying = false }
            return
        }
        if t.id != track?.id {
            appLog.notice("new track: \(t.title, privacy: .public) - \(t.artist, privacy: .public) dur=\(t.durationMs) pos=\(snap.position)")
            track = t
            isPlaying = snap.isPlaying
            anchor(snap.position)
            loadLyrics(for: t)
            return
        }
        if snap.isPlaying != isPlaying {
            isPlaying = snap.isPlaying
            anchor(snap.position)
        } else if abs(rawPosition() - snap.position) > 0.2 {
            anchor(snap.position)
        }
    }

    func reloadLyrics() { if let t = track { loadLyrics(for: t, force: true) } }

    private func loadLyrics(for t: TrackInfo, force: Bool = false) {
        lyricsTask?.cancel()
        lyrics = nil
        if t.id.hasPrefix("spotify:ad") { lyricsStatus = "Ad playing"; return }
        lyricsStatus = "Searching lyrics…"
        let service = lyricsService
        lyricsTask = Task { [weak self] in
            let l = await service.fetch(t, force: force)
            guard let self, !Task.isCancelled, self.track?.id == t.id else { return }
            self.lyrics = l
            appLog.notice("lyrics result: \(l == nil ? "none" : "\(l!.lines.count) lines synced=\(l!.synced)", privacy: .public)")
            if let l {
                self.lyricsStatus = l.instrumental ? "Instrumental" : (l.synced ? "Synced lyrics" : "Lyrics (not synced)")
            } else {
                self.lyricsStatus = "No lyrics found"
            }
        }
    }

    // MARK: what to draw right now

    func frame() -> Frame {
        let s = store.s
        let header = s.showTrackInfo ? track.map { "\($0.title) — \($0.artist)" } : nil
        guard track != nil, let lyrics else { return settingsOpen ? demoFrame(s) : Frame() }
        if !isPlaying && s.hideWhenPaused && !settingsOpen { return Frame() }
        if lyrics.instrumental { return Frame(current: "♪ Instrumental ♪", key: -2, header: header) }
        let lines = lyrics.lines
        guard !lines.isEmpty else { return Frame() }
        let pos = rawPosition() + s.lyricsOffsetMs / 1000

        func text(_ i: Int) -> String? {
            guard i >= 0, i < lines.count else { return nil }
            let t = lines[i].text
            return t.isEmpty ? (s.showMusicNotes ? "♪" : nil) : t
        }

        if !lyrics.synced {
            guard s.showPlainLyricsFallback, let dur = track?.durationMs, dur > 0 else { return Frame() }
            let i = max(0, min(lines.count - 1, Int(pos / (dur / 1000) * Double(lines.count))))
            return Frame(prev: text(i - 1), current: text(i), next: text(i + 1), key: i, progress: nil, header: header)
        }

        var lo = 0, hi = lines.count - 1, idx = -1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if lines[mid].time <= pos { idx = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        if idx < 0 {
            return Frame(prev: nil, current: s.showMusicNotes ? "♪" : nil, next: text(0), key: -1, progress: nil, header: header)
        }
        let start = lines[idx].time
        let gap = idx + 1 < lines.count ? lines[idx + 1].time - start : 5
        let sweep = min(gap, max(1.5, Double(lines[idx].text.count) * 0.12))
        let progress = max(0, min(1, (pos - start) / max(0.1, sweep)))
        return Frame(prev: text(idx - 1), current: text(idx), next: text(idx + 1), key: idx, progress: progress, header: header)
    }

    private func demoFrame(_ s: OverlaySettings) -> Frame {
        let demo = ["Your lyrics will glow right here", "Make it yours in Settings", "Bass hits flash the corners", "Play a song on Spotify ♪"]
        let t = CACurrentMediaTime()
        let period = 3.0
        let n = Int(t / period)
        let i = n % demo.count
        let p = t.truncatingRemainder(dividingBy: period) / (period * 0.8)
        return Frame(prev: demo[(i + demo.count - 1) % demo.count], current: demo[i], next: demo[(i + 1) % demo.count],
                     key: n, progress: min(1, p), header: s.showTrackInfo ? "Song title — Artist" : nil)
    }
}
