import Foundation

/// Parsed routing destination from an inbound URI.
public enum ParsedRoute: Sendable, Equatable {
    case authChallenge(AuthChallenge)
    case airlockInvite(AirlockInvite)
    case pairing(payload: String)
    case unrecognized(URL)
}

/// Deterministic parser for `iyouauth://sign` and Universal Links `https://iyou.me/airlock/`.
public struct DeepLinkRouter: Sendable {
    public init() {}
    
    /// Parse an inbound URL into a typed enclave route.
    public func parse(url: URL) throws -> ParsedRoute {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
            throw EnclaveError.invalidChallengeUri("Malformed URL")
        }
        
        // 1. Universal Link: https://iyou.me/airlock/?invite=<token>
        if components.host == "iyou.me" && components.path.contains("airlock") {
            guard let inviteToken = components.queryItems?.first(where: { $0.name == "invite" })?.value,
                  !inviteToken.isEmpty else {
                throw EnclaveError.invalidChallengeUri("Missing 'invite' parameter in airlock URL")
            }
            let invite = AirlockInvite(
                rawToken: inviteToken,
                sponsorDid: "did:key:pendingInspection",
                issuedAt: Date(),
                expiresAt: Date().addingTimeInterval(86400 * 7)
            )
            return .airlockInvite(invite)
        }
        
        // 2. Desktop Pairing Scheme: iyoupair:// or iyouhome://pair or iyouauth://pair
        if components.scheme == "iyoupair" || (components.scheme == "iyouhome" && (components.host == "pair" || components.path == "/pair" || components.path == "pair")) {
            return .pairing(payload: url.absoluteString)
        }
        
        // 3. Custom Scheme: iyouauth://sign?ch=<uuid>&url=<origin>&next=<base64>
        if components.scheme == "iyouauth" {
            if components.host == "pair" {
                return .pairing(payload: url.absoluteString)
            }
            guard components.host == "sign" else {
                throw EnclaveError.invalidChallengeUri("Unsupported host: \(components.host ?? "nil")")
            }
            
            guard let chString = components.queryItems?.first(where: { $0.name == "ch" })?.value,
                  let challengeUuid = UUID(uuidString: chString) else {
                throw EnclaveError.invalidChallengeUri("Missing or malformed 'ch' UUID parameter")
            }
            
            guard let urlString = components.queryItems?.first(where: { $0.name == "url" })?.value,
                  let originUrl = URL(string: urlString) else {
                throw EnclaveError.invalidChallengeUri("Missing or malformed 'url' parameter")
            }
            
            // Validate origin scheme: HTTPS required, except localhost / 127.0.0.1 / 10.0.2.2 in DEBUG
            try validateOrigin(originUrl)
            
            // Parse next URL (base64 encoded or direct URL)
            var nextUrl: URL? = nil
            if let nextParam = components.queryItems?.first(where: { $0.name == "next" })?.value {
                if let decodedData = Data(base64Encoded: nextParam),
                   let nextDecodedString = String(data: decodedData, encoding: .utf8),
                   let url = URL(string: nextDecodedString) {
                    nextUrl = url
                } else if let url = URL(string: nextParam) {
                    nextUrl = url
                }
            }
            
            let challenge = AuthChallenge(
                challengeId: challengeUuid,
                idpOrigin: originUrl,
                nextUrl: nextUrl,
                createdAt: Date(),
                ttlSeconds: 300.0
            )
            return .authChallenge(challenge)
        }
        
        return .unrecognized(url)
    }
    
    private func validateOrigin(_ url: URL) throws {
        guard let scheme = url.scheme?.lowercased() else {
            throw EnclaveError.invalidOrigin("Missing URL scheme")
        }
        
        if scheme == "https" {
            return
        }
        
        if scheme == "http" {
            #if DEBUG
            let allowedHosts = ["127.0.0.1", "localhost", "10.0.2.2"]
            if let host = url.host?.lowercased(), allowedHosts.contains(host) {
                return
            }
            #endif
            throw EnclaveError.invalidOrigin("HTTP origins are forbidden: \(url.absoluteString). HTTPS required.")
        }
        
        throw EnclaveError.invalidOrigin("Unsupported scheme: \(scheme)")
    }
}
