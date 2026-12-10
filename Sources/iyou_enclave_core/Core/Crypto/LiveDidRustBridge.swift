import Foundation

extension DerivedPersonaFfi: @unchecked Sendable {}
extension AirlockInviteFfi: @unchecked Sendable {}
extension DidFfiError: @unchecked Sendable {}
extension MobilePairingSessionFfi: @unchecked Sendable {}
extension SealedEnvelopeFfi: @unchecked Sendable {}
extension PairingManifestPersonaFfi: @unchecked Sendable {}
extension PairedVaultManifestFfi: @unchecked Sendable {}
extension VerifiedDisclosureCardFfi: @unchecked Sendable {}

/// Production cryptographic bridge backed by `did_rust` via UniFFI (`SEC-003`).
/// Pinned upstream commit: `1a7034a0965d53eeced6d1b1ff384de587ac9e0c`.
///
/// Security Invariants:
/// - Zero custom crypto in Swift: all key derivation, canonicalization, and signing execute in Rust.
/// - Volatile memory zeroization: seed buffer bytes are handed across FFI and zeroized immediately in Rust.
/// - Structural domain guard: Level 0 Master Anchor is rejected from routine challenge signing.
public final class LiveDidRustBridge: DidRustBridgeProtocol, @unchecked Sendable {
    public init() {}
    
    public func generateRootSeed() -> [UInt8] {
        let data = iyou_enclave_core.generateRootSeed()
        return Array(data)
    }
    
    public func derivePersona(rootSeed: SecureSeedBuffer, index: UInt32) throws -> Persona {
        guard rootSeed.isValid else {
            throw EnclaveError.sessionLocked
        }
        
        let seedBytes = try rootSeed.copyBytes()
        let seedData = Data(seedBytes)
        do {
            let ffiPersona = try iyou_enclave_core.derivePersona(rootSeed: seedData, derivationIndex: index)
            let label: String
            switch ffiPersona.level {
            case 0:
                label = "Root Anchor (L0)"
            case 1:
                label = "Public Persona (L1)"
            default:
                label = "Contextual Persona (L\(index))"
            }
            return Persona(
                level: Int(ffiPersona.level),
                index: ffiPersona.derivationIndex,
                didKey: ffiPersona.didKey,
                label: label,
                nostrPubkeyHex: Persona.normalizedNostrPubkeyHex(ffiPersona.nostrPubkeyHex),
                isDependentLeaf: false,
                active: ffiPersona.derivationIndex == 1
            )
        } catch let err as DidFfiError {
            switch err {
            case .InvalidSeedLength:
                throw EnclaveError.cryptoBridgeFailed("Invalid seed length: 32 bytes required")
            case .RootAnchorRestricted:
                throw EnclaveError.rootAnchorRestricted
            case .DerivationFailed:
                throw EnclaveError.cryptoBridgeFailed("Persona derivation failed")
            default:
                throw EnclaveError.cryptoBridgeFailed("FFI Error: \(err)")
            }
        } catch {
            throw EnclaveError.cryptoBridgeFailed(error.localizedDescription)
        }
    }
    
    public func signPresentation(
        seed: SecureSeedBuffer,
        persona: Persona,
        challenge: String,
        idpOrigin: String
    ) throws -> VerifiablePresentation {
        guard seed.isValid else {
            throw EnclaveError.sessionLocked
        }
        guard !persona.isRootAnchor else {
            throw EnclaveError.rootAnchorRestricted
        }
        
        let seedBytes = try seed.copyBytes()
        let seedData = Data(seedBytes)
        do {
            let vpJson = try iyou_enclave_core.signOobChallengeVp(
                rootSeed: seedData,
                derivationIndex: persona.index,
                challengeUuid: challenge,
                idpOrigin: idpOrigin
            )
            
            guard let vpData = vpJson.data(using: .utf8) else {
                throw EnclaveError.cryptoBridgeFailed("Failed to encode VP JSON to UTF-8 data")
            }
            let decodedVp = try JSONDecoder().decode(VerifiablePresentation.self, from: vpData)
            return decodedVp
        } catch let err as DidFfiError {
            switch err {
            case .RootAnchorRestricted:
                throw EnclaveError.rootAnchorRestricted
            case .InvalidSeedLength:
                throw EnclaveError.cryptoBridgeFailed("Invalid seed length")
            default:
                throw EnclaveError.cryptoBridgeFailed("FFI Signing Error: \(err)")
            }
        } catch {
            throw EnclaveError.cryptoBridgeFailed(error.localizedDescription)
        }
    }
    
