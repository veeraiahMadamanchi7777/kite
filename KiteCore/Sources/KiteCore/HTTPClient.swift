import Foundation

public struct HTTPReply {
    public let status: Int, data: Data
    public let headers: [String: String]   // names in lower case
}

/// Sends web requests for Claude and the helper. Repeats a request only if told to:
/// repeating a tap could send something twice.
public struct HTTPClient {
    private let session: URLSession, retries: Int, retryDelay: TimeInterval

    public init(session: URLSession = .shared, retries: Int = 0, retryDelay: TimeInterval = 1) {
        self.session = session; self.retries = retries; self.retryDelay = retryDelay
    }

    public func send(_ r: URLRequest) async throws -> HTTPReply {
        var attempt = 0
        while true {
            try Task.checkCancellation()
            let (data, resp) = try await session.data(for: r)
            let (status, headers) = Self.read(resp)
            guard attempt < retries, status == 429 || status >= 500 else {
                return HTTPReply(status: status, data: data, headers: headers)
            }
            try await Task.sleep(nanoseconds: UInt64(wait(retryAfter: headers["retry-after"], attempt: attempt) * 1e9))
            attempt += 1
        }
    }

    /// Seconds to wait before trying again: what the server asked for, or a growing delay. 0 to 10.
    func wait(retryAfter: String?, attempt: Int) -> TimeInterval {
        let asked = retryAfter.flatMap(Double.init).flatMap { $0.isNaN ? nil : $0 }
        return min(max(asked ?? retryDelay * Double(attempt + 1), 0), 10)
    }

    private static func read(_ resp: URLResponse) -> (Int, [String: String]) {
        guard let h = resp as? HTTPURLResponse else { return (0, [:]) }
        var headers: [String: String] = [:]
        for (k, v) in h.allHeaderFields { headers["\(k)".lowercased()] = "\(v)" }
        return (h.statusCode, headers)
    }
}
