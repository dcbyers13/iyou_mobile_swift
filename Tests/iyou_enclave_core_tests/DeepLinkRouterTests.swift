import Testing
import Foundation
@testable import iyou_enclave_core

@Suite("DeepLinkRouter Tests")
struct DeepLinkRouterTests {
    let router = DeepLinkRouter()
    
    @Test("Parse valid iyouauth://sign challenge")
    func testValidChallenge() throws {
        let challengeId = UUID()
        let nextTarget = "https://iyou.me/dashboard"
        let base64Next = Data(nextTarget.utf8).base64EncodedString()
        let uriString = "iyouauth://sign?ch=\(challengeId.uuidString)&url=https://idp.iyou.me&next=\(base64Next)"
        
        let url = try #require(URL(string: uriString))
        let route = try router.parse(url: url)
        
        guard case .authChallenge(let challenge) = route else {
            Issue.record("Expected .authChallenge route")
            return
        }
        
        #expect(challenge.challengeId == challengeId)
        #expect(challenge.idpOrigin == URL(string: "https://idp.iyou.me")!)
        #expect(challenge.nextUrl == URL(string: nextTarget)!)
        #expect(!challenge.isExpired())
        #expect(challenge.remainingTtl() <= 300.0)
    }
    
    @Test("Reject malformed challenge without UUID")
    func testMissingChallengeUuid() {
        let uriString = "iyouauth://sign?ch=not-a-uuid&url=https://idp.iyou.me"
        let url = URL(string: uriString)!
        
        #expect(throws: EnclaveError.self) {
            try router.parse(url: url)
        }
    }
    
    @Test("Reject non-HTTPS remote origin")
    func testRejectInsecureHttpOrigin() {
        let challengeId = UUID()
        let uriString = "iyouauth://sign?ch=\(challengeId.uuidString)&url=http://malicious.com"
        let url = URL(string: uriString)!
        
        #expect(throws: EnclaveError.self) {
            try router.parse(url: url)
        }
    }
    
    @Test("Parse RFC-002 Airlock Universal Link")
    func testParseAirlockUniversalLink() throws {
        let inviteToken = "inv_eyJhbGciOiJFZERTQTE5In0"
        let urlString = "https://iyou.me/airlock/?invite=\(inviteToken)"
        let url = try #require(URL(string: urlString))
        
        let route = try router.parse(url: url)
        guard case .airlockInvite(let invite) = route else {
            Issue.record("Expected .airlockInvite route")
            return
        }
        
        #expect(invite.rawToken == inviteToken)
        #expect(invite.isValid())
    }
    
    @Test("Challenge TTL expiry calculation")
    func testChallengeTtlExpiry() {
        let oldDate = Date().addingTimeInterval(-301)
        let challenge = AuthChallenge(
            challengeId: UUID(),
            idpOrigin: URL(string: "https://idp.iyou.me")!,
            createdAt: oldDate,
            ttlSeconds: 300
        )
        
        #expect(challenge.isExpired())
        #expect(challenge.remainingTtl() == 0)
    }
}
