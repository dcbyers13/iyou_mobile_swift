import Foundation

/// Protocol for the asynchronous home sync outbox.
public protocol HomeSyncOutboxStoreProtocol: Sendable {
    func listPendingItems() async -> [PendingSyncItem]
    func enqueueItem(_ item: PendingSyncItem) async throws
    func enqueuePersonaUpdate(_ persona: Persona) async throws
    func markItemDelivered(id: String) async throws
    func clearOutbox() async throws
}

extension HomeSyncOutboxStoreProtocol {
    public func enqueuePersonaUpdate(_ persona: Persona) async throws {
        guard !persona.isRootAnchor && persona.index > 0 else {
            throw EnclaveError.rootAnchorRestricted
        }
        let item = try PendingSyncItem.personaUpdate(
            derivationIndex: persona.index,
            level: persona.level,
            did: persona.didKey,
            label: persona.label,
            handle: persona.handle,
            nip05: persona.nip05
        )
        try await enqueueItem(item)
    }
}

/// Thread-safe actor persisting queued outbox items to JSON in Application Support.
public actor HomeSyncOutboxStore: HomeSyncOutboxStoreProtocol {
    private var items: [PendingSyncItem] = []
    private let fileUrl: URL?

    public init(fileUrl: URL? = nil) {
        if let fileUrl {
            self.fileUrl = fileUrl
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            self.fileUrl = appSupport?.appendingPathComponent("iyou/sync_outbox.json")
        }
        if let fileUrl = self.fileUrl, FileManager.default.fileExists(atPath: fileUrl.path) {
            if let data = try? Data(contentsOf: fileUrl),
               let loaded = try? JSONDecoder().decode([PendingSyncItem].self, from: data) {
                self.items = loaded
            }
        }
    }

    public func listPendingItems() -> [PendingSyncItem] {
        items
    }

    public func enqueueItem(_ item: PendingSyncItem) throws {
        items.append(item)
        try persist()
    }

    public func markItemDelivered(id: String) throws {
        items.removeAll { $0.id == id }
        try persist()
    }

    public func clearOutbox() throws {
        items.removeAll()
        try persist()
    }

    private func persist() throws {
        guard let fileUrl else { return }
        let parentDir = fileUrl.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: parentDir.path) {
            try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(items)
        try data.write(to: fileUrl, options: .atomic)
    }
}
