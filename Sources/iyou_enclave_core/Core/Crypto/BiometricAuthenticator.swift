import Foundation

/// Platform-agnostic biometric authentication abstraction.
///
/// On iOS: Implemented via LocalAuthentication (`LAContext`).
/// On Android: Implemented via `BiometricPrompt`.
public protocol BiometricAuthenticatorProtocol: Sendable {
    func authenticate(reason: String) async throws -> Bool
    func canAuthenticate() async -> Bool
}
