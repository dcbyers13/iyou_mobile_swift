import Testing
import Foundation
@testable import iyou_enclave_core

@Suite("Theme Accent & App Icon Mapping Tests")
struct ThemeAccentAndAppIconTests {
    
    @Test("Alternate icon name mapping conforms to EnclaveAccentColor variants")
    func testAlternateIconNameMapping() {
        #expect(EnclaveAccentColor.violet.alternateIconName == nil)
        #expect(EnclaveAccentColor.indigo.alternateIconName == "AppIcon-Indigo")
        #expect(EnclaveAccentColor.emerald.alternateIconName == "AppIcon-Emerald")
        #expect(EnclaveAccentColor.teal.alternateIconName == "AppIcon-Teal")
        #expect(EnclaveAccentColor.amber.alternateIconName == "AppIcon-Amber")
        #expect(EnclaveAccentColor.rose.alternateIconName == "AppIcon-Rose")
    }
    
    @Test("EnclavePreferencesStore persists syncAppIconToTheme flag")
    func testPreferencesStoreSyncAppIconPersistence() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileUrl = tempDir.appendingPathComponent("preferences.json")
        let store = EnclavePreferencesStore(fileUrl: fileUrl)
        
        // Default is true
        let defaultVal = await store.loadSyncAppIconToTheme()
        #expect(defaultVal == true)
        
        // Save false
        try await store.saveSyncAppIconToTheme(false)
        let updatedVal = await store.loadSyncAppIconToTheme()
        #expect(updatedVal == false)
        
        // Reload from disk
        let reloadedStore = EnclavePreferencesStore(fileUrl: fileUrl)
        let reloadedVal = await reloadedStore.loadSyncAppIconToTheme()
        #expect(reloadedVal == false)
        
        // Save true and verify
        try await reloadedStore.saveSyncAppIconToTheme(true)
        let finalVal = await reloadedStore.loadSyncAppIconToTheme()
        #expect(finalVal == true)
    }
    
    @Test("EnclaveStore handles setSyncAppIconToTheme intent")
    func testEnclaveStoreSyncAppIconIntent() async throws {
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
        #expect(state.syncAppIconToTheme == true)
        
        await store.dispatch(EnclaveIntent.setSyncAppIconToTheme(false))
        state = await store.getState()
        #expect(state.syncAppIconToTheme == false)
        
        let persistedVal = await prefs.loadSyncAppIconToTheme()
        #expect(persistedVal == false)
        
        await store.dispatch(EnclaveIntent.setSyncAppIconToTheme(true))
        state = await store.getState()
        #expect(state.syncAppIconToTheme == true)
    }
}
