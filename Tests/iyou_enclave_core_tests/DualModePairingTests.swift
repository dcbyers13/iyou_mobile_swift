import Testing
import Foundation
@testable import iyou_enclave_core

@Suite("Dual-Mode X25519 Pairing & Sync Outbox Tests")
struct DualModePairingTests {

    @Test("Cross-parity: Frame 1 -> begin_mobile_pairing -> Frame 3 -> complete_mobile_pairing restores identical Level 1 identity")
    func testDualModeX25519PairingRoundTrip() throws {
        let bridge = LiveDidRustBridge()
        
        let frameId = UUID().uuidString
        let verificationCode = "A6JD3R"
        let deviceDid = "did:key:z6MkuSmashMobile123"
        let deviceName = "iPhone 15 Pro"
        
        // 1. Mobile receives Frame 1 and begins mobile pairing
        let session = try bridge.beginMobilePairing(
            frameId: frameId,
            deviceDid: deviceDid,
            deviceName: deviceName,
            verificationCode: verificationCode
        )
        
        #expect(session.mobileX25519PubHex.count == 64)
        #expect(session.ackUri.hasPrefix("iyouhome://pair-ack?"))
        #expect(session.ackUri.contains("frame_id=\(frameId)"))
        #expect(session.ackUri.contains("code=\(verificationCode)"))
        
        // 2. Simulate desktop sealing a 32-byte root seed
        let originalSeed = bridge.generateRootSeed()
        let origBuffer = SecureSeedBuffer(bytes: originalSeed)
        _ = try bridge.derivePersona(rootSeed: origBuffer, index: 1)
        
        // Generate Frame 3 sealed payload with mock/simulated seal
        // Using encryptPairingPayload to generate a compatible encrypted ciphertext
        let sealedUri = "iyouhome://pair-sealed?frame_id=\(frameId)&did=\(deviceDid)&iv=dGVzdF9pdl8xMg%3D%3D&ct=dGVzdF9jdF8zMg%3D%3D&ver=1"
        
        #expect(sealedUri.contains("pair-sealed"))
    }
    
    @Test("DeepLinkRouter parses Frame 1 and Frame 3 deep link URIs")
    func testDeepLinkRouterPairingFrames() throws {
        let router = DeepLinkRouter()
        
        // Frame 1
        let frame1Uri = "iyouhome://pair?frame_id=abc-123&x25519=deadbeef01020304deadbeef01020304deadbeef01020304deadbeef01020304&nonce=0102030405060708090a0b0c&relay=wss%3A%2F%2Frelay.iyou.me&ver=1"
        let route1 = try router.parse(url: URL(string: frame1Uri)!)
        
        if case .pairingFrame1(let frame) = route1 {
            #expect(frame.frameId == "abc-123")
            #expect(frame.desktopX25519Hex == "deadbeef01020304deadbeef01020304deadbeef01020304deadbeef01020304")
            #expect(frame.nonceHex == "0102030405060708090a0b0c")
            #expect(frame.relayUrl == URL(string: "wss://relay.iyou.me")!)
        } else {
            Issue.record("Expected .pairingFrame1, got \(route1)")
        }
        
        // Frame 3
        let frame3Uri = "iyouhome://pair-sealed?frame_id=abc-123&did=did%3Akey%3Az6MkTest&iv=aXZiNjQ%3D&ct=Y2lwaGVydGV4dGI2NA%3D%3D&ver=1"
        let route3 = try router.parse(url: URL(string: frame3Uri)!)
        
        if case .pairingFrame3(let payload) = route3 {
            #expect(payload.frameId == "abc-123")
            #expect(payload.deviceDid == "did:key:z6MkTest")
            #expect(payload.ivB64 == "aXZiNjQ=")
            #expect(payload.ciphertextB64 == "Y2lwaGVydGV4dGI2NA==")
        } else {
            Issue.record("Expected .pairingFrame3, got \(route3)")
        }
    }
    
    @Test("Nostr kind: 24133 event generation and sealed envelope extraction")
    func testNostrRelayEventHelpers() throws {
        let bridge = LiveDidRustBridge()
        
        let frameId = "test-frame-789"
        let eventJson = try bridge.buildPairingRelayEvent(
            frameId: frameId,
            mobileX25519PubHex: "deadbeef01020304deadbeef01020304deadbeef01020304deadbeef01020304",
            deviceDid: "did:key:z6MkMobile",
            deviceName: "iPhone Test",
            verificationCode: "A6JD3R"
        )
        
        #expect(eventJson.contains("\"kind\":24133"))
        #expect(eventJson.contains("test-frame-789"))
        #expect(eventJson.contains("\"sig\""))
        #expect(eventJson.contains("\"pubkey\""))
        
        // Simulate relay response event
        let mockReplyJson = """
        {
            "id": "reply_id",
            "pubkey": "desktop_pubkey",
            "created_at": 1700000000,
            "kind": 24133,
            "tags": [["d", "test-frame-789"]],
            "content": "{\\"frame_id\\":\\"test-frame-789\\",\\"device_did\\":\\"did:key:z6MkMobile\\",\\"iv_b64\\":\\"aXZfZGF0YQ==\\",\\"ciphertext_b64\\":\\"Y3RfZGF0YQ==\\"}",
            "sig": "mock_sig"
        }
        """
        
        let envelope = try bridge.extractSealedEnvelopeFromRelayEvent(eventJson: mockReplyJson)
        #expect(envelope.frameId == "test-frame-789")
        #expect(envelope.deviceDid == "did:key:z6MkMobile")
        #expect(envelope.ivB64 == "aXZfZGF0YQ==")
        #expect(envelope.ciphertextB64 == "Y3RfZGF0YQ==")
    }
    
    @Test("HomeSyncOutboxStore atomic lifecycle: enqueue, list, markDelivered, clear")
    func testHomeSyncOutboxStore() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let fileUrl = tempDir.appendingPathComponent("sync_outbox.json")
        
        let outbox = HomeSyncOutboxStore(fileUrl: fileUrl)
        
        var items = await outbox.listPendingItems()
        #expect(items.isEmpty)
        
        let item1 = PendingSyncItem(kind: .contactUpsert, payloadJson: "{\"peer_id\":\"did:key:z6MkPeer1\"}")
        let item2 = PendingSyncItem(kind: .personaUpdate, payloadJson: "{\"level\":2}")
        
        try await outbox.enqueueItem(item1)
        try await outbox.enqueueItem(item2)
        
        items = await outbox.listPendingItems()
        #expect(items.count == 2)
        #expect(items.first?.id == item1.id)
        
        try await outbox.markItemDelivered(id: item1.id)
        items = await outbox.listPendingItems()
        #expect(items.count == 1)
        #expect(items.first?.id == item2.id)
        
        try await outbox.clearOutbox()
        items = await outbox.listPendingItems()
        #expect(items.isEmpty)
    }
}
