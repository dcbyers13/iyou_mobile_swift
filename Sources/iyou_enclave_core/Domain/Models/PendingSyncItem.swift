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
}
