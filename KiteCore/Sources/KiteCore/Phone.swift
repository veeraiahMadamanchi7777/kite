import CryptoKit
import Foundation

public typealias JSON = [String: Any]

/// Anything that can operate a phone: the iCTRL runner, or a pretend phone in tests.
public protocol PhoneControl {
    func call(_ method: String, _ params: JSON) async throws -> JSON
}

public struct PhoneError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Talks to the iCTRL runner on this same phone. Wire format follows iCTRL's RunnerClient.
public final class ICTRLPhone: PhoneControl {
    private let base: URL, session: URLSession
    private let key: Data

    public init(key: Data, base: URL = URL(string: "http://127.0.0.1:8200")!, session: URLSession = .shared) {
        self.key = key; self.base = base; self.session = session
    }

    /// Asks the runner for a key. Waits for the user to tap Allow in the runner's notification.
    public static func pair(name: String = "Kite", base: URL = URL(string: "http://127.0.0.1:8200")!,
                            session: URLSession = .shared, onCode: (String) -> Void = { _ in }) async throws -> Data {
        let priv = Curve25519.KeyAgreement.PrivateKey(), pub = priv.publicKey.rawRepresentation
        onCode(Data(SHA256.hash(data: pub).prefix(4)).hexString)   // the helper shows the same code, so the user knows it's Kite asking
        let (status, body) = try await post(base, "pair", ["client_name": name, "pub": pub.base64EncodedString()], 90, session)
        guard status == 200 else {
            throw PhoneError(status == 403 ? "Pairing was refused." : "Pairing failed (HTTP \(status)).")
        }
        guard let peerPub = (body["pub"] as? String).flatMap({ Data(base64Encoded: $0) }),
              let wrapped = (body["token_ct"] as? String).flatMap({ Data(hexString: $0) }), wrapped.count == 32
        else { throw PhoneError("Malformed pairing reply.") }
        let peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerPub)
        let shared = try priv.sharedSecretFromKeyAgreement(with: peer).withUnsafeBytes { Data($0) }
        let wrapKey = SecureEnvelope.hmac(shared, Data(SecureEnvelope.labelPair.utf8) + pub + peerPub)
        let pad = SecureEnvelope.hmac(wrapKey, Data(SecureEnvelope.labelWrap.utf8))
        return Data(zip(wrapped, pad).map { $0 ^ $1 })
    }

    public func call(_ method: String, _ params: JSON) async throws -> JSON {
        guard let nonce = SecureEnvelope.randomBytes(16) else { throw PhoneError("No random numbers available.") }
        let tok = SecureEnvelope.tokenId(for: key), tok4 = Data(hexString: tok)!
        let plain = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": method, "params": params] as JSON)
        let ts = UInt64(Date().timeIntervalSince1970)
        let kMac = SecureEnvelope.hmac(key, Data(SecureEnvelope.labelMac.utf8) + nonce)
        let ct = SecureEnvelope.keystreamXOR(key: SecureEnvelope.hmac(key, Data(SecureEnvelope.labelEncRequest.utf8) + nonce), nonce: nonce, data: plain)
        let tag = SecureEnvelope.hmac(kMac, Data("v1".utf8) + tok4 + SecureEnvelope.be64(ts) + nonce + ct)
        let (status, body) = try await Self.post(base, "rpc", [
            "v": 1, "tok": tok, "ts": Int(ts), "nonce": nonce.hexString, "ct": ct.base64EncodedString(), "tag": tag.hexString,
        ], 30, session)
        guard status == 200 else {
            throw PhoneError(status == 401 ? "The helper no longer accepts Kite's key. Pair again." : "Helper error (HTTP \(status)).")
        }
        guard let rct = (body["ct"] as? String).flatMap({ Data(base64Encoded: $0) }),
              let rtag = (body["tag"] as? String).flatMap({ Data(hexString: $0) }),
              SecureEnvelope.tagMatches(rtag, message: Data("resp".utf8) + nonce + rct, key: kMac)
        else { throw PhoneError("The helper's reply failed verification.") }
        let data = SecureEnvelope.keystreamXOR(key: SecureEnvelope.hmac(key, Data(SecureEnvelope.labelEncResponse.utf8) + nonce), nonce: nonce, data: rct)
        guard let reply = try JSONSerialization.jsonObject(with: data) as? JSON else { throw PhoneError("Malformed reply.") }
        if let e = reply["error"] as? JSON { throw PhoneError(e["message"] as? String ?? "Unknown helper error.") }
        return reply["result"] as? JSON ?? [:]
    }

    private static func post(_ base: URL, _ path: String, _ json: JSON, _ timeout: TimeInterval, _ session: URLSession) async throws -> (Int, JSON) {
        var r = URLRequest(url: base.appendingPathComponent(path), timeoutInterval: timeout)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: json)
        do {
            let reply = try await HTTPClient(session: session).send(r)   // no retries: a repeated tap could send twice
            return (reply.status, (try? JSONSerialization.jsonObject(with: reply.data)) as? JSON ?? [:])
        } catch let e as URLError where e.code == .cannotConnectToHost {
            throw PhoneError("Kite's helper isn't running. Open the iCTRL app and tap Start Server.")
        }
    }
}