    public func verifyPresentation(vp: VerifiablePresentation) throws -> Bool {
        do {
            let vpData = try JSONEncoder().encode(vp)
            guard let vpJson = String(data: vpData, encoding: .utf8) else {
                return false
            }
            return try iyou_enclave_core.verifyPresentation(vpJson: vpJson)
        } catch {
            return false
        }
    }
    
    public func inspectAirlockInvite(token: String) throws -> AirlockInvite {
        do {
            let ffiInvite = try iyou_enclave_core.parseAirlockInvite(inviteToken: token)
            return AirlockInvite(
                rawToken: ffiInvite.rawToken,
                sponsorDid: ffiInvite.sponsorDid,
                issuedAt: Date(timeIntervalSince1970: TimeInterval(ffiInvite.issuedAtEpoch)),
                expiresAt: Date(timeIntervalSince1970: TimeInterval(ffiInvite.expiresAtEpoch)),
                scope: ffiInvite.scope
            )
        } catch {
            throw EnclaveError.airlockBlocked("Failed to parse airlock invite: \(error.localizedDescription)")
        }
    }
    
    public func decryptPairingPayload(payloadUri: String, pin: String) throws -> [UInt8] {
        do {
            let decryptedData = try iyou_enclave_core.decryptPairingPayload(payloadUri: payloadUri, passphraseOrPin: pin)
            let bytes = Array(decryptedData)
            guard bytes.count == 32 else {
                throw EnclaveError.cryptoBridgeFailed("Decrypted seed must be exactly 32 bytes")
            }
            return bytes
        } catch let err as DidFfiError {
            switch err {
            case .DecryptionFailed:
                throw EnclaveError.pairingDecryptionFailed("Invalid PIN or corrupted payload")
            case .InvalidPayload:
                throw EnclaveError.invalidChallengeUri("Malformed pairing URI payload")
            case .InvalidSeedLength:
                throw EnclaveError.cryptoBridgeFailed("Invalid seed length in pairing payload")
            default:
                throw EnclaveError.cryptoBridgeFailed("Pairing FFI Error: \(err)")
            }
        } catch {
            throw EnclaveError.pairingDecryptionFailed(error.localizedDescription)
        }
    }
    
    public func encryptPairingPayload(seed: [UInt8], pin: String) throws -> String {
        guard seed.count == 32 else {
            throw EnclaveError.cryptoBridgeFailed("Invalid seed length: 32 bytes required")
        }
        do {
            return try iyou_enclave_core.encryptPairingPayload(seed: Data(seed), passphraseOrPin: pin)
        } catch {
            throw EnclaveError.cryptoBridgeFailed("Failed to encrypt pairing payload: \(error.localizedDescription)")
        }
    }
    
    public func beginMobilePairing(
        frameId: String,
        deviceDid: String,
        deviceName: String,
        verificationCode: String
    ) throws -> MobilePairingSessionFfi {
        do {
            return try iyou_enclave_core.beginMobilePairing(
                frameId: frameId,
                deviceDid: deviceDid,
                deviceName: deviceName,
                verificationCode: verificationCode
            )
        } catch {
            throw EnclaveError.pairingDecryptionFailed(error.localizedDescription)
        }
    }

    public func buildPairingRelayEvent(
        frameId: String,
        mobileX25519PubHex: String,
        deviceDid: String,
        deviceName: String,
        verificationCode: String
    ) throws -> String {
        do {
            return try iyou_enclave_core.buildPairingRelayEvent(
                frameId: frameId,
                mobileX25519PubHex: mobileX25519PubHex,
                deviceDid: deviceDid,
                deviceName: deviceName,
                verificationCode: verificationCode
            )
        } catch {
            throw EnclaveError.pairingDecryptionFailed(error.localizedDescription)
        }
    }

