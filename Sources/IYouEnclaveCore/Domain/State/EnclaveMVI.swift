import Foundation

/// Biometric grace window duration before memory zeroization.
public enum GraceWindowDuration: Int, Sendable, Equatable, Codable, CaseIterable {
    case immediate = 0
    case fiveMinutes = 300
    case fifteenMinutes = 900
    
    public var seconds: TimeInterval {
        TimeInterval(rawValue)
    }
    
    public var displayName: String {
        switch self {
        case .immediate:
            return "Immediate (0m)"
        case .fiveMinutes:
            return "5 Minutes"
        case .fifteenMinutes:
            return "15 Minutes"
        }
    }
}

/// Platform-agnostic Enclave View State (1:1 Kotlin parity).
public struct EnclaveViewState: Sendable, Equatable {
    public var isUnlocked: Bool
    public var graceWindow: GraceWindowDuration
    public var activePersona: Persona
    public var availablePersonas: [Persona]
    public var pendingChallenge: AuthChallenge?
    public var pendingInvite: AirlockInvite?
    public var statusMessage: String?
    public var error: EnclaveError?
    
    public init(
        isUnlocked: Bool = false,
        graceWindow: GraceWindowDuration = .immediate,
        activePersona: Persona = Persona(level: 1, index: 1, didKey: "did:key:z6MkuUninitialized", label: "Public Persona"),
        availablePersonas: [Persona] = [],
        pendingChallenge: AuthChallenge? = nil,
        pendingInvite: AirlockInvite? = nil,
        statusMessage: String? = nil,
        error: EnclaveError? = nil
    ) {
        self.isUnlocked = isUnlocked
        self.graceWindow = graceWindow
        self.activePersona = activePersona
        self.availablePersonas = availablePersonas
        self.pendingChallenge = pendingChallenge
        self.pendingInvite = pendingInvite
        self.statusMessage = statusMessage
        self.error = error
    }
}

/// Platform-agnostic Enclave Intent enum (1:1 Kotlin parity).
public enum EnclaveIntent: Sendable, Equatable {
    case unlockWithBiometrics
    case lockImmediately
    case setGraceWindow(GraceWindowDuration)
    case selectPersona(Persona)
    case handleScannedUri(String)
    case approveChallenge(AuthChallenge, Persona)
    case rejectChallenge
    case redeemInvite(AirlockInvite)
    case purgeMemory
}
