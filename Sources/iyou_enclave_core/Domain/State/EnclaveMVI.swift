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

/// Lifecycle and session status of the Sovereign Pocket Enclave.
public enum EnclaveStatus: Sendable, Equatable {
    /// Starting up and inspecting local storage without prompting biometrics.
    case booting
    /// No seed initialized in hardware storage.
    case uninitialized
    /// Seed exists, session locked. Biometrics required.
    case locked
    /// Session unlocked with active grace window timer.
    case unlocked(expiresAt: Date?)
    /// OOB challenge successfully verified and sovereign tier promoted.
    case challengeSuccess(nextUrl: URL?)
}

/// Platform-agnostic Enclave View State (1:1 Kotlin parity).
public struct EnclaveViewState: Sendable, Equatable {
    public var status: EnclaveStatus
    public var isUnlocked: Bool {
        switch status {
        case .unlocked:
            return true
        default:
            return false
        }
    }
    public var isLocked: Bool {
        status == .locked
    }
    public var graceWindow: GraceWindowDuration
    public var activePersona: Persona
    public var availablePersonas: [Persona]
    public var pendingChallenge: AuthChallenge?
    public var pendingInvite: AirlockInvite?
    public var pendingPairingUri: String?
    public var relayStatus: RelayStatus
    public var statusMessage: String?
    public var error: EnclaveError?
    public var unlockMode: EnclaveUnlockMode
    public var isSimpleMode: Bool
    public var relayEndpoints: [URL]
    public var activeRelayUrl: URL
    public var pendingContactProposal: InboundContactProposal?
    public var pendingDisclosureCard: String?
    public var isBackedUp: Bool
    public var isDependentLeaf: Bool
    public var guardianDid: String?
    public var pendingDependentProposal: DependentProvisioningBundle?
    public var hasCompletedGraceWindowSetup: Bool
    public var themeMode: EnclaveThemeMode
    public var accentColor: EnclaveAccentColor
    public var backgroundImageURL: URL?
    public var syncAppIconToTheme: Bool
    public var isSyncingOutbox: Bool
    public var lastSyncedAt: Date?
    public var pendingOfflineSyncUri: String?
    public var outboxCount: Int
    public var pendingCredentialImport: CredentialImportProposal?
    public var pendingCredentialPresentation: CredentialPresentationRequest?
    public var storedCredentials: [StoredCredential]
    public var isRevokingSessions: Bool
    public var sessionRevokeSuccess: Bool
    public var isStepUpLockActive: Bool
    public var hasConfiguredPin: Bool
    /// DID of the paired `iyou_home` desktop enclave (`nil` when operating standalone / mobile-first).
    public var pairedHomeDeviceDid: String?
    /// Guardian presentation bundles produced by the 2-of-3 issuance ceremony.
    public var recoveryShardBundles: [RecoveryShardBundle]
    /// Shard URI received via deep link (scanned QR / universal link) for recovery.
    public var pendingRecoveryShardUri: String?
    
