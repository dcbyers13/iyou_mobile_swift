import Foundation

/// Bridge protocol abstracting the UniFFI foreign function interface into `did_rust`.
///
/// Upstream source pin: `1a7034a0965d53eeced6d1b1ff384de587ac9e0c` (`SEC-003`).
/// In production, all cryptographic primitives (Ed25519 key derivation, `did:key:` multicodec
/// `0xed01` encoding, and RFC 8785 JCS canonical JSON serialization) cross into `DidRust.xcframework`.
public protocol DidRustBridgeProtocol: Sendable {
    func generateRootSeed() -> [UInt8]
    func derivePersona(rootSeed: SecureSeedBuffer, index: UInt32) throws -> Persona
    func signPresentation(
        seed: SecureSeedBuffer,
        persona: Persona,
        challenge: String,
        idpOrigin: String
    ) throws -> VerifiablePresentation
    func verifyPresentation(vp: VerifiablePresentation) throws -> Bool
    func inspectAirlockInvite(token: String) throws -> AirlockInvite
    func decryptPairingPayload(payloadUri: String, pin: String) throws -> [UInt8]
    func encryptPairingPayload(seed: [UInt8], pin: String) throws -> String
    func beginMobilePairing(
        frameId: String,
        deviceDid: String,
        deviceName: String,
        verificationCode: String
    ) throws -> MobilePairingSessionFfi
    func buildPairingRelayEvent(
        frameId: String,
        mobileX25519PubHex: String,
        deviceDid: String,
        deviceName: String,
        verificationCode: String
    ) throws -> String
    func extractSealedEnvelopeFromRelayEvent(eventJson: String) throws -> SealedEnvelopeFfi
    func completeMobilePairing(
        sessionId: String,
        desktopX25519PubHex: String,
        desktopNonceHex: String,
        deviceDid: String,
        sealedPayload: String
    ) throws -> PairedVaultManifestFfi
    func signDisclosureCard(
        rootSeed: SecureSeedBuffer,
        trustTier: String,
        disclosedIndices: [UInt32],
        recipientDid: String?
    ) throws -> String
    func verifyDisclosureCard(cardJson: String) throws -> VerifiedDisclosureCardFfi
    func exportVaultBackup(
        rootSeed: SecureSeedBuffer,
        personasJson: String,
        contactsJson: String,
        passphrase: String
    ) throws -> String
    func importVaultBackup(
        backupPayload: String,
        passphrase: String
    ) throws -> PairedVaultManifestFfi
    func wrapSeedWithPassphrase(seed: [UInt8], passphrase: String) throws -> String
    func unwrapSeedWithPassphrase(wrappedJson: String, passphrase: String) throws -> [UInt8]
    func signSyncDelta(
        rootSeed: SecureSeedBuffer,
        deviceDerivationIndex: UInt32,
        payloadJson: String
    ) throws -> SignedSyncDeltaFfi
    func buildSyncDeltaRelayEvent(
        rootSeed: SecureSeedBuffer,
        deviceDerivationIndex: UInt32,
        targetHomeDid: String,
        signedDeltaJson: String
    ) throws -> String
    func signCredentialPresentation(
        rootSeed: SecureSeedBuffer,
        derivationIndex: UInt32,
        vcJson: String,
        challenge: String,
        audience: String
    ) throws -> String
    func buildSessionKillSwitchEvent(
        rootSeed: SecureSeedBuffer,
        derivationIndices: [UInt32]
    ) throws -> String
    func buildDeviceUnpairEvent(
        rootSeed: SecureSeedBuffer,
        deviceDid: String
    ) throws -> String
    func verifyDeviceUnpairSignature(deviceDid: String, createdAt: Int64, sigHex: String) throws -> Bool
    
