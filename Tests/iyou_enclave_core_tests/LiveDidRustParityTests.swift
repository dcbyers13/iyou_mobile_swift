import Testing
import Foundation
@testable import iyou_enclave_core

@Suite("Live did_rust UniFFI Parity Tests (SEC-003)")
struct LiveDidRustParityTests {
    let bridge = LiveDidRustBridge()
    
    // Fixed test vector seed (32 bytes)
    var testSeed: SecureSeedBuffer {
        let rawBytes: [UInt8] = [
            0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08,
            0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f, 0x10,
            0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18,
            0x19, 0x1a, 0x1b, 0x1c, 0x1d, 0x1e, 0x1f, 0x20
        ]
        return SecureSeedBuffer(bytes: rawBytes)
    }
    
    @Test("Project Zero L0, L1, L2 deterministic derivation parity")
    func testDeterministicDerivationParity() throws {
        let seed = testSeed
        
        let p0 = try bridge.derivePersona(rootSeed: seed, index: 0)
        let p1 = try bridge.derivePersona(rootSeed: seed, index: 1)
        let p2 = try bridge.derivePersona(rootSeed: seed, index: 2)
        
        // 1. Confirm levels and indices
        #expect(p0.level == 0)
        #expect(p0.index == 0)
        #expect(p0.isRootAnchor)
        
        #expect(p1.level == 1)
        #expect(p1.index == 1)
        #expect(p1.isPublicPersona)
        
        #expect(p2.level == 2)
        #expect(p2.index == 2)
        #expect(!p2.isRootAnchor)
        
        // 2. Confirm valid did:key:z6Mk multicodec (0xed01) format
        #expect(p0.didKey.hasPrefix("did:key:z6Mk"))
        #expect(p1.didKey.hasPrefix("did:key:z6Mk"))
        #expect(p2.didKey.hasPrefix("did:key:z6Mk"))
        
        // 3. Confirm distinctness
        #expect(p0.didKey != p1.didKey)
        #expect(p1.didKey != p2.didKey)
        #expect(p0.didKey != p2.didKey)
        
        // 4. Repeatability (deterministic output from identical seed)
        let p1Repeat = try bridge.derivePersona(rootSeed: seed, index: 1)
        #expect(p1.didKey == p1Repeat.didKey)
        #expect(p1.nostrPubkeyHex == p1Repeat.nostrPubkeyHex)
        
        // 5. RFC-007 §2.2: Genuine Secp256k1 x-only nostr_pubkey_hex (64 lowercase hex), distinct from Ed25519 key
        let rawFfiL1 = try iyou_enclave_core.derivePersona(rootSeed: Data(try seed.copyBytes()), derivationIndex: 1)
        #expect(p1.nostrPubkeyHex == rawFfiL1.nostrPubkeyHex)
        #expect(Persona.normalizedNostrPubkeyHex(p1.nostrPubkeyHex) == p1.nostrPubkeyHex)
        #expect(p1.nostrPubkeyHex != rawFfiL1.publicKeyHex)
        #expect(p1.nostrPubkeyHex != p2.nostrPubkeyHex)
    }
    
    @Test("Level 0 Root Anchor OOB challenge signing strictly rejected")
    func testLevel0SigningRestricted() throws {
        let seed = testSeed
        let p0 = try bridge.derivePersona(rootSeed: seed, index: 0)
        
        #expect(throws: EnclaveError.self) {
            _ = try bridge.signPresentation(
                seed: seed,
                persona: p0,
                challenge: UUID().uuidString,
                idpOrigin: "https://idp.iyou.me"
            )
        }
    }
    
    @Test("Level 1 Public Persona signs valid W3C VP with authentic Ed25519 signature")
    func testLevel1SigningAndVerification() throws {
        let seed = testSeed
        let p1 = try bridge.derivePersona(rootSeed: seed, index: 1)
        let challenge = UUID().uuidString
        let idpOrigin = "https://idp.iyou.me"
        
        let vp = try bridge.signPresentation(
            seed: seed,
            persona: p1,
            challenge: challenge,
            idpOrigin: idpOrigin
        )
        
        // Verify W3C VP structure
        #expect(vp.holder == p1.didKey)
        #expect(vp.challenge == challenge)
        #expect(vp.issuer == p1.didKey)
        #expect(vp.proof.challenge == challenge)
        #expect(vp.proof.type == "Ed25519Signature2020")
        #expect(vp.proof.verificationMethod == "\(p1.didKey)#\(p1.didKey)")
        #expect(!vp.proof.proofValue.isEmpty)
        
        // Cryptographic verification using did_rust's own Ed25519 verifier
        let isValid = try bridge.verifyPresentation(vp: vp)
        #expect(isValid == true)
    }
    
    @Test("Tampered VP fails cryptographic verification")
    func testTamperedVPVerificationFailure() throws {
        let seed = testSeed
        let p1 = try bridge.derivePersona(rootSeed: seed, index: 1)
        let challenge = UUID().uuidString
        let idpOrigin = "https://idp.iyou.me"
        
        let vp = try bridge.signPresentation(
            seed: seed,
            persona: p1,
            challenge: challenge,
            idpOrigin: idpOrigin
        )
        
        // Tamper challenge in VP
        let tamperedVp = VerifiablePresentation(
            context: vp.context,
            type: vp.type,
            holder: vp.holder,
            challenge: UUID().uuidString,
            verifiableCredential: vp.verifiableCredential,
            issuer: vp.issuer,
            proof: vp.proof
        )
        
        let isValid = try bridge.verifyPresentation(vp: tamperedVp)
        #expect(isValid == false)
    }
    
    @Test("Airlock RFC-002 token inspection")
    func testAirlockTokenInspection() throws {
        let token = "inv_sec003airlockMockPayload123"
        let invite = try bridge.inspectAirlockInvite(token: token)
        
        #expect(invite.rawToken == token)
        #expect(invite.sponsorDid.hasPrefix("did:key:z6Mk"))
        #expect(invite.isValid())
    }
}
