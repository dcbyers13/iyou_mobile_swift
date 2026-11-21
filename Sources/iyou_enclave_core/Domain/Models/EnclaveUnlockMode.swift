import Foundation

/// Security gate configuration for unlocking the local enclave.
public enum EnclaveUnlockMode: String, Codable, Sendable, CaseIterable {
    /// Default: raw 32-byte seed sealed in iOS Keychain with `kSecAccessControlBiometryCurrentSet`.
    case biometricOnly
    /// Biometrics disabled: wrapped envelope stored in iOS Keychain without biometric flags; requires local 6+ character PIN/passphrase.
    case passphraseOnly
    /// 2-Factor Gate: wrapped envelope stored in iOS Keychain with `kSecAccessControlBiometryCurrentSet`, requiring biometric auth first and PIN/passphrase second.
    case biometricPlusPassphrase
    
    public var displayName: String {
        switch self {
        case .biometricOnly:
            return "Touch ID / Face ID Only"
        case .passphraseOnly:
            return "PIN / Passphrase Only"
        case .biometricPlusPassphrase:
            return "Biometric + PIN"
        }
    }
    
    public var requiresBiometrics: Bool {
        self == .biometricOnly || self == .biometricPlusPassphrase
    }
    
    public var requiresPassphrase: Bool {
        self == .passphraseOnly || self == .biometricPlusPassphrase
    }
}
