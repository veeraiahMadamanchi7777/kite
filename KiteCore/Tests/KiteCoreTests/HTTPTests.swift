import Foundation
import Testing
@testable import KiteCore

/// Plays back a list of replies, with headers, so nothing leaves the Mac.
final class ReplyStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var replies: [(Int, [String: String], Data)] = []
    nonisolated(unsafe) static var count = 0
    static func session(_ r: [(Int, [String: String], Data)]) -> URLSession {
        replies = r; count = 0
        let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [ReplyStub.self]
        return URLSession(configuration: c)
    }
    override class func canInit(with r: URLRequest) -> Bool { true }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func stopLoading() {}
    override func startLoading() {
        let (code, headers, body) = Self.replies[min(Self.count, Self.replies.count - 1)]
        Self.count += 1
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: headers)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite(.serialized) struct HTTPTests {
    let request = URLRequest(url: URL(string: "https://example.test/x")!)

    @Test func retriesOn429And5xx() async throws {
        let s = ReplyStub.session([(429, [:], Data()), (500, [:], Data()), (200, ["X-Thing": "a"], Data("ok".utf8))])
        let r = try await HTTPClient(session: s, retries: 2, retryDelay: 0.01).send(request)
        #expect(r.status == 200 && ReplyStub.count == 3)
        #expect(r.headers["x-thing"] == "a" && r.data == Data("ok".utf8))
    }
    @Test func honoursRetryAfterUpTo10s() async throws {
        let s = ReplyStub.session([(429, ["Retry-After": "0.05"], Data()), (200, [:], Data())])
        let start = Date()
        let r = try await HTTPClient(session: s, retries: 1, retryDelay: 8).send(request)
        #expect(r.status == 200 && Date().timeIntervalSince(start) < 4)   // used the header, not the 8 s default
        let c = HTTPClient(retryDelay: 1)
        #expect(c.wait(retryAfter: "60", attempt: 0) == 10)
        #expect(c.wait(retryAfter: "-5", attempt: 0) == 0)
        #expect(c.wait(retryAfter: "nan", attempt: 0) == 1 && c.wait(retryAfter: "Wed, 21 Oct", attempt: 1) == 2)
    }
    @Test func doesNotRetry400() async throws {
        let s = ReplyStub.session([(400, [:], Data()), (200, [:], Data())])
        #expect(try await HTTPClient(session: s, retries: 2, retryDelay: 0.01).send(request).status == 400)
        #expect(ReplyStub.count == 1)
    }
    @Test func defaultNeverRetries() async throws {
        let s = ReplyStub.session([(500, [:], Data()), (200, [:], Data())])
        #expect(try await HTTPClient(session: s).send(request).status == 500)
        #expect(ReplyStub.count == 1)
    }
    /// A repeated tap could send something twice.
    @Test func phoneNeverRepeatsAnAction() async {
        let s = ReplyStub.session([(500, [:], Data())])
        await #expect(throws: PhoneError.self) { try await ICTRLPhone(key: Data(repeating: 1, count: 32), session: s).call("tap", [:]) }
        #expect(ReplyStub.count == 1)
    }
}

@Suite struct SecretTests {
    @Test func memoryStoreRoundTrip() throws {
        let s = MemoryStore(), d = Data("k".utf8)
        #expect(try s.read(.claude) == nil)
        try s.save(d, as: .claude)
        #expect(try s.read(.claude) == d && s.read(.helper) == nil)
        try s.delete(.claude)
        #expect(try s.read(.claude) == nil)
    }
}
