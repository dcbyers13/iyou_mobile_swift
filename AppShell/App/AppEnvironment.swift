import SwiftUI
import Observation
import IYouEnclaveCore

/// Composition Root and reactive Store for the iyou iOS application.
@Observable
@MainActor
public final class AppEnvironment {
    public var state: EnclaveViewState
    
    public let sessionManager: EnclaveSessionManager
    public let seedStore: SeedStoreProtocol
    public let authenticator: BiometricAuthenticatorProtocol
    public let cryptoBridge: DidRustBridgeProtocol
    public let idpClient: IdpVerifyClientProtocol
    public let deepLinkRouter: DeepLinkRouter
    public let signChallengeUseCase: SignChallengeUseCaseProtocol
    public let redeemInviteUseCase: RedeemInviteUseCaseProtocol
    
    public init(
        sessionManager: EnclaveSessionManager = EnclaveSessionManager(defaultGraceWindow: .fiveMinutes),
        seedStore: SeedStoreProtocol = KeychainSeedStore(),
        authenticator: BiometricAuthenticatorProtocol = LocalBiometricAuthenticator(),
        cryptoBridge: DidRustBridgeProtocol = DeterministicMockDidRustBridge(),
        idpClient: IdpVerifyClientProtocol = IdpVerifyClient(),
        deepLinkRouter: DeepLinkRouter = DeepLinkRouter()
    ) {
        self.sessionManager = sessionManager
        self.seedStore = seedStore
        self.authenticator = authenticator
        self.cryptoBridge = cryptoBridge
        self.idpClient = idpClient
        self.deepLinkRouter = deepLinkRouter
        
        self.signChallengeUseCase = SignChallengeUseCase(
            sessionManager: sessionManager,
            cryptoBridge: cryptoBridge,
            idpClient: idpClient
        )
        self.redeemInviteUseCase = RedeemInviteUseCase(cryptoBridge: cryptoBridge)
        
        // Initial state
        let defaultPublic = Persona(
            level: 1,
            index: 1,
            didKey: "did:key:z6MkuSovereignPublicInitial",
            label: "Public Persona (L1)"
        )
        let contextualChat = Persona(
            level: 2,
            index: 2,
            didKey: "did:key:z6MkuContextualChatInitial",
            label: "iyou_chat Persona (L2)"
        )
        
        self.state = EnclaveViewState(
            isUnlocked: false,
            graceWindow: .fiveMinutes,
            activePersona: defaultPublic,
            availablePersonas: [defaultPublic, contextualChat]
        )
    }
    
    public func handleIntent(_ intent: EnclaveIntent) async {
        switch intent {
        case .unlockWithBiometrics:
            do {
                try await sessionManager.unlock(with: seedStore, authenticator: authenticator)
                state.isUnlocked = true
                state.statusMessage = "Enclave Unlocked"
                state.error = nil
            } catch let error as EnclaveError {
                state.error = error
            } catch {
                state.error = .biometricFailed(error.localizedDescription)
            }
            
        case .lockImmediately:
            await sessionManager.lock()
            state.isUnlocked = false
            state.statusMessage = "Enclave Locked"
            
        case .setGraceWindow(let duration):
            await sessionManager.setGraceWindow(duration)
            state.graceWindow = duration
            
        case .selectPersona(let persona):
            guard !persona.isRootAnchor else {
                state.error = .rootAnchorRestricted
                return
            }
            state.activePersona = persona
            
        case .handleScannedUri(let uriString):
            guard let url = URL(string: uriString) else {
                state.error = .invalidChallengeUri("Invalid URI syntax")
                return
            }
            do {
                let route = try deepLinkRouter.parse(url: url)
                switch route {
                case .authChallenge(let challenge):
                    state.pendingChallenge = challenge
                case .airlockInvite(let invite):
                    state.pendingInvite = invite
                case .pairing(let payload):
                    state.statusMessage = "Pairing payload received: \(payload.prefix(8))..."
                case .unrecognized(let url):
                    state.error = .invalidChallengeUri("Unrecognized route: \(url.absoluteString)")
                }
            } catch let error as EnclaveError {
                state.error = error
            } catch {
                state.error = .invalidChallengeUri(error.localizedDescription)
            }
            
        case .approveChallenge(let challenge, let persona):
            do {
                let response = try await signChallengeUseCase.execute(challenge: challenge, persona: persona)
                if response.solved {
                    state.pendingChallenge = nil
                    state.statusMessage = "Authentication Solved: Sovereign Tier Promoted"
                }
            } catch let error as EnclaveError {
                state.error = error
            } catch {
                state.error = .idpServerRejected(statusCode: -1, message: error.localizedDescription)
            }
            
        case .rejectChallenge:
            state.pendingChallenge = nil
            state.statusMessage = "Challenge Rejected"
            
        case .redeemInvite(let invite):
            do {
                let validated = try await redeemInviteUseCase.execute(token: invite.rawToken)
                state.pendingInvite = nil
                state.statusMessage = "Airlock Token Verified: \(validated.sponsorDid)"
            } catch let error as EnclaveError {
                state.error = error
            } catch {
                state.error = .airlockBlocked(error.localizedDescription)
            }
            
        case .purgeMemory:
            await sessionManager.onBackground()
            state.isUnlocked = false
            state.statusMessage = "Volatile Seed Purged"
        }
    }
}