    // MARK: - 2-of-3 Inner Circle Social Recovery (all GF(256) math in Rust FFI)
    func splitRootSeedShards(rootSeed: SecureSeedBuffer) throws -> [String]
    func reconstructRootSeedFromShards(shards: [String]) throws -> [UInt8]
    func encryptRecoveryShard(shareHex: String, guardianDid: String) throws -> String
}

/// Deterministic mock bridge implementing `DidRustBridgeProtocol`.
/// Simulates exact UniFFI `did_rust` output schemas for headless CLI testing and preview harness.
public final class DeterministicMockDidRustBridge: DidRustBridgeProtocol {
    public init() {}
    
    public func generateRootSeed() -> [UInt8] {
        return (0..<32).map { UInt8(($0 + 1) % 256) }
    }
    
    public func derivePersona(rootSeed: SecureSeedBuffer, index: UInt32) throws -> Persona {
        guard rootSeed.isValid else {
            throw EnclaveError.sessionLocked
        }
        
        let seedBytes = try rootSeed.copyBytes()
        let shortHex = seedBytes.prefix(4).map { String(format: "%02x", $0) }.joined()
        let didKey = "did:key:z6Mk\(shortHex)idx\(index)"
        
        let level: Int
        let label: String
        switch index {
        case 0:
            level = 0
            label = "Root Anchor (L0)"
        case 1:
            level = 1
            label = "Public Persona (L1)"
        default:
            level = 2
            label = "Contextual Persona (L\(index))"
        }
        
        return Persona(level: level, index: index, didKey: didKey, label: label)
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
        
        let proof = PresentationProof(
            type: "Ed25519Signature2020",
            created: "2026-11-20T14:33:53Z",
            verificationMethod: "\(persona.didKey)#\(persona.didKey)",
            proofPurpose: "authentication",
            challenge: challenge,
            proofValue: "zMockSig\(challenge.prefix(8))"
        )
        
        return VerifiablePresentation(
            context: ["https://www.w3.org/2018/credentials/v1"],
            type: ["VerifiablePresentation"],
            holder: persona.didKey,
            challenge: challenge,
            verifiableCredential: [],
            issuer: persona.didKey,
            proof: proof
        )
    }
    
    public func verifyPresentation(vp: VerifiablePresentation) throws -> Bool {
        return !vp.holder.isEmpty && !vp.challenge.isEmpty && !vp.proof.proofValue.isEmpty
    }
    
    public func inspectAirlockInvite(token: String) throws -> AirlockInvite {
        guard !token.isEmpty else {
            throw EnclaveError.invalidChallengeUri("Empty invite token")
        }
        
        return AirlockInvite(
            rawToken: token,
            sponsorDid: "did:key:z6MksponsorCanonicalMock",
            issuedAt: Date(),
            expiresAt: Date().addingTimeInterval(86400 * 7),
            scope: "sovereign:airlock:v1"
        )
    }
    
    public func decryptPairingPayload(payloadUri: String, pin: String) throws -> [UInt8] {
        guard !payloadUri.isEmpty else {
            throw EnclaveError.invalidChallengeUri("Empty pairing URI")
        }
        let cleanPin = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPin.isEmpty else {
            throw EnclaveError.pairingDecryptionFailed("Empty PIN")
        }
        if cleanPin == "WRONG1" || cleanPin == "000000" {
            throw EnclaveError.pairingDecryptionFailed("Verification code mismatch")
        }
        return (0..<32).map { UInt8(($0 + 7) % 256) }
    }
    
    public func encryptPairingPayload(seed: [UInt8], pin: String) throws -> String {
        guard seed.count == 32 else {
            throw EnclaveError.cryptoBridgeFailed("Invalid seed length")
        }
        return "iyouhome://pair?frame_id=e7b4c102-411a-428a-9311-66778899aabb&x25519=0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20&nonce=0102030405060708090a0b0c&ct=070809&ver=1"
    }

