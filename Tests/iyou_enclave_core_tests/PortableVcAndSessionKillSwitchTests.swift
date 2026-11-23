import XCTest
@testable import iyou_enclave_core

final class PortableVcAndSessionKillSwitchTests: XCTestCase {
    
    // MARK: - 1. StoredCredential Parsing & Expiry
    
    func testStoredCredentialParsingAndExpiry() throws {
        let validVcJson = """
        {
            "@context": ["https://www.w3.org/2018/credentials/v1"],
            "id": "urn:uuid:poly-voter-test-1",
            "type": ["VerifiableCredential", "civic.poly.voter"],
            "title": "Civic Poly Voter Badge",
            "issuer": "did:key:z6MkuIssuerAnchor123",
            "issuanceDate": "2026-11-22T00:00:00Z",
            "expirationDate": "2027-11-22T00:00:00Z",
            "credentialSubject": {
                "id": "did:key:z6MkuSubjectL1Persona",
                "votingTier": "VerifiedCitizen"
            }
        }
        """
        
        let cred = try StoredCredential.parse(from: validVcJson)
        XCTAssertEqual(cred.id, "urn:uuid:poly-voter-test-1")
        XCTAssertEqual(cred.credentialType, "civic.poly.voter")
        XCTAssertEqual(cred.title, "Civic Poly Voter Badge")
        XCTAssertEqual(cred.issuerDid, "did:key:z6MkuIssuerAnchor123")
        XCTAssertEqual(cred.subjectDid, "did:key:z6MkuSubjectL1Persona")
        XCTAssertFalse(cred.isExpired)
        XCTAssertTrue(cred.formattedValidity.contains("Valid until"))
        
        // Expired credential test
        let expiredVcJson = """
        {
            "@context": ["https://www.w3.org/2018/credentials/v1"],
            "id": "urn:uuid:poly-voter-expired-1",
            "type": ["VerifiableCredential", "name.kinship"],
            "title": "Kinship Badge",
            "issuer": "did:key:z6MkuIssuerAnchor123",
            "issuanceDate": "2020-01-01T00:00:00Z",
            "expirationDate": "2021-01-01T00:00:00Z",
            "credentialSubject": {
                "id": "did:key:z6MkuSubjectL1Persona"
            }
        }
        """
        let expiredCred = try StoredCredential.parse(from: expiredVcJson)
        XCTAssertTrue(expiredCred.isExpired)
        XCTAssertEqual(expiredCred.formattedValidity, "Expired")
    }
    
    // MARK: - 2. CredentialStore Persistence & Level 0 Rejection
    
    func testCredentialStorePersistenceAndLevel0AirGapRejection() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let fileUrl = tempDir.appendingPathComponent("credentials.json")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let store = CredentialStore(fileUrl: fileUrl)
        let rootAnchorDid = "did:key:z6MkuLevel0MasterAnchor"
        
        // 1. Add valid Level 1 credential
        let validCred = StoredCredential(
            id: "cred-1",
            credentialType: "hive.member",
            title: "Hive Member",
            issuerDid: "did:key:z6MkuIssuerHive",
            subjectDid: "did:key:z6MkuSubjectL1Persona",
            issuedAt: Date(),
            expiresAt: Date().addingTimeInterval(86400 * 30),
            rawVcJson: "{}"
        )
        try await store.addCredential(validCred, rootAnchorDid: rootAnchorDid)
        
        let listed = await store.listCredentials(includeExpired: false)
        XCTAssertEqual(listed.count, 1)
        XCTAssertEqual(listed.first?.id, "cred-1")
        
        // 2. Add Level 0 credential (must throw rootAnchorRestricted)
        let level0Cred = StoredCredential(
            id: "cred-l0-violation",
            credentialType: "civic.poly.voter",
            title: "Illegal Level 0 Binding",
            issuerDid: "did:key:z6MkuIssuer",
            subjectDid: rootAnchorDid,
            issuedAt: Date(),
            expiresAt: nil,
            rawVcJson: "{}"
        )
        do {
            try await store.addCredential(level0Cred, rootAnchorDid: rootAnchorDid)
            XCTFail("Must reject Level 0 subject binding")
        } catch let err as EnclaveError {
            XCTAssertEqual(err, .rootAnchorRestricted)
        }
        
        // 3. Add expired credential and verify filtering
        let expiredCred = StoredCredential(
            id: "cred-expired",
            credentialType: "test.expired",
            title: "Expired Token",
            issuerDid: "did:key:z6MkuIssuer",
            subjectDid: "did:key:z6MkuSubjectL2Persona",
            issuedAt: Date().addingTimeInterval(-86400 * 10),
            expiresAt: Date().addingTimeInterval(-86400 * 2),
            rawVcJson: "{}"
        )
        try await store.addCredential(expiredCred, rootAnchorDid: rootAnchorDid)
        
        let nonExpired = await store.listCredentials(includeExpired: false)
        XCTAssertEqual(nonExpired.count, 1)
        XCTAssertEqual(nonExpired.first?.id, "cred-1")
        
        let allCreds = await store.listCredentials(includeExpired: true)
        XCTAssertEqual(allCreds.count, 2)
        
        // 4. Persistence reload test
        let reloadedStore = CredentialStore(fileUrl: fileUrl)
        let reloaded = await reloadedStore.listCredentials(includeExpired: false)
        XCTAssertEqual(reloaded.count, 1)
        XCTAssertEqual(reloaded.first?.id, "cred-1")
        
