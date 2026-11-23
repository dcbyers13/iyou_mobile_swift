import Foundation

public struct SyncFlushResult: Sendable, Equatable {
    public let sentCount: Int
    public let failedCount: Int
    public let message: String
    
    public init(sentCount: Int, failedCount: Int, message: String) {
        self.sentCount = sentCount
        self.failedCount = failedCount
        self.message = message
    }
}

public protocol HomeSyncFlushServiceProtocol: Sendable {
    func flush(
        relayEndpoints: [URL],
        targetHomeDid: String,
        timeoutSeconds: TimeInterval
    ) async throws -> SyncFlushResult
    
    func buildOfflineSyncQrUri(
        targetHomeDid: String
    ) async throws -> String

    func broadcastEventAcrossRelays(
        eventJson: String,
        relayEndpoints: [URL],
        timeoutSeconds: TimeInterval
    ) async -> Bool
}

/// Service that drains and signs queued outbox mutations to iyou_home via relays or offline QR bundle.
public actor HomeSyncFlushService: HomeSyncFlushServiceProtocol {
    private let outboxStore: HomeSyncOutboxStoreProtocol
    private let cryptoBridge: DidRustBridgeProtocol
    private let sessionManager: EnclaveSessionManager
    
    public init(
        outboxStore: HomeSyncOutboxStoreProtocol,
        cryptoBridge: DidRustBridgeProtocol,
        sessionManager: EnclaveSessionManager
    ) {
        self.outboxStore = outboxStore
        self.cryptoBridge = cryptoBridge
        self.sessionManager = sessionManager
    }
    
    public func flush(
        relayEndpoints: [URL],
        targetHomeDid: String = "",
        timeoutSeconds: TimeInterval = 4.0
    ) async throws -> SyncFlushResult {
        let pending = await outboxStore.listPendingItems()
        if pending.isEmpty {
            return SyncFlushResult(sentCount: 0, failedCount: 0, message: "Outbox is empty")
        }
        
        let seed = try await sessionManager.getUnlockedSeed()
        var sentCount = 0
        var failedCount = 0
        
        for item in pending {
            do {
                // 1. Sign delta with device key derivation index 1
                let signedDelta = try cryptoBridge.signSyncDelta(
                    rootSeed: seed,
                    deviceDerivationIndex: 1,
                    payloadJson: item.payloadJson
                )
                
                let signedDeltaDict: [String: Any] = [
                    "device_did": signedDelta.deviceDid,
                    "payload_json": signedDelta.payloadJson,
                    "signature_b58": signedDelta.signatureB58
                ]
                let signedData = try JSONSerialization.data(withJSONObject: signedDeltaDict, options: [.sortedKeys])
                guard let signedJson = String(data: signedData, encoding: .utf8) else {
                    failedCount += 1
                    continue
                }
                
                // 2. Build Nostr kind: 24133 event tagged with ["t", "iyou-sync-delta"] and ["p", target_home_did]
                let eventJson = try cryptoBridge.buildSyncDeltaRelayEvent(
                    rootSeed: seed,
                    deviceDerivationIndex: 1,
                    targetHomeDid: targetHomeDid.isEmpty ? signedDelta.deviceDid : targetHomeDid,
                    signedDeltaJson: signedJson
                )
                
                // 3. Attempt delivery across relays with timeout
                let delivered = await deliverEventAcrossRelays(
                    eventJson: eventJson,
                    relayEndpoints: relayEndpoints,
                    timeoutSeconds: timeoutSeconds
                )
                
                if delivered {
                    try await outboxStore.markItemDelivered(id: item.id)
                    sentCount += 1
                } else {
                    failedCount += 1
                }
            } catch {
                failedCount += 1
            }
        }
        
        let message = sentCount > 0 ?
            "Synced \(sentCount) mutation(s) with iyou_home" :
            "Failed to sync outbox (relays unreachable)"
        return SyncFlushResult(sentCount: sentCount, failedCount: failedCount, message: message)
    }
    
    public func buildOfflineSyncQrUri(
        targetHomeDid: String = ""
    ) async throws -> String {
        let pending = await outboxStore.listPendingItems()
        if pending.isEmpty {
            return "iyouhome://sync?delta="
        }
        
        let seed = try await sessionManager.getUnlockedSeed()
        var signedItems: [[String: Any]] = []
        
        for item in pending {
            let signedDelta = try cryptoBridge.signSyncDelta(
                rootSeed: seed,
                deviceDerivationIndex: 1,
                payloadJson: item.payloadJson
            )
            signedItems.append([
                "id": item.id,
                "kind": item.kind.rawValue,
                "created_at": item.createdAtEpoch,
                "device_did": signedDelta.deviceDid,
                "payload_json": signedDelta.payloadJson,
                "signature_b58": signedDelta.signatureB58
            ])
        }
        
        let bundleData = try JSONSerialization.data(withJSONObject: signedItems, options: [.sortedKeys])
        let base64url = bundleData.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        
        return "iyouhome://sync?delta=\(base64url)"
    }
    
    public func broadcastEventAcrossRelays(
        eventJson: String,
        relayEndpoints: [URL],
        timeoutSeconds: TimeInterval = 4.0
    ) async -> Bool {
        await deliverEventAcrossRelays(
            eventJson: eventJson,
            relayEndpoints: relayEndpoints,
            timeoutSeconds: timeoutSeconds
        )
    }
    
    private func deliverEventAcrossRelays(
        eventJson: String,
        relayEndpoints: [URL],
        timeoutSeconds: TimeInterval
    ) async -> Bool {
        for endpoint in relayEndpoints {
            if await sendEventToRelay(eventJson: eventJson, relayUrl: endpoint, timeoutSeconds: timeoutSeconds) {
                return true
            }
        }
        return false
    }
    
    private func sendEventToRelay(
        eventJson: String,
        relayUrl: URL,
        timeoutSeconds: TimeInterval
    ) async -> Bool {
        let sessionConfig = URLSessionConfiguration.default
        sessionConfig.timeoutIntervalForRequest = timeoutSeconds
        sessionConfig.timeoutIntervalForResource = timeoutSeconds
        let urlSession = URLSession(configuration: sessionConfig)
        
        let webSocketTask = urlSession.webSocketTask(with: relayUrl)
        webSocketTask.resume()
        
        defer {
            webSocketTask.cancel(with: .normalClosure, reason: nil)
        }
        
        let eventMsg = "[\"EVENT\",\(eventJson)]"
        do {
            try await webSocketTask.send(.string(eventMsg))
            // Await OK response with timeout
            return await withThrowingTaskGroup(of: Bool.self) { group in
                group.addTask {
                    while true {
                        try Task.checkCancellation()
                        let message = try await webSocketTask.receive()
                        switch message {
                        case .string(let text):
                            if text.contains("OK") || text.contains("true") {
                                return true
                            }
                        case .data(let data):
                            if let text = String(data: data, encoding: .utf8), text.contains("OK") || text.contains("true") {
                                return true
                            }
                        @unknown default:
                            break
                        }
                    }
                }
                
                group.addTask {
                    try await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                    return false
                }
                
                let result = (try? await group.next()) ?? false
                group.cancelAll()
                return result
            }
        } catch {
            return false
        }
    }
}