    public func beginMobilePairing(
        frameId: String,
        deviceDid: String,
        deviceName: String,
        verificationCode: String
    ) throws -> MobilePairingSessionFfi {
        let sessionId = UUID().uuidString
        let mockPub = "deadbeef01020304deadbeef01020304deadbeef01020304deadbeef01020304"
        let ackUri = "iyouhome://pair-ack?frame_id=\(frameId)&x25519=\(mockPub)&did=\(deviceDid)&name=\(deviceName)&code=\(verificationCode)"
        return MobilePairingSessionFfi(sessionId: sessionId, mobileX25519PubHex: mockPub, ackUri: ackUri)
    }

    public func buildPairingRelayEvent(
        frameId: String,
        mobileX25519PubHex: String,
        deviceDid: String,
        deviceName: String,
        verificationCode: String
    ) throws -> String {
        return "{\"id\":\"mock_event\",\"kind\":24133,\"tags\":[[\"d\",\"\(frameId)\"]],\"content\":\"{}\"}"
    }

    public func extractSealedEnvelopeFromRelayEvent(eventJson: String) throws -> SealedEnvelopeFfi {
        return SealedEnvelopeFfi(
            frameId: "mock_frame",
            deviceDid: "did:key:z6MkTest",
            ivB64: "dGVzdF9pdl8xMg==",
            ciphertextB64: "dGVzdF9jdF8zMg=="
        )
    }

    public func completeMobilePairing(
        sessionId: String,
        desktopX25519PubHex: String,
        desktopNonceHex: String,
        deviceDid: String,
        sealedPayload: String
    ) throws -> PairedVaultManifestFfi {
        return PairedVaultManifestFfi(
            rootSeed: Data(generateRootSeed()),
            personas: [],
            contactsJson: [],
            credentialsJson: []
        )
    }

