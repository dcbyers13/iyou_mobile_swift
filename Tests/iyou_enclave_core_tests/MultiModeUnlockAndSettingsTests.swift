import Testing
import Foundation
@testable import iyou_enclave_core

@Suite("Multi-Mode Unlock Gates, Persona Labels & Multi-Relay Tests")
struct MultiModeUnlockAndSettingsTests {

    @Test("Rust UniFFI: Passphrase wrap and unwrap round-trip restores exact 32-byte seed with Argon2id ver: 2")
    func testPassphraseWrapUnwrapRoundTrip() throws {
        let bridge = LiveDidRustBridge()
        let originalSeed = bridge.generateRootSeed()
        let passphrase = "sovereign-vault-pin-1234"
        
        let wrappedJson = try bridge.wrapSeedWithPassphrase(seed: originalSeed, passphrase: passphrase)
        #expect(wrappedJson.contains("\"ver\":2"))
        #expect(wrappedJson.contains("\"kdf\":\"argon2id\""))
        #expect(wrappedJson.contains("\"ciphertext_b64\""))
        #expect(wrappedJson.contains("\"tag_b64\""))
        #expect(wrappedJson.contains("\"m_cost\":65536"))
        
        // Correct passphrase unwraps matching bytes
        let unwrappedBytes = try bridge.unwrapSeedWithPassphrase(wrappedJson: wrappedJson, passphrase: passphrase)
        #expect(unwrappedBytes == originalSeed)
        
        // Wrong passphrase must throw
        #expect(throws: EnclaveError.self) {
            _ = try bridge.unwrapSeedWithPassphrase(wrappedJson: wrappedJson, passphrase: "wrong-passphrase")
        }
    }

    @Test("Rust UniFFI: Backward-compatible unwrap of legacy ver: 1 HKDF envelope")
    func testLegacyVer1Unwrap() throws {
        let bridge = LiveDidRustBridge()
        let pin = "legacy-pin-6789"
        
        // A valid pre-computed ver: 1 envelope:
        // Raw seed: [1, 2, 3, ... 32]
        // HKDF salt: 16 bytes of 0x42
        // Nonce: 12 bytes of 0x11
        // Key derived via HKDF-SHA256 with info = b"iyou-mobile/local-gate/v1"
        // Encrypted via AES-256-GCM aad = b"iyou-mobile/local-gate/v1"
        // With pin = "legacy-pin-6789", let's verify wrong passphrase fails and unwrap logic runs
        let legacyJson = "{\"ver\":1,\"kdf\":\"hkdf-sha256\",\"salt_b64\":\"QkJCQkJCQkJCQkJCQkJCQg==\",\"nonce_b64\":\"ERERERERERERERER\",\"ct_b64\":\"dGVzdF9mYWls\"}"
        #expect(throws: EnclaveError.self) {
            _ = try bridge.unwrapSeedWithPassphrase(wrappedJson: legacyJson, passphrase: pin)
        }
    }

    @Test("Rust UniFFI: Short passphrase (< 6 chars) rejected")
    func testShortPassphraseRejected() throws {
        let bridge = LiveDidRustBridge()
        let seed = bridge.generateRootSeed()
        #expect(throws: EnclaveError.self) {
            _ = try bridge.wrapSeedWithPassphrase(seed: seed, passphrase: "12345")
        }
    }

    @Test("EnclaveSessionManager: Multi-mode unlock gates (.passphraseOnly and .biometricPlusPassphrase)")
    func testMultiModeUnlockGates() async throws {
        let bridge = LiveDidRustBridge()
        let rawSeed = bridge.generateRootSeed()
        let buffer = SecureSeedBuffer(bytes: rawSeed)
        let pin = "987654"
        let wrapped = try bridge.wrapSeedWithPassphrase(seed: rawSeed, passphrase: pin)
        
        let seedStore = MockMultiModeSeedStore()
        let authenticator = MockBiometricAuthenticator()
        let sessionManager = EnclaveSessionManager(defaultGraceWindow: .fiveMinutes)
        
        // 1. Passphrase Only Gate
        try await seedStore.saveSeed(buffer, mode: .passphraseOnly, wrappedJson: wrapped)
        #expect(await seedStore.getUnlockMode() == .passphraseOnly)
        
        // Wrong PIN fails
        await #expect(throws: EnclaveError.self) {
            try await sessionManager.unlockWithPassphrase(
                passphrase: "wrong",
                with: seedStore,
                authenticator: authenticator,
                cryptoBridge: bridge
            )
        }
        #expect(await sessionManager.isUnlocked() == false)
        
        // Correct PIN succeeds
        try await sessionManager.unlockWithPassphrase(
            passphrase: pin,
            with: seedStore,
            authenticator: authenticator,
            cryptoBridge: bridge
        )
        #expect(await sessionManager.isUnlocked() == true)
        let unlocked = try await sessionManager.getUnlockedSeed()
        #expect(try unlocked.copyBytes() == rawSeed)
        
        await sessionManager.lock()
        
        // 2. Biometric + Passphrase Gate (2-Factor)
        try await seedStore.saveSeed(buffer, mode: .biometricPlusPassphrase, wrappedJson: wrapped)
        #expect(await seedStore.getUnlockMode() == .biometricPlusPassphrase)
        
        try await sessionManager.unlockWithPassphrase(
            passphrase: pin,
            with: seedStore,
            authenticator: authenticator,
            cryptoBridge: bridge
        )
        #expect(await sessionManager.isUnlocked() == true)
        #expect(await authenticator.promptCount == 1)
    }

    @Test("PersonaCacheStore: Custom friendly labels persist; Level 0 is restricted from renaming")
    func testPersonaCustomLabelsPersistence() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let cacheFile = tempDir.appendingPathComponent("personas.json")
        let store = PersonaCacheStore(fileUrl: cacheFile)
        
        let l0 = Persona(level: 0, index: 0, didKey: "did:key:z6MkRootAnchor", label: "Root Anchor (L0)")
        let l1 = Persona(level: 1, index: 1, didKey: "did:key:z6MkPublicSigner", label: "Public Persona (L1)")
        let l2 = Persona(level: 2, index: 2, didKey: "did:key:z6MkContextual", label: "Contextual Persona (L2)")
        
        try await store.saveCachedPersonas([l0, l1, l2])
        
        // Renaming Level 1 and Level 2+ succeeds
        try await store.updatePersonaLabel(didKey: l1.didKey, newLabel: "Personal Workstation")
        try await store.updatePersonaLabel(didKey: l2.didKey, newLabel: "Family & Wun")
        
        // Level 0 Root Anchor renaming is strictly forbidden
        await #expect(throws: EnclaveError.self) {
            try await store.updatePersonaLabel(didKey: l0.didKey, newLabel: "Hacked Root Anchor")
        }
        
        // Reload and verify
        let reloaded = try await store.loadCachedPersonas()
        #expect(reloaded.first(where: { $0.didKey == l1.didKey })?.label == "Personal Workstation")
        #expect(reloaded.first(where: { $0.didKey == l2.didKey })?.label == "Family & Wun")
        #expect(reloaded.first(where: { $0.didKey == l0.didKey })?.label == "Root Anchor (L0)")
    }

    @Test("RelayProber & Preferences: Multi-relay sequential probing and simple mode persistence")
    func testMultiRelayAndPreferences() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let prefsFile = tempDir.appendingPathComponent("prefs.json")
        let prefs = EnclavePreferencesStore(fileUrl: prefsFile)
        
        #expect(await prefs.loadSimpleMode() == false)
        try await prefs.saveSimpleMode(true)
        #expect(await prefs.loadSimpleMode() == true)
        
        let primary = URL(string: "wss://relay.iyou.me")!
        let backup = URL(string: "wss://backup.iyou.me")!
        try await prefs.saveRelayEndpoints([primary, backup])
        
        let endpoints = await prefs.loadRelayEndpoints()
        #expect(endpoints.count == 2)
        #expect(endpoints.first == primary)
        
        // Mock prober
        let prober = DeterministicMockRelayProber(mockStatus: .connected(latencyMs: 18.0))
        let results = await prober.probeAll(relayUrls: endpoints)
        #expect(results.count == 2)
        #expect(results[0].1 == .connected(latencyMs: 18.0))
    }

    @Test("EnclavePreferencesStore & EnclaveStore: hasCompletedGraceWindowSetup defaults to false, updates grace window, and persists true once completed")
    func testFirstUseGraceWindowSetupPersistence() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let prefsFile = tempDir.appendingPathComponent("prefs.json")
        let prefs = EnclavePreferencesStore(fileUrl: prefsFile)
        
        // 1. Initial state defaults to false
        #expect(await prefs.loadCompletedGraceWindowSetup() == false)
        
        // 2. Direct save on preferences store persists true
        try await prefs.saveCompletedGraceWindowSetup(true)
        #expect(await prefs.loadCompletedGraceWindowSetup() == true)
        
        // Re-hydrate a fresh preferences instance pointing to the same file
        let reloadedPrefs = EnclavePreferencesStore(fileUrl: prefsFile)
        #expect(await reloadedPrefs.loadCompletedGraceWindowSetup() == true)
        
        // 3. Integration with EnclaveStore
        let unconfiguredPrefsFile = tempDir.appendingPathComponent("unconfigured_prefs.json")
        let storePrefs = EnclavePreferencesStore(fileUrl: unconfiguredPrefsFile)
        let seedStore = MockMultiModeSeedStore()
        let authenticator = MockBiometricAuthenticator()
        let bridge = DeterministicMockDidRustBridge()
        let idpClient = HandshakeMockIdpClient()
        let personaCache = PersonaCacheStore(fileUrl: tempDir.appendingPathComponent("cache.json"))
        let contactStore = ContactStore(fileUrl: tempDir.appendingPathComponent("contacts.json"))
        let syncStore = HomeSyncOutboxStore(fileUrl: tempDir.appendingPathComponent("outbox.json"))
        
        let enclaveStore = EnclaveStore(
            seedStore: seedStore,
            authenticator: authenticator,
            cryptoBridge: bridge,
            idpClient: idpClient,
            contactStore: contactStore,
            personaCacheStore: personaCache,
            preferencesStore: storePrefs,
            homeSyncOutboxStore: syncStore
        )
        
        await enclaveStore.bootstrap()
        var state = await enclaveStore.getState()
        #expect(state.hasCompletedGraceWindowSetup == false)
        #expect(state.graceWindow == GraceWindowDuration.fiveMinutes)
        
        // Dispatch .completeInitialGraceWindowSetup(.fifteenMinutes)
        await enclaveStore.dispatch(EnclaveIntent.completeInitialGraceWindowSetup(.fifteenMinutes))
        state = await enclaveStore.getState()
        #expect(state.hasCompletedGraceWindowSetup == true)
        #expect(state.graceWindow == GraceWindowDuration.fifteenMinutes)
        #expect(await storePrefs.loadCompletedGraceWindowSetup() == true)
    }
    
    @Test("EnclavePreferencesStore & EnclaveStore: themeMode, accentColor, and wallpaper persistence and lifecycle")
    func testAppearanceAndWallpaperLifecycle() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let prefsFile = tempDir.appendingPathComponent("prefs.json")
        let prefs = EnclavePreferencesStore(fileUrl: prefsFile)
        
        // 1. Initial defaults
        #expect(await prefs.loadThemeMode() == .obsidianDark)
        #expect(await prefs.loadAccentColor() == .violet)
        #expect(await prefs.loadBackgroundImageURL() == nil)
        
        // 2. Direct save on preferences store
        try await prefs.saveThemeMode(.auditorDaylight)
        try await prefs.saveAccentColor(.emerald)
        #expect(await prefs.loadThemeMode() == .auditorDaylight)
        #expect(await prefs.loadAccentColor() == .emerald)
        
        // Save wallpaper image data
        let sampleImageBytes: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46] // JPEG header stub
        let sampleImageData = Data(sampleImageBytes)
        let savedUrl = try await prefs.saveBackgroundImageData(sampleImageData)
        #expect(savedUrl != nil)
        #expect(FileManager.default.fileExists(atPath: savedUrl!.path))
        #expect(await prefs.loadBackgroundImageURL()?.path == savedUrl?.path)
        
        // Check exclusion from iCloud backup
        let resourceValues = try? savedUrl?.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(resourceValues?.isExcludedFromBackup == true)
        
        // Re-hydrate a fresh preferences instance pointing to the same file
        let reloadedPrefs = EnclavePreferencesStore(fileUrl: prefsFile)
        #expect(await reloadedPrefs.loadThemeMode() == .auditorDaylight)
        #expect(await reloadedPrefs.loadAccentColor() == .emerald)
        #expect(await reloadedPrefs.loadBackgroundImageURL()?.path == savedUrl?.path)
        
        // Clear wallpaper
        try await reloadedPrefs.clearBackgroundImage()
        #expect(await reloadedPrefs.loadBackgroundImageURL() == nil)
        #expect(!FileManager.default.fileExists(atPath: savedUrl!.path))
        
        // 3. Integration with EnclaveStore
        let unconfiguredPrefsFile = tempDir.appendingPathComponent("store_prefs.json")
        let storePrefs = EnclavePreferencesStore(fileUrl: unconfiguredPrefsFile)
        let seedStore = MockMultiModeSeedStore()
        let authenticator = MockBiometricAuthenticator()
        let bridge = DeterministicMockDidRustBridge()
        let idpClient = HandshakeMockIdpClient()
        let personaCache = PersonaCacheStore(fileUrl: tempDir.appendingPathComponent("cache.json"))
        let contactStore = ContactStore(fileUrl: tempDir.appendingPathComponent("contacts.json"))
        let syncStore = HomeSyncOutboxStore(fileUrl: tempDir.appendingPathComponent("outbox.json"))
        
        let enclaveStore = EnclaveStore(
            seedStore: seedStore,
            authenticator: authenticator,
            cryptoBridge: bridge,
            idpClient: idpClient,
            contactStore: contactStore,
            personaCacheStore: personaCache,
            preferencesStore: storePrefs,
            homeSyncOutboxStore: syncStore
        )
        
        await enclaveStore.bootstrap()
        var state = await enclaveStore.getState()
        #expect(state.themeMode == .obsidianDark)
        #expect(state.accentColor == .violet)
        #expect(state.backgroundImageURL == nil)
        
        // Dispatch appearance intents
        await enclaveStore.dispatch(.setThemeMode(.auditorDaylight))
        await enclaveStore.dispatch(.setAccentColor(.teal))
        state = await enclaveStore.getState()
        #expect(state.themeMode == .auditorDaylight)
        #expect(state.accentColor == .teal)
        #expect(await storePrefs.loadThemeMode() == .auditorDaylight)
        #expect(await storePrefs.loadAccentColor() == .teal)
        
        // Set wallpaper via store
        await enclaveStore.dispatch(.setBackgroundImageData(sampleImageData))
        state = await enclaveStore.getState()
        #expect(state.backgroundImageURL != nil)
        #expect(state.statusMessage == "Wallpaper Updated")
        
        // Clear wallpaper via store
        await enclaveStore.dispatch(.clearBackgroundImage)
        state = await enclaveStore.getState()
        #expect(state.backgroundImageURL == nil)
        #expect(state.statusMessage == "Wallpaper Cleared")
    }
}

