import Foundation

/// Delegated leaf provisioning bundle exported by iyou_home for dependents.
///
/// Security Invariant:
/// - Child/dependent devices hold ONLY their delegated leaf signing keys.
/// - The bundle NEVER contains the guardian's root seed or parent private keys.
public struct DependentProvisioningBundle: Codable, Sendable, Equatable {
    public let bundleVersion: String
    public let dependentId: String
    public let petname: String
    public let did: String
    public let ed25519PrivateKeyB58: String
    public let nostrPrivateKeyHex: String
    public let nostrPubkeyHex: String
    public let guardianDid: String
    public let custodyStage: Int
    public let allowedRelays: [String]
    public let exportedAt: Int64
    
    enum CodingKeys: String, CodingKey {
        case bundleVersion = "bundle_version"
        case dependentId = "dependent_id"
        case petname
        case did
        case ed25519PrivateKeyB58 = "ed25519_private_key_b58"
        case nostrPrivateKeyHex = "nostr_private_key_hex"
        case nostrPubkeyHex = "nostr_pubkey_hex"
        case guardianDid = "guardian_did"
        case custodyStage = "custody_stage"
        case allowedRelays = "allowed_relays"
        case exportedAt = "exported_at"
    }
    
    public init(
        bundleVersion: String = "1.0",
        dependentId: String,
        petname: String,
        did: String,
        ed25519PrivateKeyB58: String,
        nostrPrivateKeyHex: String,
        nostrPubkeyHex: String,
        guardianDid: String,
        custodyStage: Int = 1,
        allowedRelays: [String] = ["wss://relay.iyou.me"],
        exportedAt: Int64 = Int64(Date().timeIntervalSince1970)
    ) {
        self.bundleVersion = bundleVersion
        self.dependentId = dependentId
        self.petname = petname
        self.did = did
        self.ed25519PrivateKeyB58 = ed25519PrivateKeyB58
        self.nostrPrivateKeyHex = nostrPrivateKeyHex
        self.nostrPubkeyHex = nostrPubkeyHex
        self.guardianDid = guardianDid
        self.custodyStage = custodyStage
        self.allowedRelays = allowedRelays
        self.exportedAt = exportedAt
    }
}
