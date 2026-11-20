import Foundation

/// RFC-002 Airlock invitation token model.
///
/// Universal Link format:
/// `https://iyou.me/airlock/?invite=<base64url_token>`
public struct AirlockInvite: Identifiable, Sendable, Equatable, Codable {
    public var id: String { rawToken }
    public let rawToken: String
    public let sponsorDid: String
    public let issuedAt: Date
    public let expiresAt: Date
    public let scope: String
    
    public init(
        rawToken: String,
        sponsorDid: String,
        issuedAt: Date,
        expiresAt: Date,
        scope: String = "sovereign:airlock:v1"
    ) {
        self.rawToken = rawToken
        self.sponsorDid = sponsorDid
        self.issuedAt = issuedAt
        self.expiresAt = expiresAt
        self.scope = scope
    }
    
    public func isValid(at referenceDate: Date = Date()) -> Bool {
        referenceDate <= expiresAt
    }
}