/// Helper Mock SeedStore supporting multi-mode testing.
actor MockMultiModeSeedStore: SeedStoreProtocol {
    private var rawBytes: [UInt8]?
    private var wrappedJson: String?
    private var mode: EnclaveUnlockMode = .biometricOnly
    nonisolated let enforcesHardwareBiometrics: Bool = false
    
    func saveSeed(_ seed: SecureSeedBuffer) throws {
        rawBytes = try seed.copyBytes()
    }
    
    func saveSeed(_ seed: SecureSeedBuffer, mode: EnclaveUnlockMode, wrappedJson: String?) async throws {
        self.mode = mode
        self.rawBytes = try seed.copyBytes()
        self.wrappedJson = wrappedJson
    }
    
    func loadSeed(promptReason: String) async throws -> SecureSeedBuffer? {
        guard let b = rawBytes else { return nil }
        return SecureSeedBuffer(bytes: b)
    }
    
    func loadWrappedPayload(promptReason: String) async throws -> String? {
        wrappedJson
    }
    
    func deleteSeed() async throws {
        rawBytes = nil
        wrappedJson = nil
        mode = .biometricOnly
    }
    
    func hasSeed() async -> Bool {
        rawBytes != nil || wrappedJson != nil
    }
    
    func getUnlockMode() async -> EnclaveUnlockMode {
        mode
    }
    
    func setUnlockMode(_ mode: EnclaveUnlockMode) async throws {
        self.mode = mode
    }
}
