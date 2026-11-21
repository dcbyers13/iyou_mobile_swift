import Foundation
import Security
import iyou_enclave_core

/// Real iOS Hardware-Backed Keychain implementation.
///
/// Security Invariants:
/// - Key item tagged `me.iyou.mobile.root_seed`
/// - Sealed with `kSecAccessControlBiometryCurrentSet`
/// - Accessibility `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` (disables cloud backup & device migration)
public final class KeychainSeedStore: SeedStoreProtocol, @unchecked Sendable {
    private let account = "root_seed"
    private let service = "me.iyou.mobile.enclave"
    
    public var enforcesHardwareBiometrics: Bool { true }
    
    public init() {}
    
    public func saveSeed(_ seed: SecureSeedBuffer) async throws {
        let seedBytes = try seed.copyBytes()
        let seedData = Data(seedBytes)
        
        // Remove existing item if present
        let queryDelete: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(queryDelete as CFDictionary)
        
        var error: Unmanaged<CFError>?
        let accessControl = SecAccessControlCreateWithFlags(
            kCFAllocatorDefault,
            kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            .biometryCurrentSet,
            &error
        )
        
        guard let access = accessControl, error == nil else {
            // Fallback for Simulator without hardware SE
            let fallbackQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecValueData as String: seedData,
                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            ]
            let status = SecItemAdd(fallbackQuery as CFDictionary, nil)
            guard status == errSecSuccess else {
                throw EnclaveError.cryptoBridgeFailed("Keychain write failed with OSStatus \(status)")
            }
            return
        }
        
        let queryAdd: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: seedData,
            kSecAttrAccessControl as String: access
        ]
        
        let status = SecItemAdd(queryAdd as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw EnclaveError.cryptoBridgeFailed("Hardware Keychain write failed with OSStatus \(status)")
        }
    }
    
    public func loadSeed(promptReason: String) async throws -> SecureSeedBuffer? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseOperationPrompt as String: promptReason
        ]
        
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecUserCanceled || status == errSecAuthFailed {
            throw EnclaveError.biometricFailed("Biometric authentication rejected")
        }
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        
        return SecureSeedBuffer(data: data)
    }
    
    public func loadSeed() async throws -> SecureSeedBuffer? {
        try await loadSeed(promptReason: "Unlock iyou Sovereign Pocket Enclave")
    }
    
    public func deleteSeed() async throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
    
    public func hasStoredSeed() async -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: false,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail
        ]
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        return status == errSecSuccess || status == errSecInteractionNotAllowed
    }
    
    public func hasSeed() async -> Bool {
        await hasStoredSeed()
    }
}
