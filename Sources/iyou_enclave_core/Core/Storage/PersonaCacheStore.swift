import Foundation

/// Canonical schema for `persona_cache.json` per OMNI-ENCLAVE-SPEC-V1 §4.2.
public struct CachedPersonasPayload: Codable, Sendable {
    public let cachedPersonas: [PersonaCacheItem]
    
    enum CodingKeys: String, CodingKey {
        case cachedPersonas = "cached_personas"
    }
    
    public init(cachedPersonas: [PersonaCacheItem]) {
        self.cachedPersonas = cachedPersonas
    }
}

public struct PersonaCacheItem: Codable, Sendable, Equatable {
    public let profileId: String
    public let name: String
    public let level: Int
    public let derivationIndex: UInt32
    public let didKey: String
    public let nostrPubkeyHex: String?
    public let isDependentLeaf: Bool
    public let active: Bool
    public let handle: String?
    public let nip05: String?
    
    enum CodingKeys: String, CodingKey {
        case profileId = "profile_id"
        case name
        case level
        case derivationIndex = "derivation_index"
        case didKey = "did_key"
        case nostrPubkeyHex = "nostr_pubkey_hex"
        case isDependentLeaf = "is_dependent_leaf"
        case active
        case handle
        case nip05
    }
    
    public init(
        profileId: String,
        name: String,
        level: Int,
        derivationIndex: UInt32,
        didKey: String,
        nostrPubkeyHex: String? = nil,
        isDependentLeaf: Bool = false,
        active: Bool = false,
        handle: String? = nil,
        nip05: String? = nil
    ) {
        self.profileId = profileId
        self.name = name
        self.level = level
        self.derivationIndex = derivationIndex
        self.didKey = didKey
        self.nostrPubkeyHex = nostrPubkeyHex
        self.isDependentLeaf = isDependentLeaf
        self.active = active
        self.handle = handle
        self.nip05 = nip05
    }
}

/// Protocol for caching public persona metadata locally.
///
/// Security Invariant: Stores only public Persona descriptors (id, level, index, didKey, label, isDependentLeaf).
/// NEVER persists private key material or seed buffers.
public protocol PersonaCacheStoreProtocol: Sendable {
    func loadCachedPersonas() async throws -> [Persona]
    func saveCachedPersonas(_ personas: [Persona]) async throws
    func updatePersonaLabel(didKey: String, newLabel: String) async throws
    func updatePersonaProfile(didKey: String, newLabel: String, handle: String?, nip05: String?) async throws
    func upsertManifestPersonas(_ incoming: [Persona], replaceAll: Bool) async throws -> [Persona]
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
        
        // 1. Attempt canonical OMNI-ENCLAVE-SPEC-V1 §4.2 wrapper {"cached_personas": [...]}
        if let payload = try? JSONDecoder().decode(CachedPersonasPayload.self, from: data) {
            return payload.cachedPersonas.map { item in
                Persona(
                    level: item.level,
                    index: item.derivationIndex,
                    didKey: item.didKey,
                    label: item.name,
                    nostrPubkeyHex: item.nostrPubkeyHex,
                    isDependentLeaf: item.isDependentLeaf,
                    active: item.active,
                    handle: item.handle,
                    nip05: item.nip05
                )
            }
        }
        
        // 2. Fallback to flat [PersonaCacheItem] array
        if let items = try? JSONDecoder().decode([PersonaCacheItem].self, from: data) {
            return items.map { item in
                Persona(
                    level: item.level,
                    index: item.derivationIndex,
                    didKey: item.didKey,
                    label: item.name,
                    nostrPubkeyHex: item.nostrPubkeyHex,
                    isDependentLeaf: item.isDependentLeaf,
                    active: item.active,
                    handle: item.handle,
                    nip05: item.nip05
                )
            }
        }
        
