import Foundation

/// Peer trust tiers matching `iyou_home`'s `TrustLevel` enum verbatim.
public enum PeerTrustLevel: String, Sendable, Equatable, Codable, CaseIterable {
    case level0 = "Level0"
    case level0_5 = "Level0_5"
    case level1 = "Level1"
    
    public var badge: String {
        switch self {
        case .level0: return "Inner Circle · 0"
        case .level0_5: return "Trusted Alliance · 0.5"
        case .level1: return "Peer · 1"
        }
    }
}

/// Sovereign peer contact record with 1:1 schema parity to `iyou_home`'s `contacts.json`.
public struct PeerContact: Identifiable, Sendable, Equatable, Codable {
    public var id: String { peerId }
    public let peerId: String
    public var displayName: String
    public var trustLevel: PeerTrustLevel
    public var disclosedAliases: [String]
    public var attestationReceipt: String?
    public var badge: String?
    public var isMutual: Bool
    public var nostrPubkeyHex: String?
    public var revokedAt: Int64?
    public var createdAt: Int64
    public var updatedAt: Int64
    public var handle: String?
    public var nip05: String?
    
    public var isRevoked: Bool {
        revokedAt != nil
    }
    
    enum CodingKeys: String, CodingKey {
        case peerId = "peer_id"
        case displayName = "display_name"
        case trustLevel = "trust_level"
        case disclosedAliases = "disclosed_aliases"
        case attestationReceipt = "attestation_receipt"
        case badge
        case isMutual = "is_mutual"
        case nostrPubkeyHex = "nostr_pubkey_hex"
        case revokedAt = "revoked_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case handle
        case nip05
    }
    
    public init(
        peerId: String,
        displayName: String,
        trustLevel: PeerTrustLevel = .level1,
        disclosedAliases: [String] = [],
        attestationReceipt: String? = nil,
        badge: String? = nil,
        isMutual: Bool = false,
        nostrPubkeyHex: String? = nil,
        revokedAt: Int64? = nil,
        createdAt: Int64 = Int64(Date().timeIntervalSince1970),
        updatedAt: Int64 = Int64(Date().timeIntervalSince1970),
        handle: String? = nil,
        nip05: String? = nil
    ) {
        self.peerId = peerId
        self.displayName = displayName
        self.trustLevel = trustLevel
        self.disclosedAliases = disclosedAliases
        self.attestationReceipt = attestationReceipt
        self.badge = badge
        self.isMutual = isMutual
        self.nostrPubkeyHex = nostrPubkeyHex
        self.revokedAt = revokedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.handle = handle
        self.nip05 = nip05
    }
}

/// Root JSON envelope matching `{"contacts": [...]}` in `iyou_home`.
public struct ContactFileEnvelope: Sendable, Equatable, Codable {
    public var contacts: [PeerContact]
    
    public init(contacts: [PeerContact] = []) {
        self.contacts = contacts
    }
}
