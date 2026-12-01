import Foundation

/// Frame 1 desktop pairing parameters.
public struct DesktopPairingFrame: Sendable, Equatable {
    public let frameId: String
    public let desktopX25519Hex: String
    public let nonceHex: String
    public let relayUrl: URL
    public let rawUri: String
    public let homeDid: String?
    
    public init(
        frameId: String,
        desktopX25519Hex: String,
        nonceHex: String,
        relayUrl: URL = URL(string: "wss://relay.iyou.me")!,
        rawUri: String,
        homeDid: String? = nil
    ) {
        self.frameId = frameId
        self.desktopX25519Hex = desktopX25519Hex
        self.nonceHex = nonceHex
        self.relayUrl = relayUrl
        self.rawUri = rawUri
        self.homeDid = homeDid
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

/// Inbound public contact QR / deep link proposal.
public struct InboundContactProposal: Sendable, Equatable {
    public let did: String
    public let nostrPubkeyHex: String?
    public let name: String
    public let level: Int
    public let version: Int
    public let rawUri: String
    public let handle: String?
    public let nip05: String?
    
    public init(
        did: String,
        nostrPubkeyHex: String? = nil,
        name: String,
        level: Int = 1,
        version: Int = 1,
        rawUri: String,
        handle: String? = nil,
        nip05: String? = nil
    ) {
        self.did = did
        self.nostrPubkeyHex = nostrPubkeyHex
        self.name = name
        self.level = level
        self.version = version
        self.rawUri = rawUri
        self.handle = handle
        self.nip05 = nip05
    }
}

/// Inbound Verifiable Credential import proposal.
public struct CredentialImportProposal: Sendable, Equatable {
    public let vcJson: String
    public let rawUri: String
    
    public init(vcJson: String, rawUri: String) {
        self.vcJson = vcJson
        self.rawUri = rawUri
    }
}

/// Inbound Verifiable Credential presentation request.
public struct CredentialPresentationRequest: Sendable, Equatable {
    public let challenge: String
    public let credentialType: String
    public let callbackUrl: URL
    public let rawUri: String
    
    public init(challenge: String, credentialType: String, callbackUrl: URL, rawUri: String) {
        self.challenge = challenge
        self.credentialType = credentialType
        self.callbackUrl = callbackUrl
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
    case contactAdd(InboundContactProposal)
    case disclosureCard(cardJson: String)
    case dependentBundle(DependentProvisioningBundle)
    case credentialImport(CredentialImportProposal)
    case credentialPresentation(CredentialPresentationRequest)
    case recoveryShard(bundle: String)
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
                let homeDid = components.queryItems?.first(where: { $0.name == "home_did" || $0.name == "desktop_did" || $0.name == "did" })?.value
                
                if !hasCiphertext && !frameId.isEmpty && !x25519.isEmpty && !nonce.isEmpty {
                    let frame = DesktopPairingFrame(
                        frameId: frameId,
                        desktopX25519Hex: x25519,
                        nonceHex: nonce,
                        relayUrl: relayUrl,
                        rawUri: url.absoluteString,
                        homeDid: homeDid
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
        
        // 4. One-Tap Public Contact QR / Deep Link:
        // iyoucontact://add?did={did}&pubkey={pubkey}&name={name}&level={level}&ver=1
        // Universal Link: https://chat.iyou.me/?add={did}&... or https://chat.iyou.me/add?...
        if components.scheme == "iyoucontact" || (components.host == "chat.iyou.me" && (components.queryItems?.contains(where: { $0.name == "did" || $0.name == "add" }) ?? false)) {
            let did = components.queryItems?.first(where: { $0.name == "did" })?.value ??
                      components.queryItems?.first(where: { $0.name == "add" })?.value ?? ""
            if !did.isEmpty {
                let name = components.queryItems?.first(where: { $0.name == "name" })?.value ?? "Peer"
                let pubkey = components.queryItems?.first(where: { $0.name == "pubkey" })?.value
                let levelStr = components.queryItems?.first(where: { $0.name == "level" })?.value ?? "1"
                let level = Int(levelStr) ?? 1
                let verStr = components.queryItems?.first(where: { $0.name == "ver" })?.value ?? "1"
                let ver = Int(verStr) ?? 1
                let handle = components.queryItems?.first(where: { $0.name == "handle" })?.value
                let nip05 = components.queryItems?.first(where: { $0.name == "nip05" })?.value
                let proposal = InboundContactProposal(
                    did: did,
                    nostrPubkeyHex: pubkey,
                    name: name,
                    level: level,
                    version: ver,
                    rawUri: url.absoluteString,
                    handle: handle,
                    nip05: nip05
                )
                return .contactAdd(proposal)
            }
        }
        
        // 5. Project Zero Disclosure Card: iyoucard://claim?card=... or https://iyou.me/card?card=...
        if components.scheme == "iyoucard" || (components.host == "iyou.me" && components.path.contains("card")) {
            if let cardParam = components.queryItems?.first(where: { $0.name == "card" || $0.name == "data" })?.value {
                return .disclosureCard(cardJson: cardParam)
            }
        }
        
        // 6. Dependent Leaf Provisioning Bundle:
        // iyouhome://dependent?bundle=... or iyoudependent://import?bundle=... or https://iyou.me/dependent?bundle=...
        if (components.scheme == "iyouhome" && (components.host == "dependent" || components.path.contains("dependent"))) ||
           components.scheme == "iyoudependent" ||
           (components.host == "iyou.me" && components.path.contains("dependent")) {
            if let bundleParam = components.queryItems?.first(where: { $0.name == "bundle" || $0.name == "data" })?.value {
                let jsonString: String
                if let decodedData = Data(base64Encoded: bundleParam),
                   let utf8 = String(data: decodedData, encoding: .utf8),
                   utf8.contains("dependent_id") {
                    jsonString = utf8
                } else {
                    jsonString = bundleParam
                }
                if let data = jsonString.data(using: .utf8),
                   let bundle = try? JSONDecoder().decode(DependentProvisioningBundle.self, from: data) {
                    return .dependentBundle(bundle)
                }
            }
        }
        
        // 7. Verifiable Credential Import: iyoucred://import?vc={base64url_vc_json}
        if components.scheme == "iyoucred" && (components.host == "import" || components.path == "/import" || components.path == "import") {
            if let rawParam = components.queryItems?.first(where: { $0.name == "vc" || $0.name == "data" })?.value {
                let jsonString: String
                var base64 = rawParam
                    .replacingOccurrences(of: "-", with: "+")
                    .replacingOccurrences(of: "_", with: "/")
                while base64.count % 4 != 0 {
                    base64.append("=")
                }
                if let data = Data(base64Encoded: base64),
                   let utf8 = String(data: data, encoding: .utf8),
                   utf8.contains("{") {
                    jsonString = utf8
                } else {
                    jsonString = rawParam
                }
                return .credentialImport(CredentialImportProposal(vcJson: jsonString, rawUri: url.absoluteString))
            }
        }
        
        // 8. Verifiable Credential Presentation Request:
        // iyoucred://present?challenge={nonce}&type={credential_type}&callback={url}
        if components.scheme == "iyoucred" && (components.host == "present" || components.path == "/present" || components.path == "present") {
            guard let challenge = components.queryItems?.first(where: { $0.name == "challenge" || $0.name == "ch" })?.value,
                  !challenge.isEmpty else {
                throw EnclaveError.invalidChallengeUri("Missing challenge in credential presentation request")
            }
            let credType = components.queryItems?.first(where: { $0.name == "type" || $0.name == "credential_type" })?.value ?? "generic"
            guard let callbackStr = components.queryItems?.first(where: { $0.name == "callback" || $0.name == "url" })?.value,
                  let callbackUrl = URL(string: callbackStr) else {
                throw EnclaveError.invalidChallengeUri("Missing or malformed callback URL in presentation request")
            }
            try validateOrigin(callbackUrl)
            return .credentialPresentation(CredentialPresentationRequest(
                challenge: challenge,
                credentialType: credType,
                callbackUrl: callbackUrl,
                rawUri: url.absoluteString
            ))
        }
        
        // 9. Inner Circle social recovery shard: iyourecover://shard?bundle=...
        if components.scheme == "iyourecover" {
            guard let bundle = components.queryItems?.first(where: { $0.name == "bundle" || $0.name == "data" })?.value,
                  !bundle.isEmpty else {
                throw EnclaveError.invalidChallengeUri("Missing 'bundle' parameter in recovery shard URI")
            }
            return .recoveryShard(bundle: bundle)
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
