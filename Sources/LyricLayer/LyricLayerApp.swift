import AppKit
import LyricLayerCore
import SwiftUI

@main
enum LyricLayerApp {
    @MainActor
    static func main() {
        if CommandLine.arguments.dropFirst().first == "--spotify-probe" {
            do {
                let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: SpotifyReader.bundleID)
                    ?? URL(fileURLWithPath: "/Applications/Spotify.app")
                switch try SpotifyReader.probe(applicationURL: url) {
                case .closed: print("Spotify Desktop is closed.")
                case .idle: print("Spotify is running with no active track.")
                case .changing: print("Spotify changed tracks during the read. Try again.")
                case .active(let sample):
                    print("\(sample.isPlaying ? "Playing" : "Paused") · \(sample.track.title) · \(sample.track.artist)")
                    print("Position: \(sample.position) s · Duration: \(sample.track.duration) s")
                }
            } catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                exit(EXIT_FAILURE)
            }
            return
        }

        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
        withExtendedLifetime(delegate) {}
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let model = AppModel()
    private lazy var overlay = OverlayController(model: model)
    private let menu = NSMenu()
    private var statusItem: NSStatusItem?
    private var timer: Timer?
    private var nextForegroundCheck: TimeInterval = 0
    private var settingsWindow: NSWindow?
    private var lyricsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "music.note.list", accessibilityDescription: "LyricLayer")
        item.button?.image?.isTemplate = true
        item.button?.toolTip = "LyricLayer"
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        statusItem = item

        let workspace = NSWorkspace.shared
        model.foregroundChanged(to: workspace.frontmostApplication)
        _ = overlay

        let center = workspace.notificationCenter
        center.addObserver(self, selector: #selector(appActivated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(appLaunched(_:)), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(appTerminated(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(willSleep(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(didWake(_:)), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged(_:)), name: NSApplication.didChangeScreenParametersNotification, object: nil
        )

        let clockTimer = Timer(timeInterval: 0.08, target: self, selector: #selector(tick(_:)), userInfo: nil, repeats: true)
        clockTimer.tolerance = 0.015
        RunLoop.main.add(clockTimer, forMode: .common)
        timer = clockTimer
        if !model.preferences.spotifyRequested { showSettings() }
        model.tick()
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        add(model.connection.title, action: nil)
        if let track = model.track {
            let title = track.artist.isEmpty ? track.title : "\(track.title) — \(track.artist)"
            add(String(title.prefix(64)), action: nil)
            if let status = model.lyricState.overlayStatus { add(status, action: nil) }
            if model.lyricState.canRetry { add("Retry Lyrics Lookup", action: #selector(retryLyrics)) }
        }
        if model.connection != .ready && model.connection != .connecting {
            add(model.connection == .denied ? "Spotify Permission…" : "Connect Spotify", action: #selector(connectSpotify))
        }

        menu.addItem(.separator())
        let auto = add("Auto", action: #selector(chooseAuto))
        auto.state = model.preferences.manualPresetID == nil ? .on : .off
        if auto.state == .on, model.foregroundID.flatMap({ model.preferences.appRules[$0] }) != nil {
            auto.title = "Auto · \(model.activePreset.name)"
        }
        for preset in model.preferences.presets {
            let item = add(preset.name.isEmpty ? "Untitled Preset" : preset.name, action: #selector(choosePreset(_:)))
            item.representedObject = preset.id.uuidString
            item.state = model.preferences.manualPresetID == preset.id ? .on : .off
        }

        menu.addItem(.separator())
        add(model.preferences.overlayHidden ? "Show Overlay" : "Hide Overlay", action: #selector(toggleOverlay))
        if model.activePreset.style != .hidden {
            let name = model.foregroundName.map { "Match App Colors · \($0)" } ?? "Match Foreground App Colors"
            let match = add(name, action: #selector(toggleAppColors))
            match.state = model.activePreset.usesAutomaticColors ? .on : .off
            if let choice = model.activePageColor {
                add("Saved Lyric Color · \(choice.name)", action: nil)
            }
        }
        let move = add(
            overlay.isPositioning ? "Finish Positioning" : "Reposition Overlay…",
            action: #selector(togglePositioning)
        )
        move.isEnabled = overlay.isPositioning || model.activePreset.style != .hidden
        if model.lyricState.plainText != nil {
            add("Open Lyrics Reader", action: #selector(showLyrics))
        }
        menu.addItem(.separator())
        add("Settings…", action: #selector(showSettings), key: ",")
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            add("LyricLayer \(version)", action: nil)
        }
        add("Quit LyricLayer", action: #selector(quit), key: "q")
    }

    @discardableResult
    private func add(_ title: String, action: Selector?, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.isEnabled = action != nil
        menu.addItem(item)
        return item
    }

    @objc private func chooseAuto() {
        if overlay.isPositioning { overlay.finishPositioning() }
        model.preferences.manualPresetID = nil
    }

    @objc private func choosePreset(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String, let id = UUID(uuidString: value) else { return }
        if overlay.isPositioning { overlay.finishPositioning() }
        model.preferences.manualPresetID = id
    }

    @objc private func toggleOverlay() {
        if overlay.isPositioning { overlay.finishPositioning() }
        model.preferences.overlayHidden.toggle()
    }

    @objc private func togglePositioning() {
        if overlay.isPositioning {
            overlay.finishPositioning()
        } else {
            overlay.beginPositioning()
        }
    }

    @objc private func connectSpotify() {
        if model.connection == .denied { showSettings() }
        model.connectSpotify()
    }

    @objc private func showSettings() {
        if settingsWindow == nil {
            let view = LayerSettingsView(model: model, reposition: { [weak self] id in
                self?.settingsWindow?.orderOut(nil)
                self?.overlay.beginPositioning(id)
            }, openReader: { [weak self] in self?.showLyrics() })
            settingsWindow = makeWindow(title: "LyricLayer Settings", size: CGSize(width: 560, height: 540), view: view)
        }
        present(settingsWindow)
    }

    @objc private func showLyrics() {
        if lyricsWindow == nil {
            lyricsWindow = makeWindow(
                title: "Spotify Lyrics", size: CGSize(width: 450, height: 540), view: LyricsReaderView(model: model)
            )
        }
        present(lyricsWindow)
    }

    @objc private func retryLyrics() { model.retryLyrics() }

    private func makeWindow<Content: View>(title: String, size: CGSize, view: Content) -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: false
        )
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.center()
        return window
    }

    private func present(_ window: NSWindow?) {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    @objc private func tick(_ timer: Timer) {
        let now = ProcessInfo.processInfo.systemUptime
        if now >= nextForegroundCheck {
            model.foregroundChanged(to: NSWorkspace.shared.frontmostApplication)
            nextForegroundCheck = now + 0.35
        }
        model.tick(now: now)
    }
    @objc private func toggleAppColors() { model.toggleActivePresetColors() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func willSleep(_ notification: Notification) { model.setSuspended(true) }
    @objc private func didWake(_ notification: Notification) {
        nextForegroundCheck = 0
        model.setSuspended(false)
    }
    @objc private func screensChanged(_ notification: Notification) { overlay.screensChanged() }

    @objc private func appActivated(_ notification: Notification) {
        model.foregroundChanged(to: runningApplication(in: notification))
    }

    @objc private func appLaunched(_ notification: Notification) {
        if runningApplication(in: notification)?.bundleIdentifier == SpotifyReader.bundleID {
            model.pollSoon()
            model.tick()
        }
    }

    @objc private func appTerminated(_ notification: Notification) {
        if runningApplication(in: notification)?.bundleIdentifier == SpotifyReader.bundleID {
            model.spotifyClosed()
        }
    }

    private func runningApplication(in notification: Notification) -> NSRunningApplication? {
        notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
    }
}
