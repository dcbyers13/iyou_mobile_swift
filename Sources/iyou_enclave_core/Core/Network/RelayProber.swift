import Foundation

/// Health and latency state for the ecosystem WebSocket relay (`wss://relay.iyou.me`).
public enum RelayStatus: Sendable, Equatable {
    case connected(latencyMs: Double)
    case degraded(latencyMs: Double)
    case offline(reason: String)
    
    public var isOnline: Bool {
        switch self {
        case .connected, .degraded:
            return true
        case .offline:
            return false
        }
    }
    
    public var displayText: String {
        switch self {
        case .connected(let ms):
            return "\(Int(ms))ms"
        case .degraded(let ms):
            return "degraded (\(Int(ms))ms)"
        case .offline:
            return "offline"
        }
    }
}

/// Protocol for probing relay connectivity and round-trip latency.
public protocol RelayProberProtocol: Sendable {
    func probe(relayUrl: URL) async -> RelayStatus
    func probeAll(relayUrls: [URL]) async -> [(URL, RelayStatus)]
}

extension RelayProberProtocol {
    public func probeAll(relayUrls: [URL]) async -> [(URL, RelayStatus)] {
        var results: [(URL, RelayStatus)] = []
        for url in relayUrls {
            let status = await probe(relayUrl: url)
            results.append((url, status))
        }
        return results
    }
}

/// Live relay prober measuring network round-trip time.
public final class LiveRelayProber: RelayProberProtocol {
    private let session: URLSession
    
    public init(session: URLSession = .shared) {
        self.session = session
    }
    
    public func probe(relayUrl: URL) async -> RelayStatus {
        // Convert wss:// to https:// for HTTP health probe
        var probeUrl = relayUrl
        if relayUrl.scheme == "wss", var components = URLComponents(url: relayUrl, resolvingAgainstBaseURL: true) {
            components.scheme = "https"
            if let httpUrl = components.url {
                probeUrl = httpUrl
            }
        }
        
        let start = Date()
        var request = URLRequest(url: probeUrl)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 4.0
        
        do {
            let (_, response) = try await session.data(for: request)
            let elapsed = Date().timeIntervalSince(start) * 1000.0
            
            if let httpResponse = response as? HTTPURLResponse, (200..<400).contains(httpResponse.statusCode) || httpResponse.statusCode == 426 {
                if elapsed < 300.0 {
                    return .connected(latencyMs: elapsed)
                } else {
                    return .degraded(latencyMs: elapsed)
                }
            } else {
                return .degraded(latencyMs: elapsed)
            }
        } catch {
            return .offline(reason: error.localizedDescription)
        }
    }
}

/// Deterministic mock prober for headless testing and previews.
public final class DeterministicMockRelayProber: RelayProberProtocol, @unchecked Sendable {
    public var mockStatus: RelayStatus
    
    public init(mockStatus: RelayStatus = .connected(latencyMs: 42.0)) {
        self.mockStatus = mockStatus
    }
    
    public func probe(relayUrl: URL) async -> RelayStatus {
        mockStatus
    }
}
