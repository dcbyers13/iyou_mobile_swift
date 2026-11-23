import Foundation

/// Model representing a portable W3C Verifiable Credential stored in the Pocket Enclave pocket.
public struct StoredCredential: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let credentialType: String
    public let title: String
    public let issuerDid: String
    public let subjectDid: String
    public let issuedAt: Date
    public let expiresAt: Date?
    public let rawVcJson: String
    
    public init(
        id: String,
        credentialType: String,
        title: String,
        issuerDid: String,
        subjectDid: String,
        issuedAt: Date,
        expiresAt: Date? = nil,
        rawVcJson: String
    ) {
        self.id = id
        self.credentialType = credentialType
        self.title = title
        self.issuerDid = issuerDid
        self.subjectDid = subjectDid
        self.issuedAt = issuedAt
        self.expiresAt = expiresAt
        self.rawVcJson = rawVcJson
    }
    
    public var isExpired: Bool {
        if let expiresAt {
            return Date() > expiresAt
        }
        return false
    }
    
    public var formattedValidity: String {
        if isExpired {
            return "Expired"
        }
        if let expiresAt {
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
            return "Valid until \(formatter.string(from: expiresAt))"
        }
        return "Permanent / No Expiry"
    }
    
    /// Parse from standard W3C Verifiable Credential JSON string.
    public static func parse(from rawJson: String) throws -> StoredCredential {
        guard let data = rawJson.data(using: .utf8),
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw EnclaveError.invalidChallengeUri("Malformed Verifiable Credential JSON")
        }
        
        let id = (json["id"] as? String) ?? "urn:uuid:\(UUID().uuidString)"
        
        // Extract type
        var credentialType = "generic.verifiable.credential"
        if let types = json["type"] as? [String] {
            if let specific = types.first(where: { $0 != "VerifiableCredential" }) {
                credentialType = specific
            } else if let first = types.first {
                credentialType = first
            }
        } else if let typeStr = json["type"] as? String {
            credentialType = typeStr
        }
        
        // Extract credentialSubject
        let subjectObj = json["credentialSubject"] as? [String: Any]
        let subjectDid = (subjectObj?["id"] as? String) ?? (json["subjectDid"] as? String) ?? ""
        
        // Extract title
        let title = (json["title"] as? String)
            ?? (json["name"] as? String)
            ?? (subjectObj?["title"] as? String)
            ?? (subjectObj?["name"] as? String)
            ?? credentialType
        
        // Extract issuer
        var issuerDid = ""
        if let issuerStr = json["issuer"] as? String {
            issuerDid = issuerStr
        } else if let issuerObj = json["issuer"] as? [String: Any], let issuerId = issuerObj["id"] as? String {
            issuerDid = issuerId
        }
        
        // Extract issuanceDate
        var issuedAt = Date()
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let fallbackIso = ISO8601DateFormatter()
        
        if let issuanceStr = json["issuanceDate"] as? String {
            issuedAt = isoFormatter.date(from: issuanceStr) ?? fallbackIso.date(from: issuanceStr) ?? Date()
        } else if let epoch = json["issuedAtEpoch"] as? Int64 {
            issuedAt = Date(timeIntervalSince1970: TimeInterval(epoch))
        }
        
        // Extract expirationDate
        var expiresAt: Date? = nil
        if let expirationStr = json["expirationDate"] as? String {
            expiresAt = isoFormatter.date(from: expirationStr) ?? fallbackIso.date(from: expirationStr)
        } else if let epoch = json["expiresAtEpoch"] as? Int64 {
            expiresAt = Date(timeIntervalSince1970: TimeInterval(epoch))
        }
        
        return StoredCredential(
            id: id,
            credentialType: credentialType,
            title: title,
            issuerDid: issuerDid,
            subjectDid: subjectDid,
            issuedAt: issuedAt,
            expiresAt: expiresAt,
            rawVcJson: rawJson
        )
    }
}
