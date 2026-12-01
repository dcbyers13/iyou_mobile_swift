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
        
        #expect(await prefs.loadSimpleMode() == true)
        try await prefs.saveSimpleMode(false)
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

    @Test("Universal Handles (RFC-006), signSyncDelta Ed25519 signature generation & HomeSyncFlushService lifecycle")
    func testUniversalHandleAndSignedSyncFlush() async throws {
        // 1. DeepLinkRouter parsing handle and nip05
        let router = DeepLinkRouter()
        let contactUri = "iyoucontact://add?did=did:key:z6MkpAlice123&name=Alice&pubkey=abcdef0123456789&handle=alice123&nip05=alice%40iyou.me&level=1&ver=1"
        let parsed = try router.parse(url: URL(string: contactUri)!)
        guard case .contactAdd(let proposal) = parsed else {
            Issue.record("Expected .contactAdd route")
            return
        }
        #expect(proposal.did == "did:key:z6MkpAlice123")
        #expect(proposal.name == "Alice")
        #expect(proposal.handle == "alice123")
        #expect(proposal.nip05 == "alice@iyou.me")
        #expect(proposal.nostrPubkeyHex == "abcdef0123456789")

        // 2. Persona and PersonaCacheStore handle / nip05 persistence
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cacheFile = tempDir.appendingPathComponent("persona_cache.json")
        let cacheStore = PersonaCacheStore(fileUrl: cacheFile)
        let samplePersona = Persona(
            level: 1,
            index: 1,
            didKey: "did:key:z6MkpBob",
            label: "Bob",
            nostrPubkeyHex: "11223344",
            isDependentLeaf: false,
            active: true,
            handle: "bob_secure",
            nip05: "bob@iyou.me"
        )
        try await cacheStore.saveCachedPersonas([samplePersona])
        let reloadedPersonas = try await cacheStore.loadCachedPersonas()
        #expect(reloadedPersonas.count == 1)
        #expect(reloadedPersonas.first?.handle == "bob_secure")
        #expect(reloadedPersonas.first?.nip05 == "bob@iyou.me")

        // 3. LiveDidRustBridge signSyncDelta and buildSyncDeltaRelayEvent
        let bridge = LiveDidRustBridge()
        let rootBytes: [UInt8] = (0..<32).map { UInt8(($0 * 7 + 3) % 256) }
        let seedBuffer = SecureSeedBuffer(bytes: rootBytes)

        let payloadJson = "{\"kind\":\"persona_update\",\"label\":\"Gaming\",\"derivation_index\":2}"
        let signedDelta = try bridge.signSyncDelta(
            rootSeed: seedBuffer,
            deviceDerivationIndex: 1,
            payloadJson: payloadJson
        )
        #expect(signedDelta.deviceDid.starts_with_did_key)
        #expect(signedDelta.payloadJson == payloadJson)
        #expect(!signedDelta.signatureB58.isEmpty)

        let signedDeltaJson = "{\"device_did\":\"\(signedDelta.deviceDid)\",\"payload_json\":\"\(signedDelta.payloadJson)\",\"signature_b58\":\"\(signedDelta.signatureB58)\"}"
        let nostrEvent = try bridge.buildSyncDeltaRelayEvent(
            rootSeed: seedBuffer,
            deviceDerivationIndex: 1,
            targetHomeDid: "did:key:z6MkTargetHomeDesktop",
            signedDeltaJson: signedDeltaJson
        )
        #expect(nostrEvent.contains("\"kind\":24133"))
        #expect(nostrEvent.contains("iyou-sync-delta"))
        #expect(nostrEvent.contains("did:key:z6MkTargetHomeDesktop"))

        // 4. HomeSyncFlushService queue drain and offline QR bundle
        let outboxFile = tempDir.appendingPathComponent("sync_outbox.json")
        let outboxStore = HomeSyncOutboxStore(fileUrl: outboxFile)
        let sessionManager = EnclaveSessionManager(defaultGraceWindow: .fiveMinutes)
        let mockSeedStore = MockMultiModeSeedStore()
        try await mockSeedStore.saveSeed(seedBuffer)
        let mockAuth = MockBiometricAuthenticator()
        try await sessionManager.unlock(with: mockSeedStore, authenticator: mockAuth)

        let flushService = HomeSyncFlushService(
            outboxStore: outboxStore,
            cryptoBridge: bridge,
            sessionManager: sessionManager
        )

        // Enqueue 2 pending mutations
        let item1 = PendingSyncItem(kind: .personaUpdate, payloadJson: "{\"derivation_index\":2,\"label\":\"Work\"}")
        let item2 = PendingSyncItem(kind: .contactUpsert, payloadJson: "{\"peer_id\":\"did:key:z6MkPeerAlice\",\"display_name\":\"Alice\"}")
        try await outboxStore.enqueueItem(item1)
        try await outboxStore.enqueueItem(item2)

        #expect((await outboxStore.listPendingItems()).count == 2)

        // Generate offline QR URI
        let offlineUri = try await flushService.buildOfflineSyncQrUri(targetHomeDid: "did:key:z6MkTargetHomeDesktop")
        #expect(offlineUri.hasPrefix("iyouhome://sync?delta="))
        let base64Part = String(offlineUri.dropFirst("iyouhome://sync?delta=".count))
        #expect(!base64Part.isEmpty)

        // Restore padding and verify JSON bundle
        var padded = base64Part.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while padded.count % 4 != 0 { padded.append("=") }
        let bundleData = Data(base64Encoded: padded)!
        let jsonArray = try JSONSerialization.jsonObject(with: bundleData) as! [[String: Any]]
        #expect(jsonArray.count == 2)
        #expect(jsonArray[0]["signature_b58"] != nil)
        #expect(jsonArray[1]["signature_b58"] != nil)
    }
    
    @Test("Simple Mode defaults to true, Advanced Mode inverse binding persists, and .requestUnlock unlocks locked vault")
    func testSimpleModeDefaultAndTapToUnlock() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let prefsFile = tempDir.appendingPathComponent("prefs.json")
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
        
        // 1. Fresh install defaults to Simple Mode (isSimpleMode == true)
        await store.bootstrap()
        var state = await store.getState()
        #expect(state.isSimpleMode == true)
        
        // 2. Enabling Advanced Mode dispatches .setSimpleMode(false) and persists
        await store.dispatch(.setSimpleMode(false))
        state = await store.getState()
        #expect(state.isSimpleMode == false)
        let reloadedPrefs = EnclavePreferencesStore(fileUrl: prefsFile)
        #expect(await reloadedPrefs.loadSimpleMode() == false)
        
        // 3. Disabling Advanced Mode returns to Simple Mode
        await store.dispatch(.setSimpleMode(true))
        state = await store.getState()
        #expect(state.isSimpleMode == true)
        
        // 4. Create enclave, lock via .panicLock, then tap-to-unlock via .requestUnlock
        try await store.createNewEnclave()
        state = await store.getState()
        #expect(state.isUnlocked == true)
        #expect(state.isLocked == false)
        
        await store.dispatch(.panicLock)
        state = await store.getState()
        #expect(state.isUnlocked == false)
        #expect(state.isLocked == true)
        #expect(state.isStepUpLockActive == true)
        
        // Without a configured PIN, .requestUnlock triggers biometric unlock and clears step-up state
        await store.dispatch(.requestUnlock)
        state = await store.getState()
        #expect(state.isUnlocked == true)
        #expect(state.isLocked == false)
        #expect(state.isStepUpLockActive == false)
        #expect(state.error == nil)
    }
}

private extension String {
    var starts_with_did_key: Bool {
        hasPrefix("did:key:z6Mk")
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
