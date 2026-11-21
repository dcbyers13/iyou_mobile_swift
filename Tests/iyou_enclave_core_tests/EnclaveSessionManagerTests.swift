import Testing
import Foundation
@testable import iyou_enclave_core

/// Mock in-memory Seed Store for tests.
actor MockSeedStore: SeedStoreProtocol {
    private var storedBytes: [UInt8]?
    nonisolated let enforcesHardwareBiometrics: Bool
    var loadSeedPromptReason: String?
    
    init(enforcesHardwareBiometrics: Bool = false) {
        self.enforcesHardwareBiometrics = enforcesHardwareBiometrics
    }
    
    func saveSeed(_ seed: SecureSeedBuffer) throws {
        storedBytes = try seed.copyBytes()
    }
    
    func loadSeed(promptReason: String) throws -> SecureSeedBuffer? {
        loadSeedPromptReason = promptReason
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
}

/// Mock Biometric Authenticator for tests.
actor MockBiometricAuthenticator: BiometricAuthenticatorProtocol {
    var promptCount: Int = 0
    var shouldSucceed: Bool = true
    
    func setShouldSucceed(_ value: Bool) {
        shouldSucceed = value
    }
    
    func authenticate(reason: String) -> Bool {
        promptCount += 1
        return shouldSucceed
    }
    
    func canAuthenticate() -> Bool {
        return true
    }
}

@Suite("EnclaveSessionManager Tests")
struct EnclaveSessionManagerTests {
    
    func makeSampleSeed() -> SecureSeedBuffer {
        let dummy = [UInt8](repeating: 0x42, count: 32)
        return SecureSeedBuffer(bytes: dummy)
    }
    
    @Test("Volatile buffer zeroization on wipe")
    func testSecureSeedBufferWipe() throws {
        let seed = makeSampleSeed()
        #expect(seed.isValid)
        
        let bytesBefore = try seed.copyBytes()
        #expect(bytesBefore.count == 32)
        #expect(bytesBefore.first == 0x42)
        
        seed.wipe()
        #expect(!seed.isValid)
        
        #expect(throws: EnclaveError.self) {
            _ = try seed.copyBytes()
        }
    }
    
    @Test("Immediate grace window (0m) expiry")
    func testImmediateGraceWindow() async throws {
        let manager = EnclaveSessionManager(defaultGraceWindow: .immediate)
        let store = MockSeedStore()
        
        let seed = makeSampleSeed()
        try await manager.storeSeed(seed, to: store)
        
        // At t = 0 (immediate transaction), session is accessible
        #expect(await manager.isUnlocked())
        
        // At t = 2s, immediate grace window has expired
        let expiredTime = Date().addingTimeInterval(2.0)
        #expect(await !manager.isUnlocked(at: expiredTime))
        
        do {
            _ = try await manager.getUnlockedSeed(at: expiredTime)
            Issue.record("Expected getUnlockedSeed to throw sessionLocked")
        } catch let error as EnclaveError {
            #expect(error == .sessionLocked)
        }
    }
    
    @Test("5-Minute grace window expiry")
    func testFiveMinuteGraceWindow() async throws {
        let manager = EnclaveSessionManager(defaultGraceWindow: .fiveMinutes)
        let store = MockSeedStore()
        let seed = makeSampleSeed()
        try await manager.storeSeed(seed, to: store)
        
        let now = Date()
        // Unlocked within 300s
        #expect(await manager.isUnlocked(at: now.addingTimeInterval(299)))
        // Expired after 300s
        #expect(await !manager.isUnlocked(at: now.addingTimeInterval(301)))
    }
    
    @Test("15-Minute grace window expiry")
    func testFifteenMinuteGraceWindow() async throws {
        let manager = EnclaveSessionManager(defaultGraceWindow: .fifteenMinutes)
        let store = MockSeedStore()
        let seed = makeSampleSeed()
        try await manager.storeSeed(seed, to: store)
        
        let now = Date()
        // Unlocked within 900s
        #expect(await manager.isUnlocked(at: now.addingTimeInterval(899)))
        // Expired after 900s
        #expect(await !manager.isUnlocked(at: now.addingTimeInterval(901)))
    }
    
    @Test("Background transition purges memory immediately")
    func testBackgroundPurge() async throws {
        let manager = EnclaveSessionManager(defaultGraceWindow: .fifteenMinutes)
        let store = MockSeedStore()
        let seed = makeSampleSeed()
        try await manager.storeSeed(seed, to: store)
        
        #expect(await manager.isUnlocked())
        
        // App goes to background
        await manager.onBackground()
        
        #expect(await !manager.isUnlocked())
        do {
            _ = try await manager.getUnlockedSeed()
            Issue.record("Expected getUnlockedSeed to throw sessionLocked after onBackground")
        } catch let error as EnclaveError {
            #expect(error == .sessionLocked)
        }
    }
    
    @Test("Manual panic lock clears seed")
    func testManualLock() async throws {
        let manager = EnclaveSessionManager(defaultGraceWindow: .fiveMinutes)
        let store = MockSeedStore()
        let seed = makeSampleSeed()
        try await manager.storeSeed(seed, to: store)
        
        #expect(await manager.isUnlocked())
        
        await manager.lock()
        #expect(await !manager.isUnlocked())
    }
    
    @Test("Hardware biometric store bypasses secondary authenticator prompt (eliminates double prompt)")
    func testHardwareBiometricsBypassesSecondaryPrompt() async throws {
        let manager = EnclaveSessionManager(defaultGraceWindow: .fiveMinutes)
        let hardwareStore = MockSeedStore(enforcesHardwareBiometrics: true)
        let authenticator = MockBiometricAuthenticator()
        
        let seed = makeSampleSeed()
        try await hardwareStore.saveSeed(seed)
        
        // Unlock via hardware-backed store
        try await manager.unlock(with: hardwareStore, authenticator: authenticator, reason: "Verify Identity")
        
        // Invariants:
        // 1. Authenticator prompt count is ZERO (no secondary prompt)
        #expect(await authenticator.promptCount == 0)
        // 2. Hardware store received prompt reason
        #expect(await hardwareStore.loadSeedPromptReason == "Verify Identity")
        // 3. Session is now unlocked
        #expect(await manager.isUnlocked())
    }
    
    @Test("Software seed store requires biometric authenticator prompt")
    func testSoftwareBiometricsRequiresAuthenticatorPrompt() async throws {
        let manager = EnclaveSessionManager(defaultGraceWindow: .fiveMinutes)
        let softwareStore = MockSeedStore(enforcesHardwareBiometrics: false)
        let authenticator = MockBiometricAuthenticator()
        
        let seed = makeSampleSeed()
        try await softwareStore.saveSeed(seed)
        
        // Unlock via software store
        try await manager.unlock(with: softwareStore, authenticator: authenticator)
        
        // Invariants:
        // 1. Authenticator prompt count is 1
        #expect(await authenticator.promptCount == 1)
        // 2. Session is now unlocked
        #expect(await manager.isUnlocked())
    }
    
    @Test("Software seed store throws biometricFailed when authenticator rejects")
    func testSoftwareBiometricsRejectionThrows() async throws {
        let manager = EnclaveSessionManager(defaultGraceWindow: .fiveMinutes)
        let softwareStore = MockSeedStore(enforcesHardwareBiometrics: false)
        let authenticator = MockBiometricAuthenticator()
        await authenticator.setShouldSucceed(false)
        
        let seed = makeSampleSeed()
        try await softwareStore.saveSeed(seed)
        
        do {
            try await manager.unlock(with: softwareStore, authenticator: authenticator)
            Issue.record("Expected unlock to throw biometricFailed")
        } catch let error as EnclaveError {
            #expect(error == .biometricFailed("Biometric authentication rejected"))
        }
        
        #expect(await !manager.isUnlocked())
    }
}
