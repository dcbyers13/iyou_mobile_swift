import Foundation

/// Local Sovereign Contact Enclave model (parity with `contacts.json`).
public struct TrustedContact: Identifiable, Sendable, Equatable, Codable {
    public let id: UUID
    public let did: String
    public let petname: String
    public let tier: String
    public let publicKeyHex: String
    public let addedAt: Date
    public let isVerified: Bool
    
    public init(
        id: UUID = UUID(),
        did: String,
        petname: String,
        tier: String = "peer",
        publicKeyHex: String,
        addedAt: Date = Date(),
        isVerified: Bool = true
    ) {
        self.id = id
        self.did = did
        self.petname = petname
        self.tier = tier
        self.publicKeyHex = publicKeyHex
        self.addedAt = addedAt
        self.isVerified = isVerified
    }
}