    public func extractSealedEnvelopeFromRelayEvent(eventJson: String) throws -> SealedEnvelopeFfi {
        do {
            return try iyou_enclave_core.extractSealedEnvelopeFromRelayEvent(eventJson: eventJson)
        } catch {
            throw EnclaveError.pairingDecryptionFailed(error.localizedDescription)
        }
    }

    public func completeMobilePairing(
        sessionId: String,
        desktopX25519PubHex: String,
        desktopNonceHex: String,
        deviceDid: String,
        sealedPayload: String
    ) throws -> PairedVaultManifestFfi {
        do {
            return try iyou_enclave_core.completeMobilePairing(
                sessionId: sessionId,
                desktopX25519PubHex: desktopX25519PubHex,
                desktopNonceHex: desktopNonceHex,
                deviceDid: deviceDid,
                sealedPayload: sealedPayload
            )
        } catch {
            throw EnclaveError.pairingDecryptionFailed(error.localizedDescription)
        }
    }

    public func signDisclosureCard(
        rootSeed: SecureSeedBuffer,
        trustTier: String,
        disclosedIndices: [UInt32],
        recipientDid: String?
    ) throws -> String {
        guard rootSeed.isValid else { throw EnclaveError.sessionLocked }
        let seedBytes = try rootSeed.copyBytes()
        do {
            return try iyou_enclave_core.signDisclosureCard(
                rootSeed: Data(seedBytes),
                trustTier: trustTier,
                disclosedIndices: disclosedIndices,
                recipientDid: recipientDid
            )
        } catch let err as DidFfiError {
            throw EnclaveError.cryptoBridgeFailed("Sign disclosure card failed: \(err)")
        } catch {
            throw EnclaveError.cryptoBridgeFailed(error.localizedDescription)
        }
    }

    public func verifyDisclosureCard(cardJson: String) throws -> VerifiedDisclosureCardFfi {
        do {
            return try iyou_enclave_core.verifyDisclosureCard(cardJson: cardJson)
        } catch let err as DidFfiError {
            throw EnclaveError.cryptoBridgeFailed("Verify disclosure card failed: \(err)")
        } catch {
            throw EnclaveError.cryptoBridgeFailed(error.localizedDescription)
        }
    }

    public func exportVaultBackup(
        rootSeed: SecureSeedBuffer,
        personasJson: String,
        contactsJson: String,
        passphrase: String
    ) throws -> String {
        guard rootSeed.isValid else { throw EnclaveError.sessionLocked }
        let seedBytes = try rootSeed.copyBytes()
        do {
            return try iyou_enclave_core.exportVaultBackup(
                rootSeed: Data(seedBytes),
                personasJson: personasJson,
                contactsJson: contactsJson,
                passphrase: passphrase
            )
        } catch let err as DidFfiError {
            throw EnclaveError.cryptoBridgeFailed("Export vault backup failed: \(err)")
        } catch {
            throw EnclaveError.cryptoBridgeFailed(error.localizedDescription)
        }
    }

    public func importVaultBackup(
        backupPayload: String,
        passphrase: String
    ) throws -> PairedVaultManifestFfi {
        do {
            return try iyou_enclave_core.importVaultBackup(
                backupPayload: backupPayload,
                passphrase: passphrase
            )
        } catch let err as DidFfiError {
            throw EnclaveError.pairingDecryptionFailed("Import vault backup failed: \(err)")
        } catch {
            throw EnclaveError.cryptoBridgeFailed(error.localizedDescription)
        }
    }

