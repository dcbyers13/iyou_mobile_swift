import Foundation

/// Frame 1 desktop pairing parameters.
public struct DesktopPairingFrame: Sendable, Equatable {
    public let frameId: String
    public let desktopX25519Hex: String
    public let nonceHex: String
    public let relayUrl: URL
    public let rawUri: String
    
    public init(
        frameId: String,
        desktopX25519Hex: String,
        nonceHex: String,
        relayUrl: URL = URL(string: "wss://relay.iyou.me")!,
        rawUri: String
    ) {
        self.frameId = frameId
        self.desktopX25519Hex = desktopX25519Hex
        self.nonceHex = nonceHex
        self.relayUrl = relayUrl
        self.rawUri = rawUri
    }
}

/// Frame 3 sealed desktop pairing envelope payload.
public struct SealedPairingPayload: Sendable, Equatable {
    public let frameId: String
    public let deviceDid: String
    public let ivB64: String
    public let ciphertextB64: String
    public let rawUri: String
    
    public init(
        frameId: String,
        deviceDid: String,
        ivB64: String,
        ciphertextB64: String,
        rawUri: String
    ) {
        self.frameId = frameId
        self.deviceDid = deviceDid
        self.ivB64 = ivB64
        self.ciphertextB64 = ciphertextB64
        self.rawUri = rawUri
    }
}

/// Parsed routing destination from an inbound URI.
public enum ParsedRoute: Sendable, Equatable {
    case authChallenge(AuthChallenge)
    case airlockInvite(AirlockInvite)
    case pairing(payload: String)
    case pairingFrame1(DesktopPairingFrame)
    case pairingFrame3(SealedPairingPayload)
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
        
        // 2. Desktop Pairing Scheme: iyoupair:// or iyouhome://pair or iyouhome://pair-sealed or iyouauth://pair
        if components.scheme == "iyouhome" {
            let isSealed = components.host == "pair-sealed" || components.path == "/pair-sealed" || components.path == "pair-sealed"
            if isSealed {
                let frameId = components.queryItems?.first(where: { $0.name == "frame_id" })?.value ?? ""
                let did = components.queryItems?.first(where: { $0.name == "did" || $0.name == "device_did" })?.value ?? ""
                let iv = components.queryItems?.first(where: { $0.name == "iv" || $0.name == "iv_b64" })?.value ?? ""
                let ct = components.queryItems?.first(where: { $0.name == "ct" || $0.name == "ciphertext" || $0.name == "ciphertext_b64" })?.value ?? ""
                let payload = SealedPairingPayload(frameId: frameId, deviceDid: did, ivB64: iv, ciphertextB64: ct, rawUri: url.absoluteString)
                return .pairingFrame3(payload)
            }
            
            let isPair = components.host == "pair" || components.path == "/pair" || components.path == "pair"
            if isPair {
                let hasCiphertext = components.queryItems?.contains(where: { $0.name == "ct" || $0.name == "ciphertext" || $0.name == "ciphertext_b64" }) ?? false
                let frameId = components.queryItems?.first(where: { $0.name == "frame_id" })?.value ?? ""
                let x25519 = components.queryItems?.first(where: { $0.name == "x25519" || $0.name == "desktop_x25519" })?.value ?? ""
                let nonce = components.queryItems?.first(where: { $0.name == "nonce" })?.value ?? ""
                let relayStr = components.queryItems?.first(where: { $0.name == "relay" })?.value ?? "wss://relay.iyou.me"
                let relayUrl = URL(string: relayStr) ?? URL(string: "wss://relay.iyou.me")!
                
                if !hasCiphertext && !frameId.isEmpty && !x25519.isEmpty && !nonce.isEmpty {
                    let frame = DesktopPairingFrame(
                        frameId: frameId,
                        desktopX25519Hex: x25519,
                        nonceHex: nonce,
                        relayUrl: relayUrl,
                        rawUri: url.absoluteString
                    )
                    return .pairingFrame1(frame)
                }
                return .pairing(payload: url.absoluteString)
            }
        }
        
        if components.scheme == "iyoupair" || (components.scheme == "iyouauth" && components.host == "pair") {
            return .pairing(payload: url.absoluteString)
        }
        
        // 3. Custom Scheme: iyouauth://sign?ch=<uuid>&url=<origin>&next=<base64>
        if components.scheme == "iyouauth" {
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
