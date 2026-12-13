import AppKit
import ServiceManagement
import SwiftUI

struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    var format: String = "%.0f"
    var suffix: String = ""

    var body: some View {
        HStack {
            Text(title).frame(width: 170, alignment: .leading)
            if let step { Slider(value: $value, in: range, step: step) } else { Slider(value: $value, in: range) }
            Text(String(format: format, value) + suffix).monospacedDigit().frame(width: 70, alignment: .trailing)
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var store: SettingsStore
    @ObservedObject var web: SpotifyWebSource

    static let families = NSFontManager.shared.availableFontFamilies.sorted()

    var body: some View {
        VStack(spacing: 0) {
            statusBar
            TabView {
                textTab.tabItem { Label("Text", systemImage: "textformat") }
                glowTab.tabItem { Label("Glow", systemImage: "sparkles") }
                layoutTab.tabItem { Label("Layout", systemImage: "rectangle.3.group") }
                motionTab.tabItem { Label("Motion & Timing", systemImage: "timer") }
                flashTab.tabItem { Label("Bass Flash", systemImage: "bolt.fill") }
                spotifyTab.tabItem { Label("Spotify", systemImage: "music.note") }
                presetsTab.tabItem { Label("Presets", systemImage: "paintpalette") }
            }
            .padding(12)
        }
        .frame(minWidth: 640, minHeight: 640)
    }

    private var statusBar: some View {
        HStack(spacing: 10) {
            Image(systemName: model.isPlaying ? "play.circle.fill" : "pause.circle")
                .font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.track.map { "\($0.title) — \($0.artist)" } ?? model.sourceStatus).font(.headline).lineLimit(1)
                Text(model.track == nil ? "Preview mode: the overlay shows sample lines while this window is open" : model.lyricsStatus)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Toggle("Lyrics", isOn: $store.s.lyricsVisible).toggleStyle(.switch)
            Toggle("Flash", isOn: $store.s.flashEnabled).toggleStyle(.switch)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: tabs

    private var textTab: some View {
        Form {
            Section("Font") {
                Picker("Font", selection: $store.s.fontName) {
                    Text("System (SF Pro)").tag("System")
                    Divider()
                    ForEach(Self.families, id: \.self) { Text($0).tag($0) }
                }
                if store.s.fontName == "System" {
                    Picker("Style", selection: $store.s.fontDesign) {
                        ForEach(FontDesignOption.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented)
                }
                Picker("Weight", selection: $store.s.fontWeight) {
                    ForEach(0..<OverlaySettings.weightNames.count, id: \.self) { Text(OverlaySettings.weightNames[$0]).tag($0) }
                }
                SliderRow(title: "Size", value: $store.s.fontSize, range: 14...140, suffix: " pt")
                SliderRow(title: "Letter spacing", value: $store.s.letterSpacing, range: -3...12, format: "%.1f")
                Toggle("Italic", isOn: $store.s.italic)
                Toggle("ALL CAPS", isOn: $store.s.uppercase)
            }
            Section("Color") {
                ColorPicker("Text color", selection: $store.s.textColor.colorBinding, supportsOpacity: true)
                Toggle("Karaoke fill (line lights up as it's sung)", isOn: $store.s.karaokeFill)
                if store.s.karaokeFill {
                    SliderRow(title: "Unsung part brightness", value: $store.s.karaokeDimOpacity, range: 0...1, format: "%.2f")
                }
            }
        }.formStyle(.grouped)
    }

    private var glowTab: some View {
        Form {
            Section("Glow") {
                Toggle("Glow", isOn: $store.s.glowEnabled)
                ColorPicker("Glow color", selection: $store.s.glowColor.colorBinding, supportsOpacity: false)
                SliderRow(title: "Glow size", value: $store.s.glowRadius, range: 0...80)
                SliderRow(title: "Glow strength", value: $store.s.glowStrength, range: 0...1, format: "%.2f")
                Stepper("Glow layers: \(store.s.glowLayers)", value: $store.s.glowLayers, in: 1...4)
                Toggle("Glow pulses with the bass", isOn: $store.s.pulseGlowWithBass)
            }
        }.formStyle(.grouped)
    }

    private var layoutTab: some View {
        Form {
            Section("Position") {
                Picker("Where on screen", selection: $store.s.vPosition) {
                    ForEach(VPosition.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented)
                Picker("Alignment", selection: $store.s.alignment) {
                    ForEach(TextAlign.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented)
                SliderRow(title: "Distance from edge", value: $store.s.verticalOffset, range: -300...700, suffix: " px")
                SliderRow(title: "Horizontal shift", value: $store.s.horizontalOffset, range: -900...900, suffix: " px")
                SliderRow(title: "Max width", value: $store.s.maxWidthFraction, range: 0.25...1, format: "%.2f")
                Picker("Display", selection: $store.s.screenIndex) {
                    ForEach(Array(NSScreen.screens.enumerated()), id: \.offset) { i, sc in Text(sc.localizedName).tag(i) }
                }
            }
            Section("Lines") {
                Toggle("Show previous line", isOn: $store.s.showPrevLine)
                Toggle("Show next line", isOn: $store.s.showNextLine)
                SliderRow(title: "Other lines opacity", value: $store.s.contextLineOpacity, range: 0...1, format: "%.2f")
                SliderRow(title: "Other lines size", value: $store.s.contextLineScale, range: 0.3...1, format: "%.2f")
                SliderRow(title: "Line spacing", value: $store.s.lineSpacing, range: 0...60)
                Toggle("Show song title and artist", isOn: $store.s.showTrackInfo)
            }
            Section("Background") {
                Toggle("Dark panel behind lyrics", isOn: $store.s.backgroundPanel)
                if store.s.backgroundPanel {
                    SliderRow(title: "Panel darkness", value: $store.s.backgroundOpacity, range: 0...1, format: "%.2f")
                    SliderRow(title: "Panel roundness", value: $store.s.backgroundCornerRadius, range: 0...60)
                }
                SliderRow(title: "Overall opacity", value: $store.s.overlayOpacity, range: 0.1...1, format: "%.2f")
            }
        }.formStyle(.grouped)
    }

    private var motionTab: some View {
        Form {
            Section("Line change animation") {
                Picker("Animation", selection: $store.s[dynamicMember: \OverlaySettings.animation]) {
                    ForEach(LineAnimation.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented)
                SliderRow(title: "Duration", value: $store.s.animationDuration, range: 0.05...1.5, format: "%.2f", suffix: " s")
            }
            Section("Timing") {
                SliderRow(title: "Lyrics offset", value: $store.s.lyricsOffsetMs, range: -3000...3000, step: 50, suffix: " ms")
                Text("Positive = lyrics appear earlier. You can also nudge it from the menu bar icon.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Hide lyrics when paused", isOn: $store.s.hideWhenPaused)
                Toggle("Show ♪ during instrumental parts", isOn: $store.s.showMusicNotes)
                Toggle("Show unsynced lyrics when synced aren't available", isOn: $store.s.showPlainLyricsFallback)
            }
        }.formStyle(.grouped)
    }

    private var flashTab: some View {
        Form {
            Section("Flash") {
                Toggle("Flash on bass hits", isOn: $store.s.flashEnabled)
                Picker("Shape", selection: $store.s.flashShape) {
                    ForEach(FlashShape.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented)
                if store.s.flashShape == .corners {
                    HStack {
                        Toggle("Top left", isOn: $store.s.flashTL)
                        Toggle("Top right", isOn: $store.s.flashTR)
                        Toggle("Bottom left", isOn: $store.s.flashBL)
                        Toggle("Bottom right", isOn: $store.s.flashBR)
                    }
                }
                ColorPicker("Flash color", selection: $store.s.flashColor.colorBinding, supportsOpacity: false)
                SliderRow(title: "Brightness", value: $store.s.flashIntensity, range: 0...1, format: "%.2f")
                SliderRow(title: "Size", value: $store.s.flashSize, range: 0.05...1, format: "%.2f")
                SliderRow(title: "Fade time", value: $store.s.flashDecay, range: 0.05...1.2, format: "%.2f", suffix: " s")
                Button("Test flash") { model.testFlash() }
            }
            Section("Bass detection") {
                SliderRow(title: "Trigger threshold", value: $store.s.bassThreshold, range: 1.1...4, format: "%.2f")
                Text("Lower = flashes more often. Higher = only big drops.").font(.caption).foregroundStyle(.secondary)
                SliderRow(title: "Bass cutoff", value: $store.s.bassCutoffHz, range: 50...300, suffix: " Hz")
                SliderRow(title: "Min time between flashes", value: $store.s.flashCooldown, range: 0.05...1, format: "%.2f", suffix: " s")
                Toggle("Listen to Spotify only (not other apps)", isOn: $store.s.bassSpotifyOnly)
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: false)) { _ in
                    HStack {
                        Text("Live bass").frame(width: 170, alignment: .leading)
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.secondary.opacity(0.2))
                                Capsule().fill(Color.accentColor).frame(width: g.size.width * model.beat.level)
                            }
                        }.frame(height: 8)
                    }
                }
                HStack {
                    Text(model.bassStatus).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Restart detection") { model.restartBass() }
                    Button("Open permission settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                    }
                }
            }
        }.formStyle(.grouped)
    }

    private var spotifyTab: some View {
        Form {
            Section("Connection") {
                Picker("Get the song from", selection: $store.s.source) {
                    Text("Spotify app on this Mac (recommended)").tag(LyricsSource.desktopApp)
                    Text("Spotify account (Web API)").tag(LyricsSource.webAPI)
                }
                Text(model.sourceStatus).font(.caption).foregroundStyle(.secondary)
                if store.s.source == .desktopApp {
                    Text("Works with free and Premium. The first time, macOS asks to let Lyrics Overlay control Spotify: click OK.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if store.s.source == .webAPI {
                Section("Spotify account login") {
                    Text("1. Open the Spotify Developer Dashboard and create an app.\n2. Add this Redirect URI and tick “Web API”:")
                        .font(.callout)
                    HStack {
                        Text(SpotifyWebSource.redirectURI).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(SpotifyWebSource.redirectURI, forType: .string)
                        }
                    }
                    Text("3. Paste the app's Client ID below and log in. Spotify only allows developer apps for Premium accounts.")
                        .font(.callout)
                    Link("Open Spotify Developer Dashboard", destination: URL(string: "https://developer.spotify.com/dashboard")!)
                    TextField("Client ID", text: $store.s.spotifyClientID)
                    HStack {
                        Button(web.loggedIn ? "Log in again" : "Log in with Spotify") { web.login() }
                        if web.loggedIn { Button("Log out") { web.logout() } }
                        Spacer()
                        Text(web.status).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section("Lyrics") {
                Text("Lyrics come from LRCLIB, a free open lyrics library. \(model.lyricsStatus)")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Reload lyrics for this song") { model.reloadLyrics() }
            }
        }.formStyle(.grouped)
    }

    private var presetsTab: some View {
        Form {
            Section("Presets") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150))], spacing: 10) {
                    ForEach(Preset.all) { p in
                        Button(p.name) { store.apply(p) }.frame(maxWidth: .infinity)
                    }
                }
            }
            Section("Your styles") {
                HStack {
                    Button("Export style…") { store.exportToFile() }
                    Button("Import style…") { store.importFromFile() }
                    Spacer()
                    Button("Reset to defaults", role: .destructive) { store.reset() }
                }
            }
            Section("App") {
                Toggle("Open at login", isOn: Binding(
                    get: { SMAppService.mainApp.status == .enabled },
                    set: { on in try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() }
                ))
            }
        }.formStyle(.grouped)
    }
}
