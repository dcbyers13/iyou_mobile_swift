import Foundation

/// Protocol for the local Sovereign Contact Enclave.
public protocol ContactStoreProtocol: Sendable {
    func listContacts() async -> [PeerContact]
    func addContact(_ contact: PeerContact) async throws
    func removeContact(peerId: String) async throws
    func revokeContact(peerId: String) async throws
    func mutualContacts() async -> [PeerContact]
    func contact(for peerId: String) async -> PeerContact?
    func importContactsJson(_ data: Data) async throws -> Int
    func exportContactsJson() async throws -> Data
    func clearAll() async throws
}

/// Thread-safe actor persisting peer records matching `contacts.json` format.
public actor ContactStore: ContactStoreProtocol {
    private var contacts: [PeerContact] = []
    private let fileUrl: URL?
    
    public init(fileUrl: URL? = nil) {
        self.fileUrl = fileUrl
        if let fileUrl, FileManager.default.fileExists(atPath: fileUrl.path) {
            if let data = try? Data(contentsOf: fileUrl),
               let envelope = try? JSONDecoder().decode(ContactFileEnvelope.self, from: data) {
                self.contacts = envelope.contacts
            }
        }
    }
    
    public func listContacts() -> [PeerContact] {
        contacts
    }
    
    public func mutualContacts() -> [PeerContact] {
        contacts.filter { $0.isMutual }
    }
    
    public func contact(for peerId: String) -> PeerContact? {
        let norm = peerId.trimmingCharacters(in: .whitespacesAndNewlines)
        return contacts.first { $0.peerId == norm }
    }
    
    public func addContact(_ contact: PeerContact) throws {
        let norm = contact.peerId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !norm.isEmpty else {
            throw EnclaveError.invalidChallengeUri("Peer ID must not be empty")
        }
        
        if let index = contacts.firstIndex(where: { $0.peerId == norm }) {
            contacts[index] = contact
        } else {
            contacts.append(contact)
        }
        try persist()
    }
    
    public func removeContact(peerId: String) throws {
        let norm = peerId.trimmingCharacters(in: .whitespacesAndNewlines)
        contacts.removeAll { $0.peerId == norm }
        try persist()
    }
    
    public func revokeContact(peerId: String) throws {
        let norm = peerId.trimmingCharacters(in: .whitespacesAndNewlines)
        if let idx = contacts.firstIndex(where: { $0.peerId == norm }) {
            contacts[idx].revokedAt = Int64(Date().timeIntervalSince1970)
            contacts[idx].updatedAt = Int64(Date().timeIntervalSince1970)
            try persist()
        }
    }
    
    public func importContactsJson(_ data: Data) throws -> Int {
        let envelope = try JSONDecoder().decode(ContactFileEnvelope.self, from: data)
        var addedCount = 0
        for incoming in envelope.contacts {
            let norm = incoming.peerId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !norm.isEmpty else { continue }
            if let index = contacts.firstIndex(where: { $0.peerId == norm }) {
                contacts[index] = incoming
            } else {
                contacts.append(incoming)
                addedCount += 1
            }
        }
        try persist()
        return addedCount
    }
    
    public func exportContactsJson() throws -> Data {
        let envelope = ContactFileEnvelope(contacts: contacts)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(envelope)
    }
    
    public func clearAll() throws {
        contacts.removeAll()
        try persist()
    }
    
    private func persist() throws {
        guard let fileUrl else { return }
        let envelope = ContactFileEnvelope(contacts: contacts)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(envelope)
        
        let parentDir = fileUrl.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: parentDir.path) {
            try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }
        try data.write(to: fileUrl, options: .atomic)
    }
}
