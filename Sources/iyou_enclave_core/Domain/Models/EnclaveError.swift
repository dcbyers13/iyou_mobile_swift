import Foundation

/// Typed domain & protocol error cases for iyou enclave.
public enum EnclaveError: Error, Sendable, Equatable, CustomStringConvertible, LocalizedError {
    /// Level 0 (Index 0 Root Anchor) cannot be used for routine OOB signing.
    case rootAnchorRestricted
    /// Enclave is locked / grace window expired.
    case sessionLocked
    /// Seed not found in hardware-backed storage.
    case seedNotFound
    /// Malformed `iyouauth://sign` URI.
    case invalidChallengeUri(String)
    /// Challenge expired (>300s TTL).
    case challengeExpired
    /// Challenge already consumed (single-use replay rejected).
    case challengeReplayed
    /// Non-HTTPS origin rejected (except debug loopback).
    case invalidOrigin(String)
    /// Canonical JSON key-order or Ed25519 signature mismatch (HTTP 401).
    case signatureMismatch
    /// Pre-Launch Sovereign Airlock active (HTTP 403).
    case airlockBlocked(String)
    /// Missing pairing QR payload (no valid URI or ciphertext scanned).
    case missingPairingPayload
    /// Invalid 6-character PIN entered.
    case invalidPairingPin
    /// Desktop pairing payload decryption failure (invalid PIN or corrupted envelope).
    case pairingDecryptionFailed(String)
    /// Upstream IdP HTTP rejection.
    case idpServerRejected(statusCode: Int, message: String)
    /// Local biometric authentication failure.
    case biometricFailed(String)
    /// Native `did_rust` bridge failure.
    case cryptoBridgeFailed(String)
    /// Explicit memory wipe / zeroization failure.
    case zeroizationFailed
    /// Live relay connectivity failure or handshake timeout.
    case relayUnreachable(String)
    /// Air gap violation: Level 0 master anchor restricted from routine operations.
    case airGapViolation(String)
    /// Invalid RFC-006 persona handle format.
    case invalidHandle(String)
    
    public var errorDescription: String? {
        return description
    }
    
    public var description: String {
        switch self {
        case .rootAnchorRestricted:
            return "Root Anchor (Level 0) cannot be used for routine authentication. Select Level 1 Public Persona or a contextual persona."
        case .sessionLocked:
            return "Enclave session is locked. Biometric authentication required."
        case .seedNotFound:
            return "No root seed found in hardware-backed keychain."
        case .invalidChallengeUri(let reason):
            return "Invalid challenge URI: \(reason)"
        case .challengeExpired:
            return "Challenge expired (>300s TTL). Request a new QR code."
        case .challengeReplayed:
            return "Challenge has already been consumed."
        case .invalidOrigin(let origin):
            return "Insecure or invalid IdP origin: \(origin). HTTPS required."
        case .signatureMismatch:
            return "Cryptographic verification failed (HTTP 401): signature or canonical ordering mismatch."
        case .airlockBlocked(let reason):
            return "Access blocked by Sovereign Airlock gate (HTTP 403): \(reason). Scan an RFC-002 invite."
        case .missingPairingPayload:
            return "Missing pairing QR payload. Please scan a valid iyou_home pairing QR code."
        case .invalidPairingPin:
            return "Invalid 6-character PIN. Please check the code displayed on iyou_home and try again."
        case .pairingDecryptionFailed(let reason):
            return "Desktop pairing decryption failed: \(reason). Check 6-character PIN."
        case .idpServerRejected(let code, let message):
            return "IdP server rejected request with HTTP \(code): \(message)"
        case .biometricFailed(let reason):
            return "Biometric authentication failed: \(reason)"
        case .cryptoBridgeFailed(let reason):
            return "Crypto bridge failure: \(reason)"
        case .zeroizationFailed:
            return "Failed to zeroize volatile memory."
        case .relayUnreachable(let reason):
            return "Relay unreachable: \(reason)"
        case .airGapViolation(let reason):
            return "Air Gap Violation: Master Anchor (Level 0) restricted: \(reason)"
        case .invalidHandle(let reason):
            return "Invalid handle: \(reason)"
        }
    }
}
