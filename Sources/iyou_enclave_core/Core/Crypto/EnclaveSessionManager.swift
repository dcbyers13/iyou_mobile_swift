import Foundation

/// Swift 6 Actor managing the biometric grace window and volatile memory custody.
///
/// Security Invariants:
/// - Enforces configurable grace window (`0m` immediate lock, `5m`, or `15m`).
/// - Zeroes and purges the in-memory root seed immediately on timer expiry, manual panic lock,
///   or application background transition (`scenePhase == .background`).
public actor EnclaveSessionManager {
    private var inMemorySeed: SecureSeedBuffer?
    private var graceWindow: GraceWindowDuration
    private var lastUnlockedAt: Date?
    
    public init(defaultGraceWindow: GraceWindowDuration = .immediate) {
        self.graceWindow = defaultGraceWindow
    }
    
    public func setGraceWindow(_ duration: GraceWindowDuration) {
        self.graceWindow = duration
    }
    
    public func currentGraceWindow() -> GraceWindowDuration {
        graceWindow
    }
    
    public func isUnlocked(at referenceDate: Date = Date()) -> Bool {
        guard let seed = inMemorySeed, seed.isValid, let lastUnlocked = lastUnlockedAt else {
            return false
        }
        let elapsed = referenceDate.timeIntervalSince(lastUnlocked)
        let maxAllowed = (graceWindow == .immediate) ? 1.0 : graceWindow.seconds
        return elapsed >= 0 && elapsed <= maxAllowed
    }
    
    public func unlock(
        with seedStore: SeedStoreProtocol,
        authenticator: BiometricAuthenticatorProtocol,
        reason: String = "Unlock iyou Sovereign Pocket Enclave"
    ) async throws {
        // When seedStore already enforces hardware biometrics (e.g., iOS Keychain with
        // kSecAccessControlBiometryCurrentSet), bypass the secondary LAContext prompt to avoid
        // triggering a double Touch ID / Face ID dialog.
        if !seedStore.enforcesHardwareBiometrics {
            let authSuccess = try await authenticator.authenticate(reason: reason)
            guard authSuccess else {
                throw EnclaveError.biometricFailed("Biometric authentication rejected")
            }
        }
        
        guard let seed = try await seedStore.loadSeed(promptReason: reason) else {
            throw EnclaveError.seedNotFound
        }
        
        inMemorySeed?.wipe()
        inMemorySeed = seed
        lastUnlockedAt = Date()
    }
    
    public func storeSeed(
        _ seed: SecureSeedBuffer,
        to seedStore: SeedStoreProtocol
    ) async throws {
        try await seedStore.saveSeed(seed)
        inMemorySeed?.wipe()
        inMemorySeed = seed
        lastUnlockedAt = Date()
    }
    
    public func getUnlockedSeed(at referenceDate: Date = Date()) throws -> SecureSeedBuffer {
        guard let seed = inMemorySeed, seed.isValid, let lastUnlocked = lastUnlockedAt else {
            throw EnclaveError.sessionLocked
        }
        
        let elapsed = referenceDate.timeIntervalSince(lastUnlocked)
        let maxAllowed = (graceWindow == .immediate) ? 1.0 : graceWindow.seconds
        if elapsed > maxAllowed {
            lock()
            throw EnclaveError.sessionLocked
        }
        
        return seed
    }
    
    /// Immediate manual panic lock or session termination.
    public func lock() {
        inMemorySeed?.wipe()
        inMemorySeed = nil
        lastUnlockedAt = nil
    }
    
    /// Zeroizes memory immediately when application enters background.
    public func onBackground() {
        lock()
    }
}
