import Testing
import Foundation
@testable import iyou_enclave_core

@Suite("SEC-003: device_sig wire parity & 2-of-3 Inner Circle social recovery")
struct SocialRecoveryAndUnpairTests {
    
    // MARK: - device_sig tag parity
    
    @Test("Rust FFI emits all three unpair tags and a verifiable device_sig")
    func testDeviceSigTagAndVerification() throws {
        let bridge = LiveDidRustBridge()
        let seed = bridge.generateRootSeed()
        let seedBuffer = SecureSeedBuffer(bytes: seed)
        let device = try bridge.derivePersona(rootSeed: seedBuffer, index: 1)
        
        let eventJson = try bridge.buildDeviceUnpairEvent(
            rootSeed: seedBuffer,
            deviceDid: device.didKey
        )
        let data = try #require(eventJson.data(using: .utf8))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let tags = try #require(json["tags"] as? [[String]])
        let createdAt = try #require((json["created_at"] as? NSNumber)?.int64Value)
        
        #expect(try #require(json["kind"] as? Int) == 24133)
        #expect(tags.contains(["t", "iyou-device-unpair"]))
        #expect(tags.contains(["d", device.didKey]))
        
        let deviceSigTag = try #require(tags.first { $0.first == "device_sig" })
        #expect(deviceSigTag.count == 2)
        let sigHex = deviceSigTag[1]
        #expect(sigHex.count == 128) // 64-byte Ed25519 signature
        
        let verified = try bridge.verifyDeviceUnpairSignature(
            deviceDid: device.didKey,
            createdAt: createdAt,
            sigHex: sigHex
        )
        #expect(verified)
        // Tampered timestamp must fail verification.
        let tamperedVerified = try bridge.verifyDeviceUnpairSignature(
            deviceDid: device.didKey,
            createdAt: createdAt + 1,
            sigHex: sigHex
        )
        #expect(!tamperedVerified)
    }
    
    // MARK: - Shamir 2-of-3 split / reconstruct
    
    @Test("Rust FFI splits and reconstructs 2-of-3 shards and rejects tampering")
    func testShamirRoundTripAndTamperRejection() throws {
        let bridge = LiveDidRustBridge()
        let seed = bridge.generateRootSeed()
        let seedBuffer = SecureSeedBuffer(bytes: seed)
        
        let shares = try bridge.splitRootSeedShards(rootSeed: seedBuffer)
        #expect(shares.count == 3)
        
        for pair in [[0, 1], [0, 2], [1, 2]] {
            let restored = try bridge.reconstructRootSeedFromShards(
                shards: [shares[pair[0]], shares[pair[1]]]
            )
            #expect(restored == seed)
        }
        
        let restoredAll = try bridge.reconstructRootSeedFromShards(shards: shares)
        #expect(restoredAll == seed)
        
        // A tampered share is detected when the full set is cross-checked.
        var tampered = shares
        tampered[1] = String(tampered[1].dropLast()) + "ff"
        #expect(throws: EnclaveError.self) {
            try bridge.reconstructRootSeedFromShards(shards: tampered)
        }
        
