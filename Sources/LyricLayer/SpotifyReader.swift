import Foundation
import LyricLayerCore

enum SpotifyReadError: LocalizedError {
    case permissionDenied
    case timeout
    case unreadable
    case scriptFailed(String)

    var errorDescription: String? {
        switch self {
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
        do {
            return try reading(from: AppleScriptRunner.run(script, applicationURL: applicationURL, timeout: 120))
        } catch let error as AppleScriptRunError {
            return try handle(error)
        }
    }

    static func read(applicationURL: URL, requestingPermission: Bool = false) async throws -> PlaybackReading {
        let timeout: TimeInterval = requestingPermission ? 120 : 5
        do {
            return try reading(from: await AppleScriptRunner.read(script, applicationURL: applicationURL, timeout: timeout))
        } catch let error as AppleScriptRunError {
            return try handle(error)
        }
    }

    private static func reading(from output: String) throws -> PlaybackReading {
        guard let result = PlaybackReading(scriptOutput: output) else { throw SpotifyReadError.unreadable }
        return result
    }

    private static func handle(_ error: AppleScriptRunError) throws -> PlaybackReading {
        switch error {
        case .applicationUnavailable: return .closed
        case .permissionDenied: throw SpotifyReadError.permissionDenied
        case .timeout: throw SpotifyReadError.timeout
        case .failed(let message): throw SpotifyReadError.scriptFailed(message)
        }
    }

    private static let script = """
    if application "__APPLICATION_PATH__" is not running then return "closed"

    tell application "__APPLICATION_PATH__"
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