        // 5. Deletion test
        try await reloadedStore.removeCredential(id: "cred-1")
        let afterDelete = await reloadedStore.listCredentials(includeExpired: true)
        XCTAssertEqual(afterDelete.count, 1)
        XCTAssertEqual(afterDelete.first?.id, "cred-expired")
    }
    
    // MARK: - 3. DeepLinkRouter iyoucred:// Import & Present Routing
    
    func testDeepLinkRouterCredentialImportAndPresent() throws {
        let router = DeepLinkRouter()
        
        // 1. iyoucred://import?vc={base64url}
        let sampleVc = "{\"id\":\"urn:uuid:test-cred\",\"type\":[\"civic.poly.voter\"]}"
        let base64url = sampleVc.data(using: .utf8)!.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        
        let importUrl = URL(string: "iyoucred://import?vc=\(base64url)")!
        let importRoute = try router.parse(url: importUrl)
        
        guard case .credentialImport(let proposal) = importRoute else {
            return XCTFail("Expected .credentialImport route")
        }
        XCTAssertTrue(proposal.vcJson.contains("civic.poly.voter"))
        XCTAssertTrue(proposal.rawUri.contains("iyoucred://import"))
        
        // 2. iyoucred://present?challenge=123&type=civic.poly.voter&callback=https://poly.iyou.me/verify
        let presentUrl = URL(string: "iyoucred://present?challenge=nonce-abc-123&type=civic.poly.voter&callback=https://poly.iyou.me/verify")!
        let presentRoute = try router.parse(url: presentUrl)
        
        guard case .credentialPresentation(let req) = presentRoute else {
            return XCTFail("Expected .credentialPresentation route")
        }
        XCTAssertEqual(req.challenge, "nonce-abc-123")
        XCTAssertEqual(req.credentialType, "civic.poly.voter")
        XCTAssertEqual(req.callbackUrl.absoluteString, "https://poly.iyou.me/verify")
    }
    
    // MARK: - 4. LiveDidRustBridge signCredentialPresentation Level 0 Rejection & Presentation
    
    func testLiveDidRustBridgeSignCredentialPresentationAndAirGapRejection() throws {
        let bridge = LiveDidRustBridge()
        let rootBytes = bridge.generateRootSeed()
        let seedBuffer = SecureSeedBuffer(bytes: rootBytes)
        
        let sampleVc = """
        {
            "@context": ["https://www.w3.org/2018/credentials/v1"],
            "id": "urn:uuid:test-sign-presentation",
            "type": ["VerifiableCredential", "civic.poly.voter"],
            "issuer": "did:key:z6MkuIssuerAnchor",
            "issuanceDate": "2026-11-22T00:00:00Z",
            "credentialSubject": {
                "id": "did:key:z6MkuSubject"
            }
        }
        """
        
        // Derivation Index 0 MUST be rejected with airGapViolation
        XCTAssertThrowsError(try bridge.signCredentialPresentation(
            rootSeed: seedBuffer,
            derivationIndex: 0,
            vcJson: sampleVc,
            challenge: "test-nonce-123",
            audience: "https://poly.iyou.me"
        )) { error in
            guard let encErr = error as? EnclaveError else {
                return XCTFail("Expected EnclaveError")
            }
            guard case .airGapViolation = encErr else {
                return XCTFail("Expected .airGapViolation, got \(encErr)")
            }
        }
        
        // Derivation Index 1 MUST succeed
        let vpJson = try bridge.signCredentialPresentation(
            rootSeed: seedBuffer,
            derivationIndex: 1,
            vcJson: sampleVc,
            challenge: "test-nonce-123",
            audience: "https://poly.iyou.me"
        )
        
        XCTAssertTrue(vpJson.contains("VerifiablePresentation"))
        XCTAssertTrue(vpJson.contains("civic.poly.voter"))
        XCTAssertTrue(vpJson.contains("test-nonce-123"))
        XCTAssertTrue(vpJson.contains("https://poly.iyou.me"))
        XCTAssertTrue(vpJson.contains("Ed25519Signature2020"))
    }
    
    // MARK: - 5. LiveDidRustBridge buildSessionKillSwitchEvent
    
    func testLiveDidRustBridgeBuildSessionKillSwitchEvent() throws {
        let bridge = LiveDidRustBridge()
        let rootBytes = bridge.generateRootSeed()
        let seedBuffer = SecureSeedBuffer(bytes: rootBytes)
        
        // Index 0 in derivation list MUST trigger AirGapViolation
        XCTAssertThrowsError(try bridge.buildSessionKillSwitchEvent(
            rootSeed: seedBuffer,
            derivationIndices: [0, 1]
        )) { error in
            guard let encErr = error as? EnclaveError else {
                return XCTFail("Expected EnclaveError")
            }
            guard case .airGapViolation = encErr else {
                return XCTFail("Expected .airGapViolation, got \(encErr)")
            }
        }
        
        // Valid non-zero indices MUST build Nostr kind 24133 session revocation event
        let eventJson = try bridge.buildSessionKillSwitchEvent(
            rootSeed: seedBuffer,
            derivationIndices: [1, 2]
        )
        
        XCTAssertTrue(eventJson.contains("\"kind\":24133"))
        XCTAssertTrue(eventJson.contains("iyou-session-revoke"))
        XCTAssertTrue(eventJson.contains("revoke_sessions"))
        XCTAssertTrue(eventJson.contains("revoked_dids"))
    }
}
