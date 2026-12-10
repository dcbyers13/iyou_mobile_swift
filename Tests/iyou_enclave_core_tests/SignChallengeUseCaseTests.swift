import Testing
import Foundation
@testable import iyou_enclave_core

/// Mock IdP Verify Client simulating HTTP 200, 400, 401, 403 responses and capturing RFC-007 payloads.
final class MockIdpVerifyClient: IdpVerifyClientProtocol, @unchecked Sendable {
    var responseMode: ResponseMode = .success
    private(set) var lastReceivedRequest: MobileVerifyRequest?
    private(set) var lastReceivedPersona: Persona?
    
    enum ResponseMode {
        case success
        case expiredOrReplayed400
        case signatureMismatch401
        case airlockBlocked403
    }
    
    func verify(
        idpOrigin: URL,
        presentation: VerifiablePresentation,
        challenge: String,
        persona: Persona?
    ) async throws -> MobileVerifyResponse {
        self.lastReceivedPersona = persona
        self.lastReceivedRequest = MobileVerifyRequest.build(
            vp: presentation,
            challenge: challenge,
            persona: persona
        )
        switch responseMode {
        case .success:
            return MobileVerifyResponse(solved: true)
        case .expiredOrReplayed400:
            throw EnclaveError.challengeExpired
        case .signatureMismatch401:
            throw EnclaveError.signatureMismatch
        case .airlockBlocked403:
            throw EnclaveError.airlockBlocked("System gate enabled: RFC-002 invitation required.")
        }
    }
}

/// Thread-safe URLProtocol stub to capture exact outbound JSON POST bodies from `IdpVerifyClient`.
private final class CapturingURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var capturedBodies: [String: Data] = [:]
    
    static func clearCapturedBody(for challengeKey: String) {
        lock.lock()
        capturedBodies.removeValue(forKey: challengeKey)
        lock.unlock()
    }
    
    static func capturedBody(for challengeKey: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return capturedBodies[challengeKey]
    }
    
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    
    override func startLoading() {
        var bodyData = request.httpBody
        if bodyData == nil, let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            let bufferSize = 4096
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
            defer {
                buffer.deallocate()
                stream.close()
            }
            while stream.hasBytesAvailable {
                let count = stream.read(buffer, maxLength: bufferSize)
                if count > 0 {
                    data.append(buffer, count: count)
                } else {
                    break
                }
            }
            bodyData = data
        }
        
        if let bodyData,
           let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
           let challenge = json["challenge"] as? String {
            Self.lock.lock()
            Self.capturedBodies[challenge] = bodyData
            Self.lock.unlock()
        }
        
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://idp.iyou.me/auth/mobile-verify/")!,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{\"solved\":true}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    
    override func stopLoading() {}
}

@Suite("SignChallengeUseCase Tests")
struct SignChallengeUseCaseTests {
    
    private static let sampleSecp256k1HexUpper = "0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF"
    private static let sampleSecp256k1HexLower = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    
    private func makeSampleVP(holder: String, challenge: String = "ch-test-123") -> VerifiablePresentation {
        let proof = PresentationProof(
            created: "2026-12-09T18:00:00Z",
            verificationMethod: "\(holder)#\(holder)",
            challenge: challenge,
            proofValue: "zMockSig123"
        )
        return VerifiablePresentation(
            holder: holder,
            challenge: challenge,
            issuer: holder,
            proof: proof
        )
    }
    
    private func encodeToJSONObject(_ request: MobileVerifyRequest) throws -> [String: Any] {
        let data = try JSONEncoder().encode(request)
        let obj = try JSONSerialization.jsonObject(with: data)
        return try #require(obj as? [String: Any])
    }
    
