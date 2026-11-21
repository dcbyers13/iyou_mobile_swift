import Testing
import Foundation
@testable import iyou_enclave_core

@Suite("Milestone 4 Desktop Pairing, Contact Enclave & Relay Tests")
struct Milestone4Tests {
    
    private func makeStore(
        mockRelayStatus: RelayStatus = .connected(latencyMs: 38.0)
    ) -> (EnclaveStore, MockSeedStore, LiveDidRustBridge, DeterministicMockRelayProber, ContactStore) {
        let seedStore = MockSeedStore()
        let authenticator = MockBiometricAuthenticator()
        let cryptoBridge = LiveDidRustBridge()
        let sessionManager = EnclaveSessionManager(defaultGraceWindow: .fiveMinutes)
        let idpClient = HandshakeMockIdpClient()
        let relayProber = DeterministicMockRelayProber(mockStatus: mockRelayStatus)
        let contactStore = ContactStore()
        
        let store = EnclaveStore(
            sessionManager: sessionManager,
            seedStore: seedStore,
            authenticator: authenticator,
            cryptoBridge: cryptoBridge,
            idpClient: idpClient,
            contactStore: contactStore,
            relayProber: relayProber
        )
        return (store, seedStore, cryptoBridge, relayProber, contactStore)
    }
    
    @Test("Desktop pairing: Rust encrypt/decrypt round-trip restores identical Level 1 identity")
    func testDesktopPairingRoundTrip() async throws {
        let (store, seedStore, bridge, _, _) = makeStore()
        
        // 1. Simulate iyou_home desktop generating root seed and pairing envelope
        let originalSeed = bridge.generateRootSeed()
        let pairingPin = "8K4N2P"
        let pairingUri = try bridge.encryptPairingPayload(seed: originalSeed, pin: pairingPin)
        #expect(pairingUri.hasPrefix("iyouhome://pair?") || pairingUri.hasPrefix("iyoupair://v1?"))
        
        // 2. Direct UniFFI decryption check
        let decryptedSeed = try bridge.decryptPairingPayload(payloadUri: pairingUri, pin: pairingPin)
        #expect(decryptedSeed == originalSeed)
        
        // 3. Compare Level 1 persona derivation between original and decrypted seed
        let origBuffer = SecureSeedBuffer(bytes: originalSeed)
        let origL1 = try bridge.derivePersona(rootSeed: origBuffer, index: 1)
        
        let decBuffer = SecureSeedBuffer(bytes: decryptedSeed)
        let decL1 = try bridge.derivePersona(rootSeed: decBuffer, index: 1)
        #expect(decL1.didKey == origL1.didKey)
        
        // 4. Ingest scanned pairing URI into EnclaveStore
        await store.dispatch(.handleScannedUri(pairingUri))
        var state = await store.getState()
        #expect(state.pendingPairingUri == pairingUri)
        
        // 5. Complete desktop pairing with correct PIN
        await store.dispatch(.pairDesktop(payloadUri: pairingUri, pin: pairingPin))
        state = await store.getState()
        
        #expect(state.pendingPairingUri == nil)
        #expect(state.error == nil)
        #expect(await seedStore.hasSeed() == true)
        #expect(state.activePersona.didKey == origL1.didKey)
        if case .unlocked = state.status {
            // Success
        } else {
            Issue.record("Expected state.status to be .unlocked, got \(state.status)")
        }
    }
    
    @Test("Desktop pairing: Wrong PIN is rejected and leaves keychain untouched")
    func testDesktopPairingWrongPinRejection() async throws {
        let (store, seedStore, bridge, _, _) = makeStore()
        
        let originalSeed = bridge.generateRootSeed()
        let pairingUri = try bridge.encryptPairingPayload(seed: originalSeed, pin: "CORRECT")
        
        // Attempt pairing with incorrect PIN
        await store.dispatch(.pairDesktop(payloadUri: pairingUri, pin: "WRONG1"))
        let state = await store.getState()
        
        #expect(await seedStore.hasSeed() == false)
        if case .pairingDecryptionFailed = state.error {
            // Success: expected typed error
        } else {
            Issue.record("Expected .pairingDecryptionFailed, got \(String(describing: state.error))")
        }
    }
    
