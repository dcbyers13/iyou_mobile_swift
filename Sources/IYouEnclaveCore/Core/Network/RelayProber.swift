import Foundation

/// WebSocket health probe for `wss://relay.iyou.me`.
public protocol RelayProberProtocol: Sendable {
    func probeRelay(url: URL) async -> Bool
}

public final class RelayProber: RelayProberProtocol {
    private let session: URLSession
    
    public init(session: URLSession = .shared) {
        self.session = session
    }
    
    public func probeRelay(url: URL = URL(string: "wss://relay.iyou.me")!) async -> Bool {
        // Simple reachable check for the relay endpoint
        var request = URLRequest(url: url)
        request.timeoutInterval = 5.0
        do {
            let (_, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse {
                return (200..<400).contains(http.statusCode) || http.statusCode == 426 // Upgrade Required
            }
            return true
        } catch {
            return false
        }
    }
}
