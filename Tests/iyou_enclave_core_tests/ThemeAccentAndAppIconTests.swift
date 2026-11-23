import Testing
import Foundation
@testable import iyou_enclave_core

@Suite("Theme Accent, App Icon, Step-Up Lock & Unpair Tests")
struct ThemeAccentAndAppIconTests {
    
    @Test("Alternate icon name mapping conforms to 6 EnclaveAccentColor variants")
    func testAlternateIconNameMapping() {
        #expect(EnclaveAccentColor.violet.alternateIconName == "AppIcon-Violet")
        #expect(EnclaveAccentColor.indigo.alternateIconName == "AppIcon-Indigo")
        #expect(EnclaveAccentColor.emerald.alternateIconName == "AppIcon-Emerald")
        #expect(EnclaveAccentColor.teal.alternateIconName == "AppIcon-Teal")
        #expect(EnclaveAccentColor.amber.alternateIconName == "AppIcon-Amber")
        #expect(EnclaveAccentColor.rose.alternateIconName == "AppIcon-Rose")
    }
    
    @Test("EnclavePreferencesStore defaults syncAppIconToTheme to false and persists updates")
    func testPreferencesStoreSyncAppIconPersistence() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileUrl = tempDir.appendingPathComponent("preferences.json")
        let store = EnclavePreferencesStore(fileUrl: fileUrl)
        
        // Default must be false per 7-icon opt-in mandate
        let defaultVal = await store.loadSyncAppIconToTheme()
        #expect(defaultVal == false)
        
        // Save true
        try await store.saveSyncAppIconToTheme(true)
        let updatedVal = await store.loadSyncAppIconToTheme()
        #expect(updatedVal == true)
        
