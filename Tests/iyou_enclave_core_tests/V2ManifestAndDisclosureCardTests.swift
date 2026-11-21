import Testing
import Foundation
@testable import iyou_enclave_core

@Suite("V2 Manifest, Project Zero Disclosure Cards & Multi-L2 Tests")
struct V2ManifestAndDisclosureCardTests {

    @Test("Rust UniFFI: Sign and verify Level 0 Inner Circle Disclosure Card (W3C Attestation)")
    func testDisclosureCardLevel0() throws {
        let bridge = LiveDidRustBridge()
        let seed = bridge.generateRootSeed()
        let seedBuffer = SecureSeedBuffer(bytes: seed)
        
        // Derive L0 DID for expectation check
        let l1 = try bridge.derivePersona(rootSeed: seedBuffer, index: 1)
        let l2 = try bridge.derivePersona(rootSeed: seedBuffer, index: 2)
        
        let cardJson = try bridge.signDisclosureCard(
            rootSeed: seedBuffer,
            trustTier: "Level0",
            disclosedIndices: [1, 2],
            recipientDid: "did:key:z6MkRecipientPeer123"
        )
        
        #expect(cardJson.contains("ProjectZeroDisclosureCard"))
        #expect(cardJson.contains("Level0"))
        #expect(cardJson.contains("proof"))
        #expect(cardJson.contains(l1.didKey))
        #expect(cardJson.contains(l2.didKey))
        
        let verified = try bridge.verifyDisclosureCard(cardJson: cardJson)
        #expect(verified.trustTier == "Level0")
        #expect(verified.disclosedAliases.count == 2)
        #expect(verified.disclosedAliases.contains(l1.didKey))
        #expect(verified.disclosedAliases.contains(l2.didKey))
        #expect(verified.recipientDid == "did:key:z6MkRecipientPeer123")
        #expect(verified.isValid == true)
    }

    @Test("Rust UniFFI: Sign and verify Level 0.5 Trusted Alliance Card (L0 remains hidden)")
    func testDisclosureCardLevel0_5() throws {
        let bridge = LiveDidRustBridge()
        let seed = bridge.generateRootSeed()
        let seedBuffer = SecureSeedBuffer(bytes: seed)
        
        let l1 = try bridge.derivePersona(rootSeed: seedBuffer, index: 1)
        let l2 = try bridge.derivePersona(rootSeed: seedBuffer, index: 2)
        
        // Disclose L2 only; even if 0 is passed, Level 0.5 must not reveal Level 0
        let cardJson = try bridge.signDisclosureCard(
            rootSeed: seedBuffer,
            trustTier: "Level0_5",
            disclosedIndices: [0, 2],
            recipientDid: nil
        )
        
        let verified = try bridge.verifyDisclosureCard(cardJson: cardJson)
        #expect(verified.trustTier == "Level0_5")
        // Issuer must be Level 1 public persona
        #expect(verified.issuerDid == l1.didKey)
        // Disclosed aliases must contain L2 and NOT contain L0
        #expect(verified.disclosedAliases.contains(l2.didKey))
        #expect(verified.disclosedAliases.count == 1)
        #expect(verified.isValid == true)
    }

