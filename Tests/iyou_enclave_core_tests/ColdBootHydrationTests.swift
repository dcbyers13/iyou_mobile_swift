import Testing
import Foundation
@testable import iyou_enclave_core

/// Spy SeedStore that records operation counts to verify zero biometric/decryption calls on cold boot.
actor SpySeedStore: SeedStoreProtocol {
    private var storedBytes: [UInt8]?
    var loadSeedCallCount = 0
    var saveSeedCallCount = 0
    var hasStoredSeedCallCount = 0
    
    init(initialBytes: [UInt8]? = nil) {
        self.storedBytes = initialBytes
    }
    
    func saveSeed(_ seed: SecureSeedBuffer) throws {
        saveSeedCallCount += 1
        storedBytes = try seed.copyBytes()
    }
    
    func loadSeed(promptReason: String) throws -> SecureSeedBuffer? {
        loadSeedCallCount += 1
        guard let bytes = storedBytes else { return nil }
        return SecureSeedBuffer(bytes: bytes)
    }
    
    func loadSeed() throws -> SecureSeedBuffer? {
        try loadSeed(promptReason: "Unlock iyou Sovereign Pocket Enclave")
    }
    
    func deleteSeed() {
        storedBytes = nil
    }
    
    func hasSeed() -> Bool {
        storedBytes != nil
    }
    
    func hasStoredSeed() -> Bool {
        hasStoredSeedCallCount += 1
        return storedBytes != nil
    }
}

/// Spy Authenticator that records biometric prompt calls.
actor SpyBiometricAuthenticator: BiometricAuthenticatorProtocol {
    var promptCount = 0
    var shouldSucceed: Bool = true
    
    func authenticate(reason: String) async throws -> Bool {
        promptCount += 1
        return shouldSucceed
    }
    
    func canAuthenticate() async -> Bool {
        true
    }
}

@Suite("Cold-Boot Hydration, Persona Cache & Single Biometric Unlock Tests")
struct ColdBootHydrationTests {
    
    private func createTempCacheStore() -> (PersonaCacheStore, URL) {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let cacheUrl = tempDir.appendingPathComponent("persona_cache.json")
        return (PersonaCacheStore(fileUrl: cacheUrl), cacheUrl)
    }
    
    @Test("EnclaveStore initializes in .booting status before storage inspection")
    func testInitialStatusIsBooting() async {
        let seedStore = SpySeedStore()
        let authenticator = SpyBiometricAuthenticator()
        let cryptoBridge = LiveDidRustBridge()
        let sessionManager = EnclaveSessionManager()
        let idpClient = HandshakeMockIdpClient()
        let (cacheStore, _) = createTempCacheStore()
        
        let store = EnclaveStore(
            sessionManager: sessionManager,
            seedStore: seedStore,
            authenticator: authenticator,
            cryptoBridge: cryptoBridge,
            idpClient: idpClient,
            personaCacheStore: cacheStore
        )
        
        let state = await store.getState()
        #expect(state.status == .booting)
        #expect(state.isUnlocked == false)
    }
    
    @Test("Cold boot on fresh device (no seed) transitions .booting -> .uninitialized with 0 biometrics")
    func testColdBootUninitializedDevice() async {
        let seedStore = SpySeedStore(initialBytes: nil)
        let authenticator = SpyBiometricAuthenticator()
        let cryptoBridge = LiveDidRustBridge()
        let sessionManager = EnclaveSessionManager()
        let idpClient = HandshakeMockIdpClient()
        let (cacheStore, _) = createTempCacheStore()
        
        let store = EnclaveStore(
            sessionManager: sessionManager,
            seedStore: seedStore,
            authenticator: authenticator,
            cryptoBridge: cryptoBridge,
            idpClient: idpClient,
            personaCacheStore: cacheStore
        )
        
        await store.dispatch(.bootstrap)
        let state = await store.getState()
        
        #expect(state.status == .uninitialized)
        #expect(await seedStore.loadSeedCallCount == 0)
        #expect(await authenticator.promptCount == 0)
    }
    