    func setupUseCase() async throws -> (SignChallengeUseCase, EnclaveSessionManager, MockIdpVerifyClient) {
        let sessionManager = EnclaveSessionManager(defaultGraceWindow: .fiveMinutes)
        let seedStore = MockSeedStore()
        let dummy = [UInt8](repeating: 0x99, count: 32)
        let seed = SecureSeedBuffer(bytes: dummy)
        try await sessionManager.storeSeed(seed, to: seedStore)
        
        let bridge = DeterministicMockDidRustBridge()
        let idpClient = MockIdpVerifyClient()
        let useCase = SignChallengeUseCase(
            sessionManager: sessionManager,
            cryptoBridge: bridge,
            idpClient: idpClient
        )
        return (useCase, sessionManager, idpClient)
    }
    
    @Test("Level 0 Root Anchor signing is strictly restricted")
    func testRootAnchorRestricted() async throws {
        let (useCase, _, _) = try await setupUseCase()
        
        let rootAnchorPersona = Persona(
            level: 0,
            index: 0,
            didKey: "did:key:z6MkRootAnchor",
            label: "Root Master",
            nostrPubkeyHex: Self.sampleSecp256k1HexLower
        )
        let challenge = AuthChallenge(
            challengeId: UUID(),
            idpOrigin: URL(string: "https://idp.iyou.me")!
        )
        
        do {
            _ = try await useCase.execute(challenge: challenge, persona: rootAnchorPersona)
            Issue.record("Expected rootAnchorRestricted error")
        } catch let error as EnclaveError {
            #expect(error == .rootAnchorRestricted)
        }
    }
    
    @Test("Level 1 Public Persona signs challenge successfully and forwards RFC-007 fields")
    func testLevel1PublicPersonaSigningSuccess() async throws {
        let (useCase, _, idpClient) = try await setupUseCase()
        idpClient.responseMode = .success
        
        let publicPersona = Persona(
            level: 1,
            index: 1,
            didKey: "did:key:z6MkPublicPersona",
            label: "Public Persona",
            nostrPubkeyHex: Self.sampleSecp256k1HexUpper
        )
        let challenge = AuthChallenge(
            challengeId: UUID(),
            idpOrigin: URL(string: "https://idp.iyou.me")!
        )
        
        let response = try await useCase.execute(challenge: challenge, persona: publicPersona)
        #expect(response.solved == true)
        #expect(idpClient.lastReceivedRequest?.nostrPubkeyHex == Self.sampleSecp256k1HexLower)
        #expect(idpClient.lastReceivedRequest?.derivationLevel == 1)
    }
    
    @Test("RFC-007 Payload Builder: matching L1 and L2 personas attach lowercased 64-hex nostr_pubkey_hex and integer derivation_level")
    func testPayloadBuilderMatchingL1AndL2Personas() throws {
        let l1Did = "did:key:z6MkPrimaryPersonaL1"
        let l1Persona = Persona(
            level: 1,
            index: 1,
            didKey: l1Did,
            label: "Primary",
            nostrPubkeyHex: "  \(Self.sampleSecp256k1HexUpper)\n"
        )
        let l1Payload = MobileVerifyRequest.build(
            vp: makeSampleVP(holder: l1Did, challenge: "ch-l1"),
            challenge: "ch-l1",
            persona: l1Persona
        )
        let l1Json = try encodeToJSONObject(l1Payload)
        #expect(l1Json["nostr_pubkey_hex"] as? String == Self.sampleSecp256k1HexLower)
        #expect(l1Json["derivation_level"] as? Int == 1)
        
        let l2Did = "did:key:z6MkAliasPersonaL2"
        let l2Hex = "fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210"
        let l2Persona = Persona(
            level: 2,
            index: 3,
            didKey: l2Did,
            label: "Work Alias",
            nostrPubkeyHex: l2Hex
        )
        let l2Payload = MobileVerifyRequest.build(
            vp: makeSampleVP(holder: l2Did, challenge: "ch-l2"),
            challenge: "ch-l2",
            persona: l2Persona
        )
        let l2Json = try encodeToJSONObject(l2Payload)
        #expect(l2Json["nostr_pubkey_hex"] as? String == l2Hex)
        #expect(l2Json["derivation_level"] as? Int == 2)
    }
    