    @Test("Rust UniFFI: Vault backup export and restore round-trip")
    func testVaultBackupExportAndImport() throws {
        let bridge = LiveDidRustBridge()
        let seed = bridge.generateRootSeed()
        let seedBuffer = SecureSeedBuffer(bytes: seed)
        
        let personasJson = """
        [{"id":"p1","label":"Public Persona","level":1,"derivation_index":1,"active":true},{"id":"p2","label":"Gaming","level":2,"derivation_index":2,"active":false}]
        """
        let contactsJson = """
        [{"peer_id":"did:key:z6MkAlice","display_name":"Alice","trust_level":"Level1"}]
        """
        let passphrase = "correct-battery-horse-staple-99"
        
        let encryptedBackup = try bridge.exportVaultBackup(
            rootSeed: seedBuffer,
            personasJson: personasJson,
            contactsJson: contactsJson,
            passphrase: passphrase
        )
        
        #expect(encryptedBackup.contains("\"format\":\"iyoubackup\""))
        #expect(encryptedBackup.contains("\"ct_b64\""))
        
        let restoredManifest = try bridge.importVaultBackup(
            backupPayload: encryptedBackup,
            passphrase: passphrase
        )
        
        #expect(Array(restoredManifest.rootSeed) == seed)
        #expect(restoredManifest.personas.count == 2)
        #expect(restoredManifest.contactsJson.count == 1)
        
        // Wrong passphrase must throw
        #expect(throws: EnclaveError.self) {
            _ = try bridge.importVaultBackup(backupPayload: encryptedBackup, passphrase: "wrong-passphrase")
        }
    }

    @Test("DeepLinkRouter parses iyoucontact:// and iyoucard:// deep link routes")
    func testDeepLinkRouterNewRoutes() throws {
        let router = DeepLinkRouter()
        
        // 1. iyoucontact://add
        let contactUri = URL(string: "iyoucontact://add?did=did%3Akey%3Az6MkAlicePeer789&name=Alice%20Smith&level=1&ver=1")!
        let route1 = try router.parse(url: contactUri)
        if case .contactAdd(let proposal) = route1 {
            #expect(proposal.did == "did:key:z6MkAlicePeer789")
            #expect(proposal.name == "Alice Smith")
            #expect(proposal.level == 1)
            #expect(proposal.version == 1)
        } else {
            Issue.record("Expected .contactAdd, got \(route1)")
        }
        
        // 2. https://chat.iyou.me/?add=
        let universalContactUri = URL(string: "https://chat.iyou.me/?add=did%3Akey%3Az6MkBobPeer&name=Bob")!
        let route2 = try router.parse(url: universalContactUri)
        if case .contactAdd(let proposal) = route2 {
            #expect(proposal.did == "did:key:z6MkBobPeer")
            #expect(proposal.name == "Bob")
        } else {
            Issue.record("Expected .contactAdd from universal link, got \(route2)")
        }
        
        // 3. iyoucard://claim
        let cardUri = URL(string: "iyoucard://claim?card=%7B%22issuer%22%3A%22did%3Akey%3Az6MkTest%22%7D")!
        let route3 = try router.parse(url: cardUri)
        if case .disclosureCard(let cardJson) = route3 {
            #expect(cardJson.contains("did:key:z6MkTest"))
        } else {
            Issue.record("Expected .disclosureCard, got \(route3)")
        }
    }

    @Test("ContactStore: Schema extension, nostrPubkeyHex, and one-tap revocation")
    func testContactStoreRevocationAndNostr() async throws {
        let tempUrl = FileManager.default.temporaryDirectory.appendingPathComponent("test_contacts_\(UUID().uuidString).json")
        let store = ContactStore(fileUrl: tempUrl)
        let contact = PeerContact(
            peerId: "did:key:z6MkTestPeerRevoke",
            displayName: "Test Peer",
            trustLevel: .level0_5,
            disclosedAliases: ["did:key:alias1"],
            nostrPubkeyHex: "abcdef0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d"
        )
        
        try await store.addContact(contact)
        let loaded = await store.contact(for: contact.peerId)
        #expect(loaded != nil)
        #expect(loaded?.isRevoked == false)
        #expect(loaded?.nostrPubkeyHex?.count == 64)
        
        try await store.revokeContact(peerId: contact.peerId)
        let revoked = await store.contact(for: contact.peerId)
        #expect(revoked?.isRevoked == true)
        #expect(revoked?.revokedAt != nil)
    }

    @Test("EnclaveStore: Dynamic Multi-L2 Persona Creation with outbox sync item")
    func testDynamicMultiL2Creation() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let contactStore = ContactStore(fileUrl: tempDir.appendingPathComponent("contacts.json"))
        let personaCacheStore = PersonaCacheStore(fileUrl: tempDir.appendingPathComponent("personas.json"))
        let outboxStore = HomeSyncOutboxStore(fileUrl: tempDir.appendingPathComponent("outbox.json"))
        
        let sessionManager = EnclaveSessionManager(defaultGraceWindow: .fiveMinutes)
        let seedStore = MockMultiModeSeedStore()
        let authenticator = MockBiometricAuthenticator()
        let cryptoBridge = LiveDidRustBridge()
        let idpClient = MockIdpVerifyClient()
        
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
        
        await store.dispatch(.createNewEnclave)
        var state = await store.getState()
        #expect(state.availablePersonas.count >= 2)
        #expect(state.availablePersonas.allSatisfy { !$0.isRootAnchor })
        
        let initialCount = state.availablePersonas.count
        
        // Add a 3rd persona: "+ New Contextual Persona (L2)"
        await store.dispatch(.createContextualPersona(label: "Work Persona"))
        state = await store.getState()
        
        #expect(state.availablePersonas.count == initialCount + 1)
        let newPersona = state.availablePersonas.last!
        #expect(newPersona.label == "Work Persona")
        #expect(newPersona.level == 2)
        #expect(newPersona.index >= 3)
        #expect(newPersona.isRootAnchor == false)
        
        // Verify outbox sync item was enqueued
        let outboxItems = await outboxStore.listPendingItems()
        #expect(outboxItems.contains { $0.kind == .personaUpdate && $0.payloadJson.contains("Work Persona") })
    }
}