    public func wrapSeedWithPassphrase(seed: [UInt8], passphrase: String) throws -> String {
        guard seed.count == 32 else {
            throw EnclaveError.cryptoBridgeFailed("Invalid seed length: 32 bytes required")
        }
        let cleanPass = passphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanPass.count >= 6 else {
            throw EnclaveError.cryptoBridgeFailed("PIN/Passphrase must be at least 6 characters")
        }
        do {
            return try iyou_enclave_core.wrapSeedWithPassphrase(seed: Data(seed), passphrase: cleanPass)
        } catch let err as DidFfiError {
            throw EnclaveError.cryptoBridgeFailed("Wrap error: \(err)")
        } catch {
            throw EnclaveError.cryptoBridgeFailed(error.localizedDescription)
        }
    }

    public func unwrapSeedWithPassphrase(wrappedJson: String, passphrase: String) throws -> [UInt8] {
        let cleanPass = passphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPass.isEmpty else {
            throw EnclaveError.pairingDecryptionFailed("Passphrase required")
        }
        do {
            let data = try iyou_enclave_core.unwrapSeedWithPassphrase(wrappedJson: wrappedJson, passphrase: cleanPass)
            return Array(data)
        } catch let err as DidFfiError {
            switch err {
            case .DecryptionFailed:
                throw EnclaveError.pairingDecryptionFailed("Wrong PIN or passphrase")
            default:
                throw EnclaveError.cryptoBridgeFailed("Unwrap error: \(err)")
            }
        } catch {
            throw EnclaveError.cryptoBridgeFailed(error.localizedDescription)
        }
    }

    public func signSyncDelta(
        rootSeed: SecureSeedBuffer,
        deviceDerivationIndex: UInt32,
        payloadJson: String
    ) throws -> SignedSyncDeltaFfi {
        guard rootSeed.isValid else { throw EnclaveError.sessionLocked }
        let seedBytes = try rootSeed.copyBytes()
        do {
            return try iyou_enclave_core.signSyncDelta(
                rootSeed: Data(seedBytes),
                deviceDerivationIndex: deviceDerivationIndex,
                payloadJson: payloadJson
            )
        } catch let err as DidFfiError {
            throw EnclaveError.cryptoBridgeFailed("Sign sync delta error: \(err)")
        } catch {
            throw EnclaveError.cryptoBridgeFailed(error.localizedDescription)
        }
    }

    public func buildSyncDeltaRelayEvent(
        rootSeed: SecureSeedBuffer,
        deviceDerivationIndex: UInt32,
        targetHomeDid: String,
        signedDeltaJson: String
    ) throws -> String {
        guard rootSeed.isValid else { throw EnclaveError.sessionLocked }
        let seedBytes = try rootSeed.copyBytes()
        do {
            return try iyou_enclave_core.buildSyncDeltaRelayEvent(
                rootSeed: Data(seedBytes),
                deviceDerivationIndex: deviceDerivationIndex,
                targetHomeDid: targetHomeDid,
                signedDeltaJson: signedDeltaJson
            )
        } catch let err as DidFfiError {
            throw EnclaveError.cryptoBridgeFailed("Build sync event error: \(err)")
        } catch {
            throw EnclaveError.cryptoBridgeFailed(error.localizedDescription)
        }
    }

    public func signCredentialPresentation(
        rootSeed: SecureSeedBuffer,
        derivationIndex: UInt32,
        vcJson: String,
        challenge: String,
        audience: String
    ) throws -> String {
        guard rootSeed.isValid else { throw EnclaveError.sessionLocked }
        let seedBytes = try rootSeed.copyBytes()
        do {
            return try iyou_enclave_core.signCredentialPresentation(
                rootSeed: Data(seedBytes),
                derivationIndex: derivationIndex,
                vcJson: vcJson,
                challenge: challenge,
                audience: audience
            )
        } catch let err as DidFfiError {
            switch err {
            case .AirGapViolation(let msg):
                throw EnclaveError.airGapViolation(msg)
            default:
                throw EnclaveError.cryptoBridgeFailed("Sign credential presentation error: \(err)")
            }
        } catch {
            throw EnclaveError.cryptoBridgeFailed(error.localizedDescription)
        }
    }

