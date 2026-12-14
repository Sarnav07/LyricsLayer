import Foundation
import LyricLayerCore

enum LyricsLookupError: Error {
    case retryAfter(Date)
    case unavailable
}

actor LyricsProvider {
    private struct Cached {
        let result: LyricsResult
        let expires: Date
    }

    private var cache: [String: Cached] = [:]
    private var retryAfter: Date?
    private let session: URLSession
    private let baseURL: URL

    init(session: URLSession? = nil, baseURL: URL = URL(string: "https://lrclib.net/api/get")!) {
        self.baseURL = baseURL
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 10
            config.timeoutIntervalForResource = 15
            config.urlCache = nil
            self.session = URLSession(configuration: config)
        }
    }

    func lyrics(for track: Track) async throws -> LyricsResult {
        guard track.supportsLookup else { return .missing }
        let now = Date()
        if let cached = cache[track.id], cached.expires > now { return cached.result }
        if let retryAfter, retryAfter > now { throw LyricsLookupError.retryAfter(retryAfter) }

        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        var query = [
            URLQueryItem(name: "track_name", value: track.title),
            URLQueryItem(name: "artist_name", value: track.artist)
        ]
        if !track.album.isEmpty { query.append(URLQueryItem(name: "album_name", value: track.album)) }
        if (1...3600).contains(track.duration) {
            query.append(URLQueryItem(name: "duration", value: String(Int(track.duration.rounded()))))
        }
        components?.queryItems = query
        if let encoded = components?.percentEncodedQuery {
            components?.percentEncodedQuery = encoded.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = components?.url else { throw LyricsLookupError.unavailable }

        var request = URLRequest(url: url)
        request.setValue("LyricLayer/1.0 (personal macOS lyrics overlay)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw LyricsLookupError.unavailable }

        let result: LyricsResult
        switch http.statusCode {
        case 200:
            let record = try JSONDecoder().decode(Record.self, from: data)
            if record.instrumental == true {
                result = .instrumental
            } else if let synced = record.syncedLyrics, let timeline = LyricTimeline(lrc: synced) {
                result = .timed(timeline)
            } else if let plain = record.plainLyrics?.trimmingCharacters(in: .whitespacesAndNewlines), !plain.isEmpty {
                result = .plain(plain)
            } else {
                result = .missing
            }
        case 404:
            result = .missing
        case 429, 503:
            let minimum = http.statusCode == 429 ? 30.0 : 2.0
            let delay = Self.retryDelay(http.value(forHTTPHeaderField: "Retry-After"), fallback: minimum, now: Date())
            let until = Date().addingTimeInterval(delay + Double.random(in: 0...min(delay * 0.3, 5)))
            retryAfter = max(until, retryAfter ?? until)
            throw LyricsLookupError.retryAfter(until)
        default:
            throw LyricsLookupError.unavailable
        }

        cache[track.id] = Cached(result: result, expires: Date().addingTimeInterval(result == .missing ? 300 : 3600))
        if cache.count > 100, let oldest = cache.min(by: { $0.value.expires < $1.value.expires }) {
            cache.removeValue(forKey: oldest.key)
        }
        return result
    }

    private static func retryDelay(_ header: String?, fallback: Double, now: Date) -> Double {
        guard let header else { return fallback }
        if let seconds = Double(header), seconds.isFinite { return max(1, seconds) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
        return formatter.date(from: header).map { max(1, $0.timeIntervalSince(now)) } ?? fallback
    }

    private struct Record: Decodable {
        let instrumental: Bool?
        let syncedLyrics: String?
        let plainLyrics: String?
    }
}