        // 3. Fallback to legacy [Persona] array
        return try JSONDecoder().decode([Persona].self, from: data)
    }
    
    public func saveCachedPersonas(_ personas: [Persona]) throws {
        guard let fileUrl else { return }
        let parentDir = fileUrl.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: parentDir.path) {
            try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }
        
        let items: [PersonaCacheItem] = personas.map { p in
            PersonaCacheItem(
                profileId: p.isPublicPersona ? "default-persona" : "persona-\(p.index)",
                name: p.label,
                level: p.level,
                derivationIndex: p.index,
                didKey: p.didKey,
                nostrPubkeyHex: p.nostrPubkeyHex,
                isDependentLeaf: p.isDependentLeaf,
                active: p.active,
                handle: p.handle,
                nip05: p.nip05
            )
        }
        let payload = CachedPersonasPayload(cachedPersonas: items)
        
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(payload)
        try data.write(to: fileUrl, options: .atomic)
    }
    
    public func updatePersonaLabel(didKey: String, newLabel: String) throws {
        guard let fileUrl, FileManager.default.fileExists(atPath: fileUrl.path) else { return }
        var personas = try loadCachedPersonas()
        guard let idx = personas.firstIndex(where: { $0.didKey == didKey }) else { return }
        guard !personas[idx].isRootAnchor else {
            throw EnclaveError.rootAnchorRestricted
        }
        let existing = personas[idx]
        let updated = Persona(
            level: existing.level,
            index: existing.index,
            didKey: existing.didKey,
            label: newLabel.trimmingCharacters(in: .whitespacesAndNewlines),
            nostrPubkeyHex: existing.nostrPubkeyHex,
            isDependentLeaf: existing.isDependentLeaf,
            active: existing.active,
            handle: existing.handle,
            nip05: existing.nip05
        )
        personas[idx] = updated
        try saveCachedPersonas(personas)
    }
    
    public func updatePersonaProfile(
        didKey: String,
        newLabel: String,
        handle: String?,
        nip05: String?
    ) throws {
        guard let fileUrl, FileManager.default.fileExists(atPath: fileUrl.path) else { return }
        var personas = try loadCachedPersonas()
        guard let idx = personas.firstIndex(where: { $0.didKey == didKey }) else { return }
        guard !personas[idx].isRootAnchor else {
            throw EnclaveError.rootAnchorRestricted
        }
        let existing = personas[idx]
        let cleanLabel = newLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let updated = Persona(
            level: existing.level,
            index: existing.index,
            didKey: existing.didKey,
            label: cleanLabel.isEmpty ? existing.label : cleanLabel,
            nostrPubkeyHex: existing.nostrPubkeyHex,
            isDependentLeaf: existing.isDependentLeaf,
            active: existing.active,
            handle: handle,
            nip05: nip05
        )
        personas[idx] = updated
        try saveCachedPersonas(personas)
    }
    
    /// Hydrates or updates persona records in place from a `PairingManifestV2` or sync acknowledgment.
    /// Strictly excludes Level 0 (`derivationIndex == 0` / `level == 0`).
    public func upsertManifestPersonas(_ incoming: [Persona], replaceAll: Bool = false) throws -> [Persona] {
        let filteredIncoming = incoming.filter { !$0.isRootAnchor && $0.index > 0 }
        var merged: [Persona] = replaceAll ? [] : ((try? loadCachedPersonas()) ?? []).filter { !$0.isRootAnchor && $0.index > 0 }
        
        for item in filteredIncoming {
            if let existingIdx = merged.firstIndex(where: { $0.didKey == item.didKey || $0.index == item.index }) {
                let existing = merged[existingIdx]
                merged[existingIdx] = Persona(
                    level: item.level,
                    index: item.index,
                    didKey: item.didKey,
                    label: item.label.isEmpty ? existing.label : item.label,
                    nostrPubkeyHex: item.nostrPubkeyHex ?? existing.nostrPubkeyHex,
                    isDependentLeaf: item.isDependentLeaf,
                    active: item.active,
                    handle: item.handle,
                    nip05: item.nip05
                )
            } else {
                merged.append(item)
            }
        }
        
        merged.sort { $0.index < $1.index }
        try saveCachedPersonas(merged)
        return merged
    }

    public func clearCachedPersonas() throws {
        guard let fileUrl, FileManager.default.fileExists(atPath: fileUrl.path) else { return }
        try FileManager.default.removeItem(at: fileUrl)
    }
}
