import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct RGBA: Codable, Equatable {
    var r: Double, g: Double, b: Double, a: Double
    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
    init(color: Color) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .white
        r = Double(ns.redComponent); g = Double(ns.greenComponent); b = Double(ns.blueComponent); a = Double(ns.alphaComponent)
    }
    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
}

extension Binding where Value == RGBA {
    var colorBinding: Binding<Color> {
        Binding<Color>(get: { self.wrappedValue.color }, set: { self.wrappedValue = RGBA(color: $0) })
    }
}

enum TextAlign: String, Codable, CaseIterable {
    case leading, center, trailing
    var title: String { ["leading": "Left", "center": "Center", "trailing": "Right"][rawValue]! }
    var textAlignment: TextAlignment { self == .leading ? .leading : self == .trailing ? .trailing : .center }
    var horizontal: HorizontalAlignment { self == .leading ? .leading : self == .trailing ? .trailing : .center }
}

enum VPosition: String, Codable, CaseIterable {
    case top, center, bottom
    var title: String { rawValue.capitalized }
    var vertical: VerticalAlignment { self == .top ? .top : self == .bottom ? .bottom : .center }
}

enum LineAnimation: String, Codable, CaseIterable {
    case fade, slideUp, scale, blur, instant
    var title: String { ["fade": "Fade", "slideUp": "Slide up", "scale": "Zoom", "blur": "Blur", "instant": "None"][rawValue]! }
    var transition: AnyTransition {
        switch self {
        case .fade: return .opacity
        case .slideUp: return .asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                          removal: .move(edge: .top).combined(with: .opacity))
        case .scale: return .scale(scale: 0.7).combined(with: .opacity)
        case .blur: return .modifier(active: BlurFade(amount: 1), identity: BlurFade(amount: 0))
        case .instant: return .identity
        }
    }
}

struct BlurFade: ViewModifier {
    let amount: Double
    func body(content: Content) -> some View { content.blur(radius: 14 * amount).opacity(1 - amount) }
}

enum FontDesignOption: String, Codable, CaseIterable {
    case standard, rounded, serif, monospaced
    var title: String { rawValue.capitalized }
    var design: Font.Design {
        switch self { case .standard: return .default; case .rounded: return .rounded; case .serif: return .serif; case .monospaced: return .monospaced }
    }
}

enum LyricsSource: String, Codable, CaseIterable { case desktopApp, webAPI }

enum FlashShape: String, Codable, CaseIterable {
    case corners, edges, fullScreen
    var title: String { ["corners": "Corners", "edges": "Screen edges", "fullScreen": "Whole screen"][rawValue]! }
}

struct OverlaySettings: Codable, Equatable {
    // Text
    var lyricsVisible = true
    var fontName = "System"
    var fontDesign: FontDesignOption = .standard
    var fontSize: Double = 44
    var fontWeight: Int = 6
    var italic = false
    var uppercase = false
    var letterSpacing: Double = 0.5
    var textColor = RGBA(1, 1, 1)
    var karaokeFill = true
    var karaokeDimOpacity: Double = 0.45
    // Glow
    var glowEnabled = true
    var glowColor = RGBA(1, 1, 1)
    var glowRadius: Double = 18
    var glowStrength: Double = 0.85
    var glowLayers: Int = 3
    var pulseGlowWithBass = true
    // Layout
    var vPosition: VPosition = .top
    var verticalOffset: Double = 60
    var horizontalOffset: Double = 0
    var alignment: TextAlign = .center
    var maxWidthFraction: Double = 0.8
    var showPrevLine = false
    var showNextLine = true
    var contextLineOpacity: Double = 0.35
    var contextLineScale: Double = 0.6
    var lineSpacing: Double = 10
    var showTrackInfo = false
    var backgroundPanel = false
    var backgroundOpacity: Double = 0.25
    var backgroundCornerRadius: Double = 18
    var overlayOpacity: Double = 1
    var screenIndex: Int = 0
    // Animation & timing
    var animation: LineAnimation = .fade
    var animationDuration: Double = 0.35
    var lyricsOffsetMs: Double = 0
    var hideWhenPaused = true
    var showMusicNotes = true
    var showPlainLyricsFallback = true
    // Bass flash
    var flashEnabled = true
    var flashShape: FlashShape = .corners
    var flashTL = true, flashTR = true, flashBL = true, flashBR = true
    var flashColor = RGBA(1, 1, 1)
    var flashIntensity: Double = 0.8
    var flashSize: Double = 0.35
    var flashDecay: Double = 0.25
    var bassThreshold: Double = 1.5
    var bassCutoffHz: Double = 150
    var flashCooldown: Double = 0.15
    var bassSpotifyOnly = true
    // Spotify
    var source: LyricsSource = .desktopApp
    var spotifyClientID = ""

