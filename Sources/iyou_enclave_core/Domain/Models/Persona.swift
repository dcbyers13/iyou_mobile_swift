import Foundation

/// Project Zero (`iyou_zero`) persona model.
///
/// Hierarchy:
/// - Level 0 (Index 0 — Root Anchor): Air-gapped master anchor. Never used for routine challenge signing.
/// - Level 1 (Index 1 — Public Persona): Default active signer for `iyouauth://sign` OOB challenges, `iyou_poly`, and `iyou_name`.
/// - Level 2+ (Index 2..N — Contextual Personas): Derived pseudonymous personas for `iyou_wun`, `iyou_chat`, etc.
public struct Persona: Identifiable, Sendable, Equatable, Codable, Hashable {
    public var id: String { didKey }
    public let level: Int
    public let index: UInt32
    public let didKey: String
    public let label: String
    public let nostrPubkeyHex: String?
    public let isDependentLeaf: Bool
    public let active: Bool
    public let handle: String?
    public let nip05: String?
    
    public var isRootAnchor: Bool {
        level == 0 || index == 0
    }
    
    public var isPublicPersona: Bool {
        level == 1 && index == 1
    }
    
    /// Canonical RFC-007 §2 persona level label (`L0 Anchor`, `L1 Primary`, `L2 Alias`, `L3 Accredited Role`, `L4 Commerce`).
    public var rfc007LevelLabel: String {
        if isRootAnchor {
            return "L0 Anchor"
        }
        switch level {
        case 1:
            return "L1 Primary"
        case 2:
            return "L2 Alias"
        case 3:
            return "L3 Accredited Role"
        case 4:
            return "L4 Commerce"
        default:
            return "L\(level)"
        }
    }
    
    /// Validates and normalizes a genuine Secp256k1 x-only public key against RFC-007 `^[0-9a-f]{64}$`.
    /// Returns a lowercased 64-hex string when valid, or `nil` otherwise.
    /// NEVER derives a Nostr key from Ed25519 `did:key:z6Mk...` bytes.
    public static func normalizedNostrPubkeyHex(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard normalized.count == 64,
              normalized.unicodeScalars.allSatisfy({
                  ($0.value >= 0x30 && $0.value <= 0x39) || // '0'...'9'
                  ($0.value >= 0x61 && $0.value <= 0x66)    // 'a'...'f'
              }) else {
            return nil
        }
        return normalized
    }
    
    /// Canonical RFC-006 handle regex: 3 to 30 ASCII letters, digits, underscores, or hyphens.
    public static let handlePattern = "^[a-zA-Z0-9_-]{3,30}$"
    
    /// Normalizes and validates an RFC-006 persona handle.
    /// Leading `@` is stripped and `nip05` is derived as `<handle>@iyou.me`.
    /// Returns `(nil, nil)` for nil or empty/whitespace-only input.
    public static func normalizeHandle(_ raw: String?) throws -> (handle: String?, nip05: String?) {
        guard let raw else { return (nil, nil) }
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("@") {
            trimmed = String(trimmed.dropFirst())
        }
        if trimmed.isEmpty {
            return (nil, nil)
        }
        guard trimmed.range(of: handlePattern, options: .regularExpression) != nil else {
            throw EnclaveError.invalidHandle("Handle must be 3–30 characters using letters, numbers, underscores, or hyphens.")
        }
        return (trimmed, "\(trimmed)@iyou.me")
    }
    
    /// Lenient normalization for inbound manifest/sync handles (strips leading `@`, derives `nip05` if omitted).
    public static func sanitizeInboundHandle(_ rawHandle: String?, nip05 rawNip05: String?) -> (handle: String?, nip05: String?) {
        guard var trimmed = rawHandle?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            let cleanNip05 = rawNip05?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (nil, (cleanNip05?.isEmpty == false) ? cleanNip05 : nil)
        }
        if trimmed.hasPrefix("@") {
            trimmed = String(trimmed.dropFirst())
        }
        guard !trimmed.isEmpty else {
            let cleanNip05 = rawNip05?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (nil, (cleanNip05?.isEmpty == false) ? cleanNip05 : nil)
        }
        let cleanNip05 = rawNip05?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedNip05 = (cleanNip05?.isEmpty == false) ? cleanNip05! : "\(trimmed)@iyou.me"
        return (trimmed, resolvedNip05)
    }
    
    enum CodingKeys: String, CodingKey {
        case level
        case index
        case didKey
        case label
        case nostrPubkeyHex
        case isDependentLeaf
        case active
        case handle
        case nip05
    }
    
    public init(
        level: Int,
        index: UInt32,
        didKey: String,
        label: String,
        nostrPubkeyHex: String? = nil,
        isDependentLeaf: Bool = false,
        active: Bool = false,
        handle: String? = nil,
        nip05: String? = nil
    ) {
        self.level = level
        self.index = index
        self.didKey = didKey
        self.label = label
        self.nostrPubkeyHex = nostrPubkeyHex
        self.isDependentLeaf = isDependentLeaf
        self.active = active
        self.handle = handle
        self.nip05 = nip05
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        level = try container.decode(Int.self, forKey: .level)
        index = try container.decode(UInt32.self, forKey: .index)
        didKey = try container.decode(String.self, forKey: .didKey)
        label = try container.decode(String.self, forKey: .label)
        nostrPubkeyHex = try container.decodeIfPresent(String.self, forKey: .nostrPubkeyHex)
        isDependentLeaf = try container.decodeIfPresent(Bool.self, forKey: .isDependentLeaf) ?? false
        active = try container.decodeIfPresent(Bool.self, forKey: .active) ?? false
        handle = try container.decodeIfPresent(String.self, forKey: .handle)
        nip05 = try container.decodeIfPresent(String.self, forKey: .nip05)
    }
}
