import Foundation
import LyricLayerCore

enum SpotifyReadError: LocalizedError {
    case notInstalled
    case permissionDenied
    case timeout
    case unreadable
    case scriptFailed(String)

    var errorDescription: String? {
        switch self {
        case .notInstalled: "Spotify Desktop could not be found on this Mac."
        case .permissionDenied: "Spotify access is disabled in System Settings → Privacy & Security → Automation."
        case .timeout: "Spotify took too long to respond."
        case .unreadable: "Spotify returned an unreadable playback response."
        case .scriptFailed(let error): error
        }
    }
}

enum SpotifyReader {
    static let bundleID = "com.spotify.client"

    static func probe(applicationURL: URL) throws -> PlaybackReading {
        try runScript(applicationURL: applicationURL, timeout: 120)
    }

    static func read(applicationURL: URL, requestingPermission: Bool = false) async throws -> PlaybackReading {
        let timeout: TimeInterval = requestingPermission ? 120 : 5
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(with: Result { try runScript(applicationURL: applicationURL, timeout: timeout) })
            }
        }
    }

    private static func runScript(applicationURL: URL, timeout: TimeInterval) throws -> PlaybackReading {
        let path = applicationURL.path
        guard FileManager.default.fileExists(atPath: path) else { throw SpotifyReadError.notInstalled }
        let escapedPath = path.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        let finished = DispatchSemaphore(value: 0)
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script.replacingOccurrences(of: "__SPOTIFY_PATH__", with: escapedPath)]
        process.standardOutput = stdout
        process.standardError = stderr
        process.terminationHandler = { _ in finished.signal() }
        try process.run()

        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            process.waitUntilExit()
            throw SpotifyReadError.timeout
        }

        let error = String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        if process.terminationStatus != 0 {
            if error.contains("(-1743)") { throw SpotifyReadError.permissionDenied }
            if error.contains("(-600)") || error.contains("(-609)") { return .closed }
            if error.contains("(-1712)") { throw SpotifyReadError.timeout }
            throw SpotifyReadError.scriptFailed(error.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        let output = String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        guard let result = PlaybackReading(scriptOutput: output) else { throw SpotifyReadError.unreadable }
        return result
    }

    private static let script = """
    if application "__SPOTIFY_PATH__" is not running then return "closed"

    tell application "__SPOTIFY_PATH__"
        try
            set firstState to player state
            if firstState is stopped then return "idle"
            set song to current track
            set songID to id of song
            if songID is missing value or songID is "" then return "idle"
            set songName to name of song
            set songArtist to artist of song
            set songAlbum to album of song
            set songDuration to duration of song
            set playerMilliseconds to (player position * 1000) as integer
            set lastState to player state
            if firstState is not lastState or (id of current track) is not songID then return "changing"
        on error errorMessage number errorNumber
            if errorNumber is -1728 then return "idle"
            error errorMessage number errorNumber
        end try
    end tell

    set separator to character id 31
    return (lastState as text) & separator & cleanField(songID) & separator & cleanField(songName) & separator & cleanField(songArtist) & separator & cleanField(songAlbum) & separator & cleanField(songDuration) & separator & cleanField(playerMilliseconds)

    on cleanField(valueToClean)
        if valueToClean is missing value then return ""
        set fieldText to valueToClean as text
        if (count of characters of fieldText) > 512 then set fieldText to text 1 thru 512 of fieldText
        set previousDelimiters to AppleScript's text item delimiters
        set AppleScript's text item delimiters to character id 31
        set chunks to text items of fieldText
        set AppleScript's text item delimiters to " "
        set fieldText to chunks as text
        set AppleScript's text item delimiters to previousDelimiters
        return fieldText
    end cleanField
    """
}
