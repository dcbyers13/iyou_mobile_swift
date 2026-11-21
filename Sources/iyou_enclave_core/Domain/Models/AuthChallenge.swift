import Foundation

/// Out-of-band challenge payload parsed from `iyouauth://sign` URI.
///
/// Wire specification:
/// `iyouauth://sign?ch=<challenge_uuid>&url=<idp_origin>&next=<base64(next_url)>`
/// - 300s default TTL
/// - Single-use consumption
public struct AuthChallenge: Identifiable, Sendable, Equatable, Codable {
    public var id: UUID { challengeId }
    public let challengeId: UUID
    public let idpOrigin: URL
    public let nextUrl: URL?
    public let createdAt: Date
    public let ttlSeconds: TimeInterval
    
    public init(
        challengeId: UUID,
        idpOrigin: URL,
        nextUrl: URL? = nil,
        createdAt: Date = Date(),
        ttlSeconds: TimeInterval = 300.0
    ) {
        self.challengeId = challengeId
        self.idpOrigin = idpOrigin
        self.nextUrl = nextUrl
        self.createdAt = createdAt
        self.ttlSeconds = ttlSeconds
    }
    
    public func isExpired(at referenceDate: Date = Date()) -> Bool {
        referenceDate.timeIntervalSince(createdAt) > ttlSeconds
    }
    
    public func remainingTtl(at referenceDate: Date = Date()) -> TimeInterval {
        max(0, ttlSeconds - referenceDate.timeIntervalSince(createdAt))
    }
}
