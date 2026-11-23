import Foundation

/// Protocol for local portable Verifiable Credential storage.
public protocol CredentialStoreProtocol: Sendable {
    func listCredentials(includeExpired: Bool) async -> [StoredCredential]
    func addCredential(_ credential: StoredCredential, rootAnchorDid: String?) async throws
    func removeCredential(id: String) async throws
    func clearAll() async throws
    func importCredentialsJson(_ data: Data, rootAnchorDid: String?) async throws -> Int
    func exportCredentialsJson() async throws -> Data
}

private struct CredentialFileEnvelope: Codable {
    let credentials: [StoredCredential]
}

/// Thread-safe actor persisting portable W3C Verifiable Credentials to `credentials.json`
/// in Application Support with `isExcludedFromBackup = true`.
public actor CredentialStore: CredentialStoreProtocol {
    private var credentials: [StoredCredential] = []
    private let fileUrl: URL?
    
    public init(fileUrl: URL? = nil) {
        if let fileUrl {
            self.fileUrl = fileUrl
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            self.fileUrl = appSupport?.appendingPathComponent("iyou/credentials.json")
        }
        
        if let fileUrl = self.fileUrl, FileManager.default.fileExists(atPath: fileUrl.path) {
            if let data = try? Data(contentsOf: fileUrl) {
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                if let envelope = try? decoder.decode(CredentialFileEnvelope.self, from: data) {
                    self.credentials = envelope.credentials
                } else if let list = try? decoder.decode([StoredCredential].self, from: data) {
                    self.credentials = list
                }
            }
        }
    }
    
    /// Lists stored credentials. By default filters out expired credentials cleanly.
    public func listCredentials(includeExpired: Bool = false) -> [StoredCredential] {
        if includeExpired {
            return credentials
        }
        let now = Date()
        return credentials.filter { cred in
            if let exp = cred.expiresAt {
                return exp > now
            }
            return true
        }
    }
    
    /// Stores a new Verifiable Credential, strictly preventing Level 0 subject bindings.
    public func addCredential(_ credential: StoredCredential, rootAnchorDid: String? = nil) throws {
        // Enforce Level 0 Air Gap Invariant: Level 0 master anchor must NEVER be a credential subject
        if let rootAnchorDid, !rootAnchorDid.isEmpty {
            if credential.subjectDid.trimmingCharacters(in: .whitespacesAndNewlines) == rootAnchorDid.trimmingCharacters(in: .whitespacesAndNewlines) {
                throw EnclaveError.rootAnchorRestricted
            }
        }
        if credential.subjectDid.lowercased().contains("level0") {
            throw EnclaveError.rootAnchorRestricted
        }
        
        if let idx = credentials.firstIndex(where: { $0.id == credential.id }) {
            credentials[idx] = credential
        } else {
            credentials.append(credential)
        }
        try persist()
    }
    
    /// Deletes a stored credential by ID.
    public func removeCredential(id: String) throws {
        credentials.removeAll { $0.id == id }
        try persist()
    }
    
    /// Clears all credentials from storage.
    public func clearAll() throws {
        credentials.removeAll()
        try persist()
    }
    
    /// Imports credentials from serialized JSON data, rejecting any Level 0 bindings.
    public func importCredentialsJson(_ data: Data, rootAnchorDid: String? = nil) throws -> Int {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var items: [StoredCredential] = []
        if let env = try? decoder.decode(CredentialFileEnvelope.self, from: data) {
            items = env.credentials
        } else if let list = try? decoder.decode([StoredCredential].self, from: data) {
            items = list
        } else if let single = try? decoder.decode(StoredCredential.self, from: data) {
            items = [single]
        }
        
        var importedCount = 0
        for item in items {
            do {
                try addCredential(item, rootAnchorDid: rootAnchorDid)
                importedCount += 1
            } catch {
                // Skip rejected Level 0 or invalid credentials
                continue
            }
        }
        return importedCount
    }
    
    /// Exports all credentials to pretty-printed JSON data.
    public func exportCredentialsJson() throws -> Data {
        let envelope = CredentialFileEnvelope(credentials: credentials)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(envelope)
    }
    
    private func persist() throws {
        guard let fileUrl else { return }
        let parentDir = fileUrl.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: parentDir.path) {
            try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }
        
        let envelope = CredentialFileEnvelope(credentials: credentials)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(envelope)
        
        try data.write(to: fileUrl, options: .atomic)
        
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        var mutableUrl = fileUrl
        try? mutableUrl.setResourceValues(resourceValues)
    }
}