    @Test("RFC-007 Payload Builder: mismatched DID omits both nostr_pubkey_hex and derivation_level")
    func testPayloadBuilderMismatchedDidOmitsBothFields() throws {
        let persona = Persona(
            level: 1,
            index: 1,
            didKey: "did:key:z6MkPersonaA",
            label: "Persona A",
            nostrPubkeyHex: Self.sampleSecp256k1HexLower
        )
        let vp = makeSampleVP(holder: "did:key:z6MkDifferentHolderB", challenge: "ch-mismatch")
        
        let payload = MobileVerifyRequest.build(vp: vp, challenge: "ch-mismatch", persona: persona)
        #expect(payload.nostrPubkeyHex == nil)
        #expect(payload.derivationLevel == nil)
        
        let json = try encodeToJSONObject(payload)
        #expect(json["nostr_pubkey_hex"] == nil)
        #expect(json["derivation_level"] == nil)
    }
    
    @Test("RFC-007 Payload Builder: Level 0 Anchor is strictly rejected/omitted and derivation_level bounded to 1...4")
    func testPayloadBuilderRejectsL0AndOutOfRangeLevels() throws {
        let l0Did = "did:key:z6MkRootAnchor0"
        let l0ByLevel = Persona(
            level: 0,
            index: 1,
            didKey: l0Did,
            label: "Root",
            nostrPubkeyHex: Self.sampleSecp256k1HexLower
        )
        let l0ByIndex = Persona(
            level: 1,
            index: 0,
            didKey: l0Did,
            label: "Root",
            nostrPubkeyHex: Self.sampleSecp256k1HexLower
        )
        let vp = makeSampleVP(holder: l0Did, challenge: "ch-l0")
        
        for candidate in [l0ByLevel, l0ByIndex] {
            let payload = MobileVerifyRequest.build(vp: vp, challenge: "ch-l0", persona: candidate)
            #expect(payload.nostrPubkeyHex == nil)
            #expect(payload.derivationLevel == nil)
            let json = try encodeToJSONObject(payload)
            #expect(json["nostr_pubkey_hex"] == nil)
            #expect(json["derivation_level"] == nil)
        }
        
        // Out-of-range level (e.g. level 5) must omit derivation_level (strictly 1...4)
        let outOfRangeDid = "did:key:z6MkLevel5"
        let level5 = Persona(
            level: 5,
            index: 5,
            didKey: outOfRangeDid,
            label: "Future Level",
            nostrPubkeyHex: Self.sampleSecp256k1HexLower
        )
        let outOfRangePayload = MobileVerifyRequest.build(
            vp: makeSampleVP(holder: outOfRangeDid, challenge: "ch-l5"),
            challenge: "ch-l5",
            persona: level5
        )
        let outOfRangeJson = try encodeToJSONObject(outOfRangePayload)
        #expect(outOfRangeJson["derivation_level"] == nil)
        #expect(outOfRangeJson["nostr_pubkey_hex"] as? String == Self.sampleSecp256k1HexLower)
    }
    
    @Test("RFC-007 Payload Builder: missing or malformed Secp256k1 key omits nostr_pubkey_hex cleanly without Ed25519 derivation")
    func testPayloadBuilderFailOpenForMissingOrMalformedPubkey() throws {
        let did = "did:key:z6MkhaXgBZDvotDkL5257faiztiGiC2QtKLGpbnnEGta2doK"
        let malformedKeys: [String?] = [
            nil,
            "",
            "   ",
            "abcdef0123456789", // too short
            String(repeating: "a", count: 63),
            String(repeating: "a", count: 65),
            String(repeating: "g", count: 64), // non-hex
            "0x" + String(repeating: "a", count: 62), // prefix invalid
            "npub1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqsut27" // bech32, not hex
        ]
        
        for rawKey in malformedKeys {
            let legacyPersona = Persona(
                level: 1,
                index: 1,
                didKey: did,
                label: "Legacy Persona",
                nostrPubkeyHex: rawKey
            )
            let payload = MobileVerifyRequest.build(
                vp: makeSampleVP(holder: did, challenge: "ch-legacy"),
                challenge: "ch-legacy",
                persona: legacyPersona
            )
            #expect(payload.nostrPubkeyHex == nil)
            #expect(payload.derivationLevel == 1)
            
            let json = try encodeToJSONObject(payload)
            #expect(json["nostr_pubkey_hex"] == nil)
            #expect(json["derivation_level"] as? Int == 1)
        }
    }
    
