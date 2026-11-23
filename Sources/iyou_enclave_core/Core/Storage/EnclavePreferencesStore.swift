import Foundation

public protocol EnclavePreferencesStoreProtocol: Sendable {
    func loadSimpleMode() async -> Bool
    func saveSimpleMode(_ enabled: Bool) async throws
    func loadRelayEndpoints() async -> [URL]
    func saveRelayEndpoints(_ endpoints: [URL]) async throws
    func loadBackedUp() async -> Bool
    func saveBackedUp(_ backedUp: Bool) async throws
    func loadDependentLeafInfo() async -> (isDependent: Bool, guardianDid: String?)
    func saveDependentLeafInfo(isDependent: Bool, guardianDid: String?) async throws
    func loadCompletedGraceWindowSetup() async -> Bool
    func saveCompletedGraceWindowSetup(_ completed: Bool) async throws
}

public actor EnclavePreferencesStore: EnclavePreferencesStoreProtocol {
    private let fileUrl: URL?
    private var isSimpleMode: Bool = false
    private var relayEndpoints: [URL] = [URL(string: "wss://relay.iyou.me")!]
    private var isBackedUp: Bool = false
    private var isDependentLeaf: Bool = false
    private var guardianDid: String? = nil
    private var hasCompletedGraceWindowSetup: Bool = false
    
    public init(fileUrl: URL? = nil) {
        if let fileUrl {
            self.fileUrl = fileUrl
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            self.fileUrl = appSupport?.appendingPathComponent("iyou/preferences.json")
        }
        if let fileUrl = self.fileUrl, FileManager.default.fileExists(atPath: fileUrl.path) {
            if let data = try? Data(contentsOf: fileUrl),
               let model = try? JSONDecoder().decode(PreferencesModel.self, from: data) {
                self.isSimpleMode = model.isSimpleMode
                let parsed = model.relayEndpoints.compactMap { URL(string: $0) }
                if !parsed.isEmpty {
                    self.relayEndpoints = parsed
                }
                self.isBackedUp = model.isBackedUp ?? false
                self.isDependentLeaf = model.isDependentLeaf ?? false
                self.guardianDid = model.guardianDid
                self.hasCompletedGraceWindowSetup = model.hasCompletedGraceWindowSetup ?? false
            }
        }
    }
    
    public func loadSimpleMode() -> Bool {
        isSimpleMode
    }
    
    public func saveSimpleMode(_ enabled: Bool) throws {
        isSimpleMode = enabled
        try persist()
    }
    
    public func loadRelayEndpoints() -> [URL] {
        relayEndpoints
    }
    
    public func saveRelayEndpoints(_ endpoints: [URL]) throws {
        relayEndpoints = endpoints
        try persist()
    }
    
    public func loadBackedUp() -> Bool {
        isBackedUp
    }
    
    public func saveBackedUp(_ backedUp: Bool) throws {
        isBackedUp = backedUp
        try persist()
    }
    
    public func loadDependentLeafInfo() -> (isDependent: Bool, guardianDid: String?) {
        (isDependentLeaf, guardianDid)
    }
    
    public func saveDependentLeafInfo(isDependent: Bool, guardianDid: String?) throws {
        self.isDependentLeaf = isDependent
        self.guardianDid = guardianDid
        try persist()
    }
    
    public func loadCompletedGraceWindowSetup() -> Bool {
        hasCompletedGraceWindowSetup
    }
    
    public func saveCompletedGraceWindowSetup(_ completed: Bool) throws {
        self.hasCompletedGraceWindowSetup = completed
        try persist()
    }
    
    private func persist() throws {
        guard let fileUrl else { return }
        let parentDir = fileUrl.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: parentDir.path) {
            try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }
        let model = PreferencesModel(
            isSimpleMode: isSimpleMode,
            relayEndpoints: relayEndpoints.map(\.absoluteString),
            isBackedUp: isBackedUp,
            isDependentLeaf: isDependentLeaf,
            guardianDid: guardianDid,
            hasCompletedGraceWindowSetup: hasCompletedGraceWindowSetup
        )
        let data = try JSONEncoder().encode(model)
        try data.write(to: fileUrl, options: .atomic)
    }
    
    private struct PreferencesModel: Codable {
        let isSimpleMode: Bool
        let relayEndpoints: [String]
        let isBackedUp: Bool?
        let isDependentLeaf: Bool?
        let guardianDid: String?
        let hasCompletedGraceWindowSetup: Bool?
    }
}
