import Foundation

public protocol EnclavePreferencesStoreProtocol: Sendable {
    func loadSimpleMode() async -> Bool
    func saveSimpleMode(_ enabled: Bool) async throws
    func loadRelayEndpoints() async -> [URL]
    func saveRelayEndpoints(_ endpoints: [URL]) async throws
}

public actor EnclavePreferencesStore: EnclavePreferencesStoreProtocol {
    private let fileUrl: URL?
    private var isSimpleMode: Bool = false
    private var relayEndpoints: [URL] = [URL(string: "wss://relay.iyou.me")!]
    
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
    
    private func persist() throws {
        guard let fileUrl else { return }
        let parentDir = fileUrl.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: parentDir.path) {
            try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }
        let model = PreferencesModel(
            isSimpleMode: isSimpleMode,
            relayEndpoints: relayEndpoints.map(\.absoluteString)
        )
        let data = try JSONEncoder().encode(model)
        try data.write(to: fileUrl, options: .atomic)
    }
    
    private struct PreferencesModel: Codable {
        let isSimpleMode: Bool
        let relayEndpoints: [String]
    }
}
