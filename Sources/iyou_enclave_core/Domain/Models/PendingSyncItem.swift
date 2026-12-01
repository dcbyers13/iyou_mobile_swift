import Foundation

/// Type of item awaiting synchronization with iyou_home desktop.
public enum SyncItemKind: String, Codable, Sendable {
    case contactUpsert = "contact_upsert"
    case contactDelete = "contact_delete"
    case personaUpdate = "persona_update"
    case sessionRevoke = "session_revoke"
    case genericAction = "generic_action"
}

/// Lightweight platform-agnostic queued sync item model.
public struct PendingSyncItem: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let kind: SyncItemKind
    public let payloadJson: String
    public let createdAtEpoch: Int64
    public var retryCount: Int
    
    public init(
        id: String = UUID().uuidString,
        kind: SyncItemKind,
        payloadJson: String,
        createdAtEpoch: Int64 = Int64(Date().timeIntervalSince1970),
        retryCount: Int = 0
    ) {
        self.id = id
        self.kind = kind
        self.payloadJson = payloadJson
        self.createdAtEpoch = createdAtEpoch
        self.retryCount = retryCount
    }
    
    /// Builds a canonical `persona_update` outbox item carrying `@handle` and `nip05`
    /// for `iyou_home`'s `import_mobile_delta` ingestion and `profile_sync` broadcast.
    /// Strictly rejects Level 0 (`derivationIndex == 0` or `level == 0`).
    public static func personaUpdate(
        derivationIndex: UInt32,
        level: Int,
        did: String,
        label: String,
        handle: String? = nil,
        nip05: String? = nil
    ) throws -> PendingSyncItem {
        guard derivationIndex > 0 && level > 0 else {
            throw EnclaveError.rootAnchorRestricted
        }
        let (cleanHandle, derivedNip05) = try Persona.normalizeHandle(handle)
        let resolvedNip05: String? = {
            if let nip05, !nip05.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return nip05.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return derivedNip05
        }()
        var dict: [String: Any] = [
            "derivation_index": derivationIndex,
            "level": level,
            "did": did,
            "label": label,
            "name": label,
            "display_name": label
        ]
        if let cleanHandle {
            dict["handle"] = cleanHandle
        }
        if let resolvedNip05 {
            dict["nip05"] = resolvedNip05
        }
        let data = try JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys])
        let payloadJson = String(data: data, encoding: .utf8) ?? "{}"
        return PendingSyncItem(kind: .personaUpdate, payloadJson: payloadJson)
    }
}