    @Test("Desktop pairing: iyou_home live QR + 6-character PIN format round-trip via PairDesktopEnclaveUseCase")
    func test_iyou_home_live_qr_pairing_format() async throws {
        let (_, seedStore, bridge, _, _) = makeStore()
        
        // Pinned 6-character verification code matching iyou_home alphabet
        let verificationCode = "VFGDS7"
        let rootSeed = bridge.generateRootSeed()
        
        // Construct canonical iyou_home pairing URI format
        let pairingUri = try bridge.encryptPairingPayload(seed: rootSeed, pin: verificationCode)
        #expect(pairingUri.contains("iyouhome://pair?"))
        #expect(pairingUri.contains("frame_id="))
        #expect(pairingUri.contains("x25519="))
        #expect(pairingUri.contains("nonce="))
        #expect(pairingUri.contains("ct="))
        #expect(pairingUri.contains("ver=1"))
        
        // Verify DeepLinkRouter parses the inbound iyouhome://pair URI
        let router = DeepLinkRouter()
        guard let url = URL(string: pairingUri) else {
            Issue.record("Failed to create URL from pairingUri")
            return
        }
        let route = try router.parse(url: url)
        #expect(route == .pairing(payload: pairingUri))
        
        // Execute PairDesktopEnclaveUseCase
        let useCase = PairDesktopEnclaveUseCase(seedStore: seedStore, cryptoBridge: bridge)
        let persona = try await useCase.execute(payloadUri: pairingUri, pin: verificationCode)
        
        #expect(await seedStore.hasSeed() == true)
        #expect(persona.index == 1)
        #expect(persona.level == 1)
        #expect(persona.didKey.hasPrefix("did:key:z6Mk"))
        
        // Wrong PIN must throw pairingDecryptionFailed
        let freshSeedStore = MockSeedStore()
        let failingUseCase = PairDesktopEnclaveUseCase(seedStore: freshSeedStore, cryptoBridge: bridge)
        await #expect(throws: EnclaveError.self) {
            _ = try await failingUseCase.execute(payloadUri: pairingUri, pin: "000000")
        }
        #expect(await freshSeedStore.hasSeed() == false)
    }
    
    @Test("Sovereign Contact Enclave: schema parity, mutual filter, and JSON import/export")
    func testContactStoreLifecycle() async throws {
        let tempUrl = FileManager.default.temporaryDirectory.appendingPathComponent("test_contacts_\(UUID().uuidString).json")
        let store = ContactStore(fileUrl: tempUrl)
        
        // Initial list empty
        var contacts = await store.listContacts()
        #expect(contacts.isEmpty)
        
        // Add contacts across trust tiers
        let alice = PeerContact(
            peerId: "did:key:z6MkAlicePublicPersona",
            displayName: "Alice Workstation",
            trustLevel: .level0,
            isMutual: true
        )
        let bob = PeerContact(
            peerId: "did:key:z6MkBobSponsorAlliance",
            displayName: "Bob Sponsor",
            trustLevel: .level0_5,
            badge: "Sponsor",
            isMutual: true
        )
        let carol = PeerContact(
            peerId: "did:key:z6MkCarolPeerContact",
            displayName: "Carol Peer",
            trustLevel: .level1,
            isMutual: false
        )
        
        try await store.addContact(alice)
        try await store.addContact(bob)
        try await store.addContact(carol)
        
        contacts = await store.listContacts()
        #expect(contacts.count == 3)
        
        // Mutual contacts filtering
        let mutuals = await store.mutualContacts()
        #expect(mutuals.count == 2)
        #expect(mutuals.contains { $0.peerId == alice.peerId })
        #expect(mutuals.contains { $0.peerId == bob.peerId })
        #expect(!mutuals.contains { $0.peerId == carol.peerId })
        
        // Lookup by peerId
        let found = await store.contact(for: "did:key:z6MkAlicePublicPersona")
        #expect(found?.displayName == "Alice Workstation")
        #expect(found?.trustLevel == .level0)
        
        // JSON Export round-trip
        let exportedData = try await store.exportContactsJson()
        let envelope = try JSONDecoder().decode(ContactFileEnvelope.self, from: exportedData)
        #expect(envelope.contacts.count == 3)
        
        // Fresh store loading from the same persisted file
        let reloadedStore = ContactStore(fileUrl: tempUrl)
        let reloadedContacts = await reloadedStore.listContacts()
        #expect(reloadedContacts.count == 3)
        
        // Cleanup
        try? FileManager.default.removeItem(at: tempUrl)
    }
    
    @Test("Live Relay Telemetry: EnclaveStore status transitions")
    func testRelayTelemetryStatusTransitions() async throws {
        let (store, _, _, prober, _) = makeStore(mockRelayStatus: .connected(latencyMs: 28.5))
        
        // Initial probe via checkInitialization
        await store.dispatch(.checkInitialization)
        var state = await store.getState()
        #expect(state.relayStatus == .connected(latencyMs: 28.5))
        #expect(state.relayStatus.displayText == "28ms")
        #expect(state.relayStatus.isOnline == true)
        
        // Transition to degraded
        prober.mockStatus = .degraded(latencyMs: 420.0)
        await store.dispatch(.probeRelay)
        state = await store.getState()
        #expect(state.relayStatus == .degraded(latencyMs: 420.0))
        #expect(state.relayStatus.displayText.contains("degraded"))
        #expect(state.relayStatus.isOnline == true)
        
        // Transition to offline
        prober.mockStatus = .offline(reason: "Connection refused")
        await store.dispatch(.probeRelay)
        state = await store.getState()
        #expect(state.relayStatus == .offline(reason: "Connection refused"))
        #expect(state.relayStatus.displayText == "offline")
        #expect(state.relayStatus.isOnline == false)
    }
    
    @Test("DeepLinkRouter recognizes iyoupair:// and iyouhome://pair routes")
    func testDeepLinkRouterPairingSchemes() throws {
        let router = DeepLinkRouter()
        
        // iyoupair://v1
        let pairUrl = URL(string: "iyoupair://v1?salt=0102&nonce=0304&ct=0506")!
        let route1 = try router.parse(url: pairUrl)
        if case .pairing(let payload) = route1 {
            #expect(payload == pairUrl.absoluteString)
        } else {
            Issue.record("Expected .pairing route, got \(route1)")
        }
        
        // iyouhome://pair
        let homeUrl = URL(string: "iyouhome://pair?frame_id=abc&x25519=def&nonce=123&ver=1")!
        let route2 = try router.parse(url: homeUrl)
        if case .pairingFrame1(let frame) = route2 {
            #expect(frame.frameId == "abc")
            #expect(frame.desktopX25519Hex == "def")
        } else if case .pairing(let payload) = route2 {
            #expect(payload == homeUrl.absoluteString)
        } else {
            Issue.record("Expected .pairingFrame1 or .pairing route, got \(route2)")
        }
    }
}
