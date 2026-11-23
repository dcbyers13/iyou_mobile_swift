import Foundation

/// One guardian's 2-of-3 Inner Circle recovery material.
///
/// - `shareUri` is the presentation QR (`iyourecover://shard?bundle=...`) the
///   guardian presents during a recovery ceremony. It carries the Shamir share.
/// - `encryptedBundle` is the same share sealed to the guardian's Ed25519
///   did:key public key (Rust AES-GCM) for confidential at-rest storage/sharing.
public struct RecoveryShardBundle: Sendable, Equatable, Codable {
    public let guardianDid: String
    public let guardianName: String
    public let shareUri: String
    public let encryptedBundle: String
    public let threshold: Int
    public let totalShares: Int
    
    public init(
        guardianDid: String,
        guardianName: String,
        shareUri: String,
        encryptedBundle: String,
        threshold: Int = 2,
        totalShares: Int = 3
    ) {
        self.guardianDid = guardianDid
        self.guardianName = guardianName
        self.shareUri = shareUri
        self.encryptedBundle = encryptedBundle
        self.threshold = threshold
        self.totalShares = totalShares
    }
    
    enum CodingKeys: String, CodingKey {
        case guardianDid = "guardian_did"
        case guardianName = "guardian_name"
        case shareUri = "share_uri"
        case encryptedBundle = "encrypted_bundle"
        case threshold
        case totalShares = "total_shares"
    }
}

/// Payload encoded inside an `iyourecover://shard?bundle=` presentation URI.
public struct RecoverySharePresentation: Sendable, Equatable, Codable {
    public let v: Int
    public let guardianDid: String
    public let share: String
    public let threshold: Int
    public let totalShares: Int
    
    public init(
        v: Int = 1,
        guardianDid: String,
        share: String,
        threshold: Int = 2,
        totalShares: Int = 3
    ) {
        self.v = v
        self.guardianDid = guardianDid
        self.share = share
        self.threshold = threshold
        self.totalShares = totalShares
    }
    
    enum CodingKeys: String, CodingKey {
        case v
        case guardianDid = "guardian_did"
        case share
        case threshold
        case totalShares = "total_shares"
    }
}

public extension RecoverySharePresentation {
    /// `iyourecover://shard?bundle=<base64url JSON>` presentation URI.
    var uri: String {
        let data = (try? JSONEncoder().encode(self)) ?? Data()
        let base64 = data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "iyourecover://shard?bundle=\(base64)"
    }
    
    /// Accept a scanned/pasted URI, a raw base64url bundle, or a raw JSON bundle.
    static func decode(from input: String) throws -> RecoverySharePresentation {
        var bundle = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: bundle), let scheme = url.scheme?.lowercased(), scheme == "iyourecover" {
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            guard let value = components?.queryItems?.first(where: { $0.name == "bundle" || $0.name == "data" })?.value else {
                throw EnclaveError.invalidChallengeUri("Missing 'bundle' in recovery shard URI")
            }
            bundle = value
        }
        
        let jsonString: String
        if bundle.hasPrefix("{") {
            jsonString = bundle
        } else {
            var base64 = bundle
                .replacingOccurrences(of: "-", with: "+")
                .replacingOccurrences(of: "_", with: "/")
            while base64.count % 4 != 0 { base64.append("=") }
            guard let data = Data(base64Encoded: base64),
                  let decoded = String(data: data, encoding: .utf8) else {
                throw EnclaveError.cryptoBridgeFailed("Malformed recovery shard bundle")
            }
            jsonString = decoded
        }
        guard let data = jsonString.data(using: .utf8) else {
            throw EnclaveError.cryptoBridgeFailed("Malformed recovery shard bundle")
        }
        return try JSONDecoder().decode(RecoverySharePresentation.self, from: data)
    }
}
