import Testing
import Foundation
@testable import IYouEnclaveCore

/// Mock in-memory Seed Store for tests.
actor MockSeedStore: SeedStoreProtocol {
    private var storedBytes: [UInt8]?
    
    func saveSeed(_ seed: SecureSeedBuffer) throws {
        storedBytes = try seed.copyBytes()
    }
    
    func loadSeed() throws -> SecureSeedBuffer? {
        guard let bytes = storedBytes else { return nil }
        return SecureSeedBuffer(bytes: bytes)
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
    var shouldSucceed: Bool = true
    
    func authenticate(reason: String) -> Bool {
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
}