    @Test("IdpVerifyClient wire POST serializes RFC-007 fields and blocks L0 directly")
    func testIdpVerifyClientWireSerializationAndL0Guard() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CapturingURLProtocol.self]
        let session = URLSession(configuration: config)
        let client = IdpVerifyClient(session: session)
        let origin = URL(string: "https://idp.iyou.me")!
        
        // 1. Direct L0 submission must throw rootAnchorRestricted
        let l0 = Persona(
            level: 0,
            index: 0,
            didKey: "did:key:z6MkRootBlocked",
            label: "Root Anchor",
            nostrPubkeyHex: Self.sampleSecp256k1HexLower
        )
        do {
            _ = try await client.verify(
                idpOrigin: origin,
                presentation: makeSampleVP(holder: l0.didKey, challenge: "ch-l0-wire"),
                challenge: "ch-l0-wire",
                persona: l0
            )
            Issue.record("Expected rootAnchorRestricted from IdpVerifyClient for L0 persona")
        } catch let err as EnclaveError {
            #expect(err == .rootAnchorRestricted)
        }
        
        // 2. Valid L2 persona forwards lowercased nostr_pubkey_hex & derivation_level=2
        let chValid = "ch-wire-valid-\(UUID().uuidString)"
        CapturingURLProtocol.clearCapturedBody(for: chValid)
        let l2 = Persona(
            level: 2,
            index: 2,
            didKey: "did:key:z6MkWireL2",
            label: "Gaming",
            nostrPubkeyHex: Self.sampleSecp256k1HexUpper
        )
        let resValid = try await client.verify(
            idpOrigin: origin,
            presentation: makeSampleVP(holder: l2.didKey, challenge: chValid),
            challenge: chValid,
            persona: l2
        )
        #expect(resValid.solved == true)
        let capturedValidData = try #require(CapturingURLProtocol.capturedBody(for: chValid))
        let capturedValidJson = try #require(JSONSerialization.jsonObject(with: capturedValidData) as? [String: Any])
        #expect(capturedValidJson["nostr_pubkey_hex"] as? String == Self.sampleSecp256k1HexLower)
        #expect(capturedValidJson["derivation_level"] as? Int == 2)
        
        // 3. Legacy L1 persona without nostr_pubkey_hex omits the key cleanly without blocking login
        let chLegacy = "ch-wire-legacy-\(UUID().uuidString)"
        CapturingURLProtocol.clearCapturedBody(for: chLegacy)
        let legacyL1 = Persona(
            level: 1,
            index: 1,
            didKey: "did:key:z6MkWireLegacyL1",
            label: "Legacy Primary",
            nostrPubkeyHex: nil
        )
        let resLegacy = try await client.verify(
            idpOrigin: origin,
            presentation: makeSampleVP(holder: legacyL1.didKey, challenge: chLegacy),
            challenge: chLegacy,
            persona: legacyL1
        )
        #expect(resLegacy.solved == true)
        let capturedLegacyData = try #require(CapturingURLProtocol.capturedBody(for: chLegacy))
        let capturedLegacyJson = try #require(JSONSerialization.jsonObject(with: capturedLegacyData) as? [String: Any])
        #expect(capturedLegacyJson["nostr_pubkey_hex"] == nil)
        #expect(capturedLegacyJson["derivation_level"] as? Int == 1)
    }
    
    @Test("RFC-007 canonical persona level and trust circle labels")
    func testRfc007CanonicalLexiconLabels() {
        #expect(Persona(level: 0, index: 0, didKey: "did:key:z6Mk0", label: "Root").rfc007LevelLabel == "L0 Anchor")
        #expect(Persona(level: 1, index: 1, didKey: "did:key:z6Mk1", label: "Main").rfc007LevelLabel == "L1 Primary")
        #expect(Persona(level: 2, index: 2, didKey: "did:key:z6Mk2", label: "Work").rfc007LevelLabel == "L2 Alias")
        #expect(Persona(level: 3, index: 3, didKey: "did:key:z6Mk3", label: "Role").rfc007LevelLabel == "L3 Accredited Role")
        #expect(Persona(level: 4, index: 4, didKey: "did:key:z6Mk4", label: "Shop").rfc007LevelLabel == "L4 Commerce")
        
        #expect(PeerTrustLevel.level0.badge == "Inner Circle · 0")
        #expect(PeerTrustLevel.level0_5.badge == "Trusted Alliance · 0.5")
        #expect(PeerTrustLevel.level1.badge == "Peer · 1")
    }
    
    @Test("Expired challenge rejection")
    func testExpiredChallengeRejection() async throws {
        let (useCase, _, _) = try await setupUseCase()
        let publicPersona = Persona(level: 1, index: 1, didKey: "did:key:z6MkPublicPersona", label: "Public Persona")
        
        let expiredChallenge = AuthChallenge(
            challengeId: UUID(),
            idpOrigin: URL(string: "https://idp.iyou.me")!,
            createdAt: Date().addingTimeInterval(-305)
        )
        
        do {
            _ = try await useCase.execute(challenge: expiredChallenge, persona: publicPersona)
            Issue.record("Expected challengeExpired error")
        } catch let error as EnclaveError {
            #expect(error == .challengeExpired)
        }
    }
    
    @Test("IdP HTTP 400 replay or expiry mapping")
    func testIdp400Mapping() async throws {
        let (useCase, _, idpClient) = try await setupUseCase()
        idpClient.responseMode = .expiredOrReplayed400
        
        let publicPersona = Persona(level: 1, index: 1, didKey: "did:key:z6MkPublicPersona", label: "Public Persona")
        let challenge = AuthChallenge(challengeId: UUID(), idpOrigin: URL(string: "https://idp.iyou.me")!)
        
        do {
            _ = try await useCase.execute(challenge: challenge, persona: publicPersona)
            Issue.record("Expected error")
        } catch let error as EnclaveError {
            #expect(error == .challengeExpired)
        }
    }
    
    @Test("IdP HTTP 401 signature mismatch mapping")
    func testIdp401SignatureMismatchMapping() async throws {
        let (useCase, _, idpClient) = try await setupUseCase()
        idpClient.responseMode = .signatureMismatch401
        
        let publicPersona = Persona(level: 1, index: 1, didKey: "did:key:z6MkPublicPersona", label: "Public Persona")
        let challenge = AuthChallenge(challengeId: UUID(), idpOrigin: URL(string: "https://idp.iyou.me")!)
        
        do {
            _ = try await useCase.execute(challenge: challenge, persona: publicPersona)
            Issue.record("Expected error")
        } catch let error as EnclaveError {
            #expect(error == .signatureMismatch)
        }
    }
    
    @Test("IdP HTTP 403 Pre-Launch Airlock gate mapping")
    func testIdp403AirlockBlockedMapping() async throws {
        let (useCase, _, idpClient) = try await setupUseCase()
        idpClient.responseMode = .airlockBlocked403
        
        let publicPersona = Persona(level: 1, index: 1, didKey: "did:key:z6MkPublicPersona", label: "Public Persona")
        let challenge = AuthChallenge(challengeId: UUID(), idpOrigin: URL(string: "https://idp.iyou.me")!)
        
        do {
            _ = try await useCase.execute(challenge: challenge, persona: publicPersona)
            Issue.record("Expected error")
        } catch let error as EnclaveError {
            guard case .airlockBlocked = error else {
                Issue.record("Expected .airlockBlocked error")
                return
            }
        }
    }
}
