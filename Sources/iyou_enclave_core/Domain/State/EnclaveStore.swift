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
    public nonisolated let preferencesStore: EnclavePreferencesStoreProtocol
    public nonisolated let homeSyncOutboxStore: HomeSyncOutboxStoreProtocol
    public nonisolated let homeSyncFlushService: HomeSyncFlushServiceProtocol
    public nonisolated let credentialStore: CredentialStoreProtocol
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
        preferencesStore: EnclavePreferencesStoreProtocol = EnclavePreferencesStore(),
        homeSyncOutboxStore: HomeSyncOutboxStoreProtocol = HomeSyncOutboxStore(),
        homeSyncFlushService: HomeSyncFlushServiceProtocol? = nil,
        credentialStore: CredentialStoreProtocol = CredentialStore(),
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
        self.preferencesStore = preferencesStore
        self.homeSyncOutboxStore = homeSyncOutboxStore
        self.homeSyncFlushService = homeSyncFlushService ?? HomeSyncFlushService(
            outboxStore: homeSyncOutboxStore,
            cryptoBridge: cryptoBridge,
            sessionManager: sessionManager
        )
        self.credentialStore = credentialStore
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
            graceWindow: .fiveMinutes,
            unlockMode: .biometricOnly,
            isSimpleMode: true,
            relayEndpoints: [relayUrl],
            activeRelayUrl: relayUrl,
            themeMode: .obsidianDark,
            accentColor: .violet,
            backgroundImageURL: nil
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
            
        case .requestUnlock:
            guard !internalState.isUnlocked else { return }
            await unlockEnclave()
            
        case .unlockEnclave, .unlockWithBiometrics:
            await unlockEnclave()

        case .unlockWithPassphrase(let passphrase):
            do {
                try await sessionManager.unlockWithPassphrase(
                    passphrase: passphrase,
                    with: seedStore,
                    authenticator: authenticator,
                    cryptoBridge: cryptoBridge
                )
                let seed = try await sessionManager.getUnlockedSeed()
                try await loadPersonas(seed: seed)
                internalState.status = .unlocked(expiresAt: Date().addingTimeInterval(internalState.graceWindow.seconds))
                internalState.isStepUpLockActive = false
                try? await preferencesStore.saveStepUpLockActive(false)
                internalState.statusMessage = "Enclave Unlocked"
                internalState.error = nil
            } catch let error as EnclaveError {
                internalState.error = error
            } catch {
                internalState.error = .pairingDecryptionFailed(error.localizedDescription)
            }

        case .setUnlockMode(let newMode, let currentPass, let newPass):
            do {
                try await sessionManager.switchUnlockMode(
                    newMode: newMode,
                    currentPassphrase: currentPass,
                    newPassphrase: newPass,
                    seedStore: seedStore,
                    cryptoBridge: cryptoBridge,
                    authenticator: authenticator
                )
                internalState.unlockMode = newMode
                internalState.statusMessage = "Unlock Gate: \(newMode.displayName)"
                internalState.error = nil
            } catch let error as EnclaveError {
                internalState.error = error
            } catch {
                internalState.error = .cryptoBridgeFailed(error.localizedDescription)
            }

        case .updatePersonaLabel(let didKey, let newLabel):
            do {
                var existing = internalState.availablePersonas.first(where: { $0.didKey == didKey })
                if existing == nil {
                    let cached = (try? await personaCacheStore.loadCachedPersonas()) ?? []
                    existing = cached.first(where: { $0.didKey == didKey })
                }
                if let existing, existing.isRootAnchor {
                    throw EnclaveError.rootAnchorRestricted
                }
                let cleanLabel = newLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                try await personaCacheStore.updatePersonaLabel(didKey: didKey, newLabel: cleanLabel)
                if let idx = internalState.availablePersonas.firstIndex(where: { $0.didKey == didKey }) {
                    let p = internalState.availablePersonas[idx]
                    let updated = Persona(
                        level: p.level,
                        index: p.index,
                        didKey: p.didKey,
                        label: cleanLabel.isEmpty ? p.label : cleanLabel,
                        nostrPubkeyHex: p.nostrPubkeyHex,
                        isDependentLeaf: p.isDependentLeaf,
                        active: p.active,
                        handle: p.handle,
                        nip05: p.nip05
                    )
                    internalState.availablePersonas[idx] = updated
                    if internalState.activePersona.didKey == didKey {
                        internalState.activePersona = updated
                    }
                    if updated.index >= 2 {
                        try? await homeSyncOutboxStore.enqueuePersonaUpdate(updated)
                        internalState.outboxCount = (await homeSyncOutboxStore.listPendingItems()).count
                    }
                }
                internalState.statusMessage = "Persona Label Updated"
                internalState.error = nil
            } catch let error as EnclaveError {
                internalState.error = error
            } catch {
                internalState.error = .cryptoBridgeFailed(error.localizedDescription)
            }

        case .updatePersonaProfile(let didKey, let newLabel, let handle):
            await updatePersonaProfile(didKey: didKey, newLabel: newLabel, handle: handle)

        case .updatePersonaHandle(let didKey, let handle):
            let existingLabel = internalState.availablePersonas.first(where: { $0.didKey == didKey })?.label ?? ""
            await updatePersonaProfile(didKey: didKey, newLabel: existingLabel, handle: handle)

        case .refreshPersonasFromManifest(let manifestPersonas):
            await refreshPersonasFromManifest(manifestPersonas)

        case .setSimpleMode(let enabled):
            internalState.isSimpleMode = enabled
            try? await preferencesStore.saveSimpleMode(enabled)

        case .addRelayEndpoint(let url):
            if !internalState.relayEndpoints.contains(url) {
                internalState.relayEndpoints.append(url)
                try? await preferencesStore.saveRelayEndpoints(internalState.relayEndpoints)
            }

        case .removeRelayEndpoint(let url):
            if internalState.relayEndpoints.count > 1 {
                internalState.relayEndpoints.removeAll { $0 == url }
                if internalState.activeRelayUrl == url {
                    internalState.activeRelayUrl = internalState.relayEndpoints.first ?? relayUrl
                }
                try? await preferencesStore.saveRelayEndpoints(internalState.relayEndpoints)
            }

        case .selectRelayEndpoint(let url):
            internalState.activeRelayUrl = url
            internalState.relayStatus = await relayProber.probe(relayUrl: url)
            
        case .lockNow, .lockImmediately:
            await lockNow()
            
        case .panicLock:
            await panicLock()
            
        case .elevateStepUpLock:
            await elevateStepUpLock()
            
        case .unpairAndWipeCompanion:
            await unpairAndWipeCompanion()
            
        case .setGraceWindow(let duration):
            await sessionManager.setGraceWindow(duration)
            internalState.graceWindow = duration
            if case .unlocked = internalState.status {
                internalState.status = .unlocked(expiresAt: Date().addingTimeInterval(duration.seconds))
            }
            internalState.hasCompletedGraceWindowSetup = true
            try? await preferencesStore.saveCompletedGraceWindowSetup(true)
            
        case .completeInitialGraceWindowSetup(let duration):
            await sessionManager.setGraceWindow(duration)
            internalState.graceWindow = duration
            if case .unlocked = internalState.status {
                internalState.status = .unlocked(expiresAt: Date().addingTimeInterval(duration.seconds))
            }
            internalState.hasCompletedGraceWindowSetup = true
            try? await preferencesStore.saveCompletedGraceWindowSetup(true)
            
        case .setThemeMode(let mode):
            internalState.themeMode = mode
            try? await preferencesStore.saveThemeMode(mode)

        case .setAccentColor(let accent):
            internalState.accentColor = accent
            try? await preferencesStore.saveAccentColor(accent)

        case .setSyncAppIconToTheme(let enabled):
            internalState.syncAppIconToTheme = enabled
            try? await preferencesStore.saveSyncAppIconToTheme(enabled)

        case .setBackgroundImageData(let data):
            if let data {
                let url = try? await preferencesStore.saveBackgroundImageData(data)
                internalState.backgroundImageURL = url
                internalState.statusMessage = "Wallpaper Updated"
            } else {
                try? await preferencesStore.clearBackgroundImage()
                internalState.backgroundImageURL = nil
                internalState.statusMessage = "Wallpaper Cleared"
            }

        case .clearBackgroundImage:
            try? await preferencesStore.clearBackgroundImage()
            internalState.backgroundImageURL = nil
            internalState.statusMessage = "Wallpaper Cleared"
            
        case .selectPersona(let persona):
            guard !internalState.isDependentLeaf else { return }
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
                case .contactAdd(let proposal):
                    internalState.pendingContactProposal = proposal
                    internalState.statusMessage = "Public Contact QR Scanned"
                    internalState.error = nil
                case .disclosureCard(let cardJson):
                    internalState.pendingDisclosureCard = cardJson
                    internalState.statusMessage = "Project Zero Disclosure Card Scanned"
                    internalState.error = nil
                case .dependentBundle(let bundle):
                    internalState.pendingDependentProposal = bundle
                    internalState.statusMessage = "Delegated Leaf Bundle Scanned"
                    internalState.error = nil
                case .credentialImport(let proposal):
                    internalState.pendingCredentialImport = proposal
                    internalState.statusMessage = "Verifiable Credential Scanned"
                    internalState.error = nil
                case .credentialPresentation(let req):
                    internalState.pendingCredentialPresentation = req
                    internalState.statusMessage = "Credential Presentation Request Scanned"
                    internalState.error = nil
                case .recoveryShard(let bundle):
                    internalState.pendingRecoveryShardUri = url.absoluteString
                    internalState.statusMessage = "Inner Circle Recovery Shard Scanned"
                    internalState.error = nil
                case .unrecognized(let url):
                    let rawString = url.absoluteString
                    if (rawString.hasPrefix("{") || rawString.contains("dependent_id")),
                       let data = rawString.removingPercentEncoding?.data(using: .utf8) ?? rawString.data(using: .utf8),
                       let bundle = try? JSONDecoder().decode(DependentProvisioningBundle.self, from: data) {
                        internalState.pendingDependentProposal = bundle
                        internalState.statusMessage = "Delegated Leaf Bundle Scanned"
                        internalState.error = nil
                    } else {
                        internalState.error = .invalidChallengeUri("Unrecognized route: \(url.absoluteString)")
                    }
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
            
        case .issueRecoveryShards(let passphrase):
            do {
                let bundles = try await issueRecoveryShards(passphrase: passphrase)
                internalState.recoveryShardBundles = bundles
                internalState.statusMessage = "3 Inner Circle Guardian Shards Sealed (2-of-3)"
                internalState.error = nil
            } catch let error as EnclaveError {
                internalState.error = error
            } catch {
                internalState.error = .cryptoBridgeFailed(error.localizedDescription)
            }
            
        case .recoverFromShards(let shards):
            do {
                try await recoverFromShards(shards)
                internalState.pendingRecoveryShardUri = nil
                internalState.statusMessage = "Sovereign Enclave Recovered from Inner Circle"
                internalState.error = nil
            } catch let error as EnclaveError {
                internalState.error = error
            } catch {
                internalState.error = .cryptoBridgeFailed(error.localizedDescription)
            }
            
        case .dismissRecoveryShards:
            internalState.recoveryShardBundles = []
            
        case .captureRecoveryShardUri(let uri):
            internalState.pendingRecoveryShardUri = uri
            internalState.statusMessage = "Recovery Shard Captured"
            internalState.error = nil

        case .createContextualPersona(let label, let handle):
            guard !internalState.isDependentLeaf else {
                internalState.error = .rootAnchorRestricted
                return
            }
            do {
                let (cleanHandle, derivedNip05) = try Persona.normalizeHandle(handle)
                let seed = try await sessionManager.getUnlockedSeed()
                let maxIndex = internalState.availablePersonas.map(\.index).max() ?? 1
                let nextIndex = max(maxIndex + 1, 2)
                let derived = try cryptoBridge.derivePersona(rootSeed: seed, index: nextIndex)
                let customLabel = label?.trimmingCharacters(in: .whitespacesAndNewlines)
                let finalLabel = (customLabel != nil && !customLabel!.isEmpty) ? customLabel! : "Contextual Persona (L\(nextIndex))"
                let newPersona = Persona(
                    level: derived.level,
                    index: derived.index,
                    didKey: derived.didKey,
                    label: finalLabel,
                    nostrPubkeyHex: derived.nostrPubkeyHex,
                    handle: cleanHandle,
                    nip05: derivedNip05
                )
                
                internalState.availablePersonas.append(newPersona)
                try await personaCacheStore.saveCachedPersonas(internalState.availablePersonas)
                
                // Enqueue sync item for iyou_home carrying handle and nip05
                try await homeSyncOutboxStore.enqueuePersonaUpdate(newPersona)
                internalState.outboxCount = (await homeSyncOutboxStore.listPendingItems()).count
                
                internalState.statusMessage = "Created \(finalLabel)"
                internalState.error = nil
            } catch let error as EnclaveError {
                internalState.error = error
            } catch {
                internalState.error = .cryptoBridgeFailed(error.localizedDescription)
            }

        case .confirmAddContact(let proposal):
            do {
                let newContact = PeerContact(
                    peerId: proposal.did,
                    displayName: proposal.name,
                    trustLevel: .level1,
                    disclosedAliases: [],
                    attestationReceipt: nil,
                    badge: nil,
                    isMutual: false,
                    nostrPubkeyHex: proposal.nostrPubkeyHex,
                    revokedAt: nil,
                    handle: proposal.handle,
                    nip05: proposal.nip05
                )
                try await contactStore.addContact(newContact)
                
                var contactSyncDict: [String: Any] = [
                    "peer_id": newContact.peerId,
                    "display_name": newContact.displayName,
                    "trust_level": "Level1",
                    "nostr_pubkey_hex": proposal.nostrPubkeyHex ?? ""
                ]
                if let h = proposal.handle { contactSyncDict["handle"] = h }
                if let n = proposal.nip05 { contactSyncDict["nip05"] = n }
                let contactSyncData = try JSONSerialization.data(withJSONObject: contactSyncDict, options: [.sortedKeys])
                let syncPayload = String(data: contactSyncData, encoding: .utf8) ?? "{}"
                let syncItem = PendingSyncItem(
                    kind: .contactUpsert,
                    payloadJson: syncPayload
                )
                try? await homeSyncOutboxStore.enqueueItem(syncItem)
                internalState.outboxCount = (await homeSyncOutboxStore.listPendingItems()).count
                
                internalState.pendingContactProposal = nil
                internalState.statusMessage = "Added \(proposal.name) as Level 1 Peer"
                internalState.error = nil
            } catch let error as EnclaveError {
                internalState.error = error
            } catch {
                internalState.error = .cryptoBridgeFailed(error.localizedDescription)
            }

        case .dismissContactProposal:
            internalState.pendingContactProposal = nil

        case .claimDisclosureCard(let cardJson):
            do {
                let verified = try cryptoBridge.verifyDisclosureCard(cardJson: cardJson)
                let trustLevel: PeerTrustLevel = verified.trustTier == "Level0" ? .level0 : .level0_5
                let newContact = PeerContact(
                    peerId: verified.issuerDid,
                    displayName: "\(verified.trustTier) Peer",
                    trustLevel: trustLevel,
                    disclosedAliases: verified.disclosedAliases,
                    attestationReceipt: cardJson,
                    badge: verified.trustTier,
                    isMutual: false,
                    nostrPubkeyHex: nil,
                    revokedAt: nil
                )
                try await contactStore.addContact(newContact)
                
                let aliasesStr = verified.disclosedAliases.joined(separator: "\",\"")
                let syncPayload = """
                {"peer_id":"\(newContact.peerId)","trust_level":"\(verified.trustTier)","disclosed_aliases":["\(aliasesStr)"]}
                """
                let syncItem = PendingSyncItem(
                    kind: .contactUpsert,
                    payloadJson: syncPayload
                )
                try? await homeSyncOutboxStore.enqueueItem(syncItem)
                internalState.outboxCount = (await homeSyncOutboxStore.listPendingItems()).count
                
                internalState.pendingDisclosureCard = nil
                internalState.statusMessage = "Claimed \(verified.trustTier) Identity Card"
                internalState.error = nil
            } catch let error as EnclaveError {
                internalState.error = error
            } catch {
                internalState.error = .cryptoBridgeFailed(error.localizedDescription)
            }

        case .dismissDisclosureCard:
            internalState.pendingDisclosureCard = nil

        case .importDependentBundle(let bundle):
            let leafPersona = Persona(
                level: 2,
                index: 1,
                didKey: bundle.did,
                label: bundle.petname
            )
            internalState.isDependentLeaf = true
            internalState.guardianDid = bundle.guardianDid
            internalState.availablePersonas = [leafPersona]
            internalState.activePersona = leafPersona
            internalState.pendingDependentProposal = nil
            internalState.status = .unlocked(expiresAt: nil)
            internalState.statusMessage = "Delegated Leaf Provisioned"
            internalState.error = nil
            try? await preferencesStore.saveDependentLeafInfo(isDependent: true, guardianDid: bundle.guardianDid)
            try? await personaCacheStore.saveCachedPersonas([leafPersona])

        case .dismissDependentProposal:
            internalState.pendingDependentProposal = nil

        case .markVaultBackedUp:
            internalState.isBackedUp = true
            try? await preferencesStore.saveBackedUp(true)

        case .flushHomeSyncOutbox:
            internalState.isSyncingOutbox = true
            do {
                let targetHome = internalState.pairedHomeDeviceDid ?? internalState.guardianDid ?? ""
                let result = try await homeSyncFlushService.flush(
                    relayEndpoints: internalState.relayEndpoints,
                    targetHomeDid: targetHome,
                    timeoutSeconds: 4.0
                )
                internalState.isSyncingOutbox = false
                internalState.lastSyncedAt = Date()
                internalState.statusMessage = result.message
                let pending = await homeSyncOutboxStore.listPendingItems()
                internalState.outboxCount = pending.count
            } catch {
                internalState.isSyncingOutbox = false
                internalState.statusMessage = "Sync failed: \(error.localizedDescription)"
            }

        case .generateOfflineSyncQr:
            do {
                let targetHome = internalState.pairedHomeDeviceDid ?? internalState.guardianDid ?? ""
                let uri = try await homeSyncFlushService.buildOfflineSyncQrUri(targetHomeDid: targetHome)
                internalState.pendingOfflineSyncUri = uri
                internalState.statusMessage = "Offline Sync QR Generated"
            } catch {
                internalState.error = .cryptoBridgeFailed(error.localizedDescription)
            }

        case .dismissOfflineSyncQr:
            internalState.pendingOfflineSyncUri = nil

        case .importCredential(let vcJson):
            do {
                let cred = try StoredCredential.parse(from: vcJson)
                var rootDid: String? = nil
                if let seed = try? await sessionManager.getUnlockedSeed() {
                    rootDid = try? cryptoBridge.derivePersona(rootSeed: seed, index: 0).didKey
                }
                try await credentialStore.addCredential(cred, rootAnchorDid: rootDid)
                internalState.storedCredentials = await credentialStore.listCredentials(includeExpired: false)
                internalState.pendingCredentialImport = nil
                internalState.statusMessage = "Imported Credential: \(cred.title)"
                internalState.error = nil
            } catch let error as EnclaveError {
                internalState.error = error
            } catch {
                internalState.error = .invalidChallengeUri("Failed to import credential: \(error.localizedDescription)")
            }

        case .dismissCredentialImport:
            internalState.pendingCredentialImport = nil

        case .approveCredentialPresentation(let req, let persona):
            do {
                guard !persona.isRootAnchor && persona.index != 0 else {
                    throw EnclaveError.airGapViolation("Level 0 master anchor restricted from credential presentation")
                }
                let seed = try await sessionManager.getUnlockedSeed()
                let matchingCred = await credentialStore.listCredentials(includeExpired: false).first(where: {
                    $0.credentialType == req.credentialType || $0.credentialType.contains(req.credentialType)
                })
                let vcJson = matchingCred?.rawVcJson ?? """
                {"@context":["https://www.w3.org/2018/credentials/v1"],"type":["VerifiableCredential","\(req.credentialType)"],"issuer":"\(persona.didKey)","credentialSubject":{"id":"\(persona.didKey)"}}
                """
                let signedVp = try cryptoBridge.signCredentialPresentation(
                    rootSeed: seed,
                    derivationIndex: persona.index,
                    vcJson: vcJson,
                    challenge: req.challenge,
                    audience: req.callbackUrl.absoluteString
                )
                
                var urlRequest = URLRequest(url: req.callbackUrl)
                urlRequest.httpMethod = "POST"
                urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
                let postBody: [String: Any] = ["vp": signedVp, "presentation": signedVp]
                urlRequest.httpBody = try? JSONSerialization.data(withJSONObject: postBody)
                _ = try? await URLSession.shared.data(for: urlRequest)
                
                internalState.pendingCredentialPresentation = nil
                internalState.statusMessage = "Presentation Dispatched to Callback"
                internalState.error = nil
            } catch let error as EnclaveError {
                internalState.error = error
            } catch {
                internalState.error = .cryptoBridgeFailed(error.localizedDescription)
            }

        case .rejectCredentialPresentation:
            internalState.pendingCredentialPresentation = nil

        case .loadStoredCredentials:
            internalState.storedCredentials = await credentialStore.listCredentials(includeExpired: false)

        case .deleteStoredCredential(let id):
            try? await credentialStore.removeCredential(id: id)
            internalState.storedCredentials = await credentialStore.listCredentials(includeExpired: false)
            internalState.statusMessage = "Credential Deleted"

        case .revokeActiveWebSessions(let passphrase):
            internalState.isRevokingSessions = true
            do {
                try await revokeActiveWebSessions(passphrase: passphrase)
                internalState.isRevokingSessions = false
                internalState.sessionRevokeSuccess = true
            } catch let error as EnclaveError {
                internalState.isRevokingSessions = false
                internalState.error = error
            } catch {
                internalState.isRevokingSessions = false
                internalState.error = .cryptoBridgeFailed(error.localizedDescription)
            }

        case .dismissSessionRevokeSuccess:
            internalState.sessionRevokeSuccess = false
        }
    }
    
    public func bootstrap() async {
        let unlockMode = await seedStore.getUnlockMode()
        let isSimple = await preferencesStore.loadSimpleMode()
        let endpoints = await preferencesStore.loadRelayEndpoints()
        let activeRelay = endpoints.first ?? relayUrl
        let backedUp = await preferencesStore.loadBackedUp()
        let (isDependent, guardianDid) = await preferencesStore.loadDependentLeafInfo()
        let hasCompletedGraceSetup = await preferencesStore.loadCompletedGraceWindowSetup()
        let themeMode = await preferencesStore.loadThemeMode()
        let accentColor = await preferencesStore.loadAccentColor()
        let bgUrl = await preferencesStore.loadBackgroundImageURL()
        let syncAppIcon = await preferencesStore.loadSyncAppIconToTheme()
        let isStepUpActive = await preferencesStore.loadStepUpLockActive()
        let pairedHomeDeviceDid = await preferencesStore.loadPairedHomeDeviceDid()
        let hasWrapped = (try? await seedStore.loadWrappedPayload(promptReason: "")) != nil
        
        internalState.unlockMode = unlockMode
        internalState.isSimpleMode = isSimple
        internalState.relayEndpoints = endpoints
        internalState.activeRelayUrl = activeRelay
        internalState.isBackedUp = backedUp
        internalState.isDependentLeaf = isDependent
        internalState.guardianDid = guardianDid
        internalState.hasCompletedGraceWindowSetup = hasCompletedGraceSetup
        internalState.themeMode = themeMode
        internalState.accentColor = accentColor
        internalState.backgroundImageURL = bgUrl
        internalState.syncAppIconToTheme = syncAppIcon
        internalState.isStepUpLockActive = isStepUpActive
        internalState.pairedHomeDeviceDid = pairedHomeDeviceDid
        internalState.hasConfiguredPin = unlockMode.requiresPassphrase || hasWrapped
        await sessionManager.setStepUpLockActive(isStepUpActive)
        let pendingItems = await homeSyncOutboxStore.listPendingItems()
        internalState.outboxCount = pendingItems.count
        internalState.storedCredentials = await credentialStore.listCredentials(includeExpired: false)
        
        internalState.relayStatus = await relayProber.probe(relayUrl: activeRelay)
        
        if isDependent {
            if let cached = try? await personaCacheStore.loadCachedPersonas(), !cached.isEmpty {
                internalState.availablePersonas = cached
                internalState.activePersona = cached.first!
                internalState.status = .unlocked(expiresAt: nil)
            } else {
                internalState.status = .uninitialized
            }
            return
        }
        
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
        if internalState.isStepUpLockActive && internalState.hasConfiguredPin {
            internalState.error = .cryptoBridgeFailed("Step-Up Protection Active: Passphrase required to unlock")
            return
        }
        do {
            try await sessionManager.unlock(with: seedStore, authenticator: authenticator)
            let seed = try await sessionManager.getUnlockedSeed()
            try await loadPersonas(seed: seed)
            internalState.status = .unlocked(expiresAt: Date().addingTimeInterval(internalState.graceWindow.seconds))
            internalState.isStepUpLockActive = false
            await sessionManager.setStepUpLockActive(false)
            try? await preferencesStore.saveStepUpLockActive(false)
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

    public func panicLock() async {
        await sessionManager.lock()
        internalState.status = .locked
        internalState.isStepUpLockActive = true
        await sessionManager.setStepUpLockActive(true)
        try? await preferencesStore.saveStepUpLockActive(true)
        internalState.statusMessage = "Enclave Locked (Panic Lock Active)"
        internalState.error = nil
    }

    public func elevateStepUpLock() async {
        internalState.isStepUpLockActive = true
        await sessionManager.setStepUpLockActive(true)
        try? await preferencesStore.saveStepUpLockActive(true)
        internalState.statusMessage = "Step-Up Protection Active"
        internalState.error = nil
    }

    public func unpairAndWipeCompanion() async {
        // 1. If seed is accessible, build & broadcast Nostr kind: 24133 self-revocation event
        if let seed = try? await sessionManager.getUnlockedSeed() {
            let deviceDid = internalState.activePersona.didKey
            if let unpairEvent = try? cryptoBridge.buildDeviceUnpairEvent(rootSeed: seed, deviceDid: deviceDid) {
                _ = await homeSyncFlushService.broadcastEventAcrossRelays(
                    eventJson: unpairEvent,
                    relayEndpoints: internalState.relayEndpoints,
                    timeoutSeconds: 4.0
                )
            }
        }
        
        // 2. Zeroize volatile session memory
        await sessionManager.lock()
        
        // 3. Delete root seed and unlock mode from Keychain
        try? await seedStore.deleteSeed()
        
        // 4. Wipe contacts, credentials, persona cache, outbox, and preferences
        try? await personaCacheStore.clearCachedPersonas()
        try? await contactStore.clearAll()
        try? await credentialStore.clearAll()
        try? await homeSyncOutboxStore.clearOutbox()
        try? await preferencesStore.clearBackgroundImage()
        try? await preferencesStore.saveDependentLeafInfo(isDependent: false, guardianDid: nil)
        try? await preferencesStore.saveBackedUp(false)
        try? await preferencesStore.saveStepUpLockActive(false)
        try? await preferencesStore.savePairedHomeDeviceDid(nil)
        
        // 5. Reset internal state back to uninitialized onboarding state
        internalState.status = .uninitialized
        internalState.availablePersonas = []
        internalState.activePersona = Persona(level: 1, index: 1, didKey: "did:key:z6MkuUninitialized", label: "Public Persona")
        internalState.storedCredentials = []
        internalState.outboxCount = 0
        internalState.isStepUpLockActive = false
        internalState.hasConfiguredPin = false
        internalState.pairedHomeDeviceDid = nil
        internalState.statusMessage = "Enclave Unpaired & Wiped"
        internalState.error = nil
        internalState.recoveryShardBundles = []
        internalState.pendingRecoveryShardUri = nil
    }
    
    public func createNewEnclave() async throws {
        let rawSeed = cryptoBridge.generateRootSeed()
        let buffer = SecureSeedBuffer(bytes: rawSeed)
        try await sessionManager.storeSeed(buffer, to: seedStore)
        try await loadPersonas(seed: buffer)
        internalState.isBackedUp = false
        internalState.isDependentLeaf = false
        internalState.guardianDid = nil
        internalState.pairedHomeDeviceDid = nil
        try? await preferencesStore.saveBackedUp(false)
        try? await preferencesStore.saveDependentLeafInfo(isDependent: false, guardianDid: nil)
        try? await preferencesStore.savePairedHomeDeviceDid(nil)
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
    
    // MARK: - 2-of-3 Inner Circle Social Recovery
    
    /// Force a fresh biometric / passphrase prompt before any Shamir material is produced.
    private func reauthenticateForRecovery(passphrase: String?) async throws {
        let mode = await seedStore.getUnlockMode()
        if mode.requiresPassphrase {
            guard let passphrase, !passphrase.isEmpty else {
                throw EnclaveError.cryptoBridgeFailed("Passphrase required to issue recovery shards")
            }
            try await sessionManager.unlockWithPassphrase(
                passphrase: passphrase,
                with: seedStore,
                authenticator: authenticator,
                cryptoBridge: cryptoBridge,
                reason: "Re-authenticate to issue Inner Circle recovery shards"
            )
        } else {
            try await sessionManager.unlock(
                with: seedStore,
                authenticator: authenticator,
                reason: "Re-authenticate to issue Inner Circle recovery shards"
            )
        }
    }
    
    /// Split the root seed into 3 sealed guardian shards. Requires >= 3 Level 0 contacts.
    public func issueRecoveryShards(passphrase: String?) async throws -> [RecoveryShardBundle] {
        let guardians = (try await contactStore.listContacts())
            .filter { $0.trustLevel == .level0 && !$0.isRevoked }
        guard guardians.count >= 3 else {
            throw EnclaveError.cryptoBridgeFailed(
                "Inner Circle recovery requires at least 3 Level 0 contacts (found \(guardians.count))"
            )
        }
        
        try await reauthenticateForRecovery(passphrase: passphrase)
        let seed = try await sessionManager.getUnlockedSeed()
        let shares = try cryptoBridge.splitRootSeedShards(rootSeed: seed)
        guard shares.count == 3 else {
            throw EnclaveError.cryptoBridgeFailed("Rust FFI must return exactly 3 recovery shares")
        }
        
        let selected = Array(guardians.prefix(3))
        var bundles: [RecoveryShardBundle] = []
        bundles.reserveCapacity(3)
        for (index, guardian) in selected.enumerated() {
            let share = shares[index]
            let sealed = try cryptoBridge.encryptRecoveryShard(
                shareHex: share,
                guardianDid: guardian.peerId
            )
            let presentation = RecoverySharePresentation(
                guardianDid: guardian.peerId,
                share: share
            )
            bundles.append(RecoveryShardBundle(
                guardianDid: guardian.peerId,
                guardianName: guardian.displayName,
                shareUri: presentation.uri,
                encryptedBundle: sealed
            ))
        }
        return bundles
    }
    
    /// Reconstruct the 32-byte root seed from any 2 presented guardian shards.
    public func recoverFromShards(_ inputs: [String]) async throws {
        guard inputs.count >= 2 else {
            throw EnclaveError.cryptoBridgeFailed("At least 2 guardian shards are required")
        }
        var shares: [String] = []
        for input in inputs {
            let presentation = try RecoverySharePresentation.decode(from: input)
            guard presentation.threshold == 2, presentation.totalShares == 3 else {
                throw EnclaveError.cryptoBridgeFailed("Unsupported recovery shard threshold")
            }
            shares.append(presentation.share)
        }
        let seedBytes = try cryptoBridge.reconstructRootSeedFromShards(shards: shares)
        try await importSeed(bytes: seedBytes)
    }

    /// Updates a non-Level-0 persona's display label and optional `@handle`/`nip05`.
    /// Strictly rejects Level 0 (`derivationIndex == 0` / `level == 0`).
    /// When updating a Level 2+ (`derivationIndex >= 2`) persona, enqueues an outbound
    /// `PendingSyncItem` carrying `handle` and `nip05` for `iyou_home`'s `import_mobile_delta`.
    public func updatePersonaProfile(didKey: String, newLabel: String, handle: String?) async {
        do {
            var existing = internalState.availablePersonas.first(where: { $0.didKey == didKey })
            if existing == nil {
                let cached = (try? await personaCacheStore.loadCachedPersonas()) ?? []
                existing = cached.first(where: { $0.didKey == didKey })
            }
            guard let target = existing else {
                // Reject explicitly if caller passed a derived Level 0 DID while unlocked
                if let seed = try? await sessionManager.getUnlockedSeed(),
                   let rootDid = try? cryptoBridge.derivePersona(rootSeed: seed, index: 0).didKey,
                   rootDid == didKey {
                    throw EnclaveError.rootAnchorRestricted
                }
                throw EnclaveError.invalidChallengeUri("Persona not found for DID \(didKey)")
            }
            guard !target.isRootAnchor && target.index >= 1 else {
                throw EnclaveError.rootAnchorRestricted
            }
            
            let (cleanHandle, derivedNip05) = try Persona.normalizeHandle(handle)
            let trimmedLabel = newLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalLabel = trimmedLabel.isEmpty ? target.label : trimmedLabel
            
            try await personaCacheStore.updatePersonaProfile(
                didKey: didKey,
                newLabel: finalLabel,
                handle: cleanHandle,
                nip05: derivedNip05
            )
            
            let updated = Persona(
                level: target.level,
                index: target.index,
                didKey: target.didKey,
                label: finalLabel,
                nostrPubkeyHex: target.nostrPubkeyHex,
                isDependentLeaf: target.isDependentLeaf,
                active: target.active,
                handle: cleanHandle,
                nip05: derivedNip05
            )
            
            if let idx = internalState.availablePersonas.firstIndex(where: { $0.didKey == didKey }) {
                internalState.availablePersonas[idx] = updated
            }
            if internalState.activePersona.didKey == didKey {
                internalState.activePersona = updated
            }
            
            if updated.index >= 2 {
                try await homeSyncOutboxStore.enqueuePersonaUpdate(updated)
                internalState.outboxCount = (await homeSyncOutboxStore.listPendingItems()).count
            }
            
            internalState.statusMessage = "Persona Profile Updated"
            internalState.error = nil
        } catch let error as EnclaveError {
            internalState.error = error
        } catch {
            internalState.error = .cryptoBridgeFailed(error.localizedDescription)
        }
    }
    
    /// Updates existing persona `name`, `handle`, and `nip05` in place from a newer
    /// `PairingManifestV2` or sync acknowledgment (strictly excluding Level 0).
    public func refreshPersonasFromManifest(_ manifestPersonas: [PairingManifestPersonaFfi]) async {
        let existingPersonas = (try? await personaCacheStore.loadCachedPersonas()) ?? internalState.availablePersonas
        let unlockedSeed = try? await sessionManager.getUnlockedSeed()
        var incoming: [Persona] = []
        
        for p in manifestPersonas {
            guard p.derivationIndex > 0 && p.level > 0 else { continue } // Strictly exclude Level 0
            let (cleanHandle, resolvedNip05) = Persona.sanitizeInboundHandle(p.handle, nip05: p.nip05)
            
            if let seed = unlockedSeed,
               let derived = try? cryptoBridge.derivePersona(rootSeed: seed, index: p.derivationIndex) {
                let label = !p.name.isEmpty ? p.name : derived.label
                incoming.append(Persona(
                    level: derived.level,
                    index: derived.index,
                    didKey: derived.didKey,
                    label: label,
                    nostrPubkeyHex: derived.nostrPubkeyHex,
                    isDependentLeaf: false,
                    active: p.active,
                    handle: cleanHandle,
                    nip05: resolvedNip05
                ))
            } else if let existing = existingPersonas.first(where: { $0.index == p.derivationIndex }) {
                let label = !p.name.isEmpty ? p.name : existing.label
                incoming.append(Persona(
                    level: existing.level,
                    index: existing.index,
                    didKey: existing.didKey,
                    label: label,
                    nostrPubkeyHex: existing.nostrPubkeyHex,
                    isDependentLeaf: existing.isDependentLeaf,
                    active: p.active,
                    handle: cleanHandle,
                    nip05: resolvedNip05
                ))
            }
        }
        
        guard !incoming.isEmpty else { return }
        if let refreshed = try? await personaCacheStore.upsertManifestPersonas(incoming, replaceAll: false) {
            internalState.availablePersonas = refreshed
            if let matchingActive = refreshed.first(where: { $0.didKey == internalState.activePersona.didKey || $0.index == internalState.activePersona.index }) {
                internalState.activePersona = matchingActive
            } else if let l1 = refreshed.first(where: { $0.isPublicPersona }) ?? refreshed.first {
                internalState.activePersona = l1
            }
            internalState.statusMessage = "Personas Refreshed"
            internalState.error = nil
        }
    }

    public func importManifest(
        _ manifest: PairedVaultManifestFfi,
        pairedHomeDeviceDid: String? = nil
    ) async throws {
        let seedBytes = Array(manifest.rootSeed)
        guard seedBytes.count == 32 else {
            throw EnclaveError.cryptoBridgeFailed("Invalid seed length: 32 bytes required")
        }
        let buffer = SecureSeedBuffer(bytes: seedBytes)
        let existingCached = (try? await personaCacheStore.loadCachedPersonas()) ?? []
        let newL1 = try? cryptoBridge.derivePersona(rootSeed: buffer, index: 1)
        let isSameRoot = (newL1 != nil && existingCached.first(where: { $0.index == 1 })?.didKey == newL1?.didKey)
        
        try await sessionManager.storeSeed(buffer, to: seedStore)

        // Hydrate / refresh personas from manifest in place (strictly excluding Level 0)
        var manifestPersonas: [Persona] = []
        if !manifest.personas.isEmpty {
            for p in manifest.personas {
                guard p.derivationIndex > 0 && p.level > 0 else { continue } // Strictly exclude Level 0
                if let derived = try? cryptoBridge.derivePersona(rootSeed: buffer, index: p.derivationIndex) {
                    let label = !p.name.isEmpty ? p.name : derived.label
                    let (cleanHandle, resolvedNip05) = Persona.sanitizeInboundHandle(p.handle, nip05: p.nip05)
                    manifestPersonas.append(Persona(
                        level: derived.level,
                        index: derived.index,
                        didKey: derived.didKey,
                        label: label,
                        nostrPubkeyHex: derived.nostrPubkeyHex,
                        isDependentLeaf: false,
                        active: p.active,
                        handle: cleanHandle,
                        nip05: resolvedNip05
                    ))
                }
            }
            if !manifestPersonas.isEmpty {
                _ = try? await personaCacheStore.upsertManifestPersonas(manifestPersonas, replaceAll: !isSameRoot)
            }
        } else if !isSameRoot {
            try? await personaCacheStore.clearCachedPersonas()
        }

        // Hydrate contacts from manifest
        for cJson in manifest.contactsJson {
            if let data = cJson.data(using: .utf8),
               let contact = try? JSONDecoder().decode(PeerContact.self, from: data) {
                try? await contactStore.addContact(contact)
            }
        }

        // Hydrate credentials from manifest
        for credJson in manifest.credentialsJson {
            if let cred = try? StoredCredential.parse(from: credJson) {
                let rootDid = try? cryptoBridge.derivePersona(rootSeed: buffer, index: 0).didKey
                try? await credentialStore.addCredential(cred, rootAnchorDid: rootDid)
            }
        }
        internalState.storedCredentials = await credentialStore.listCredentials(includeExpired: false)

        try await loadPersonas(seed: buffer)
        if let activeFromManifest = manifestPersonas.first(where: { $0.active }),
           let matched = internalState.availablePersonas.first(where: { $0.didKey == activeFromManifest.didKey }) {
            internalState.activePersona = matched
        }
        
        if let pairedHomeDeviceDid, !pairedHomeDeviceDid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            internalState.pairedHomeDeviceDid = pairedHomeDeviceDid
            try? await preferencesStore.savePairedHomeDeviceDid(pairedHomeDeviceDid)
        }
        
        internalState.isBackedUp = true
        internalState.isDependentLeaf = false
        internalState.guardianDid = nil
        try? await preferencesStore.saveBackedUp(true)
        try? await preferencesStore.saveDependentLeafInfo(isDependent: false, guardianDid: nil)
        internalState.status = .unlocked(expiresAt: Date().addingTimeInterval(internalState.graceWindow.seconds))
        internalState.statusMessage = "Paired Vault Manifest V2 Hydrated"
        internalState.error = nil
    }
    
    private func loadPersonas(seed: SecureSeedBuffer) async throws {
        let cached = (try? await personaCacheStore.loadCachedPersonas()) ?? []
        // Level 1: Public Persona (default signer for iyouauth://sign)
        let l1Base = try cryptoBridge.derivePersona(rootSeed: seed, index: 1)
        let customL1 = cached.first(where: { $0.didKey == l1Base.didKey || $0.index == 1 })
        let l1Label: String = customL1?.label ?? l1Base.label
        let l1Handle: String? = customL1?.handle
        let l1Nip05: String? = customL1?.nip05
        let l1 = Persona(
            level: l1Base.level,
            index: l1Base.index,
            didKey: l1Base.didKey,
            label: l1Label,
            nostrPubkeyHex: l1Base.nostrPubkeyHex ?? customL1?.nostrPubkeyHex,
            active: customL1?.active ?? true,
            handle: l1Handle,
            nip05: l1Nip05
        )
        
        var personas: [Persona] = [l1]
        
        // Find all cached personas with index >= 2 (strictly excluding Level 0 index 0)
        let extraCached = cached.filter { $0.index >= 2 && !$0.isRootAnchor }
        if !extraCached.isEmpty {
            for cp in extraCached {
                if let derived = try? cryptoBridge.derivePersona(rootSeed: seed, index: cp.index) {
                    personas.append(Persona(
                        level: derived.level,
                        index: derived.index,
                        didKey: derived.didKey,
                        label: cp.label,
                        nostrPubkeyHex: derived.nostrPubkeyHex ?? cp.nostrPubkeyHex,
                        isDependentLeaf: cp.isDependentLeaf,
                        active: cp.active,
                        handle: cp.handle,
                        nip05: cp.nip05
                    ))
                }
            }
        } else {
            // Default baseline: Level 2 Contextual Persona
            let l2Base = try cryptoBridge.derivePersona(rootSeed: seed, index: 2)
            let l2 = Persona(
                level: l2Base.level,
                index: l2Base.index,
                didKey: l2Base.didKey,
                label: l2Base.label,
                nostrPubkeyHex: l2Base.nostrPubkeyHex
            )
            personas.append(l2)
        }
        
        // Ensure personas are sorted by index ascending
        personas.sort { $0.index < $1.index }
        
        internalState.availablePersonas = personas
        if let current = personas.first(where: { $0.didKey == internalState.activePersona.didKey }) {
            internalState.activePersona = current
        } else {
            internalState.activePersona = l1
        }
        try? await personaCacheStore.saveCachedPersonas(personas)
    }

    public func revokeActiveWebSessions(passphrase: String? = nil) async throws {
        // Enforce OMNI-ENCLAVE-SPEC-V1 §4.3: Fresh biometric or PIN authentication required
        let mode = internalState.unlockMode
        if mode.requiresPassphrase {
            guard let pass = passphrase, !pass.isEmpty else {
                throw EnclaveError.invalidChallengeUri("PIN / Passphrase required for session revocation")
            }
            _ = try await sessionManager.unlockWithPassphrase(
                passphrase: pass,
                with: seedStore,
                authenticator: authenticator,
                cryptoBridge: cryptoBridge
            )
        } else {
            let authenticated = try await authenticator.authenticate(reason: "Authenticate to revoke active web sessions")
            guard authenticated else {
                throw EnclaveError.biometricFailed("Authentication failed")
            }
        }

        let seed = try await sessionManager.getUnlockedSeed()
        let indices = internalState.availablePersonas
            .map { $0.index }
            .filter { $0 >= 1 }
        let targetIndices = indices.isEmpty ? [UInt32(1)] : indices

        let eventJson = try cryptoBridge.buildSessionKillSwitchEvent(
            rootSeed: seed,
            derivationIndices: targetIndices
        )

        _ = await homeSyncFlushService.broadcastEventAcrossRelays(
            eventJson: eventJson,
            relayEndpoints: internalState.relayEndpoints,
            timeoutSeconds: 4.0
        )

        let syncItem = PendingSyncItem(
            kind: .sessionRevoke,
            payloadJson: eventJson
        )
        try await homeSyncOutboxStore.enqueueItem(syncItem)
        internalState.outboxCount = (await homeSyncOutboxStore.listPendingItems()).count

        internalState.statusMessage = "All active web sessions revoked"
        internalState.sessionRevokeSuccess = true
    }
}
