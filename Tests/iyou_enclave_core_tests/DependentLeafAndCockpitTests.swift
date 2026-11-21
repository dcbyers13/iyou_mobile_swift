import Testing
import Foundation
@testable import iyou_enclave_core

@Suite("Dependent Leaf Provisioning & Vault Backup Reminder Tests")
struct DependentLeafAndCockpitTests {

    @Test("DeepLinkRouter parses iyouhome://dependent bundle (URL-encoded & base64)")
    func testDeepLinkRouterDependentBundle() throws {
        let router = DeepLinkRouter()
        
        let bundleJson = """
        {"bundle_version":"1.0","dependent_id":"dep_alice_12345678","petname":"Alice Kid","did":"did:key:z6MkAliceDependent999","ed25519_private_key_b58":"5BvTk","nostr_private_key_hex":"abcd","nostr_pubkey_hex":"ef01","guardian_did":"did:key:z6MkGuardian123","custody_stage":1,"allowed_relays":["wss://relay.iyou.me"],"exported_at":1700000000}
        """
        
        // 1. URL encoded query param
        let encodedParam = bundleJson.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
        let url1 = URL(string: "iyouhome://dependent?bundle=\(encodedParam)")!
        let route1 = try router.parse(url: url1)
        if case .dependentBundle(let bundle) = route1 {
            #expect(bundle.dependentId == "dep_alice_12345678")
            #expect(bundle.petname == "Alice Kid")
            #expect(bundle.did == "did:key:z6MkAliceDependent999")
            #expect(bundle.guardianDid == "did:key:z6MkGuardian123")
        } else {
            Issue.record("Expected .dependentBundle, got \(route1)")
        }
        
        // 2. Base64 encoded query param
        let b64Param = Data(bundleJson.utf8).base64EncodedString().addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
        let url2 = URL(string: "iyoudependent://import?bundle=\(b64Param)")!
        let route2 = try router.parse(url: url2)
        if case .dependentBundle(let bundle2) = route2 {
            #expect(bundle2.petname == "Alice Kid")
            #expect(bundle2.did == "did:key:z6MkAliceDependent999")
        } else {
            Issue.record("Expected .dependentBundle from base64, got \(route2)")
        }
    }

    @Test("EnclaveStore: Dependent leaf bundle import locks persona & restricts L0")
    func testDependentLeafImportAndRestrictions() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let preferencesStore = EnclavePreferencesStore(fileUrl: tempDir.appendingPathComponent("prefs.json"))
        let personaCacheStore = PersonaCacheStore(fileUrl: tempDir.appendingPathComponent("personas.json"))
        let contactStore = ContactStore(fileUrl: tempDir.appendingPathComponent("contacts.json"))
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
            preferencesStore: preferencesStore,
            homeSyncOutboxStore: outboxStore
        )
        
        let bundle = DependentProvisioningBundle(
            bundleVersion: "1.0",
            dependentId: "dep_charlie_88888888",
            petname: "Charlie Teen",
            did: "did:key:z6MkCharlieLeaf777",
            ed25519PrivateKeyB58: "dummyKey",
            nostrPrivateKeyHex: "aabbcc",
            nostrPubkeyHex: "ddeeff",
            guardianDid: "did:key:z6MkParentAnchor",
            custodyStage: 2,
            allowedRelays: ["wss://relay.iyou.me"],
            exportedAt: 1700000000
        )
        
        // Import dependent bundle
        await store.dispatch(.importDependentBundle(bundle))
        var state = await store.getState()
        
        #expect(state.isDependentLeaf == true)
        #expect(state.guardianDid == "did:key:z6MkParentAnchor")
        #expect(state.availablePersonas.count == 1)
        #expect(state.activePersona.label == "Charlie Teen")
        #expect(state.activePersona.didKey == "did:key:z6MkCharlieLeaf777")
        #expect(state.activePersona.isRootAnchor == false)
        
        // Contextual persona creation must be blocked
        await store.dispatch(.createContextualPersona(label: "Disallowed Context"))
        state = await store.getState()
        #expect(state.error == .rootAnchorRestricted)
        #expect(state.availablePersonas.count == 1)
        
        // Select persona must be blocked / ignored
        let stranger = Persona(level: 1, index: 1, didKey: "did:key:z6MkStranger", label: "Stranger")
        await store.dispatch(.selectPersona(stranger))
        state = await store.getState()
        #expect(state.activePersona.didKey == "did:key:z6MkCharlieLeaf777")
    }

    @Test("EnclaveStore: Unbacked vault state lifecycle and markVaultBackedUp")
    func testUnbackedVaultState() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let preferencesStore = EnclavePreferencesStore(fileUrl: tempDir.appendingPathComponent("prefs.json"))
        let personaCacheStore = PersonaCacheStore(fileUrl: tempDir.appendingPathComponent("personas.json"))
        let contactStore = ContactStore(fileUrl: tempDir.appendingPathComponent("contacts.json"))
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
            preferencesStore: preferencesStore,
            homeSyncOutboxStore: outboxStore
        )
        
        // Newly created enclave is initially unbacked
        await store.dispatch(.createNewEnclave)
        var state = await store.getState()
        #expect(state.isBackedUp == false)
        
        // When marked backed up (e.g. after backup export or desktop pairing)
        await store.dispatch(.markVaultBackedUp)
        state = await store.getState()
        #expect(state.isBackedUp == true)
        
        // Verify persisted to preferences
        let loadedBackedUp = await preferencesStore.loadBackedUp()
        #expect(loadedBackedUp == true)
    }
}
