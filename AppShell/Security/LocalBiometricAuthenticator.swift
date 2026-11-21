import Foundation
import LocalAuthentication
import iyou_enclave_core

/// Real LocalAuthentication (LAContext) Face ID / Touch ID authenticator.
public final class LocalBiometricAuthenticator: BiometricAuthenticatorProtocol, @unchecked Sendable {
    public init() {}
    
    public func canAuthenticate() async -> Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }
    
    public func authenticate(reason: String) async throws -> Bool {
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        
        do {
            return try await context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: reason
            )
        } catch {
            // Fallback to passcode if biometrics enrolled but requires fallback
            return try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: reason
            )
        }
    }
}