    static let weights: [Font.Weight] = [.ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black]
    static let weightNames = ["Ultra Light", "Thin", "Light", "Regular", "Medium", "Semibold", "Bold", "Heavy", "Black"]

    func font(size: Double) -> Font {
        let w = Self.weights[max(0, min(Self.weights.count - 1, fontWeight))]
        var f: Font = fontName == "System"
            ? .system(size: size, weight: w, design: fontDesign.design)
            : .custom(fontName, size: size).weight(w)
        if italic { f = f.italic() }
        return f
    }
}

struct Preset: Identifiable {
    let name: String
    let apply: (inout OverlaySettings) -> Void
    var id: String { name }

    static let all: [Preset] = [
        Preset(name: "White Glow (default)") { _ in },
        Preset(name: "Neon Pink") { s in
            s.glowColor = RGBA(1, 0.2, 0.7); s.glowRadius = 28; s.glowStrength = 1; s.glowLayers = 4
            s.flashColor = RGBA(1, 0.3, 0.8); s.fontDesign = .rounded; s.fontWeight = 7
        },
        Preset(name: "Ice Blue") { s in
            s.glowColor = RGBA(0.45, 0.8, 1); s.glowRadius = 24; s.flashColor = RGBA(0.6, 0.85, 1)
            s.animation = .slideUp
        },
        Preset(name: "Minimal") { s in
            s.fontSize = 30; s.fontWeight = 4; s.glowRadius = 6; s.glowStrength = 0.4; s.glowLayers = 2
            s.showNextLine = false; s.karaokeFill = false; s.flashEnabled = false; s.pulseGlowWithBass = false
        },
        Preset(name: "Karaoke (bottom)") { s in
            s.vPosition = .bottom; s.verticalOffset = 90; s.showPrevLine = true; s.showNextLine = true
            s.backgroundPanel = true; s.backgroundOpacity = 0.35; s.karaokeFill = true; s.animation = .slideUp
        },
        Preset(name: "Rave") { s in
            s.fontSize = 58; s.fontWeight = 8; s.uppercase = true; s.letterSpacing = 3
            s.glowRadius = 40; s.glowStrength = 1; s.glowLayers = 4; s.animation = .scale
            s.flashIntensity = 1; s.flashSize = 0.5; s.bassThreshold = 1.3; s.flashDecay = 0.18
        },
        Preset(name: "Cinematic") { s in
            s.fontDesign = .serif; s.italic = true; s.fontWeight = 2; s.fontSize = 40; s.letterSpacing = 2
            s.glowColor = RGBA(1, 0.85, 0.55); s.glowRadius = 22; s.animation = .blur; s.animationDuration = 0.6
            s.vPosition = .bottom; s.verticalOffset = 110; s.flashColor = RGBA(1, 0.9, 0.7); s.flashIntensity = 0.5
        },
    ]
}

final class SettingsStore: ObservableObject {
    private static let key = "overlaySettings.v1"
    @Published var s: OverlaySettings { didSet { save() } }
    let isFirstLaunch: Bool

    init() {
        s = Self.load()
        isFirstLaunch = !UserDefaults.standard.bool(forKey: "hasLaunched")
        UserDefaults.standard.set(true, forKey: "hasLaunched")
    }

    private func save() {
        if let d = try? JSONEncoder().encode(s) { UserDefaults.standard.set(d, forKey: Self.key) }
    }

    /// Merges saved values over the defaults so new settings never break old saves.
    private static func decodeMerged(_ data: Data) -> OverlaySettings? {
        guard let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let defData = try? JSONEncoder().encode(OverlaySettings()),
              var merged = try? JSONSerialization.jsonObject(with: defData) as? [String: Any] else { return nil }
        for (k, v) in saved where merged[k] != nil { merged[k] = v }
        guard let out = try? JSONSerialization.data(withJSONObject: merged) else { return nil }
        return try? JSONDecoder().decode(OverlaySettings.self, from: out)
    }

    private static func load() -> OverlaySettings {
        guard let d = UserDefaults.standard.data(forKey: key) else { return OverlaySettings() }
        return decodeMerged(d) ?? OverlaySettings()
    }

    private func keepingPersonal(_ n: inout OverlaySettings) {
        n.source = s.source; n.spotifyClientID = s.spotifyClientID
        n.screenIndex = s.screenIndex; n.lyricsOffsetMs = s.lyricsOffsetMs
    }

    func apply(_ p: Preset) {
        var n = OverlaySettings(); p.apply(&n); keepingPersonal(&n); s = n
    }

    func reset() { var n = OverlaySettings(); keepingPersonal(&n); s = n }

    func exportToFile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "LyricsOverlay-style.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        var copy = s; copy.spotifyClientID = ""
        try? enc.encode(copy).write(to: url)
    }

    func importFromFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url, let d = try? Data(contentsOf: url),
              var n = Self.decodeMerged(d) else { return }
        keepingPersonal(&n); s = n
    }
}
