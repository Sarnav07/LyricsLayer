import Foundation
@testable import LyricLayer
import LyricLayerCore
import Testing

@Test func lookupEncodesTrackMetadataAndParsesSyncedResult() async throws {
    let track = try fixtureTrack(id: "spotify:track:demo")
    let provider = LyricsProvider(session: fixtureSession(), baseURL: URL(string: "https://fixture.invalid/timed")!)
    guard case .timed(let timeline) = try await provider.lyrics(for: track) else {
        Issue.record("Expected matching timed lyrics")
        return
    }
    #expect(timeline.lyrics(at: 9).current == "Fixture line")
}

@Test func lookupHandlesMissingLyricsAndHonorsRateLimitAcrossTracks() async throws {
    let original = try fixtureTrack(id: "spotify:track:one")
    let next = try fixtureTrack(id: "spotify:track:two")
    let missing = fixtureProvider(exact: "/missing", search: "/missing")
    #expect(try await missing.lyrics(for: original) == .missing)

    let throttled = LyricsProvider(session: fixtureSession(), baseURL: URL(string: "https://fixture.invalid/throttled")!)
    var nextAllowed: Date?
    do {
        _ = try await throttled.lyrics(for: original)
        Issue.record("Expected the provider to reject a throttled request")
    } catch LyricsLookupError.retryAfter(let date) {
        #expect(date.timeIntervalSinceNow > 50)
        nextAllowed = date
    }
    do {
        _ = try await throttled.lyrics(for: next)
        Issue.record("Expected the existing cooldown to apply to another track")
    } catch LyricsLookupError.retryAfter(let date) {
        #expect(date == nextAllowed)
    }
}

@Test func searchRestoresSyncedLyricsWhenArtistCreditsDiffer() async throws {
    let output = [
        "playing", "spotify:track:soundtrack", "Tere Naina",
        "Shankar-Ehsaan-Loy, Shafqat Amanat Ali", "My Name Is Khan (Original Motion Picture Soundtrack)",
        "278100", "63000"
    ].joined(separator: "\u{001f}")
    guard case .active(let sample) = try #require(PlaybackReading(scriptOutput: output)) else {
        Issue.record("Expected playback metadata")
        return
    }

    for exact in ["/missing", "/plain"] {
        let result = try await fixtureProvider(exact: exact, search: "/soundtrack-search").lyrics(for: sample.track)
        guard case .timed(let timeline) = result else {
            Issue.record("Expected a timed match after \(exact)")
            continue
        }
        #expect(timeline.lyrics(at: 63).current == "Matching recording")
    }
}

@Test func searchRejectsUnrelatedRecordingsAndKeepsPlainLyricsIfOffline() async throws {
    let track = try fixtureTrack(id: "spotify:track:demo")
    #expect(try await fixtureProvider(exact: "/missing", search: "/soundtrack-search").lyrics(for: track) == .missing)
    #expect(try await fixtureProvider(exact: "/plain", search: "/unavailable").lyrics(for: track) == .plain("Plain lyric"))
}

@Test func instrumentalFlagDoesNotHideTimedLyricsFromAnAlternateTitle() async throws {
    let output = [
        "playing", "spotify:track:fixture", "Laung Da Lashkara",
        "Mahalakshmi Iyer, Hard Kaur, Jassi", "Patiala House", "304000", "60000"
    ].joined(separator: "\u{001f}")
    guard case .active(let sample) = try #require(PlaybackReading(scriptOutput: output)) else {
        Issue.record("Expected playback metadata")
        return
    }

    let provider = fixtureProvider(exact: "/instrumental", search: "/variant-search")
    guard case .timed(let timeline) = try await provider.lyrics(for: sample.track) else {
        Issue.record("Expected the soundtrack spelling variant to supply timing")
        return
    }
    #expect(timeline.lyrics(at: 60).current == "Timed fixture")

    let noMatch = fixtureProvider(exact: "/instrumental", search: "/missing")
    #expect(try await noMatch.lyrics(for: sample.track) == .instrumental)
}

private func fixtureProvider(exact: String, search: String) -> LyricsProvider {
    LyricsProvider(
        session: fixtureSession(),
        baseURL: URL(string: "https://fixture.invalid" + exact)!,
        searchURL: URL(string: "https://fixture.invalid" + search)!
    )
}

private func fixtureSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [FixtureProtocol.self]
    return URLSession(configuration: config)
}

private func fixtureTrack(id: String) throws -> Track {
    let output = ["playing", id, "A+B", "A & B", "Album", "238341", "120165"]
        .joined(separator: "\u{001f}")
    guard case .active(let sample) = try #require(PlaybackReading(scriptOutput: output)) else {
        throw URLError(.cannotDecodeContentData)
    }
    return sample.track
}

private final class FixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        var status = 404
        var body = ""
        var headers = ["Content-Type": "application/json"]
        switch url.path {
        case "/timed":
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)
            if query?.percentEncodedQuery?.contains("track_name=A%2BB") == true,
               query?.queryItems?.contains(URLQueryItem(name: "artist_name", value: "A & B")) == true,
               query?.queryItems?.contains(URLQueryItem(name: "duration", value: "238")) == true {
                status = 200
                body = #"{"instrumental":false,"syncedLyrics":"[00:09.00]Fixture line"}"#
            } else {
                status = 400
            }
        case "/throttled":
            status = 429
            headers["Retry-After"] = "60"
        case "/plain":
            status = 200
            body = #"{"plainLyrics":"Plain lyric"}"#
        case "/instrumental":
            status = 200
            body = #"{"instrumental":true,"syncedLyrics":null,"plainLyrics":null}"#
        case "/variant-search":
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if query.contains(URLQueryItem(name: "track_name", value: "lashkara")),
               query.contains(URLQueryItem(name: "album_name", value: "patiala house")) {
                status = 200
                body = #"""
                [
                    {"trackName":"Laungda Lashkara Remix","albumName":"Patiala House","duration":304,"syncedLyrics":"[01:00]Incorrect remix"},
                    {"trackName":"Laungda Lashkara","artistName":"Mahalakshmi Iyer | Hard Kaur | Jassi","duration":304,"syncedLyrics":"[01:00]Timed fixture"}
                ]
                """#
            }
        case "/soundtrack-search":
            status = 200
            body = #"""
            [
              {"trackName":"Tere Naina","artistName":"Different Artist","duration":278,"syncedLyrics":"[01:03]Unrelated"},
              {"trackName":"Tere Naina","artistName":"Shafqat Amanat Ali","albumName":"My Name Is Khan","duration":242,"syncedLyrics":"[01:03]Different length"},
              {"trackName":"Tere Naina","artistName":"Shafqat Amanat Ali","albumName":"My Name Is Khan","duration":278,"syncedLyrics":"[01:03]Matching recording"}
            ]
            """#
        case "/unavailable":
            status = 500
        default:
            break
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
