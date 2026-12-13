import AppKit
import SwiftUI

struct OverlayRootView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var store: SettingsStore

    var body: some View {
        let s = store.s
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: false)) { _ in
            let frame = model.frame()
            let flash = s.flashEnabled ? model.beat.flash(decay: s.flashDecay) * s.flashIntensity : 0
            let level = s.flashEnabled ? model.beat.level : 0
            ZStack {
                if flash > 0 { FlashLayer(s: s, value: flash) }
                if s.lyricsVisible { LyricsBlock(frame: frame, s: s, bassLevel: level) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .opacity(s.overlayOpacity)
        .ignoresSafeArea()
    }
}

struct LyricsBlock: View {
    let frame: AppModel.Frame
    let s: OverlaySettings
    let bassLevel: Double

    var body: some View {
        GeometryReader { geo in
            let maxW = geo.size.width * s.maxWidthFraction
            let anim: Animation? = s.animation == .instant ? nil : .easeOut(duration: s.animationDuration)
            VStack(alignment: s.alignment.horizontal, spacing: s.lineSpacing) {
                if let h = frame.header {
                    LyricText(text: h, s: s, scale: 0.4, opacity: 0.75, progress: nil, glowBoost: 0)
                }
                if s.showPrevLine {
                    ZStack {
                        if let p = frame.prev {
                            LyricText(text: p, s: s, scale: s.contextLineScale, opacity: s.contextLineOpacity, progress: nil, glowBoost: 0)
                                .id("p\(frame.key)").transition(s.animation.transition)
                        }
                    }
                }
                ZStack {
                    if let c = frame.current {
                        LyricText(text: c, s: s, scale: 1, opacity: 1,
                                  progress: s.karaokeFill ? frame.progress : nil,
                                  glowBoost: s.pulseGlowWithBass ? bassLevel : 0)
                            .id("c\(frame.key)").transition(s.animation.transition)
                    }
                }
                if s.showNextLine {
                    ZStack {
                        if let n = frame.next {
                            LyricText(text: n, s: s, scale: s.contextLineScale, opacity: s.contextLineOpacity, progress: nil, glowBoost: 0)
                                .id("n\(frame.key)").transition(s.animation.transition)
                        }
                    }
                }
            }
            .frame(maxWidth: maxW)
            .padding(s.backgroundPanel ? 26 : 0)
            .background {
                if s.backgroundPanel && (frame.current != nil || frame.next != nil) {
                    RoundedRectangle(cornerRadius: s.backgroundCornerRadius, style: .continuous)
                        .fill(Color.black.opacity(s.backgroundOpacity))
                }
            }
            .animation(anim, value: frame.key)
            .padding(.horizontal, 40)
            .frame(width: geo.size.width, height: geo.size.height,
                   alignment: Alignment(horizontal: s.alignment.horizontal, vertical: s.vPosition.vertical))
            .offset(x: s.horizontalOffset,
                    y: s.vPosition == .bottom ? -s.verticalOffset : s.verticalOffset)
        }
    }
}

struct LyricText: View {
    let text: String
    let s: OverlaySettings
    let scale: Double
    let opacity: Double
    let progress: Double?
    let glowBoost: Double

    var body: some View {
        let shown = s.uppercase ? text.uppercased() : text
        let t = Text(shown).font(s.font(size: s.fontSize * scale)).tracking(s.letterSpacing * scale)
        let color = s.textColor.color
        Group {
            if let p = progress {
                t.foregroundColor(color.opacity(s.karaokeDimOpacity))
                    .overlay(
                        t.foregroundColor(color)
                            .mask(LinearGradient(stops: [.init(color: .black, location: p),
                                                         .init(color: .clear, location: min(1, p + 0.04))],
                                                 startPoint: .leading, endPoint: .trailing))
                    )
            } else {
                t.foregroundColor(color)
            }
        }
        .multilineTextAlignment(s.alignment.textAlignment)
        .fixedSize(horizontal: false, vertical: true)
        .modifier(GlowModifier(enabled: s.glowEnabled, color: s.glowColor.color,
                               radius: s.glowRadius * scale * (1 + glowBoost * 0.8),
                               strength: s.glowStrength, layers: s.glowLayers))
        .opacity(opacity)
    }
}

struct GlowModifier: ViewModifier {
    let enabled: Bool
    let color: Color
    let radius: Double
    let strength: Double
    let layers: Int

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled && radius > 0 && strength > 0 {
            content
                .compositingGroup()
                .shadow(color: color.opacity(strength), radius: radius * 0.15)
                .shadow(color: color.opacity(layers >= 2 ? strength * 0.9 : 0), radius: radius * 0.4)
                .shadow(color: color.opacity(layers >= 3 ? strength * 0.7 : 0), radius: radius * 0.8)
                .shadow(color: color.opacity(layers >= 4 ? strength * 0.5 : 0), radius: radius * 1.4)
        } else {
            content
        }
    }
}

struct FlashLayer: View {
    let s: OverlaySettings
    let value: Double
    static let points: [UnitPoint] = [.topLeading, .topTrailing, .bottomLeading, .bottomTrailing]

    var body: some View {
        GeometryReader { g in
            let c = s.flashColor.color
            let v = min(1, value)
            let r = max(g.size.width, g.size.height) * s.flashSize
            let thickness = r * 0.45
            let enabled = [s.flashTL, s.flashTR, s.flashBL, s.flashBR]
            ZStack {
                switch s.flashShape {
                case .corners:
                    ForEach(0..<4, id: \.self) { i in
                        if enabled[i] {
                            RadialGradient(stops: [.init(color: c.opacity(v), location: 0),
                                                   .init(color: c.opacity(v * 0.4), location: 0.3),
                                                   .init(color: c.opacity(0), location: 1)],
                                           center: Self.points[i], startRadius: 0, endRadius: r)
                        }
                    }
                case .edges:
                    VStack(spacing: 0) {
                        LinearGradient(colors: [c.opacity(v), c.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: thickness)
                        Spacer(minLength: 0)
                        LinearGradient(colors: [c.opacity(v), c.opacity(0)], startPoint: .bottom, endPoint: .top).frame(height: thickness)
                    }
                    HStack(spacing: 0) {
                        LinearGradient(colors: [c.opacity(v), c.opacity(0)], startPoint: .leading, endPoint: .trailing).frame(width: thickness)
                        Spacer(minLength: 0)
                        LinearGradient(colors: [c.opacity(v), c.opacity(0)], startPoint: .trailing, endPoint: .leading).frame(width: thickness)
                    }
                case .fullScreen:
                    c.opacity(v * 0.35)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Transparent, click-through window that floats over everything, on every Space.
@MainActor
final class OverlayWindowController {
    let panel: NSPanel

    init<V: View>(root: V) {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = host
    }

    func place(on index: Int) {
        let screens = NSScreen.screens
        guard let screen = index >= 0 && index < screens.count ? screens[index] : (NSScreen.main ?? screens.first) else { return }
        panel.setFrame(screen.frame, display: true)
    }

    func show() { panel.orderFrontRegardless() }
}
