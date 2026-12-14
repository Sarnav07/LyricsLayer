import AppKit
import Combine
import LyricLayerCore
import UniformTypeIdentifiers

@MainActor
final class AppModel: ObservableObject {
    enum Connection: Equatable {
        case disconnected
        case waiting
        case connecting
        case ready
        case denied
        case unavailable

        var title: String {
            switch self {
            case .disconnected: "Spotify is disconnected"
            case .waiting: "Open Spotify Desktop"
            case .connecting: "Connecting to Spotify…"
            case .ready: "Spotify connected"
            case .denied: "Spotify access needs permission"
            case .unavailable: "Spotify is temporarily unavailable"
            }
        }
    }

    enum LyricState: Equatable {
        case idle
        case loading
        case loaded(LyricsResult)
        case unavailable
        case retryAfter(Date)

        var title: String {
            switch self {
            case .idle: "Play a track in Spotify."
            case .loading: "Finding lyrics…"
            case .loaded(.timed): "Synced lyrics"
            case .loaded(.plain): "Plain lyrics"
            case .loaded(.instrumental): "LRCLIB has no lyrics for this recording"
            case .loaded(.missing): "Lyrics unavailable for this track"
            case .unavailable: "Couldn’t reach LRCLIB"
            case .retryAfter: "LRCLIB asked us to wait"
            }
        }

        var plainText: String? {
            switch self {
            case .loaded(.timed(let timeline)): timeline.plainText
            case .loaded(.plain(let text)): text
            default: nil
            }
        }

        var overlayStatus: String? {
            switch self {
            case .idle, .loaded(.timed): nil
            case .loaded(.instrumental): "No lyrics in LRCLIB"
            case .loaded(.plain): "Plain lyrics · Open Lyrics Reader"
            case .loaded(.missing): "No synced lyrics found"
            default: title
            }
        }

        var canRetry: Bool {
            self == .unavailable || self == .loaded(.missing) || self == .loaded(.instrumental)
        }
    }

    struct OverlayContent: Equatable {
        let title: String
        let line: String?
        let next: String?
        let status: String?
    }

    @Published private(set) var connection: Connection = .disconnected
    @Published private(set) var lyricState: LyricState = .idle
    @Published private(set) var track: Track?
    @Published private(set) var overlay: OverlayContent?
    @Published private(set) var foregroundID: String?
    @Published private(set) var foregroundName: String?
    @Published private(set) var foregroundPalette = OverlayPalette(accent: OverlayPalette.fallbackAccent(for: ""))
    @Published private(set) var foregroundPage: ColorTarget?
    @Published private(set) var browserAccessDenied: Set<String> = []
    @Published var pageColors: PageColorPreferences {
        didSet {
            if let data = try? JSONEncoder().encode(pageColors) {
                defaults.set(data, forKey: Self.pageColorsKey)
            }
        }
    }

    @Published var preferences: Preferences {
        didSet {
            if let data = try? JSONEncoder().encode(preferences) {
                defaults.set(data, forKey: Self.preferencesKey)
            }
        }
    }

    var activePreset: Preset { preferences.resolvedPreset(for: foregroundID) }
    var foregroundAppTarget: ColorTarget? {
        foregroundID.map { ColorTarget.app(id: $0, name: foregroundName ?? $0) }
    }
    var activeBrowser: SupportedBrowser? { foregroundID.flatMap(SupportedBrowser.init(rawValue:)) }
    var activePageColor: LyricColorChoice? { pageColors.color(for: foregroundPage, app: foregroundAppTarget) }