        // Too few shards are rejected.
        #expect(throws: EnclaveError.self) {
            try bridge.reconstructRootSeedFromShards(shards: [shares[0]])
        }
    }
    
    @Test("Recovery share is sealed to the guardian DID public key")
    func testRecoveryShardEncryption() throws {
        let bridge = LiveDidRustBridge()
        let seed = bridge.generateRootSeed()
        let seedBuffer = SecureSeedBuffer(bytes: seed)
        let guardian = try bridge.derivePersona(rootSeed: seedBuffer, index: 2)
        let shares = try bridge.splitRootSeedShards(rootSeed: seedBuffer)
        
        let bundle = try bridge.encryptRecoveryShard(
            shareHex: shares[0],
            guardianDid: guardian.didKey
        )
        let bundleData = try #require(bundle.data(using: .utf8))
        let json = try #require(try JSONSerialization.jsonObject(with: bundleData) as? [String: Any])
        #expect(json["guardian_did"] as? String == guardian.didKey)
        #expect(json["ciphertext_b64"] as? String != nil)
        #expect(json["ephemeral_pub_hex"] as? String != nil)
    }
    
    // MARK: - Issuance ceremony + onboarding recovery through the store
    
    @Test("Shard issuance requires at least 3 Level 0 contacts and produces 3 bundles")
    func testIssuanceCeremony() async throws {
        let fixture = try makeStore()
        let store = fixture.store
        let contactStore = fixture.contactStore
        
        try await store.createNewEnclave()
        
        // Two guardians are not enough.
        try await contactStore.addContact(innerCircleContact("g1"))
        try await contactStore.addContact(innerCircleContact("g2"))
        await store.dispatch(.issueRecoveryShards(passphrase: nil))
        var state = await store.getState()
        #expect(state.recoveryShardBundles.isEmpty)
        #expect(state.error != nil)
        
        // Three guardians unlock the ceremony.
        try await contactStore.addContact(innerCircleContact("g3"))
        await store.dispatch(.issueRecoveryShards(passphrase: nil))
        state = await store.getState()
        #expect(state.error == nil)
        #expect(state.recoveryShardBundles.count == 3)
        #expect(state.recoveryShardBundles.allSatisfy { $0.shareUri.hasPrefix("iyourecover://shard?bundle=") })
        #expect(state.recoveryShardBundles.allSatisfy { !$0.encryptedBundle.isEmpty })
    }
    
    @Test("Any 2 guardian shards reconstruct and initialize the vault")
    func testOnboardingRecoveryFromShards() async throws {
        let fixture = try makeStore()
        let store = fixture.store
        
        try await store.createNewEnclave()
        guard let originalSeed = await fixture.seedStore.currentSeedBytes else {
            throw TestError.missingSeed
        }
        
        try await fixture.contactStore.addContact(innerCircleContact("g1"))
        try await fixture.contactStore.addContact(innerCircleContact("g2"))
        try await fixture.contactStore.addContact(innerCircleContact("g3"))
        await store.dispatch(.issueRecoveryShards(passphrase: nil))
        let bundles = await store.getState().recoveryShardBundles
        #expect(bundles.count == 3)
        
        // Wipe the vault as in unpair-and-wipe, then recover from shards 1 and 3.
        await store.dispatch(.unpairAndWipeCompanion)
        var state = await store.getState()
        #expect(state.status == .uninitialized)
        
        await store.dispatch(.recoverFromShards([bundles[0].shareUri, bundles[2].shareUri]))
        state = await store.getState()
        let recoveredSeed = await fixture.seedStore.currentSeedBytes
        #expect(state.error == nil)
        #expect(state.isUnlocked)
        #expect(recoveredSeed == originalSeed)
    }
    
    @Test("DeepLinkRouter parses iyourecover://shard bundles")
    func testRecoveryDeepLinkRoute() throws {
        let router = DeepLinkRouter()
        let url = try #require(URL(string: "iyourecover://shard?bundle=QUJD"))
        let route = try router.parse(url: url)
        #expect(route == .recoveryShard(bundle: "QUJD"))
    }
    
    // MARK: - Fixtures
    
    private enum TestError: Error { case missingSeed }
    
    private struct StoreFixture {
        let store: EnclaveStore
        let seedStore: MockMultiModeSeedStore
        let contactStore: ContactStore
    }
    
    private func makeStore() throws -> StoreFixture {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        
        let seedStore = MockMultiModeSeedStore()
        let contactStore = ContactStore(fileUrl: tempDir.appendingPathComponent("contacts.json"))
        let store = EnclaveStore(
            seedStore: seedStore,
            authenticator: MockBiometricAuthenticator(),
            cryptoBridge: DeterministicMockDidRustBridge(),
            idpClient: HandshakeMockIdpClient(),
            contactStore: contactStore,
            personaCacheStore: PersonaCacheStore(fileUrl: tempDir.appendingPathComponent("cache.json")),
            preferencesStore: EnclavePreferencesStore(fileUrl: tempDir.appendingPathComponent("prefs.json")),
            homeSyncOutboxStore: HomeSyncOutboxStore(fileUrl: tempDir.appendingPathComponent("outbox.json")),
            credentialStore: CredentialStore(fileUrl: tempDir.appendingPathComponent("credentials.json"))
        )
        return StoreFixture(store: store, seedStore: seedStore, contactStore: contactStore)
    }
    
    private func innerCircleContact(_ name: String) -> PeerContact {
        PeerContact(
            peerId: "did:key:z6MkGuardian\(name)",
            displayName: name,
            trustLevel: .level0,
            isMutual: true
        )
    }
}

private extension MockMultiModeSeedStore {
    var currentSeedBytes: [UInt8]? {
        get async {
            guard let seed = try? await loadSeed(promptReason: "test") else { return nil }
            return try? seed.copyBytes()
        }
    }
}
