import Foundation

/// Protocol for caching public persona metadata locally.
///
/// Security Invariant: Stores only public Persona descriptors (id, level, index, didKey, label).
/// NEVER persists private key material or seed buffers.
public protocol PersonaCacheStoreProtocol: Sendable {
    func loadCachedPersonas() async throws -> [Persona]
    func saveCachedPersonas(_ personas: [Persona]) async throws
    func updatePersonaLabel(didKey: String, newLabel: String) async throws
    func clearCachedPersonas() async throws
}

/// Thread-safe actor persisting public Persona descriptors to JSON in Application Support.
public actor PersonaCacheStore: PersonaCacheStoreProtocol {
    private let fileUrl: URL?
    
    public init(fileUrl: URL? = nil) {
        if let fileUrl {
            self.fileUrl = fileUrl
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            self.fileUrl = appSupport?.appendingPathComponent("iyou/persona_cache.json")
        }
    }
    
    public func loadCachedPersonas() throws -> [Persona] {
        guard let fileUrl, FileManager.default.fileExists(atPath: fileUrl.path) else {
            return []
        }
        let data = try Data(contentsOf: fileUrl)
        return try JSONDecoder().decode([Persona].self, from: data)
    }
    
    public func saveCachedPersonas(_ personas: [Persona]) throws {
        guard let fileUrl else { return }
        let parentDir = fileUrl.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: parentDir.path) {
            try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(personas)
        try data.write(to: fileUrl, options: .atomic)
    }
    
    public func updatePersonaLabel(didKey: String, newLabel: String) throws {
        guard let fileUrl, FileManager.default.fileExists(atPath: fileUrl.path) else { return }
        var personas = try loadCachedPersonas()
        guard let idx = personas.firstIndex(where: { $0.didKey == didKey }) else { return }
        guard !personas[idx].isRootAnchor else {
            throw EnclaveError.rootAnchorRestricted
        }
        let updated = Persona(
            level: personas[idx].level,
            index: personas[idx].index,
            didKey: personas[idx].didKey,
            label: newLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        personas[idx] = updated
        try saveCachedPersonas(personas)
    }

    public func clearCachedPersonas() throws {
        guard let fileUrl, FileManager.default.fileExists(atPath: fileUrl.path) else { return }
        try FileManager.default.removeItem(at: fileUrl)
    }
}