    private static let preferencesKey = "LyricLayer.preferences.v1"
    private static let pageColorsKey = "LyricLayer.pageColors.v1"
    private let defaults: UserDefaults
    private let provider = LyricsProvider()
    private var clock = PlaybackClock()
    private var pollTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private var nextPollAt: TimeInterval = 0
    private var needsPermissionProbe = true
    private var generation = 0
    private var suspended = false
    private var appPalettes: [String: OverlayPalette] = [:]
    private var foregroundPID: pid_t?
    private var browserURL: URL?
    private var browserTask: Task<Void, Never>?
    private var browserGeneration = 0
    private var nextBrowserRead: TimeInterval = 0
    private var browserNeedsPrompt: Set<String> = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        pageColors = defaults.data(forKey: Self.pageColorsKey)
            .flatMap { try? JSONDecoder().decode(PageColorPreferences.self, from: $0) } ?? PageColorPreferences()
        if let data = defaults.data(forKey: Self.preferencesKey),
           let stored = try? JSONDecoder().decode(Preferences.self, from: data),
           !stored.presets.isEmpty {
            preferences = stored
        } else {
            preferences = Preferences()
        }
        if preferences.spotifyRequested { connection = .waiting }
    }

    func foregroundChanged(to app: NSRunningApplication?) {
        guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              app.processIdentifier != foregroundPID else { return }
        foregroundPID = app.processIdentifier
        foregroundID = app.bundleIdentifier
        foregroundName = app.localizedName
        browserURL = app.bundleURL
        resetPageDetection()

        let key = app.bundleIdentifier ?? app.bundleURL?.path ?? app.localizedName ?? ""
        if let palette = appPalettes[key] {
            foregroundPalette = palette
        } else {
            let accent = AppIconColor.accent(from: app.icon) ?? OverlayPalette.fallbackAccent(for: key)
            let palette = OverlayPalette(accent: accent)
            if appPalettes.count >= 64 { appPalettes.removeAll() }
            appPalettes[key] = palette
            foregroundPalette = palette
        }
    }

    func setBrowserAccess(_ browser: SupportedBrowser, allowed: Bool) {
        if allowed {
            pageColors.enabledBrowsers.insert(browser.id)
            browserAccessDenied.remove(browser.id)
            browserNeedsPrompt.insert(browser.id)
        } else {
            pageColors.enabledBrowsers.remove(browser.id)
            browserAccessDenied.remove(browser.id)
            browserNeedsPrompt.remove(browser.id)
        }
        if browser == activeBrowser { resetPageDetection() }
    }

    private func resetPageDetection() {
        browserGeneration += 1
        if foregroundPage != nil { foregroundPage = nil }
        nextBrowserRead = 0
    }

    private func readForegroundPage(at now: TimeInterval) {
        guard !suspended, browserTask == nil, now >= nextBrowserRead,
              let browser = activeBrowser, let browserURL,
              pageColors.enabledBrowsers.contains(browser.id), !browserAccessDenied.contains(browser.id) else { return }

        let generation = browserGeneration
        let requestPermission = browserNeedsPrompt.remove(browser.id) != nil
        browserTask = Task {
            defer { browserTask = nil }
            do {
                let page = try await browser.currentPage(in: browserURL, requestingPermission: requestPermission)
                guard generation == browserGeneration else { return }
                if page != foregroundPage { foregroundPage = page }
                nextBrowserRead = ProcessInfo.processInfo.systemUptime + 1
            } catch {
                guard generation == browserGeneration else { return }
                if foregroundPage != nil { foregroundPage = nil }
                if case AppleScriptRunError.permissionDenied = error { browserAccessDenied.insert(browser.id) }
                nextBrowserRead = ProcessInfo.processInfo.systemUptime + 5
            }
        }
    }

    func toggleActivePresetColors() {
        let active = activePreset
        guard let index = preferences.presets.firstIndex(where: { $0.id == active.id }) else { return }
        preferences.presets[index].automaticColors = !active.usesAutomaticColors
    }

    func connectSpotify() {
        if !preferences.spotifyRequested { preferences.spotifyRequested = true }
        needsPermissionProbe = true
        if connection == .denied { connection = .waiting }
        pollSoon()
        tick()
    }

    func spotifyClosed() {
        generation += 1
        setTrack(nil)
        if preferences.spotifyRequested && connection != .denied { connection = .waiting }
        pollSoon()
    }

    func setSuspended(_ suspended: Bool) {
        self.suspended = suspended
        resetPageDetection()
        generation += 1
        setTrack(nil)
        pollSoon()
    }

    func pollSoon() {
        nextPollAt = 0
    }

    func tick(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        updateOverlay(at: now)
        readForegroundPage(at: now)
        guard preferences.spotifyRequested, !suspended,
              connection != .denied, pollTask == nil, now >= nextPollAt else { return }
        guard let spotify = NSRunningApplication.runningApplications(withBundleIdentifier: SpotifyReader.bundleID).first else {
            if connection != .waiting { connection = .waiting }
            setTrack(nil)
            nextPollAt = now + 3
            return
        }

        let applicationURL = spotify.bundleURL ?? URL(fileURLWithPath: "/Applications/Spotify.app")
        let currentGeneration = generation
        let allowPrompt = needsPermissionProbe
        if allowPrompt { connection = .connecting }
        pollTask = Task {
            defer { pollTask = nil }
            do {
                let reading = try await SpotifyReader.read(applicationURL: applicationURL, requestingPermission: allowPrompt)
                guard currentGeneration == generation else { return }
                let receivedAt = ProcessInfo.processInfo.systemUptime
                needsPermissionProbe = false
                apply(reading, startedAt: now, receivedAt: receivedAt)
            } catch {
                guard currentGeneration == generation else { return }
                setTrack(nil)
                if case SpotifyReadError.permissionDenied = error {
                    connection = .denied
                } else {
                    needsPermissionProbe = false
                    connection = .unavailable
                    nextPollAt = ProcessInfo.processInfo.systemUptime + 3
                }
            }
        }
    }

    func importLyrics(_ source: String, for trackID: String) throws {
        guard track?.id == trackID else {
            throw ImportError.trackChanged
        }
        guard source.utf8.count <= 256_000, let timeline = LyricTimeline(lrc: source) else {
            throw ImportError.invalidLyrics
        }
        preferences.importedLyrics[trackID] = source
        lyricsTask?.cancel()
        lyricState = .loaded(.timed(timeline))
        updateOverlay()
    }

    func removeImport() {
        guard let track else { return }
        preferences.importedLyrics.removeValue(forKey: track.id)
        loadLyrics(for: track)
    }

    func retryLyrics() {
        guard let track else { return }
        loadLyrics(for: track, refresh: true)
    }

    func setAdjustment(_ adjustment: TimeInterval, for trackID: String) {
        let rounded = (adjustment * 10).rounded() / 10
        if rounded == 0 {
            preferences.lyricAdjustments.removeValue(forKey: trackID)
        } else {
            preferences.lyricAdjustments[trackID] = rounded
        }
        updateOverlay()
    }

    private func apply(_ reading: PlaybackReading, startedAt: TimeInterval, receivedAt: TimeInterval) {
        if connection != .ready && reading != .closed { connection = .ready }
        switch reading {
        case .closed:
            connection = .waiting
            setTrack(nil)
            nextPollAt = receivedAt + 2
        case .idle:
            setTrack(nil)
            nextPollAt = receivedAt + 2
        case .changing:
            setTrack(nil)
            nextPollAt = receivedAt + 0.12
        case .active(let sample):
            setTrack(sample.track)
            clock.update(sample, at: receivedAt)
            nextPollAt = max(receivedAt + 0.05, startedAt + (sample.isPlaying ? 1 : 1.4))
            updateOverlay(at: receivedAt)
        }
    }

    private func setTrack(_ newTrack: Track?) {
        guard track != newTrack else { return }
        let changedID = track?.id != newTrack?.id
        if changedID { clock.reset() }
        track = newTrack
        if changedID {
            if overlay != nil { overlay = nil }
            if let newTrack {
                loadLyrics(for: newTrack)
            } else {
                lyricsTask?.cancel()
                lyricState = .idle
            }
        }
    }

    private func loadLyrics(for track: Track, refresh: Bool = false) {
        lyricsTask?.cancel()
        if let source = preferences.importedLyrics[track.id], let timeline = LyricTimeline(lrc: source) {
            lyricState = .loaded(.timed(timeline))
            updateOverlay()
            return
        }

        lyricState = .loading
        updateOverlay()
        lyricsTask = Task {
            while !Task.isCancelled && self.track?.id == track.id {
                do {
                    let result = try await provider.lyrics(for: track, refresh: refresh)
                    guard !Task.isCancelled, self.track?.id == track.id else { return }
                    lyricState = .loaded(result)
                    updateOverlay()
                    return
                } catch LyricsLookupError.retryAfter(let date) {
                    guard !Task.isCancelled, self.track?.id == track.id else { return }
                    lyricState = .retryAfter(date)
                    updateOverlay()
                    let delay = max(0.1, date.timeIntervalSinceNow)
                    guard delay <= 60 else { return }
                    try? await Task.sleep(for: .seconds(delay))
                } catch {
                    guard !Task.isCancelled, self.track?.id == track.id else { return }
                    lyricState = .unavailable
                    updateOverlay()
                    return
                }
            }
        }
    }

    private func updateOverlay(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let track, let position = clock.position(at: now) else { return }
        let lines: (current: String?, next: String?)
        if case .loaded(.timed(let timeline)) = lyricState {
            lines = timeline.lyrics(at: position, adjustment: preferences.lyricAdjustments[track.id, default: 0])
        } else {
            lines = (nil, nil)
        }
        let content = OverlayContent(
            title: track.title.isEmpty ? "Spotify" : track.title,
            line: lines.current,
            next: lines.next,
            status: lyricState.overlayStatus
        )
        if overlay != content { overlay = content }
    }

    enum ImportError: LocalizedError {
        case trackChanged
        case invalidLyrics

        var errorDescription: String? {
            switch self {
            case .trackChanged: "The track changed. Select the file again while the intended track is playing."
            case .invalidLyrics: "Choose an LRC file under 256 KB with at least one timestamped lyric."
            }
        }
    }
}