    public func buildSessionKillSwitchEvent(
        rootSeed: SecureSeedBuffer,
        derivationIndices: [UInt32]
    ) throws -> String {
        guard rootSeed.isValid else { throw EnclaveError.sessionLocked }
        let seedBytes = try rootSeed.copyBytes()
        do {
            return try iyou_enclave_core.buildSessionKillSwitchEvent(
                rootSeed: Data(seedBytes),
                derivationIndices: derivationIndices
            )
        } catch let err as DidFfiError {
            switch err {
            case .AirGapViolation(let msg):
                throw EnclaveError.airGapViolation(msg)
            default:
                throw EnclaveError.cryptoBridgeFailed("Build session kill switch event error: \(err)")
            }
        } catch {
            throw EnclaveError.cryptoBridgeFailed(error.localizedDescription)
        }
    }

    public func buildDeviceUnpairEvent(
        rootSeed: SecureSeedBuffer,
        deviceDid: String
    ) throws -> String {
        guard rootSeed.isValid else { throw EnclaveError.sessionLocked }
        let seedBytes = try rootSeed.copyBytes()
        do {
            // Event assembly and the device_sig Ed25519 signature both execute in Rust.
            return try iyou_enclave_core.buildDeviceUnpairEvent(
                rootSeed: Data(seedBytes),
                deviceDid: deviceDid
            )
        } catch let err as DidFfiError {
            throw EnclaveError.cryptoBridgeFailed("Build device unpair event failed: \(err)")
        } catch {
            throw EnclaveError.cryptoBridgeFailed(error.localizedDescription)
        }
    }
    
    public func verifyDeviceUnpairSignature(
        deviceDid: String,
        createdAt: Int64,
        sigHex: String
    ) throws -> Bool {
        do {
            return try iyou_enclave_core.verifyDeviceUnpairSignature(
                deviceDid: deviceDid,
                createdAt: createdAt,
                sigHex: sigHex
            )
        } catch let err as DidFfiError {
            throw EnclaveError.cryptoBridgeFailed("Verify device signature failed: \(err)")
        } catch {
            throw EnclaveError.cryptoBridgeFailed(error.localizedDescription)
        }
    }
    
    // MARK: - 2-of-3 Inner Circle Social Recovery (Rust FFI only)
    
    public func splitRootSeedShards(rootSeed: SecureSeedBuffer) throws -> [String] {
        guard rootSeed.isValid else { throw EnclaveError.sessionLocked }
        let seedBytes = try rootSeed.copyBytes()
        do {
            return try iyou_enclave_core.splitRootSeedShards(rootSeed: Data(seedBytes))
        } catch let err as DidFfiError {
            throw EnclaveError.cryptoBridgeFailed("Split recovery shards failed: \(err)")
        } catch {
            throw EnclaveError.cryptoBridgeFailed(error.localizedDescription)
        }
    }
    
    public func reconstructRootSeedFromShards(shards: [String]) throws -> [UInt8] {
        do {
            let data = try iyou_enclave_core.reconstructRootSeedFromShards(shards: shards)
            let bytes = Array(data)
            guard bytes.count == 32 else {
                throw EnclaveError.cryptoBridgeFailed("Reconstructed seed must be 32 bytes")
            }
            return bytes
        } catch let err as DidFfiError {
            switch err {
            case .VerificationFailed:
                throw EnclaveError.cryptoBridgeFailed("Recovery shard verification failed: inconsistent shares")
            case .InvalidPayload:
                throw EnclaveError.cryptoBridgeFailed("Invalid or duplicate recovery shards")
            default:
                throw EnclaveError.cryptoBridgeFailed("Reconstruct seed failed: \(err)")
            }
        } catch {
            throw EnclaveError.cryptoBridgeFailed(error.localizedDescription)
        }
    }
    
    public func encryptRecoveryShard(shareHex: String, guardianDid: String) throws -> String {
        do {
            return try iyou_enclave_core.encryptRecoveryShard(
                shareHex: shareHex,
                guardianDid: guardianDid
            )
        } catch let err as DidFfiError {
            throw EnclaveError.cryptoBridgeFailed("Encrypt recovery shard failed: \(err)")
        } catch {
            throw EnclaveError.cryptoBridgeFailed(error.localizedDescription)
        }
    }
}
