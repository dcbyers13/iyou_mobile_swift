import Testing
import Foundation
@testable import iyou_enclave_core

/// Mock IdP Verify Client specifically for Milestone 3 End-to-End Handshake tests.
actor HandshakeMockIdpClient: IdpVerifyClientProtocol {
    enum Mode: Sendable {
        case returnSuccess
        case fail400Expired
        case fail401BadSignature
        case fail403AirlockGate
    }
    
    var mode: Mode = .returnSuccess
    private(set) var lastReceivedPresentation: VerifiablePresentation?
    private(set) var lastReceivedChallenge: String?
    private(set) var lastReceivedRequest: MobileVerifyRequest?
    
    func setMode(_ newMode: Mode) {
        self.mode = newMode
    }
    
    func verify(
        idpOrigin: URL,
        presentation: VerifiablePresentation,
        challenge: String,
        persona: Persona?
    ) async throws -> MobileVerifyResponse {
        self.lastReceivedPresentation = presentation
        self.lastReceivedChallenge = challenge
        self.lastReceivedRequest = MobileVerifyRequest.build(
            vp: presentation,
            challenge: challenge,
            persona: persona
        )
        
        switch mode {
        case .returnSuccess:
            return MobileVerifyResponse(solved: true)
        case .fail400Expired:
            throw EnclaveError.challengeExpired
        case .fail401BadSignature:
            throw EnclaveError.signatureMismatch
        case .fail403AirlockGate:
            throw EnclaveError.airlockBlocked("Pre-Launch Sovereign Airlock active. Valid invite token required.")
        }
    }
}

@Suite("Milestone 3 End-to-End Handshake Tests")
struct Milestone3HandshakeTests {
    
    private func makeStore(
        idpClient: HandshakeMockIdpClient = HandshakeMockIdpClient()
    ) -> (EnclaveStore, MockSeedStore, MockBiometricAuthenticator, LiveDidRustBridge, HandshakeMockIdpClient) {
        let seedStore = MockSeedStore()
        let authenticator = MockBiometricAuthenticator()
        let cryptoBridge = LiveDidRustBridge()
        let sessionManager = EnclaveSessionManager(defaultGraceWindow: .fiveMinutes)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let personaCacheStore = PersonaCacheStore(fileUrl: tempDir.appendingPathComponent("personas.json"))
        let contactStore = ContactStore(fileUrl: tempDir.appendingPathComponent("contacts.json"))
        let outboxStore = HomeSyncOutboxStore(fileUrl: tempDir.appendingPathComponent("outbox.json"))
        
        let store = EnclaveStore(
            sessionManager: sessionManager,
            seedStore: seedStore,
            authenticator: authenticator,
            cryptoBridge: cryptoBridge,
            idpClient: idpClient,
            contactStore: contactStore,
            personaCacheStore: personaCacheStore,
            homeSyncOutboxStore: outboxStore
        )
        return (store, seedStore, authenticator, cryptoBridge, idpClient)
    }
    
    @Test("Onboarding: checkInitialization starts uninitialized, createNewEnclave derives L1 & L2 personas")
    func testOnboardingLifecycle() async throws {
        let (store, seedStore, _, _, _) = makeStore()
        
        // 1. Initial pre-flight check without seed
        await store.dispatch(.checkInitialization)
        var state = await store.getState()
        #expect(state.status == .uninitialized)
        #expect(await seedStore.hasSeed() == false)
        
        // 2. Create sovereign enclave
        await store.dispatch(.createNewEnclave)
        state = await store.getState()
        
        #expect(await seedStore.hasSeed() == true)
        if case .unlocked = state.status {
            // Success
        } else {
            Issue.record("Expected state.status to be .unlocked, got \(state.status)")
        }
        
        // 3. Verify Project Zero Personas
        #expect(state.availablePersonas.count == 2)
        #expect(state.availablePersonas.allSatisfy { $0.level != 0 && $0.index != 0 })
        #expect(state.activePersona.level == 1)
        #expect(state.activePersona.didKey.hasPrefix("did:key:z6Mk"))
        #expect(state.availablePersonas[1].level == 2)
        #expect(state.availablePersonas[1].didKey.hasPrefix("did:key:z6Mk"))
    }
    
    @Test("Level 0 Root Anchor restriction guard")
    func testLevel0RootAnchorRestriction() async throws {
        let (store, _, _, _, _) = makeStore()
        await store.dispatch(.createNewEnclave)
        
        let level0 = Persona(level: 0, index: 0, didKey: "did:key:z6MkRootAnchor", label: "Master Anchor")
        await store.dispatch(.selectPersona(level0))
        
        let state = await store.getState()
        #expect(state.error == .rootAnchorRestricted)
        #expect(state.activePersona.level == 1) // Did not change
    }
    