    @Test("Cold boot on initialized device with cache: restores personas, enters .locked, 0 biometrics, 0 seed loads")
    func testColdBootHydratesFromPersonaCacheWithoutBiometrics() async throws {
        let cryptoBridge = LiveDidRustBridge()
        let rawSeed = cryptoBridge.generateRootSeed()
        let seedBuffer = SecureSeedBuffer(bytes: rawSeed)
        
        let l1 = try cryptoBridge.derivePersona(rootSeed: seedBuffer, index: 1)
        let l2 = try cryptoBridge.derivePersona(rootSeed: seedBuffer, index: 2)
        
        let (cacheStore, _) = createTempCacheStore()
        try await cacheStore.saveCachedPersonas([l1, l2])
        
        let seedStore = SpySeedStore(initialBytes: rawSeed)
        let authenticator = SpyBiometricAuthenticator()
        let sessionManager = EnclaveSessionManager()
        let idpClient = HandshakeMockIdpClient()
        
        let store = EnclaveStore(
            sessionManager: sessionManager,
            seedStore: seedStore,
            authenticator: authenticator,
            cryptoBridge: cryptoBridge,
            idpClient: idpClient,
            personaCacheStore: cacheStore
        )
        
        // Cold boot bootstrap
        await store.dispatch(.bootstrap)
        let state = await store.getState()
        
        // Invariants:
        // 1. Vault is locked
        #expect(state.status == .locked)
        #expect(state.isUnlocked == false)
        // 2. Public personas are immediately available without biometric prompt
        #expect(state.availablePersonas.count == 2)
        #expect(state.activePersona.didKey == l1.didKey)
        #expect(state.activePersona.didKey != "did:key:z6MkuUninitialized")
        // 3. ZERO biometric prompts and ZERO seed decryption calls
        #expect(await authenticator.promptCount == 0)
        #expect(await seedStore.loadSeedCallCount == 0)
        #expect(await seedStore.hasStoredSeedCallCount == 1)
    }
    
    @Test("Interactive single-biometric unlock & lockNow cycle")
    func testSingleBiometricUnlockAndLockNow() async throws {
        let cryptoBridge = LiveDidRustBridge()
        let rawSeed = cryptoBridge.generateRootSeed()
        let (cacheStore, _) = createTempCacheStore()
        
        let seedStore = SpySeedStore(initialBytes: rawSeed)
        let authenticator = SpyBiometricAuthenticator()
        let sessionManager = EnclaveSessionManager()
        let idpClient = HandshakeMockIdpClient()
        
        let store = EnclaveStore(
            sessionManager: sessionManager,
            seedStore: seedStore,
            authenticator: authenticator,
            cryptoBridge: cryptoBridge,
            idpClient: idpClient,
            personaCacheStore: cacheStore
        )
        
        // 1. Bootstrap into locked state
        await store.dispatch(.bootstrap)
        var state = await store.getState()
        #expect(state.status == .locked)
        #expect(await authenticator.promptCount == 0)
        
        // 2. User taps unlock button -> triggers single biometric verification
        await store.dispatch(.unlockEnclave)
        state = await store.getState()
        
        if case .unlocked = state.status {
            // Success
        } else {
            Issue.record("Expected .unlocked, got \(state.status)")
        }
        #expect(state.isUnlocked == true)
        #expect(await authenticator.promptCount == 1)
        #expect(await seedStore.loadSeedCallCount == 1)
        #expect(await sessionManager.isUnlocked() == true)
        
        // 3. User taps lock button -> lockNow purges seed immediately
        await store.dispatch(.lockNow)
        state = await store.getState()
        #expect(state.status == .locked)
        #expect(state.isUnlocked == false)
        #expect(await sessionManager.isUnlocked() == false)
    }
    
    @Test("PersonaCacheStore atomic persistence and security invariants (zero private keys)")
    func testPersonaCacheStoreRoundTrip() async throws {
        let (cacheStore, cacheUrl) = createTempCacheStore()
        
        // Clean start
        let initial = try await cacheStore.loadCachedPersonas()
        #expect(initial.isEmpty)
        
        let p1 = Persona(level: 1, index: 1, didKey: "did:key:z6MkuTest1", label: "Public Persona")
        let p2 = Persona(level: 2, index: 2, didKey: "did:key:z6MkuTest2", label: "Contextual Persona")
        
        try await cacheStore.saveCachedPersonas([p1, p2])
        
        // Verify JSON contents on disk do NOT contain secret keys or seed material
        let rawData = try Data(contentsOf: cacheUrl)
        let jsonString = String(data: rawData, encoding: .utf8) ?? ""
        #expect(jsonString.contains("did:key:z6MkuTest1"))
        #expect(jsonString.contains("did:key:z6MkuTest2"))
        #expect(jsonString.contains("\"cached_personas\""))
        #expect(jsonString.contains("\"profile_id\""))
        #expect(jsonString.contains("\"is_dependent_leaf\""))
        #expect(!jsonString.contains("seed"))
        #expect(!jsonString.contains("secret"))
        #expect(!jsonString.contains("private"))
        
        // Reload from cache
        let loaded = try await cacheStore.loadCachedPersonas()
        #expect(loaded == [p1, p2])
        
        // Clear cache
        try await cacheStore.clearCachedPersonas()
        let cleared = try await cacheStore.loadCachedPersonas()
        #expect(cleared.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: cacheUrl.path))
    }
}
