import AVFoundation
import CoreMedia
import Foundation
import QuartzCore
import ScreenCaptureKit
import os

private let bassLog = Logger(subsystem: "com.sicayim.lyricsoverlay", category: "bass")

/// Shared between the audio thread and the renderer.
final class BeatState: @unchecked Sendable {
    private let lock = NSLock()
    private var lastBeat: CFTimeInterval = -100
    private var strength: Double = 0
    private var levelValue: Double = 0

    func trigger(_ s: Double) { lock.lock(); lastBeat = CACurrentMediaTime(); strength = s; lock.unlock() }
    func setLevel(_ l: Double) { lock.lock(); levelValue = l; lock.unlock() }
    var level: Double { lock.lock(); defer { lock.unlock() }; return levelValue }

    /// Flash brightness right now: quick attack, exponential fade.
    func flash(decay: Double) -> Double {
        lock.lock(); let t = lastBeat, s = strength; lock.unlock()
        let dt = CACurrentMediaTime() - t
        let attack = 0.025
        if dt < 0 { return 0 }
        if dt < attack { return s * dt / attack }
        let v = s * exp(-(dt - attack) / max(0.02, decay))
        return v < 0.004 ? 0 : v
    }
}

/// Captures what Spotify (or the whole Mac) is playing via ScreenCaptureKit and detects bass hits.
final class BassDetector: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let beat: BeatState
    var onStatus: ((String) -> Void)?

    private var stream: SCStream?
    private let audioQueue = DispatchQueue(label: "lyricsoverlay.audio", qos: .userInteractive)
    private let paramLock = NSLock()
    private var threshold: Double = 1.5
    private var cutoff: Double = 150
    private var cooldown: Double = 0.15

    // DSP state, only touched on audioQueue
    private var sampleRate: Double = 48000
    private var coeffKey: Double = 0
    private var b0: Float = 0, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
    private var x1: Float = 0, x2: Float = 0, y1: Float = 0, y2: Float = 0
    private var acc: Double = 0
    private var accCount = 0
    private var avg: Double = 0
    private var prevE: Double = 0
    private var lastBeat: CFTimeInterval = 0
    private var armed = true
    private var smoothLevel: Double = 0
    private var beatCount = 0
    private var lastSummary: CFTimeInterval = 0

    init(beat: BeatState) { self.beat = beat }

    func setParams(threshold: Double, cutoff: Double, cooldown: Double) {
        paramLock.lock(); self.threshold = threshold; self.cutoff = cutoff; self.cooldown = cooldown; paramLock.unlock()
    }

    private func report(_ s: String) { DispatchQueue.main.async { self.onStatus?(s) } }

    func start(spotifyOnly: Bool) async {
        await stop()
        // Don't gate on CGPreflightScreenCaptureAccess(): it only reports *screen* recording and can say
        // "no" when audio capture is actually allowed. Just try, and ask for permission if capture fails.
        bassLog.notice("preflight screen access: \(CGPreflightScreenCaptureAccess())")
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let display = content.displays.first else { report("No display found"); return }
            let filter: SCContentFilter
            var label = "all Mac audio"
            if spotifyOnly, let app = content.applications.first(where: { $0.bundleIdentifier == SpotifyDesktopSource.bundleID }) {
                filter = SCContentFilter(display: display, including: [app], exceptingWindows: [])
                label = "Spotify's audio"
            } else {
                filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
            }
            let cfg = SCStreamConfiguration()
            cfg.capturesAudio = true
            cfg.excludesCurrentProcessAudio = true
            cfg.sampleRate = 48000
            cfg.channelCount = 2
            cfg.width = 16
            cfg.height = 16
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: 2)
            cfg.showsCursor = false
            let s = SCStream(filter: filter, configuration: cfg, delegate: self)
            try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: audioQueue)
            try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
            try await s.startCapture()
            stream = s
            bassLog.notice("capturing \(label, privacy: .public)")
            report("Listening to \(label)")
        } catch {
            bassLog.error("capture failed: \(String(describing: error), privacy: .public)")
            if !CGPreflightScreenCaptureAccess() {
                CGRequestScreenCaptureAccess()
                report("Needs permission: turn on Lyrics Overlay in System Settings › Privacy & Security › Screen & System Audio Recording, then quit and reopen the app.")
                return
            }
            report("Bass detection failed: \(error.localizedDescription)")
        }
    }

    func stop() async {
        if let s = stream { try? await s.stopCapture() }
        stream = nil
        beat.setLevel(0)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        report("Bass detection stopped: \(error.localizedDescription)")
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid else { return }
        if let fd = sampleBuffer.formatDescription,
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd)?.pointee, asbd.mSampleRate > 0 {
            sampleRate = asbd.mSampleRate
        }
        try? sampleBuffer.withAudioBufferList { abl, _ in
            guard let buf = abl.first, let data = buf.mData else { return }
            let n = Int(buf.mDataByteSize) / MemoryLayout<Float>.size
            process(data.assumingMemoryBound(to: Float.self), n)
        }
    }

    private func computeCoeffs(_ fc: Double) {
        // RBJ biquad low-pass, Q = 0.707
        let w0 = 2 * Double.pi * fc / sampleRate
        let alpha = sin(w0) / (2 * 0.707)
        let c = cos(w0)
        let a0 = 1 + alpha
        b0 = Float((1 - c) / 2 / a0); b1 = Float((1 - c) / a0); b2 = b0
        a1 = Float(-2 * c / a0); a2 = Float((1 - alpha) / a0)
    }

    private func process(_ p: UnsafeMutablePointer<Float>, _ n: Int) {
        paramLock.lock(); let th = threshold, fc = cutoff, cd = cooldown; paramLock.unlock()
        let key = fc * 1_000_000 + sampleRate
        if key != coeffKey { computeCoeffs(fc); coeffKey = key }
        let chunk = max(256, Int(sampleRate * 0.02)) // ~20 ms windows
        for i in 0..<n {
            let x = p[i]
            let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x; y2 = y1; y1 = y.isFinite ? y : 0
            acc += Double(y * y)
            accCount += 1
            if accCount >= chunk {
                analyze(acc / Double(accCount), th, cd)
                acc = 0; accCount = 0
            }
        }
    }

    private func analyze(_ e: Double, _ th: Double, _ cd: Double) {
        let now = CACurrentMediaTime()
        if avg <= 0 { avg = max(e, 1e-9) }
        let ratio = e / max(avg, 1e-9)
        let audible = e > 1e-6
        if audible, armed, ratio > th, e > prevE, now - lastBeat > cd {
            lastBeat = now
            armed = false
            beat.trigger(min(1.0, 0.45 + (ratio - th) / (th * 1.5)))
            beatCount += 1
        }
        if ratio < th * 0.85 { armed = true }
        avg += (e - avg) * 0.015 // ~1.3 s running average
        let lvl = audible ? min(1, ratio / (th * 1.6)) : 0
        smoothLevel = max(lvl, smoothLevel * 0.85)
        beat.setLevel(smoothLevel)
        prevE = e
        if now - lastSummary >= 1 {
            lastSummary = now
            bassLog.info("energy=\(e) avg=\(self.avg) ratio=\(ratio) beats=\(self.beatCount)")
        }
    }
}
