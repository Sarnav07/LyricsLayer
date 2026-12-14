import Foundation

public struct Track: Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let artist: String
    public let album: String
    public let duration: TimeInterval

    public var supportsLookup: Bool {
        !title.isEmpty && !artist.isEmpty
            && (id.hasPrefix("spotify:track:") || id.hasPrefix("spotify:local:"))
    }
}

public struct PlaybackSample: Equatable, Sendable {
    public let track: Track
    public let position: TimeInterval
    public let isPlaying: Bool
}

public enum PlaybackReading: Equatable, Sendable {
    case closed
    case idle
    case changing
    case active(PlaybackSample)

    public init?(scriptOutput: String) {
        let output = scriptOutput.trimmingCharacters(in: .newlines)
        switch output {
        case "closed": self = .closed
        case "idle": self = .idle
        case "changing": self = .changing
        default:
            let fields = output.components(separatedBy: "\u{001F}")
            guard fields.count == 7,
                  fields[0] == "playing" || fields[0] == "paused",
                  !fields[1].isEmpty,
                  let duration = Double(fields[5]), duration.isFinite, duration >= 0,
                  let position = Double(fields[6]), position.isFinite, position >= 0
            else { return nil }

            let track = Track(
                id: fields[1], title: fields[2], artist: fields[3], album: fields[4],
                duration: duration / 1000
            )
            self = .active(PlaybackSample(track: track, position: position / 1000, isPlaying: fields[0] == "playing"))
        }
    }
}

public struct PlaybackClock {
    public private(set) var sample: PlaybackSample?
    private var observedAt: TimeInterval = 0

    public init() {}

    public mutating func update(_ sample: PlaybackSample, at now: TimeInterval) {
        self.sample = sample
        observedAt = now
    }

    public mutating func reset() {
        sample = nil
    }

    public func position(at now: TimeInterval) -> TimeInterval? {
        guard let sample else { return nil }
        let elapsed = sample.isPlaying ? max(0, now - observedAt) : 0
        let position = sample.position + elapsed
        return sample.track.duration > 0 ? min(sample.track.duration, position) : position
    }
}