    @Test("Live OOB challenge approval and HTTP 200 sovereign tier promotion")
    func testEndToEndChallengeApprovalSuccess() async throws {
        let idpClient = HandshakeMockIdpClient()
        let nextDestination = URL(string: "https://iyou.me/dashboard")!
        await idpClient.setMode(.returnSuccess)
        
        let (store, _, _, _, _) = makeStore(idpClient: idpClient)
        await store.dispatch(.createNewEnclave)
        
        // Ingest iyouauth:// URI (with base64 encoded next URL per wire spec)
        let chUuid = UUID()
        let nextBase64 = Data(nextDestination.absoluteString.utf8).base64EncodedString()
        let uriString = "iyouauth://sign?ch=\(chUuid.uuidString)&url=https://idp.iyou.me&next=\(nextBase64)"
        await store.dispatch(.handleScannedUri(uriString))
        
        var state = await store.getState()
        guard let challenge = state.pendingChallenge else {
            Issue.record("Expected pendingChallenge to be populated")
            return
        }
        #expect(challenge.challengeId == chUuid)
        #expect(challenge.idpOrigin.absoluteString == "https://idp.iyou.me")
        #expect(challenge.nextUrl == nextDestination)
        
        // Approve & Sign with Active Persona (Level 1)
        await store.dispatch(.approveChallenge(challenge, state.activePersona))
        state = await store.getState()
        
        #expect(state.pendingChallenge == nil)
        #expect(state.error == nil)
        #expect(state.status == .challengeSuccess(nextUrl: nextDestination))
        
        // Verify the presentation was signed using real did_rust Ed25519 VP
        let recordedPresentation = await idpClient.lastReceivedPresentation
        #expect(recordedPresentation != nil)
        #expect(recordedPresentation?.holder == state.activePersona.didKey)
        #expect(recordedPresentation?.proof.proofValue.isEmpty == false)
        
        // Verify RFC-007 Secp256k1 nostr_pubkey_hex & derivation_level forwarded
        let recordedRequest = await idpClient.lastReceivedRequest
        #expect(recordedRequest?.derivationLevel == 1)
        let forwardedHex = try #require(recordedRequest?.nostrPubkeyHex)
        #expect(forwardedHex == state.activePersona.nostrPubkeyHex)
        #expect(Persona.normalizedNostrPubkeyHex(forwardedHex) == forwardedHex)
        
        // Dismiss challenge success
        await store.dispatch(.dismissChallengeSuccess)
        state = await store.getState()
        #expect(state.status == .locked)
    }
    
    @Test("IdP HTTP 403 Pre-Launch Airlock gate response mapping")
    func testPreLaunchAirlockGateHttp403Mapping() async throws {
        let idpClient = HandshakeMockIdpClient()
        await idpClient.setMode(.fail403AirlockGate)
        
        let (store, _, _, _, _) = makeStore(idpClient: idpClient)
        await store.dispatch(.createNewEnclave)
        
        let chUuid = UUID()
        let uriString = "iyouauth://sign?ch=\(chUuid.uuidString)&url=https://idp.iyou.me"
        await store.dispatch(.handleScannedUri(uriString))
        
        let state = await store.getState()
        guard let challenge = state.pendingChallenge else {
            Issue.record("Expected pendingChallenge to be populated")
            return
        }
        
        await store.dispatch(.approveChallenge(challenge, state.activePersona))
        let afterState = await store.getState()
        
        if case .airlockBlocked(let reason) = afterState.error {
            #expect(reason.contains("Pre-Launch Sovereign Airlock active"))
        } else {
            Issue.record("Expected .airlockBlocked error, got \(String(describing: afterState.error))")
        }
    }
    
    @Test("Background transition purges volatile session memory")
    func testBackgroundTransitionPurgesMemory() async throws {
        let (store, _, _, _, _) = makeStore()
        await store.dispatch(.createNewEnclave)
        
        #expect(await store.sessionManager.isUnlocked() == true)
        
        await store.dispatch(.purgeMemory)
        let state = await store.getState()
        
        #expect(await store.sessionManager.isUnlocked() == false)
        #expect(state.status == .locked)
        #expect(state.statusMessage == "Volatile Seed Purged")
    }
    
    @Test("Airlock RFC-002 invite inspection and verification")
    func testAirlockInviteInspection() async throws {
        let (store, _, _, _, _) = makeStore()
        await store.dispatch(.createNewEnclave)
        
        let inviteUrl = "https://iyou.me/airlock/?invite=inv_liveAirlockTestToken"
        await store.dispatch(.handleScannedUri(inviteUrl))
        
        var state = await store.getState()
        guard let invite = state.pendingInvite else {
            Issue.record("Expected pendingInvite to be populated")
            return
        }
        #expect(invite.rawToken == "inv_liveAirlockTestToken")
        
        await store.dispatch(.redeemInvite(invite))
        state = await store.getState()
        #expect(state.pendingInvite == nil)
        #expect(state.error == nil)
        #expect(state.statusMessage?.contains("Airlock Token Verified") == true)
    }
}
