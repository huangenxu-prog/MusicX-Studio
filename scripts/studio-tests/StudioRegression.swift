import Foundation

// Synthetic transport fixtures for cache semantics. Never included in the app or catalogue.
final class Stub: URLProtocol {
    static var status = 200
    static var payload = Data()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status,
                                       httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.payload)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct StudioRegression {
    static func main() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Stub.self]
        let session = URLSession(configuration: config)
        let base = "https://" + UUID().uuidString + ".invalid"
        let server = StudioServer(base, session: session)!
        precondition(StudioServer("http://example.invalid") == nil)
        precondition(server.cached() == nil)
        Stub.payload = Data(#"{"schema":1,"revision":2,"sections":[{"id":"new","type":"new","name":"test","items":[{"kind":"song","id":"canonical","source":"tx","sourceID":"original","title":"fixture","artist":"artist"}]}]}"#.utf8)
        let valid = try await server.refresh(previous: nil)
        precondition(valid.sections.first?.items.first?.song?.id == "tx:original")
        precondition(StudioServer(base)?.cached()?.revision == 2)
        Stub.status = 304
        let unchanged = try await server.refresh(previous: valid)
        precondition(unchanged.revision == valid.revision)
        Stub.status = 200
        Stub.payload = Data("invalid".utf8)
        do {
            _ = try await server.refresh(previous: valid)
            fatalError("Invalid feed accepted")
        } catch {}
        Stub.status = 503
        do {
            _ = try await server.refresh(previous: valid)
            fatalError("Error response accepted")
        } catch {}
        precondition(server.cached()?.revision == 2)
        // Gateway snapshots use exactly the same key for prewarm and detail.
        let api = StudioContentAPI(server: server)
        Stub.status = 200
        Stub.payload = Data(#"[{"source":"tx","sourceID":"original","title":"fixture","artist":"artist","songId":42,"strMediaMid":"real-media"}]"#.utf8)
        let full = try await api.request([MusicSong].self, operation:"playlist", platform:"tx", identity:"123", limit:100, refresh:true)
        precondition(full.count == 1 && full[0].songId == 42 && full[0].strMediaMid == "real-media")
        // Real wire shape of official QQ metadata after server normalization.
        let mixed = Data(#"[{"source":"wy","sourceID":"1","title":"first","artist":"artist","albumID":"99","duration":195},{"source":"tx","sourceID":"mid","title":"second","artist":"artist","songId":42,"albumMid":"album","strMediaMid":"media","duration":180}]"#.utf8)
        let decoded = try JSONDecoder().decode([MusicSong].self, from: mixed)
        precondition(decoded.count == 2 && decoded[1].songId == 42)
        let cached = await api.cached([MusicSong].self, operation:"playlist", platform:"tx", identity:"123", limit:100)
        precondition(cached == full)
        Stub.status = 503
        let fallback = try await api.request([MusicSong].self, operation:"playlist", platform:"tx", identity:"123", limit:100, refresh:true)
        precondition(fallback == full)
        Stub.status = 200
        Stub.payload = Data("[]".utf8)
        let empty = try await api.request([MusicSong].self, operation:"playlist", platform:"tx", identity:"123", limit:100, refresh:true)
        precondition(empty == full)
        print("Studio cached launch, conditional refresh, persistent gateway keys, QQ metadata and outage recovery passed")
    }
}
