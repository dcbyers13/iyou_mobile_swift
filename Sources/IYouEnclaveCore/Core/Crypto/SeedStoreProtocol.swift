import Foundation

/// Platform-agnostic storage contract for the 32-byte Ed25519 root seed.
///
/// On iOS: Implemented via Hardware-Backed Keychain with `kSecAccessControlBiometryCurrentSet`.
/// On Android: Implemented via Android Keystore system.
public protocol SeedStoreProtocol: Sendable {
    func saveSeed(_ seed: SecureSeedBuffer) async throws
    func loadSeed() async throws -> SecureSeedBuffer?
    func deleteSeed() async throws
    func hasSeed() async -> Bool
    func hasStoredSeed() async -> Bool
}

extension SeedStoreProtocol {
    public func hasStoredSeed() async -> Bool {
        await hasSeed()
    }
}
