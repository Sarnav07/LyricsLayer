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
    private let searchURL: URL

    init(
        session: URLSession? = nil,
        baseURL: URL = URL(string: "https://lrclib.net/api/get")!,
        searchURL: URL = URL(string: "https://lrclib.net/api/search")!
    ) {
        self.baseURL = baseURL
        self.searchURL = searchURL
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

    func lyrics(for track: Track, refresh: Bool = false) async throws -> LyricsResult {
        guard track.supportsLookup else { return .missing }
        let now = Date()
        if !refresh, let cached = cache[track.id], cached.expires > now { return cached.result }

        let title = URLQueryItem(name: "track_name", value: track.title)
        var query = [title, URLQueryItem(name: "artist_name", value: track.artist)]
        if !track.album.isEmpty { query.append(URLQueryItem(name: "album_name", value: track.album)) }
        if (1...3600).contains(track.duration) {
            query.append(URLQueryItem(name: "duration", value: String(Int(track.duration.rounded()))))
        }

        let exact = try await request(baseURL, query: query)
            .map { try JSONDecoder().decode(Record.self, from: $0).lyrics } ?? .missing
        let result: LyricsResult
        switch exact {
        case .timed:
            result = exact
        case .plain, .missing, .instrumental:
            result = try await findTimedAlternative(for: track, title: title, startingWith: exact)
        }
        try Task.checkCancellation()

        cache[track.id] = Cached(result: result, expires: Date().addingTimeInterval(result == .missing ? 300 : 3600))
        if cache.count > 100, let oldest = cache.min(by: { $0.value.expires < $1.value.expires }) {
            cache.removeValue(forKey: oldest.key)
        }
        return result
    }

    private func findTimedAlternative(for track: Track, title: URLQueryItem, startingWith exact: LyricsResult) async throws -> LyricsResult {
        var best = exact
        var searches = [[title]]
        let album = Self.normalizedAlbum(track.album)
        let words = Self.normalized(track.title).split(separator: " ")
        if !album.isEmpty, words.count > 1, let keyword = words.max(by: { $0.count < $1.count }) {
            searches.append([
                URLQueryItem(name: "track_name", value: String(keyword)),
                URLQueryItem(name: "album_name", value: album)
            ])
        }

        for query in searches {
            do {
                let candidate = try await search(for: track, query: query)
                if case .timed = candidate { return candidate }
                if best == .missing { best = candidate }
                if case .plain = candidate, best == .instrumental { best = candidate }
            } catch {
                try Task.checkCancellation()
                if best != .missing { return best }
                throw error
            }
        }
        return best
    }

    private func search(for track: Track, query: [URLQueryItem]) async throws -> LyricsResult {
        guard track.duration > 0,
              let data = try await request(searchURL, query: query) else { return .missing }
        let records = try JSONDecoder().decode([Record].self, from: data)
        let trackTitle = Self.normalized(track.title).replacingOccurrences(of: " ", with: "")
        let trackArtists = Self.artistNames(track.artist)
        let trackAlbum = Self.normalizedAlbum(track.album)

        let matches = records.compactMap { record -> (result: LyricsResult, score: Int, drift: Double)? in
            guard let name = record.trackName,
                  Self.normalized(name).replacingOccurrences(of: " ", with: "") == trackTitle,
                  let duration = record.duration, abs(duration - track.duration) <= 3 else { return nil }

            let albumMatches = !trackAlbum.isEmpty && record.albumName.map(Self.normalizedAlbum) == trackAlbum
            let artists = Self.artistNames(record.artistName ?? "")
            let sharedArtists = artists.intersection(trackArtists)
            guard albumMatches || !sharedArtists.isEmpty else { return nil }

            let result = record.lyrics
            let formatScore: Int
            switch result {
            case .timed: formatScore = 8
            case .plain: formatScore = 4
            case .instrumental: formatScore = 0
            case .missing: return nil
            }
            let score = formatScore + (albumMatches ? 4 : 0)
                + (artists == trackArtists ? 2 : 0) + (sharedArtists.isEmpty ? 0 : 1)
            return (result, score, abs(duration - track.duration))
        }
        return matches.sorted {
            $0.score == $1.score ? $0.drift < $1.drift : $0.score > $1.score
        }.first?.result ?? .missing
    }

    private func request(_ endpoint: URL, query: [URLQueryItem]) async throws -> Data? {
        if let retryAfter, retryAfter > Date() { throw LyricsLookupError.retryAfter(retryAfter) }

        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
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

        switch http.statusCode {
        case 200:
            return data
        case 404:
            return nil
        case 429, 503:
            let minimum = http.statusCode == 429 ? 30.0 : 2.0
            let delay = Self.retryDelay(http.value(forHTTPHeaderField: "Retry-After"), fallback: minimum, now: Date())
            let until = Date().addingTimeInterval(delay + Double.random(in: 0...min(delay * 0.3, 5)))
            retryAfter = max(until, retryAfter ?? until)
            throw LyricsLookupError.retryAfter(until)
        default:
            throw LyricsLookupError.unavailable
        }

    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func normalizedAlbum(_ album: String) -> String {
        normalized(album.replacing(/(?i)\s*(?:\(|\[|-)\s*original (?:motion picture |film )?soundtrack\s*(?:\)|\])?\s*$/, with: ""))
    }

    private static func artistNames(_ artists: String) -> Set<String> {
        Set(artists.components(separatedBy: CharacterSet(charactersIn: ",;|"))
            .map(normalized).filter { !$0.isEmpty })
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
        let trackName: String?
        let artistName: String?
        let albumName: String?
        let duration: Double?
        let instrumental: Bool?
        let syncedLyrics: String?
        let plainLyrics: String?

        var lyrics: LyricsResult {
            if let syncedLyrics, let timeline = LyricTimeline(lrc: syncedLyrics) { return .timed(timeline) }
            if let plain = plainLyrics?.trimmingCharacters(in: .whitespacesAndNewlines), !plain.isEmpty {
                return .plain(plain)
            }
            return instrumental == true ? .instrumental : .missing
        }
    }
}
