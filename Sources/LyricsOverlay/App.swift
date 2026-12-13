import AppKit
import Combine
import SwiftUI

@main
struct LyricsOverlayMain {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    let store = SettingsStore()
    lazy var model = AppModel(store: store)
    private var overlay: OverlayWindowController?
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let o = OverlayWindowController(root: OverlayRootView(model: model, store: store))
        o.place(on: store.s.screenIndex)
        o.show()
        overlay = o

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "music.quarternote.3", accessibilityDescription: "Lyrics Overlay")
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        statusItem = item

        store.$s.map(\.screenIndex).removeDuplicates().sink { [weak self] i in self?.overlay?.place(on: i) }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in
                guard let self else { return }
                self.overlay?.place(on: self.store.s.screenIndex)
                self.overlay?.show()
            }.store(in: &cancellables)

        model.start()
        if store.isFirstLaunch { openSettings() }
    }

    // MARK: menu bar

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let s = store.s
        func info(_ t: String) { let i = menu.addItem(withTitle: t, action: nil, keyEquivalent: ""); i.isEnabled = false }
        func add(_ t: String, _ sel: Selector, key: String = "", on: Bool? = nil) {
            let i = menu.addItem(withTitle: t, action: sel, keyEquivalent: key)
            i.target = self
            if let on { i.state = on ? .on : .off }
        }
        info(model.track.map { "♪ \($0.title) — \($0.artist)" } ?? model.sourceStatus)
        info(model.lyricsStatus)
        menu.addItem(.separator())
        add("Show Lyrics", #selector(toggleLyrics), on: s.lyricsVisible)
        add("Bass Flashes", #selector(toggleFlash), on: s.flashEnabled)
        add("Test Flash", #selector(testFlash))
        menu.addItem(.separator())
        add("Lyrics Earlier (+0.25 s)", #selector(earlier))
        add("Lyrics Later (−0.25 s)", #selector(later))
        add("Reset Timing (now \(Int(s.lyricsOffsetMs)) ms)", #selector(resetTiming))
        add("Reload Lyrics", #selector(reloadLyrics))
        menu.addItem(.separator())
        add("Settings…", #selector(openSettings), key: ",")
        add("Quit Lyrics Overlay", #selector(quit), key: "q")
    }

    @objc private func toggleLyrics() { store.s.lyricsVisible.toggle() }
    @objc private func toggleFlash() { store.s.flashEnabled.toggle() }
    @objc private func testFlash() { model.testFlash() }
    @objc private func earlier() { store.s.lyricsOffsetMs += 250 }
    @objc private func later() { store.s.lyricsOffsetMs -= 250 }
    @objc private func resetTiming() { store.s.lyricsOffsetMs = 0 }
    @objc private func reloadLyrics() { model.reloadLyrics() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc func openSettings() {
        if settingsWindow == nil {
            let view = SettingsView(model: model, store: store, web: model.web)
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 720),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "Lyrics Overlay"
            w.contentViewController = NSHostingController(rootView: view)
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            settingsWindow = w
        }
        model.settingsOpen = true
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === settingsWindow { model.settingsOpen = false }
    }
}
