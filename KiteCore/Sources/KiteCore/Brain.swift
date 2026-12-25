import Foundation

public struct BrainReply {
    public var content: [JSON]
    public var stopReason: String
    public init(content: [JSON], stopReason: String) { self.content = content; self.stopReason = stopReason }
}

/// Decides the next step. Claude today; an on-phone model can implement the same method.
public protocol Brain {
    func next(system: String, tools: [JSON], messages: [JSON]) async throws -> BrainReply
}

public struct BrainError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public final class ClaudeBrain: Brain {
    private let apiKey: String, model: String, effort: String, http: HTTPClient

    public init(apiKey: String, model: String = "claude-opus-5-6", effort: String = "low",
                session: URLSession = .shared, retryDelay: TimeInterval = 1) {
        self.apiKey = apiKey; self.model = model; self.effort = effort
        http = HTTPClient(session: session, retries: 2, retryDelay: retryDelay)
    }

    public func next(system: String, tools: [JSON], messages: [JSON]) async throws -> BrainReply {
        var r = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!, timeoutInterval: 120)
        r.httpMethod = "POST"
        for (k, v) in ["content-type": "application/json", "x-api-key": apiKey, "anthropic-version": "2026-10-21",
                       "anthropic-beta": "server-side-fallback-2026-07-01"] { r.setValue(v, forHTTPHeaderField: k) }
        r.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model, "max_tokens": 16000, "system": system, "tools": tools, "messages": messages,
            "output_config": ["effort": effort], "cache_control": ["type": "ephemeral"], "fallbacks": "default",
        ] as JSON, options: .sortedKeys)   // stable bytes, so prompt caching works

        let reply = try await http.send(r)
        let body = (try? JSONSerialization.jsonObject(with: reply.data)) as? JSON ?? [:]
        if reply.status == 200 {
            guard let content = body["content"] as? [JSON], let stop = body["stop_reason"] as? String
            else { throw BrainError("Claude sent a reply Kite couldn't read.") }
            return BrainReply(content: content, stopReason: stop)
        }
        if reply.status == 401 { throw BrainError("Claude didn't accept the API key.") }
        throw BrainError((body["error"] as? JSON)?["message"] as? String ?? "Claude is unavailable (HTTP \(reply.status)).")
    }
}