        // Reload from disk
        let reloadedStore = EnclavePreferencesStore(fileUrl: fileUrl)
        let reloadedVal = await reloadedStore.loadSyncAppIconToTheme()
        #expect(reloadedVal == true)
    }
    
    @Test("EnclavePreferencesStore persists isStepUpLockActive flag")
    func testPreferencesStoreStepUpLockPersistence() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileUrl = tempDir.appendingPathComponent("preferences.json")
        let store = EnclavePreferencesStore(fileUrl: fileUrl)
        
        // Default is false
        let defaultVal = await store.loadStepUpLockActive()
        #expect(defaultVal == false)
        
        // Save true
        try await store.saveStepUpLockActive(true)
        let updatedVal = await store.loadStepUpLockActive()
        #expect(updatedVal == true)
        
        // Reload from disk
        let reloadedStore = EnclavePreferencesStore(fileUrl: fileUrl)
        let reloadedVal = await reloadedStore.loadStepUpLockActive()
        #expect(reloadedVal == true)
    }
    
    @Test("EnclaveStore elevates isStepUpLockActive on panicLock and elevateStepUpLock")
    func testStepUpPanicLockElevation() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let prefsFile = tempDir.appendingPathComponent("preferences.json")
        let prefs = EnclavePreferencesStore(fileUrl: prefsFile)
        
        let seedStore = MockMultiModeSeedStore()
        let authenticator = MockBiometricAuthenticator()
        let bridge = DeterministicMockDidRustBridge()
        let idpClient = HandshakeMockIdpClient()
        let personaCache = PersonaCacheStore(fileUrl: tempDir.appendingPathComponent("cache.json"))
        let contactStore = ContactStore(fileUrl: tempDir.appendingPathComponent("contacts.json"))
        let syncStore = HomeSyncOutboxStore(fileUrl: tempDir.appendingPathComponent("outbox.json"))
        let credentialStore = CredentialStore(fileUrl: tempDir.appendingPathComponent("credentials.json"))
        
        let store = EnclaveStore(
            seedStore: seedStore,
            authenticator: authenticator,
            cryptoBridge: bridge,
            idpClient: idpClient,
            contactStore: contactStore,
            personaCacheStore: personaCache,
            preferencesStore: prefs,
            homeSyncOutboxStore: syncStore,
            credentialStore: credentialStore
        )
        
        await store.bootstrap()
        var state = await store.getState()
        #expect(state.isStepUpLockActive == false)
        
        // Dispatch .elevateStepUpLock
        await store.dispatch(.elevateStepUpLock)
        state = await store.getState()
        #expect(state.isStepUpLockActive == true)
        let persisted = await prefs.loadStepUpLockActive()
        #expect(persisted == true)
        
        // Create an enclave to unlock it
        try await store.createNewEnclave()
        state = await store.getState()
        #expect(state.isUnlocked == true)
        
        // Panic Lock
        await store.dispatch(.panicLock)
        state = await store.getState()
        #expect(state.isUnlocked == false)
        #expect(state.isStepUpLockActive == true)
    }
    
    @Test("EnclaveStore handles unpairAndWipeCompanion resetting to uninitialized")
    func testUnpairAndWipeCompanion() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let prefsFile = tempDir.appendingPathComponent("preferences.json")
        let prefs = EnclavePreferencesStore(fileUrl: prefsFile)
        
        let seedStore = MockMultiModeSeedStore()
        let authenticator = MockBiometricAuthenticator()
        let bridge = DeterministicMockDidRustBridge()
        let idpClient = HandshakeMockIdpClient()
        let personaCache = PersonaCacheStore(fileUrl: tempDir.appendingPathComponent("cache.json"))
        let contactStore = ContactStore(fileUrl: tempDir.appendingPathComponent("contacts.json"))
        let syncStore = HomeSyncOutboxStore(fileUrl: tempDir.appendingPathComponent("outbox.json"))
        let credentialStore = CredentialStore(fileUrl: tempDir.appendingPathComponent("credentials.json"))
        
        let store = EnclaveStore(
            seedStore: seedStore,
            authenticator: authenticator,
            cryptoBridge: bridge,
            idpClient: idpClient,
            contactStore: contactStore,
            personaCacheStore: personaCache,
            preferencesStore: prefs,
            homeSyncOutboxStore: syncStore,
            credentialStore: credentialStore
        )
        
        // Create enclave with contacts and sync items
        try await store.createNewEnclave()
        var state = await store.getState()
        #expect(state.isUnlocked == true)
        #expect(!state.availablePersonas.isEmpty)
        
        let sampleContact = PeerContact(
            peerId: "did:key:z6MkSamplePeer",
            displayName: "Alice",
            trustLevel: .level1,
            disclosedAliases: [],
            attestationReceipt: nil,
            badge: nil,
            isMutual: true
        )
        try await contactStore.addContact(sampleContact)
        #expect((await contactStore.listContacts()).count == 1)
        
        // Unpair and wipe
        await store.dispatch(.unpairAndWipeCompanion)
        
        state = await store.getState()
        #expect(state.status == .uninitialized)
        #expect(state.availablePersonas.isEmpty)
        #expect(state.activePersona.didKey == "did:key:z6MkuUninitialized")
        #expect(state.isStepUpLockActive == false)
        
        // Storage should be empty
        #expect(await seedStore.hasStoredSeed() == false)
        #expect((await contactStore.listContacts()).isEmpty)
        #expect((await syncStore.listPendingItems()).isEmpty)
        #expect((await credentialStore.listCredentials(includeExpired: true)).isEmpty)
    }
    
    @Test("Crypto bridge builds signed Nostr kind: 24133 device unpair event")
    func testDeviceUnpairRelayEvent() throws {
        let bridge = DeterministicMockDidRustBridge()
        let rawSeed = bridge.generateRootSeed()
        let seedBuffer = SecureSeedBuffer(bytes: rawSeed)
        let deviceDid = "did:key:z6MkuMobileCompanion"
        
        let unpairEventJson = try bridge.buildDeviceUnpairEvent(rootSeed: seedBuffer, deviceDid: deviceDid)
        #expect(unpairEventJson.contains("\"kind\":24133"))
        #expect(unpairEventJson.contains("iyou-device-unpair"))
        #expect(unpairEventJson.contains(deviceDid))
    }
}
