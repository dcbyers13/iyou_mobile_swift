import Foundation

public protocol PairingHandshakeServiceProtocol: Sendable {
    func attemptRelayHandshake(
        relayUrl: URL,
        frameId: String,
        session: MobilePairingSessionFfi,
        deviceDid: String,
        deviceName: String,
        verificationCode: String,
        timeoutSeconds: TimeInterval,
        cryptoBridge: DidRustBridgeProtocol
    ) async throws -> SealedEnvelopeFfi
}

public final class PairingHandshakeService: PairingHandshakeServiceProtocol, @unchecked Sendable {
    public init() {}
    
    public func attemptRelayHandshake(
        relayUrl: URL,
        frameId: String,
        session: MobilePairingSessionFfi,
        deviceDid: String,
        deviceName: String,
        verificationCode: String,
        timeoutSeconds: TimeInterval = 4.0,
        cryptoBridge: DidRustBridgeProtocol
    ) async throws -> SealedEnvelopeFfi {
        let sessionConfig = URLSessionConfiguration.default
        sessionConfig.timeoutIntervalForRequest = timeoutSeconds
        sessionConfig.timeoutIntervalForResource = timeoutSeconds
        let urlSession = URLSession(configuration: sessionConfig)
        
        let webSocketTask = urlSession.webSocketTask(with: relayUrl)
        webSocketTask.resume()
        
        defer {
            webSocketTask.cancel(with: .normalClosure, reason: nil)
        }
        
        // 1. Subscribe to pair reply: ["REQ", "pair_\(frameId)", {"kinds": [24133], "#d": [frameId]}]
        let subId = "pair_\(frameId)"
        let reqMsg = "[\"REQ\",\"\(subId)\",{\"kinds\":[24133],\"#d\":[\"\(frameId)\"]}]"
        try await webSocketTask.send(.string(reqMsg))
        
        // 2. Build Nostr kind: 24133 handshake event and publish: ["EVENT", event_json]
        let eventJson = try cryptoBridge.buildPairingRelayEvent(
            frameId: frameId,
            mobileX25519PubHex: session.mobileX25519PubHex,
            deviceDid: deviceDid,
            deviceName: deviceName,
            verificationCode: verificationCode
        )
        let eventMsg = "[\"EVENT\",\(eventJson)]"
        try await webSocketTask.send(.string(eventMsg))
        
        // 3. Await reply with timeout
        return try await withThrowingTaskGroup(of: SealedEnvelopeFfi.self) { group in
            group.addTask {
                while true {
                    try Task.checkCancellation()
                    let message = try await webSocketTask.receive()
                    switch message {
                    case .string(let text):
                        if text.contains("24133") && text.contains(frameId) {
                            if let envelope = try? cryptoBridge.extractSealedEnvelopeFromRelayEvent(eventJson: text) {
                                return envelope
                            }
                        }
                    case .data(let data):
                        if let text = String(data: data, encoding: .utf8), text.contains("24133") && text.contains(frameId) {
                            if let envelope = try? cryptoBridge.extractSealedEnvelopeFromRelayEvent(eventJson: text) {
                                return envelope
                            }
                        }
                    @unknown default:
                        break
                    }
                }
            }
            
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                throw EnclaveError.relayUnreachable("Relay pairing handshake timed out after \(timeoutSeconds)s")
            }
            
            let result = try await group.next()!
            group.cancelAll()
            return result
        }
    }
}
