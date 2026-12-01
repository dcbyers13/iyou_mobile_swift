import SwiftUI
import Observation
import iyou_enclave_core

/// Composition Root and reactive Store for the iyou iOS application.
@Observable
@MainActor
public final class AppEnvironment {
    public var state: EnclaveViewState
    public let store: EnclaveStore
    
    public var sessionManager: EnclaveSessionManager { store.sessionManager }
    public var seedStore: SeedStoreProtocol { store.seedStore }
    public var authenticator: BiometricAuthenticatorProtocol { store.authenticator }
    public var cryptoBridge: DidRustBridgeProtocol { store.cryptoBridge }
    public var idpClient: IdpVerifyClientProtocol { store.idpClient }
    public var deepLinkRouter: DeepLinkRouter { store.deepLinkRouter }
    public var signChallengeUseCase: SignChallengeUseCaseProtocol { store.signChallengeUseCase }
    public var redeemInviteUseCase: RedeemInviteUseCaseProtocol { store.redeemInviteUseCase }
    public var contactStore: ContactStoreProtocol { store.contactStore }
    public var personaCacheStore: PersonaCacheStoreProtocol { store.personaCacheStore }
    public var relayProber: RelayProberProtocol { store.relayProber }
    public var credentialStore: CredentialStoreProtocol { store.credentialStore }
    public var outboxStore: HomeSyncOutboxStoreProtocol { store.homeSyncOutboxStore }
    
    public var accentColor: Color {
        EcosystemTheme.accent(for: state.accentColor)
    }
    
    public init(store: EnclaveStore) {
        self.store = store
        self.state = EnclaveViewState(status: .booting)
        Task { [weak self] in
            await self?.store.dispatch(.bootstrap)
            if let self {
                self.state = await self.store.getState()
                AppIconManager.shared.updateAppIcon(for: self.state.accentColor, syncEnabled: self.state.syncAppIconToTheme)
            }
        }
    }
    
    public convenience init(
        sessionManager: EnclaveSessionManager = EnclaveSessionManager(defaultGraceWindow: .fiveMinutes),
        seedStore: SeedStoreProtocol = KeychainSeedStore(),
        authenticator: BiometricAuthenticatorProtocol = LocalBiometricAuthenticator(),
        cryptoBridge: DidRustBridgeProtocol = LiveDidRustBridge(),
        idpClient: IdpVerifyClientProtocol = IdpVerifyClient(),
        deepLinkRouter: DeepLinkRouter = DeepLinkRouter(),
        personaCacheStore: PersonaCacheStoreProtocol = PersonaCacheStore()
    ) {
        let store = EnclaveStore(
            sessionManager: sessionManager,
            seedStore: seedStore,
            authenticator: authenticator,
            cryptoBridge: cryptoBridge,
            idpClient: idpClient,
            deepLinkRouter: deepLinkRouter,
            personaCacheStore: personaCacheStore
        )
        self.init(store: store)
    }
    
    public func handleIntent(_ intent: EnclaveIntent) async {
        await store.dispatch(intent)
        self.state = await store.getState()
        AppIconManager.shared.updateAppIcon(for: self.state.accentColor, syncEnabled: self.state.syncAppIconToTheme)
    }
}
