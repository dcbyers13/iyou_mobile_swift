import Foundation

/// HTTP client contract for verifying Verifiable Presentations against `iyou_idp`.
public protocol IdpVerifyClientProtocol: Sendable {
    func verify(
        idpOrigin: URL,
        presentation: VerifiablePresentation,
        challenge: String,
        persona: Persona?
    ) async throws -> MobileVerifyResponse
}

public extension IdpVerifyClientProtocol {
    func verify(
        idpOrigin: URL,
        presentation: VerifiablePresentation,
        challenge: String
    ) async throws -> MobileVerifyResponse {
        try await verify(
            idpOrigin: idpOrigin,
            presentation: presentation,
            challenge: challenge,
            persona: nil
        )
    }
}

/// URLSession implementation enforcing strict HTTP status code mappings (`SEC-001`)
/// and RFC-007 §2.2 / §4.1 Secp256k1 `nostr_pubkey_hex` & `derivation_level` forwarding.
public final class IdpVerifyClient: IdpVerifyClientProtocol {
    private let session: URLSession
    
    public init(session: URLSession = .shared) {
        self.session = session
    }
    
    public func verify(
        idpOrigin: URL,
        presentation: VerifiablePresentation,
        challenge: String,
        persona: Persona? = nil
    ) async throws -> MobileVerifyResponse {
        // Defense-in-depth Air-Gap Guard: Level 0 Anchor must never be submitted for OOB login.
        if let persona, persona.isRootAnchor {
            throw EnclaveError.rootAnchorRestricted
        }
        
        var endpoint = idpOrigin
        if !endpoint.path.hasSuffix("/auth/mobile-verify/") {
            endpoint = endpoint.appendingPathComponent("auth/mobile-verify/")
        }
        
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        
        let payload = MobileVerifyRequest.build(
            vp: presentation,
            challenge: challenge,
            persona: persona
        )
        request.httpBody = try JSONEncoder().encode(payload)
        
        let (data, response) = try await session.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw EnclaveError.idpServerRejected(statusCode: -1, message: "Invalid non-HTTP response")
        }
        
        switch httpResponse.statusCode {
        case 200:
            let decoded = try JSONDecoder().decode(MobileVerifyResponse.self, from: data)
            return decoded
        case 400:
            throw EnclaveError.challengeExpired
        case 401:
            throw EnclaveError.signatureMismatch
        case 403:
            let bodyString = String(data: data, encoding: .utf8) ?? "Access blocked"
            throw EnclaveError.airlockBlocked(bodyString)
        default:
            let bodyString = String(data: data, encoding: .utf8) ?? "HTTP \(httpResponse.statusCode)"
            throw EnclaveError.idpServerRejected(statusCode: httpResponse.statusCode, message: bodyString)
        }
    }
}