    public init(
        status: EnclaveStatus = .booting,
        isUnlocked: Bool = false,
        graceWindow: GraceWindowDuration = .fiveMinutes,
        activePersona: Persona = Persona(level: 1, index: 1, didKey: "did:key:z6MkuUninitialized", label: "Public Persona"),
        availablePersonas: [Persona] = [],
        pendingChallenge: AuthChallenge? = nil,
        pendingInvite: AirlockInvite? = nil,
        pendingPairingUri: String? = nil,
        relayStatus: RelayStatus = .offline(reason: "Unchecked"),
        statusMessage: String? = nil,
        error: EnclaveError? = nil,
        unlockMode: EnclaveUnlockMode = .biometricOnly,
        isSimpleMode: Bool = true,
        relayEndpoints: [URL] = [URL(string: "wss://relay.iyou.me")!],
        activeRelayUrl: URL = URL(string: "wss://relay.iyou.me")!,
        pendingContactProposal: InboundContactProposal? = nil,
        pendingDisclosureCard: String? = nil,
        isBackedUp: Bool = false,
        isDependentLeaf: Bool = false,
        guardianDid: String? = nil,
        pendingDependentProposal: DependentProvisioningBundle? = nil,
        hasCompletedGraceWindowSetup: Bool = false,
        themeMode: EnclaveThemeMode = .obsidianDark,
        accentColor: EnclaveAccentColor = .violet,
        backgroundImageURL: URL? = nil,
        syncAppIconToTheme: Bool = false,
        isSyncingOutbox: Bool = false,
        lastSyncedAt: Date? = nil,
        pendingOfflineSyncUri: String? = nil,
        outboxCount: Int = 0,
        pendingCredentialImport: CredentialImportProposal? = nil,
        pendingCredentialPresentation: CredentialPresentationRequest? = nil,
        storedCredentials: [StoredCredential] = [],
        isRevokingSessions: Bool = false,
        sessionRevokeSuccess: Bool = false,
        isStepUpLockActive: Bool = false,
        hasConfiguredPin: Bool = false,
        pairedHomeDeviceDid: String? = nil,
        recoveryShardBundles: [RecoveryShardBundle] = [],
        pendingRecoveryShardUri: String? = nil
    ) {
        if isUnlocked && status == .locked {
            self.status = .unlocked(expiresAt: nil)
        } else {
            self.status = status
        }
        self.graceWindow = graceWindow
        self.activePersona = activePersona
        self.availablePersonas = availablePersonas
        self.pendingChallenge = pendingChallenge
        self.pendingInvite = pendingInvite
        self.pendingPairingUri = pendingPairingUri
        self.relayStatus = relayStatus
        self.statusMessage = statusMessage
        self.error = error
        self.unlockMode = unlockMode
        self.isSimpleMode = isSimpleMode
        self.relayEndpoints = relayEndpoints
        self.activeRelayUrl = activeRelayUrl
        self.pendingContactProposal = pendingContactProposal
        self.pendingDisclosureCard = pendingDisclosureCard
        self.isBackedUp = isBackedUp
        self.isDependentLeaf = isDependentLeaf
        self.guardianDid = guardianDid
        self.pendingDependentProposal = pendingDependentProposal
        self.hasCompletedGraceWindowSetup = hasCompletedGraceWindowSetup
        self.themeMode = themeMode
        self.accentColor = accentColor
        self.backgroundImageURL = backgroundImageURL
        self.syncAppIconToTheme = syncAppIconToTheme
        self.isSyncingOutbox = isSyncingOutbox
        self.lastSyncedAt = lastSyncedAt
        self.pendingOfflineSyncUri = pendingOfflineSyncUri
        self.outboxCount = outboxCount
        self.pendingCredentialImport = pendingCredentialImport
        self.pendingCredentialPresentation = pendingCredentialPresentation
        self.storedCredentials = storedCredentials
        self.isRevokingSessions = isRevokingSessions
        self.sessionRevokeSuccess = sessionRevokeSuccess
        self.isStepUpLockActive = isStepUpLockActive
        self.hasConfiguredPin = hasConfiguredPin
        self.pairedHomeDeviceDid = pairedHomeDeviceDid
        self.recoveryShardBundles = recoveryShardBundles
        self.pendingRecoveryShardUri = pendingRecoveryShardUri
    }
}

/// Platform-agnostic Enclave Intent enum (1:1 Kotlin parity).
public enum EnclaveIntent: Sendable, Equatable {
    case bootstrap
    case checkInitialization
    case createNewEnclave
    case importSeedBytes([UInt8])
    case pairDesktop(payloadUri: String, pin: String)
    case dismissPairing
    case requestUnlock
    case unlockEnclave
    case unlockWithBiometrics
    case unlockWithPassphrase(String)
    case setUnlockMode(EnclaveUnlockMode, currentPassphrase: String?, newPassphrase: String?)
    case updatePersonaLabel(didKey: String, newLabel: String)
    case updatePersonaProfile(didKey: String, newLabel: String, handle: String?)
    case updatePersonaHandle(didKey: String, handle: String?)
    case createContextualPersona(label: String?, handle: String? = nil)
    case refreshPersonasFromManifest([PairingManifestPersonaFfi])
    case confirmAddContact(InboundContactProposal)
    case dismissContactProposal
    case claimDisclosureCard(cardJson: String)
    case dismissDisclosureCard
    case importDependentBundle(DependentProvisioningBundle)
    case dismissDependentProposal
    case markVaultBackedUp
    case flushHomeSyncOutbox
    case generateOfflineSyncQr
    case dismissOfflineSyncQr
    case importCredential(String)
    case dismissCredentialImport
    case approveCredentialPresentation(CredentialPresentationRequest, Persona)
    case rejectCredentialPresentation
    case loadStoredCredentials
    case deleteStoredCredential(String)
    case revokeActiveWebSessions(passphrase: String?)
    case dismissSessionRevokeSuccess
    case setSimpleMode(Bool)
    case addRelayEndpoint(URL)
    case removeRelayEndpoint(URL)
    case selectRelayEndpoint(URL)
    case lockNow
    case lockImmediately
    case panicLock
    case elevateStepUpLock
    case unpairAndWipeCompanion
    case setGraceWindow(GraceWindowDuration)
    case completeInitialGraceWindowSetup(GraceWindowDuration)
    case setThemeMode(EnclaveThemeMode)
    case setAccentColor(EnclaveAccentColor)
    case setSyncAppIconToTheme(Bool)
    case setBackgroundImageData(Data?)
    case clearBackgroundImage
    case selectPersona(Persona)
    case handleScannedUri(String)
    case approveChallenge(AuthChallenge, Persona)
    case rejectChallenge
    case redeemInvite(AirlockInvite)
    case dismissChallengeSuccess
    case probeRelay
    case purgeMemory
    
    // 2-of-3 Inner Circle social recovery
    case issueRecoveryShards(passphrase: String?)
    case recoverFromShards([String])
    case dismissRecoveryShards
    case captureRecoveryShardUri(String)
}
