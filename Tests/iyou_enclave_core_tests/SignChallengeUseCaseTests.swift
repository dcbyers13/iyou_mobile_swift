import Testing
import Foundation
@testable import iyou_enclave_core

/// Mock IdP Verify Client simulating HTTP 200, 400, 401, 403 responses.
final class MockIdpVerifyClient: IdpVerifyClientProtocol, @unchecked Sendable {
    var responseMode: ResponseMode = .success
    
    enum ResponseMode {
        case success
        case expiredOrReplayed400
        case signatureMismatch401
        case airlockBlocked403
    }
    
    func verify(
        idpOrigin: URL,
        presentation: VerifiablePresentation,
        challenge: String
    ) async throws -> MobileVerifyResponse {
        switch responseMode {
        case .success:
            return MobileVerifyResponse(solved: true)
        case .expiredOrReplayed400:
            throw EnclaveError.challengeExpired
        case .signatureMismatch401:
            throw EnclaveError.signatureMismatch
        case .airlockBlocked403:
            throw EnclaveError.airlockBlocked("System gate enabled: RFC-002 invitation required.")
        }
    }
}

@Suite("SignChallengeUseCase Tests")
struct SignChallengeUseCaseTests {
    
    func setupUseCase() async throws -> (SignChallengeUseCase, EnclaveSessionManager, MockIdpVerifyClient) {
        let sessionManager = EnclaveSessionManager(defaultGraceWindow: .fiveMinutes)
        let seedStore = MockSeedStore()
        let dummy = [UInt8](repeating: 0x99, count: 32)
        let seed = SecureSeedBuffer(bytes: dummy)
        try await sessionManager.storeSeed(seed, to: seedStore)
        
        let bridge = DeterministicMockDidRustBridge()
        let idpClient = MockIdpVerifyClient()
        let useCase = SignChallengeUseCase(
            sessionManager: sessionManager,
            cryptoBridge: bridge,
            idpClient: idpClient
        )
        return (useCase, sessionManager, idpClient)
    }
    
    @Test("Level 0 Root Anchor signing is strictly restricted")
    func testRootAnchorRestricted() async throws {
        let (useCase, _, _) = try await setupUseCase()
        
        let rootAnchorPersona = Persona(level: 0, index: 0, didKey: "did:key:z6MkRootAnchor", label: "Root Master")
        let challenge = AuthChallenge(
            challengeId: UUID(),
            idpOrigin: URL(string: "https://idp.iyou.me")!
        )
        
        do {
            _ = try await useCase.execute(challenge: challenge, persona: rootAnchorPersona)
            Issue.record("Expected rootAnchorRestricted error")
        } catch let error as EnclaveError {
            #expect(error == .rootAnchorRestricted)
        }
    }
    
    @Test("Level 1 Public Persona signs challenge successfully")
    func testLevel1PublicPersonaSigningSuccess() async throws {
        let (useCase, _, idpClient) = try await setupUseCase()
        idpClient.responseMode = .success
        
        let publicPersona = Persona(level: 1, index: 1, didKey: "did:key:z6MkPublicPersona", label: "Public Persona")
        let challenge = AuthChallenge(
            challengeId: UUID(),
            idpOrigin: URL(string: "https://idp.iyou.me")!
        )
        
        let response = try await useCase.execute(challenge: challenge, persona: publicPersona)
        #expect(response.solved == true)
    }
    
    @Test("Expired challenge rejection")
    func testExpiredChallengeRejection() async throws {
        let (useCase, _, _) = try await setupUseCase()
        let publicPersona = Persona(level: 1, index: 1, didKey: "did:key:z6MkPublicPersona", label: "Public Persona")
        
        let expiredChallenge = AuthChallenge(
            challengeId: UUID(),
            idpOrigin: URL(string: "https://idp.iyou.me")!,
            createdAt: Date().addingTimeInterval(-305)
        )
        
        do {
            _ = try await useCase.execute(challenge: expiredChallenge, persona: publicPersona)
            Issue.record("Expected challengeExpired error")
        } catch let error as EnclaveError {
            #expect(error == .challengeExpired)
        }
    }
    
    @Test("IdP HTTP 400 replay or expiry mapping")
    func testIdp400Mapping() async throws {
        let (useCase, _, idpClient) = try await setupUseCase()
        idpClient.responseMode = .expiredOrReplayed400
        
        let publicPersona = Persona(level: 1, index: 1, didKey: "did:key:z6MkPublicPersona", label: "Public Persona")
        let challenge = AuthChallenge(challengeId: UUID(), idpOrigin: URL(string: "https://idp.iyou.me")!)
        
        do {
            _ = try await useCase.execute(challenge: challenge, persona: publicPersona)
            Issue.record("Expected error")
        } catch let error as EnclaveError {
            #expect(error == .challengeExpired)
        }
    }
    
    @Test("IdP HTTP 401 signature mismatch mapping")
    func testIdp401SignatureMismatchMapping() async throws {
        let (useCase, _, idpClient) = try await setupUseCase()
        idpClient.responseMode = .signatureMismatch401
        
        let publicPersona = Persona(level: 1, index: 1, didKey: "did:key:z6MkPublicPersona", label: "Public Persona")
        let challenge = AuthChallenge(challengeId: UUID(), idpOrigin: URL(string: "https://idp.iyou.me")!)
        
        do {
            _ = try await useCase.execute(challenge: challenge, persona: publicPersona)
            Issue.record("Expected error")
        } catch let error as EnclaveError {
            #expect(error == .signatureMismatch)
        }
    }
    
    @Test("IdP HTTP 403 Pre-Launch Airlock gate mapping")
    func testIdp403AirlockBlockedMapping() async throws {
        let (useCase, _, idpClient) = try await setupUseCase()
        idpClient.responseMode = .airlockBlocked403
        
        let publicPersona = Persona(level: 1, index: 1, didKey: "did:key:z6MkPublicPersona", label: "Public Persona")
        let challenge = AuthChallenge(challengeId: UUID(), idpOrigin: URL(string: "https://idp.iyou.me")!)
        
        do {
            _ = try await useCase.execute(challenge: challenge, persona: publicPersona)
            Issue.record("Expected error")
        } catch let error as EnclaveError {
            guard case .airlockBlocked = error else {
                Issue.record("Expected .airlockBlocked error")
                return
            }
        }
    }
}
