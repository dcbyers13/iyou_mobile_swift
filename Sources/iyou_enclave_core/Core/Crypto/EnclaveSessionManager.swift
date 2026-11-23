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
    private var isStepUpLockActive: Bool = false
    
    public init(defaultGraceWindow: GraceWindowDuration = .immediate) {
        self.graceWindow = defaultGraceWindow
    }
    
    public func setStepUpLockActive(_ active: Bool) {
        self.isStepUpLockActive = active
    }
    
    public func isStepUpActive() -> Bool {
        isStepUpLockActive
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
        isStepUpLockActive = false
    }

    public func unlockWithPassphrase(
        passphrase: String,
        with seedStore: SeedStoreProtocol,
        authenticator: BiometricAuthenticatorProtocol,
        cryptoBridge: DidRustBridgeProtocol,
        reason: String = "Unlock iyou Sovereign Pocket Enclave"
    ) async throws {
        let mode = await seedStore.getUnlockMode()
        
        if mode == .biometricPlusPassphrase {
            // First factor: Biometrics
            if !seedStore.enforcesHardwareBiometrics {
                let authSuccess = try await authenticator.authenticate(reason: reason)
                guard authSuccess else {
                    throw EnclaveError.biometricFailed("Biometric authentication rejected")
                }
            }
            guard let wrappedJson = try await seedStore.loadWrappedPayload(promptReason: reason) else {
                throw EnclaveError.seedNotFound
            }
            let seedBytes = try cryptoBridge.unwrapSeedWithPassphrase(wrappedJson: wrappedJson, passphrase: passphrase)
            let buffer = SecureSeedBuffer(bytes: seedBytes)
            inMemorySeed?.wipe()
            inMemorySeed = buffer
            lastUnlockedAt = Date()
            
            // Re-seal legacy ver: 1 envelopes to ver: 2 Argon2id per OMNI-ENCLAVE-SPEC-V1 §4.1
            if !wrappedJson.contains("\"ver\": 2") {
                if let rewrapped = try? cryptoBridge.wrapSeedWithPassphrase(seed: seedBytes, passphrase: passphrase) {
                    try? await seedStore.saveSeed(buffer, mode: mode, wrappedJson: rewrapped)
                }
            }
        } else if mode == .passphraseOnly {
            guard let wrappedJson = try await seedStore.loadWrappedPayload(promptReason: reason) else {
                throw EnclaveError.seedNotFound
            }
            let seedBytes = try cryptoBridge.unwrapSeedWithPassphrase(wrappedJson: wrappedJson, passphrase: passphrase)
            let buffer = SecureSeedBuffer(bytes: seedBytes)
            inMemorySeed?.wipe()
            inMemorySeed = buffer
            lastUnlockedAt = Date()
            
            // Re-seal legacy ver: 1 envelopes to ver: 2 Argon2id per OMNI-ENCLAVE-SPEC-V1 §4.1
            if !wrappedJson.contains("\"ver\": 2") {
                if let rewrapped = try? cryptoBridge.wrapSeedWithPassphrase(seed: seedBytes, passphrase: passphrase) {
                    try? await seedStore.saveSeed(buffer, mode: mode, wrappedJson: rewrapped)
                }
            }
        } else {
            // biometricOnly - standard unlock
            try await unlock(with: seedStore, authenticator: authenticator, reason: reason)
        }
    }

    public func switchUnlockMode(
        newMode: EnclaveUnlockMode,
        currentPassphrase: String?,
        newPassphrase: String?,
        seedStore: SeedStoreProtocol,
        cryptoBridge: DidRustBridgeProtocol,
        authenticator: BiometricAuthenticatorProtocol
    ) async throws {
        let currentMode = await seedStore.getUnlockMode()
        if currentMode == newMode { return }
        
        var currentSeed: SecureSeedBuffer
        if let unlocked = try? getUnlockedSeed() {
            currentSeed = unlocked
        } else {
            if currentMode.requiresPassphrase {
                guard let pass = currentPassphrase, !pass.isEmpty else {
                    throw EnclaveError.cryptoBridgeFailed("Current passphrase required to switch unlock modes")
                }
                try await unlockWithPassphrase(
                    passphrase: pass,
                    with: seedStore,
                    authenticator: authenticator,
                    cryptoBridge: cryptoBridge
                )
            } else {
                try await unlock(with: seedStore, authenticator: authenticator)
            }
            currentSeed = try getUnlockedSeed()
        }
        
        let seedBytes = try currentSeed.copyBytes()
        var wrappedJson: String? = nil
        if newMode.requiresPassphrase {
            guard let newPass = newPassphrase, newPass.trimmingCharacters(in: .whitespacesAndNewlines).count >= 6 else {
                throw EnclaveError.cryptoBridgeFailed("New PIN/passphrase must be at least 6 characters")
            }
            wrappedJson = try cryptoBridge.wrapSeedWithPassphrase(seed: seedBytes, passphrase: newPass)
        }
        
        try await seedStore.saveSeed(currentSeed, mode: newMode, wrappedJson: wrappedJson)
        try await seedStore.setUnlockMode(newMode)
    }
    
    public func storeSeed(
        _ seed: SecureSeedBuffer,
        to seedStore: SeedStoreProtocol
    ) async throws {
        try await seedStore.saveSeed(seed)
        inMemorySeed?.wipe()
        inMemorySeed = seed
        lastUnlockedAt = Date()
        isStepUpLockActive = false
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
