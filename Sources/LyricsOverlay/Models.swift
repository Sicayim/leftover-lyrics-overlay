import Foundation

struct TrackInfo: Equatable {
    var id: String
    var title: String
    var artist: String
    var album: String
    var durationMs: Double
}

struct PlaybackSnapshot {
    var track: TrackInfo?
    var isPlaying: Bool
    var position: Double   // seconds
    var status: String
}

struct LyricLine: Equatable {
    var time: Double
    var text: String
}

struct Lyrics: Equatable {
    var lines: [LyricLine]
    var synced: Bool
    var instrumental: Bool = false
}
