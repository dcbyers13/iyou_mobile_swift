import Foundation

/// Platform-agnostic storage contract for the 32-byte Ed25519 root seed.
///
/// On iOS: Implemented via Hardware-Backed Keychain with `kSecAccessControlBiometryCurrentSet`.
/// On Android: Implemented via Android Keystore system.
public protocol SeedStoreProtocol: Sendable {
    var enforcesHardwareBiometrics: Bool { get }
    func saveSeed(_ seed: SecureSeedBuffer) async throws
    func saveSeed(_ seed: SecureSeedBuffer, mode: EnclaveUnlockMode, wrappedJson: String?) async throws
    func loadSeed(promptReason: String) async throws -> SecureSeedBuffer?
    func loadSeed() async throws -> SecureSeedBuffer?
    func loadWrappedPayload(promptReason: String) async throws -> String?
    func deleteSeed() async throws
    func hasSeed() async -> Bool
    func hasStoredSeed() async -> Bool
    func getUnlockMode() async -> EnclaveUnlockMode
    func setUnlockMode(_ mode: EnclaveUnlockMode) async throws
}

extension SeedStoreProtocol {
    public var enforcesHardwareBiometrics: Bool {
        false
    }
    
    public func saveSeed(_ seed: SecureSeedBuffer, mode: EnclaveUnlockMode, wrappedJson: String?) async throws {
        try await saveSeed(seed)
    }
    
    public func loadSeed() async throws -> SecureSeedBuffer? {
        try await loadSeed(promptReason: "Unlock iyou Sovereign Pocket Enclave")
    }
    
    public func loadSeed(promptReason: String) async throws -> SecureSeedBuffer? {
        try await loadSeed()
    }
    
    public func loadWrappedPayload(promptReason: String) async throws -> String? {
        nil
    }
    
    public func hasStoredSeed() async -> Bool {
        await hasSeed()
    }
    
    public func getUnlockMode() async -> EnclaveUnlockMode {
        .biometricOnly
    }
    
    public func setUnlockMode(_ mode: EnclaveUnlockMode) async throws {}
}
