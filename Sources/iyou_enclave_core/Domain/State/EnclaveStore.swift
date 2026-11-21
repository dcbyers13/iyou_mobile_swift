import Foundation

/// Platform-agnostic state machine and business logic orchestrator for the Sovereign Pocket Enclave.
/// Strictly 100% free of UI frameworks for CLI verification and 1:1 Kotlin parity.
public actor EnclaveStore {
    private var internalState: EnclaveViewState
    
    public nonisolated let sessionManager: EnclaveSessionManager
    public nonisolated let seedStore: SeedStoreProtocol
    public nonisolated let authenticator: BiometricAuthenticatorProtocol
    public nonisolated let cryptoBridge: DidRustBridgeProtocol
    public nonisolated let idpClient: IdpVerifyClientProtocol
    public nonisolated let deepLinkRouter: DeepLinkRouter
    public nonisolated let signChallengeUseCase: SignChallengeUseCaseProtocol
    public nonisolated let redeemInviteUseCase: RedeemInviteUseCaseProtocol
    public nonisolated let contactStore: ContactStoreProtocol
    public nonisolated let personaCacheStore: PersonaCacheStoreProtocol
    public nonisolated let relayProber: RelayProberProtocol
    public nonisolated let relayUrl: URL
    
    public init(
        sessionManager: EnclaveSessionManager = EnclaveSessionManager(defaultGraceWindow: .fiveMinutes),
        seedStore: SeedStoreProtocol,
        authenticator: BiometricAuthenticatorProtocol,
        cryptoBridge: DidRustBridgeProtocol,
        idpClient: IdpVerifyClientProtocol,
        deepLinkRouter: DeepLinkRouter = DeepLinkRouter(),
        contactStore: ContactStoreProtocol = ContactStore(),
        personaCacheStore: PersonaCacheStoreProtocol = PersonaCacheStore(),
        relayProber: RelayProberProtocol = LiveRelayProber(),
        relayUrl: URL = URL(string: "wss://relay.iyou.me")!
    ) {
        self.sessionManager = sessionManager
        self.seedStore = seedStore
        self.authenticator = authenticator
        self.cryptoBridge = cryptoBridge
        self.idpClient = idpClient
        self.deepLinkRouter = deepLinkRouter
        self.contactStore = contactStore
        self.personaCacheStore = personaCacheStore
        self.relayProber = relayProber
        self.relayUrl = relayUrl
        
        self.signChallengeUseCase = SignChallengeUseCase(
            sessionManager: sessionManager,
            cryptoBridge: cryptoBridge,
            idpClient: idpClient
        )
        self.redeemInviteUseCase = RedeemInviteUseCase(cryptoBridge: cryptoBridge)
        
        self.internalState = EnclaveViewState(
            status: .booting,
            isUnlocked: false,
            graceWindow: .fiveMinutes
        )
    }
    
    public func getState() -> EnclaveViewState {
        internalState
    }
    
    public func dispatch(_ intent: EnclaveIntent) async {
        switch intent {
        case .bootstrap, .checkInitialization:
            await bootstrap()
            
        case .createNewEnclave:
            do {
                try await createNewEnclave()
            } catch let error as EnclaveError {
                internalState.error = error
            } catch {
                internalState.error = .cryptoBridgeFailed(error.localizedDescription)
            }
            
        case .importSeedBytes(let bytes):
            do {
                try await importSeed(bytes: bytes)
            } catch let error as EnclaveError {
                internalState.error = error
            } catch {
                internalState.error = .cryptoBridgeFailed(error.localizedDescription)
            }
            
        case .pairDesktop(let payloadUri, let pin):
            do {
                let seedBytes = try cryptoBridge.decryptPairingPayload(payloadUri: payloadUri, pin: pin)
                try await importSeed(bytes: seedBytes)
                internalState.pendingPairingUri = nil
                internalState.statusMessage = "Desktop Enclave Paired Successfully"
                internalState.error = nil
            } catch let error as EnclaveError {
                internalState.error = error
            } catch {
                internalState.error = .pairingDecryptionFailed(error.localizedDescription)
            }
            
        case .dismissPairing:
            internalState.pendingPairingUri = nil
            
        case .unlockEnclave, .unlockWithBiometrics:
            await unlockEnclave()
            
        case .lockNow, .lockImmediately:
            await lockNow()
            
        case .setGraceWindow(let duration):
            await sessionManager.setGraceWindow(duration)
            internalState.graceWindow = duration
            if case .unlocked = internalState.status {
                internalState.status = .unlocked(expiresAt: Date().addingTimeInterval(duration.seconds))
            }
            
        case .selectPersona(let persona):
            guard !persona.isRootAnchor else {
                internalState.error = .rootAnchorRestricted
                return
            }
            internalState.activePersona = persona
            
        case .handleScannedUri(let uriString):
            guard let url = URL(string: uriString) else {
                internalState.error = .invalidChallengeUri("Invalid URI syntax")
                return
            }
            do {
                let route = try deepLinkRouter.parse(url: url)
                switch route {
                case .authChallenge(let challenge):
                    internalState.pendingChallenge = challenge
                    internalState.error = nil
                case .airlockInvite(let invite):
                    internalState.pendingInvite = invite
                    internalState.error = nil
                case .pairing(let payload):
                    internalState.pendingPairingUri = payload
                    internalState.statusMessage = "Desktop Pairing QR Scanned"
                    internalState.error = nil
                case .pairingFrame1(let frame):
                    internalState.pendingPairingUri = frame.rawUri
                    internalState.statusMessage = "Desktop Pairing QR Scanned"
                    internalState.error = nil
                case .pairingFrame3(let sealed):
                    internalState.pendingPairingUri = sealed.rawUri
                    internalState.statusMessage = "Sealed Pairing Envelope Scanned"
                    internalState.error = nil
                case .unrecognized(let url):
                    internalState.error = .invalidChallengeUri("Unrecognized route: \(url.absoluteString)")
                }
            } catch let error as EnclaveError {
                internalState.error = error
            } catch {
                internalState.error = .invalidChallengeUri(error.localizedDescription)
            }
            
        case .approveChallenge(let challenge, let persona):
            do {
                let response = try await signChallengeUseCase.execute(challenge: challenge, persona: persona)
                if response.solved {
                    internalState.pendingChallenge = nil
                    internalState.status = .challengeSuccess(nextUrl: challenge.nextUrl)
                    internalState.statusMessage = "Authentication Solved: Sovereign Tier Promoted"
                    internalState.error = nil
                }
            } catch let error as EnclaveError {
                internalState.error = error
            } catch {
                internalState.error = .idpServerRejected(statusCode: -1, message: error.localizedDescription)
            }
            
        case .rejectChallenge:
            internalState.pendingChallenge = nil
            internalState.statusMessage = "Challenge Rejected"
            
        case .redeemInvite(let invite):
            do {
                let validated = try await redeemInviteUseCase.execute(token: invite.rawToken)
                internalState.pendingInvite = nil
                internalState.statusMessage = "Airlock Token Verified: \(validated.sponsorDid)"
                internalState.error = nil
            } catch let error as EnclaveError {
                internalState.error = error
            } catch {
                internalState.error = .airlockBlocked(error.localizedDescription)
            }
            
        case .dismissChallengeSuccess:
            if case .challengeSuccess = internalState.status {
                internalState.status = .locked
            }
            
        case .probeRelay:
            internalState.relayStatus = await relayProber.probe(relayUrl: relayUrl)
            
        case .purgeMemory:
            await sessionManager.onBackground()
            internalState.status = .locked
            internalState.statusMessage = "Volatile Seed Purged"
        }
    }
    
    public func bootstrap() async {
        internalState.relayStatus = await relayProber.probe(relayUrl: relayUrl)
        let hasSeed = await seedStore.hasStoredSeed()
        if !hasSeed {
            internalState.status = .uninitialized
            return
        }
        
        // Seed exists in hardware storage. Hydrate public personas from cache without prompting biometrics.
        if let cachedPersonas = try? await personaCacheStore.loadCachedPersonas(), !cachedPersonas.isEmpty {
            internalState.availablePersonas = cachedPersonas
            if let l1 = cachedPersonas.first(where: { $0.isPublicPersona }) ?? cachedPersonas.first {
                internalState.activePersona = l1
            }
        }
        
        if await sessionManager.isUnlocked() {
            do {
                let seed = try await sessionManager.getUnlockedSeed()
                try await loadPersonas(seed: seed)
                internalState.status = .unlocked(expiresAt: Date().addingTimeInterval(internalState.graceWindow.seconds))
            } catch {
                internalState.status = .locked
            }
        } else {
            internalState.status = .locked
        }
    }
    
    public func checkInitialization() async {
        await bootstrap()
    }
    
    public func unlockEnclave() async {
        do {
            try await sessionManager.unlock(with: seedStore, authenticator: authenticator)
            let seed = try await sessionManager.getUnlockedSeed()
            try await loadPersonas(seed: seed)
            internalState.status = .unlocked(expiresAt: Date().addingTimeInterval(internalState.graceWindow.seconds))
            internalState.statusMessage = "Enclave Unlocked"
            internalState.error = nil
        } catch let error as EnclaveError {
            internalState.error = error
        } catch {
            internalState.error = .biometricFailed(error.localizedDescription)
        }
    }
    
    public func lockNow() async {
        await sessionManager.lock()
        internalState.status = .locked
        internalState.statusMessage = "Enclave Locked"
    }
    
    public func createNewEnclave() async throws {
        let rawSeed = cryptoBridge.generateRootSeed()
        let buffer = SecureSeedBuffer(bytes: rawSeed)
        try await sessionManager.storeSeed(buffer, to: seedStore)
        try await loadPersonas(seed: buffer)
        internalState.status = .unlocked(expiresAt: Date().addingTimeInterval(internalState.graceWindow.seconds))
        internalState.statusMessage = "Sovereign Enclave Created"
        internalState.error = nil
    }
    
    public func importSeed(bytes: [UInt8]) async throws {
        guard bytes.count == 32 else {
            throw EnclaveError.cryptoBridgeFailed("Invalid seed length: 32 bytes required")
        }
        let buffer = SecureSeedBuffer(bytes: bytes)
        try await sessionManager.storeSeed(buffer, to: seedStore)
        try await loadPersonas(seed: buffer)
        internalState.status = .unlocked(expiresAt: Date().addingTimeInterval(internalState.graceWindow.seconds))
        internalState.statusMessage = "Seed Imported Successfully"
        internalState.error = nil
    }
    
    private func loadPersonas(seed: SecureSeedBuffer) async throws {
        // Enforce Level 0 exclusion from available personas:
        // Level 1: Public Persona (default signer for iyouauth://sign)
        let l1 = try cryptoBridge.derivePersona(rootSeed: seed, index: 1)
        // Level 2: Contextual Persona (iyou_chat / iyou_poly)
        let l2 = try cryptoBridge.derivePersona(rootSeed: seed, index: 2)
        
        let personas = [l1, l2]
        internalState.availablePersonas = personas
        internalState.activePersona = l1
        try? await personaCacheStore.saveCachedPersonas(personas)
    }
}
