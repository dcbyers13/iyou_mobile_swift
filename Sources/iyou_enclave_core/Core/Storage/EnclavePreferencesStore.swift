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
    func loadThemeMode() async -> EnclaveThemeMode
    func saveThemeMode(_ mode: EnclaveThemeMode) async throws
    func loadAccentColor() async -> EnclaveAccentColor
    func saveAccentColor(_ color: EnclaveAccentColor) async throws
    func loadBackgroundImageURL() async -> URL?
    func saveBackgroundImageData(_ data: Data) async throws -> URL?
    func clearBackgroundImage() async throws
    func loadSyncAppIconToTheme() async -> Bool
    func saveSyncAppIconToTheme(_ enabled: Bool) async throws
    func loadStepUpLockActive() async -> Bool
    func saveStepUpLockActive(_ active: Bool) async throws
    func loadPairedHomeDeviceDid() async -> String?
    func savePairedHomeDeviceDid(_ deviceDid: String?) async throws
}

public actor EnclavePreferencesStore: EnclavePreferencesStoreProtocol {
    private let fileUrl: URL?
    private let wallpapersDirectoryUrl: URL?
    private var isSimpleMode: Bool = false
    private var relayEndpoints: [URL] = [URL(string: "wss://relay.iyou.me")!]
    private var isBackedUp: Bool = false
    private var isDependentLeaf: Bool = false
    private var guardianDid: String? = nil
    private var hasCompletedGraceWindowSetup: Bool = false
    private var themeMode: EnclaveThemeMode = .obsidianDark
    private var accentColor: EnclaveAccentColor = .violet
    private var backgroundImageFilename: String? = nil
    private var syncAppIconToTheme: Bool = false
    private var isStepUpLockActive: Bool = false
    private var pairedHomeDeviceDid: String? = nil
    
    public init(fileUrl: URL? = nil) {
        if let fileUrl {
            self.fileUrl = fileUrl
            self.wallpapersDirectoryUrl = fileUrl.deletingLastPathComponent().appendingPathComponent("wallpapers")
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            self.fileUrl = appSupport?.appendingPathComponent("iyou/preferences.json")
            self.wallpapersDirectoryUrl = appSupport?.appendingPathComponent("iyou/wallpapers")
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
                if let theme = model.themeMode {
                    self.themeMode = theme
                }
                if let accent = model.accentColor {
                    self.accentColor = accent
                }
                if let sync = model.syncAppIconToTheme {
                    self.syncAppIconToTheme = sync
                }
                if let stepUp = model.isStepUpLockActive {
                    self.isStepUpLockActive = stepUp
                }
                self.pairedHomeDeviceDid = model.pairedHomeDeviceDid
                self.backgroundImageFilename = model.backgroundImageFilename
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
    
    public func loadThemeMode() -> EnclaveThemeMode {
        themeMode
    }
    
    public func saveThemeMode(_ mode: EnclaveThemeMode) throws {
        self.themeMode = mode
        try persist()
    }
    
    public func loadAccentColor() -> EnclaveAccentColor {
        accentColor
    }
    
    public func saveAccentColor(_ color: EnclaveAccentColor) throws {
        self.accentColor = color
        try persist()
    }
    
    public func loadSyncAppIconToTheme() -> Bool {
        syncAppIconToTheme
    }
    
    public func saveSyncAppIconToTheme(_ enabled: Bool) throws {
        self.syncAppIconToTheme = enabled
        try persist()
    }
    
    public func loadStepUpLockActive() -> Bool {
        isStepUpLockActive
    }
    
    public func saveStepUpLockActive(_ active: Bool) throws {
        self.isStepUpLockActive = active
        try persist()
    }
    
    public func loadPairedHomeDeviceDid() -> String? {
        pairedHomeDeviceDid
    }
    
    public func savePairedHomeDeviceDid(_ deviceDid: String?) throws {
        let trimmed = deviceDid?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.pairedHomeDeviceDid = (trimmed?.isEmpty == false) ? trimmed : nil
        try persist()
    }
    
    public func loadBackgroundImageURL() -> URL? {
        guard let filename = backgroundImageFilename,
              let dir = wallpapersDirectoryUrl else { return nil }
        let target = dir.appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: target.path) {
            return target
        }
        return nil
    }
    
    public func saveBackgroundImageData(_ data: Data) throws -> URL? {
        guard let dir = wallpapersDirectoryUrl else { return nil }
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        
        // Remove previous wallpaper file if present
        if let oldFilename = backgroundImageFilename {
            let oldUrl = dir.appendingPathComponent(oldFilename)
            try? FileManager.default.removeItem(at: oldUrl)
        }
        
        let filename = "wallpaper_\(UUID().uuidString).jpg"
        let targetUrl = dir.appendingPathComponent(filename)
        try data.write(to: targetUrl, options: .atomic)
        
        // Exclude from iCloud backup
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        var mutableUrl = targetUrl
        try? mutableUrl.setResourceValues(resourceValues)
        
        self.backgroundImageFilename = filename
        try persist()
        return targetUrl
    }
    
    public func clearBackgroundImage() throws {
        if let filename = backgroundImageFilename, let dir = wallpapersDirectoryUrl {
            let fileUrl = dir.appendingPathComponent(filename)
            try? FileManager.default.removeItem(at: fileUrl)
        }
        self.backgroundImageFilename = nil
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
            hasCompletedGraceWindowSetup: hasCompletedGraceWindowSetup,
            themeMode: themeMode,
            accentColor: accentColor,
            backgroundImageFilename: backgroundImageFilename,
            syncAppIconToTheme: syncAppIconToTheme,
            isStepUpLockActive: isStepUpLockActive,
            pairedHomeDeviceDid: pairedHomeDeviceDid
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
        let themeMode: EnclaveThemeMode?
        let accentColor: EnclaveAccentColor?
        let backgroundImageFilename: String?
        let syncAppIconToTheme: Bool?
        let isStepUpLockActive: Bool?
        let pairedHomeDeviceDid: String?
    }
}
