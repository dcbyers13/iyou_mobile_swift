import Foundation

/// Use case protocol for approving and signing an out-of-band authentication challenge.
public protocol SignChallengeUseCaseProtocol: Sendable {
    func execute(
        challenge: AuthChallenge,
        persona: Persona
    ) async throws -> MobileVerifyResponse
}

/// SignChallengeUseCase enforces:
/// 1. Level 0 Root Anchor restriction (`EnclaveError.rootAnchorRestricted`).
/// 2. Challenge TTL verification (`EnclaveError.challengeExpired`).
/// 3. Seed custody and grace-window unlock via `EnclaveSessionManager`.
/// 4. Cryptographic VP signing via `DidRustBridgeProtocol`.
/// 5. Upstream IdP verification via `IdpVerifyClientProtocol`.
public final class SignChallengeUseCase: SignChallengeUseCaseProtocol {
    private let sessionManager: EnclaveSessionManager
    private let cryptoBridge: DidRustBridgeProtocol
    private let idpClient: IdpVerifyClientProtocol
    
    public init(
        sessionManager: EnclaveSessionManager,
        cryptoBridge: DidRustBridgeProtocol,
        idpClient: IdpVerifyClientProtocol
    ) {
        self.sessionManager = sessionManager
        self.cryptoBridge = cryptoBridge
        self.idpClient = idpClient
    }
    
    public func execute(
        challenge: AuthChallenge,
        persona: Persona
    ) async throws -> MobileVerifyResponse {
        // 1. Enforce structural domain guard: Level 0 master anchor must never sign routine challenges
        guard !persona.isRootAnchor && persona.level >= 1 else {
            throw EnclaveError.rootAnchorRestricted
        }
        
        // 2. Enforce 300s challenge TTL
        guard !challenge.isExpired() else {
            throw EnclaveError.challengeExpired
        }
        
        // 3. Obtain unlocked root seed from memory actor
        let seed = try await sessionManager.getUnlockedSeed()
        
        // 4. Construct Verifiable Presentation via UniFFI bridge
        let vp = try cryptoBridge.signPresentation(
            seed: seed,
            persona: persona,
            challenge: challenge.challengeId.uuidString,
            idpOrigin: challenge.idpOrigin.absoluteString
        )
        
        // 5. POST to IdP /auth/mobile-verify/ (with RFC-007 nostr_pubkey_hex & derivation_level) and map response
        return try await idpClient.verify(
            idpOrigin: challenge.idpOrigin,
            presentation: vp,
            challenge: challenge.challengeId.uuidString,
            persona: persona
        )
    }
}