    public func signDisclosureCard(
        rootSeed: SecureSeedBuffer,
        trustTier: String,
        disclosedIndices: [UInt32],
        recipientDid: String?
    ) throws -> String {
        guard rootSeed.isValid else { throw EnclaveError.sessionLocked }
        let issuerDid = "did:key:z6MkMockIssuer\(trustTier)"
        let aliases = disclosedIndices.map { "did:key:z6MkMockAlias\($0)" }
        let card = [
            "id": "urn:uuid:\(UUID().uuidString)",
            "issuer": issuerDid,
            "trustTier": trustTier,
            "disclosedAliases": aliases,
            "recipientDid": recipientDid ?? "",
            "proof": ["proofValue": String(repeating: "0", count: 64)]
        ] as [String: Any]
        let data = try JSONSerialization.data(withJSONObject: card)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    public func verifyDisclosureCard(cardJson: String) throws -> VerifiedDisclosureCardFfi {
        return VerifiedDisclosureCardFfi(
            issuerDid: "did:key:z6MkMockIssuer",
            trustTier: "Level0",
            disclosedAliases: ["did:key:z6MkMockAlias1", "did:key:z6MkMockAlias2"],
            recipientDid: "",
            issuedAtEpoch: Int64(Date().timeIntervalSince1970),
            isValid: true
        )
    }

    public func exportVaultBackup(
        rootSeed: SecureSeedBuffer,
        personasJson: String,
        contactsJson: String,
        passphrase: String
    ) throws -> String {
        guard rootSeed.isValid else { throw EnclaveError.sessionLocked }
        guard passphrase.count >= 6 else { throw EnclaveError.cryptoBridgeFailed("PIN/Passphrase must be at least 6 characters") }
        let seedBytes = try rootSeed.copyBytes()
        let b64 = Data(seedBytes).base64EncodedString()
        return "{\"format\":\"iyoubackup\",\"ver\":1,\"kdf\":\"mock\",\"salt_b64\":\"bW9jaw==\",\"nonce_b64\":\"bW9jaw==\",\"ct_b64\":\"\(b64)\"}"
    }

    public func importVaultBackup(
        backupPayload: String,
        passphrase: String
    ) throws -> PairedVaultManifestFfi {
        guard !passphrase.isEmpty else { throw EnclaveError.pairingDecryptionFailed("Passphrase required") }
        return PairedVaultManifestFfi(
            rootSeed: Data(generateRootSeed()),
            personas: [],
            contactsJson: [],
            credentialsJson: []
        )
    }

    public func wrapSeedWithPassphrase(seed: [UInt8], passphrase: String) throws -> String {
        guard seed.count == 32 else { throw EnclaveError.cryptoBridgeFailed("Invalid seed length") }
        guard passphrase.trimmingCharacters(in: .whitespacesAndNewlines).count >= 6 else {
            throw EnclaveError.cryptoBridgeFailed("PIN/Passphrase must be at least 6 characters")
        }
        let b64 = Data(seed).base64EncodedString()
        return "{\"ver\":2,\"kdf\":\"argon2id\",\"params\":{\"m_cost\":65536,\"t_cost\":3,\"p_cost\":1},\"salt_hex\":\"000102030405060708090a0b0c0d0e0f\",\"nonce_hex\":\"000102030405060708090a0b\",\"ciphertext_b64\":\"\(b64)\",\"tag_b64\":\"bW9ja190YWc=\"}"
    }

    public func unwrapSeedWithPassphrase(wrappedJson: String, passphrase: String) throws -> [UInt8] {
        guard !passphrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw EnclaveError.pairingDecryptionFailed("Wrong passphrase")
        }
        guard let data = wrappedJson.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw EnclaveError.pairingDecryptionFailed("Failed to unwrap seed")
        }
        let ctB64 = (json["ciphertext_b64"] as? String) ?? (json["ct_b64"] as? String)
        guard let ctB64,
              let seedData = Data(base64Encoded: ctB64),
              seedData.count == 32 else {
            throw EnclaveError.pairingDecryptionFailed("Failed to unwrap seed")
        }
        return [UInt8](seedData)
    }

    public func signSyncDelta(
        rootSeed: SecureSeedBuffer,
        deviceDerivationIndex: UInt32,
        payloadJson: String
    ) throws -> SignedSyncDeltaFfi {
        guard rootSeed.isValid else { throw EnclaveError.sessionLocked }
        let seedBytes = try rootSeed.copyBytes()
        let shortHex = seedBytes.prefix(4).map { String(format: "%02x", $0) }.joined()
        return SignedSyncDeltaFfi(
            deviceDid: "did:key:z6Mk\(shortHex)dev\(deviceDerivationIndex)",
            payloadJson: payloadJson,
            signatureB58: "mockSigB58\(shortHex)"
        )
    }

    public func buildSyncDeltaRelayEvent(
        rootSeed: SecureSeedBuffer,
        deviceDerivationIndex: UInt32,
        targetHomeDid: String,
        signedDeltaJson: String
    ) throws -> String {
        guard rootSeed.isValid else { throw EnclaveError.sessionLocked }
        let escaped = signedDeltaJson.replacingOccurrences(of: "\"", with: "\\\"")
        return """
        {"id":"mockSyncEventId","pubkey":"mockPubkey","created_at":1700000000,"kind":24133,"tags":[["t","iyou-sync-delta"],["p","\(targetHomeDid)"]],"content":"\(escaped)","sig":"mockSigHex"}
        """
    }

    public func signCredentialPresentation(
        rootSeed: SecureSeedBuffer,
        derivationIndex: UInt32,
        vcJson: String,
        challenge: String,
        audience: String
    ) throws -> String {
        guard rootSeed.isValid else { throw EnclaveError.sessionLocked }
        guard derivationIndex != 0 else { throw EnclaveError.airGapViolation("Derivation index 0 restricted") }
        let seedBytes = try rootSeed.copyBytes()
        let shortHex = seedBytes.prefix(4).map { String(format: "%02x", $0) }.joined()
        let didKey = "did:key:z6Mk\(shortHex)idx\(derivationIndex)"
        return """
        {"@context":["https://www.w3.org/2018/credentials/v1"],"type":["VerifiablePresentation"],"holder":"\(didKey)","verifiableCredential":[\(vcJson)],"challenge":"\(challenge)","audience":"\(audience)","proof":{"type":"Ed25519Signature2020","created":"2026-11-22T00:00:00Z","verificationMethod":"\(didKey)#\(didKey)","proofPurpose":"authentication","challenge":"\(challenge)","domain":"\(audience)","proofValue":"mockVpSig"}}
        """
    }

    public func buildSessionKillSwitchEvent(
        rootSeed: SecureSeedBuffer,
        derivationIndices: [UInt32]
    ) throws -> String {
        guard rootSeed.isValid else { throw EnclaveError.sessionLocked }
        guard !derivationIndices.contains(0) else { throw EnclaveError.airGapViolation("Index 0 restricted") }
        guard !derivationIndices.isEmpty else { throw EnclaveError.invalidChallengeUri("Indices empty") }
        return """
        {"id":"mockSessionRevokeId","pubkey":"mockPubkey","created_at":1700000000,"kind":24133,"tags":[["t","iyou-session-revoke"]],"content":"{\\"action\\":\\"revoke_sessions\\"}","sig":"mockSigHex"}
        """
    }

    public func buildDeviceUnpairEvent(
        rootSeed: SecureSeedBuffer,
        deviceDid: String
    ) throws -> String {
        guard rootSeed.isValid else { throw EnclaveError.sessionLocked }
        let now = Int64(Date().timeIntervalSince1970)
        let deviceSig = String(repeating: "a", count: 128) // deterministic mock Ed25519 sig hex
        return """
        {"id":"mockUnpairEventId","pubkey":"mockPubkey","created_at":\(now),"kind":24133,"tags":[["t","iyou-device-unpair"],["d","\(deviceDid)"],["device_sig","\(deviceSig)"]],"content":"{\\"action\\":\\"unpair_device\\",\\"device_did\\":\\"\(deviceDid)\\"}","sig":"mockSigHex"}
        """
    }
    
    public func verifyDeviceUnpairSignature(
        deviceDid: String,
        createdAt: Int64,
        sigHex: String
    ) throws -> Bool {
        return sigHex.count == 128
    }
    
    // MARK: - Mock 2-of-3 recovery (opaque wire doubles; real GF(256) math lives in Rust)
    
    public func splitRootSeedShards(rootSeed: SecureSeedBuffer) throws -> [String] {
        guard rootSeed.isValid else { throw EnclaveError.sessionLocked }
        let seed = try rootSeed.copyBytes()
        // Mock shares carry the seed verbatim after a 1-byte share index. No field math in Swift.
        return (1...3).map { index in
            ([UInt8(index)] + seed).map { String(format: "%02x", $0) }.joined()
        }
    }
    
    public func reconstructRootSeedFromShards(shards: [String]) throws -> [UInt8] {
        guard shards.count >= 2 else {
            throw EnclaveError.cryptoBridgeFailed("At least two shards are required")
        }
        guard let first = shards.first,
              let raw = [UInt8](hex: first),
              raw.count == 33 else {
            throw EnclaveError.cryptoBridgeFailed("Malformed recovery shard")
        }
        return Array(raw[1...])
    }
    
    public func encryptRecoveryShard(shareHex: String, guardianDid: String) throws -> String {
        let json = ["v": 1, "guardian_did": guardianDid, "ciphertext_b64": "bW9ja19zaGFyZA=="] as [String: Any]
        let data = try JSONSerialization.data(withJSONObject: json)
        return data.base64EncodedString()
    }
}

private extension Array where Element == UInt8 {
    init?(hex: String) {
        guard hex.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        self = bytes
    }
}
