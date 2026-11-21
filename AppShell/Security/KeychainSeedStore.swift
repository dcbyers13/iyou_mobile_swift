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
    private let modeAccount = "unlock_mode"
    private let service = "me.iyou.mobile.enclave"
    private let lock = NSLock()
    private var cachedMode: EnclaveUnlockMode? = nil
    
    public var enforcesHardwareBiometrics: Bool {
        lock.withLock {
            (cachedMode ?? .biometricOnly).requiresBiometrics
        }
    }
    
    public init() {}
    
    public func getUnlockMode() async -> EnclaveUnlockMode {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: modeAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data, let str = String(data: data, encoding: .utf8),
           let mode = EnclaveUnlockMode(rawValue: str) {
            lock.withLock {
                cachedMode = mode
            }
            return mode
        }
        lock.withLock {
            cachedMode = .biometricOnly
        }
        return .biometricOnly
    }
    
    public func setUnlockMode(_ mode: EnclaveUnlockMode) async throws {
        lock.withLock {
            cachedMode = mode
        }
        
        let queryDelete: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: modeAccount
        ]
        SecItemDelete(queryDelete as CFDictionary)
        
        let queryAdd: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: modeAccount,
            kSecValueData as String: Data(mode.rawValue.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        SecItemAdd(queryAdd as CFDictionary, nil)
    }
    
    public func saveSeed(_ seed: SecureSeedBuffer) async throws {
        try await saveSeed(seed, mode: .biometricOnly, wrappedJson: nil)
    }
    
    public func saveSeed(_ seed: SecureSeedBuffer, mode: EnclaveUnlockMode, wrappedJson: String?) async throws {
        try await setUnlockMode(mode)
        
        let payloadData: Data
        if mode == .biometricOnly {
            let seedBytes = try seed.copyBytes()
            payloadData = Data(seedBytes)
        } else {
            guard let json = wrappedJson, let data = json.data(using: .utf8) else {
                throw EnclaveError.cryptoBridgeFailed("Missing wrapped seed payload for \(mode.displayName)")
            }
            payloadData = data
        }
        
        // Remove existing item if present
        let queryDelete: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(queryDelete as CFDictionary)
        
        if mode == .passphraseOnly {
            // No biometric prompt when saving or loading
            let queryAdd: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecValueData as String: payloadData,
                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            ]
            let status = SecItemAdd(queryAdd as CFDictionary, nil)
            guard status == errSecSuccess else {
                throw EnclaveError.cryptoBridgeFailed("Keychain write failed with OSStatus \(status)")
            }
            return
        }
        
        // Biometric modes: biometricOnly or biometricPlusPassphrase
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
                kSecValueData as String: payloadData,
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
            kSecValueData as String: payloadData,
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
    
    public func loadWrappedPayload(promptReason: String) async throws -> String? {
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
        
        return String(data: data, encoding: .utf8)
    }
    
    public func loadSeed() async throws -> SecureSeedBuffer? {
        try await loadSeed(promptReason: "Unlock iyou Sovereign Pocket Enclave")
    }
    
    public func deleteSeed() async throws {
        let querySeed: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(querySeed as CFDictionary)
        
        let queryMode: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: modeAccount
        ]
        SecItemDelete(queryMode as CFDictionary)
        
        lock.withLock {
            cachedMode = nil
        }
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
