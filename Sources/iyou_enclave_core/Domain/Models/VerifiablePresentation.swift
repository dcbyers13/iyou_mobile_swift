import Foundation

/// Proof metadata for W3C Verifiable Presentation.
public struct PresentationProof: Sendable, Equatable, Codable {
    public let type: String
    public let created: String
    public let verificationMethod: String
    public let proofPurpose: String
    public let challenge: String
    public let proofValue: String
    
    public init(
        type: String = "Ed25519Signature2020",
        created: String,
        verificationMethod: String,
        proofPurpose: String = "authentication",
        challenge: String,
        proofValue: String
    ) {
        self.type = type
        self.created = created
        self.verificationMethod = verificationMethod
        self.proofPurpose = proofPurpose
        self.challenge = challenge
        self.proofValue = proofValue
    }
}

/// Canonical W3C Verifiable Presentation (VP) model.
public struct VerifiablePresentation: Sendable, Equatable, Codable {
    public let context: [String]
    public let type: [String]
    public let holder: String
    public let challenge: String
    public let verifiableCredential: [String]
    public let issuer: String
    public let proof: PresentationProof
    
    enum CodingKeys: String, CodingKey {
        case context = "@context"
        case type
        case holder
        case challenge
        case verifiableCredential
        case issuer
        case proof
    }
    
    public init(
        context: [String] = ["https://www.w3.org/2018/credentials/v1"],
        type: [String] = ["VerifiablePresentation"],
        holder: String,
        challenge: String,
        verifiableCredential: [String] = [],
        issuer: String,
        proof: PresentationProof
    ) {
        self.context = context
        self.type = type
        self.holder = holder
        self.challenge = challenge
        self.verifiableCredential = verifiableCredential
        self.issuer = issuer
        self.proof = proof
    }
}

/// Outbound request body for `POST {idp_origin}/auth/mobile-verify/`.
public struct MobileVerifyRequest: Sendable, Equatable, Codable {
    public let vp: VerifiablePresentation
    public let verifiablePresentation: VerifiablePresentation
    public let challenge: String
    public let nostrPubkeyHex: String?
    public let derivationLevel: Int?
    
    enum CodingKeys: String, CodingKey {
        case vp
        case verifiablePresentation = "verifiable_presentation"
        case challenge
        case nostrPubkeyHex = "nostr_pubkey_hex"
        case derivationLevel = "derivation_level"
    }
    
    /// Builds an RFC-007 compliant `/auth/mobile-verify/` payload enforcing:
    /// - **Air-Gap Guard (`L0` Blocked):** Rejects/omits Level 0 Anchor (`level <= 0` / `index == 0` / `isRootAnchor`);
    ///   only emits `derivation_level` when it is an integer in `1...4`.
    /// - **Persona Match Guard:** Emits `nostr_pubkey_hex` and `derivation_level` ONLY when
    ///   `persona.didKey == vp.holder`.
    /// - **Strict Secp256k1 Key Rule & Fail-Open Compatibility:** Lowercases and validates
    ///   `persona.nostrPubkeyHex` against `^[0-9a-f]{64}$`; omits `nostr_pubkey_hex` cleanly
    ///   when absent or malformed without blocking login or deriving from Ed25519 bytes.
    public static func build(
        vp: VerifiablePresentation,
        challenge: String,
        persona: Persona?
    ) -> MobileVerifyRequest {
        guard let persona,
              !persona.isRootAnchor,
              persona.level > 0,
              !persona.didKey.isEmpty,
              persona.didKey == vp.holder else {
            return MobileVerifyRequest(
                vp: vp,
                challenge: challenge,
                nostrPubkeyHex: nil,
                derivationLevel: nil
            )
        }
        
        let validatedLevel: Int? = (1...4).contains(persona.level) ? persona.level : nil
        let validatedPubkey = Persona.normalizedNostrPubkeyHex(persona.nostrPubkeyHex)
        
        return MobileVerifyRequest(
            vp: vp,
            challenge: challenge,
            nostrPubkeyHex: validatedPubkey,
            derivationLevel: validatedLevel
        )
    }
    
    public init(
        vp: VerifiablePresentation,
        challenge: String,
        nostrPubkeyHex: String? = nil,
        derivationLevel: Int? = nil
    ) {
        self.vp = vp
        self.verifiablePresentation = vp
        self.challenge = challenge
        self.nostrPubkeyHex = Persona.normalizedNostrPubkeyHex(nostrPubkeyHex)
        self.derivationLevel = derivationLevel.flatMap { (1...4).contains($0) ? $0 : nil }
    }
}

/// Successful response from `POST {idp_origin}/auth/mobile-verify/`.
public struct MobileVerifyResponse: Sendable, Equatable, Codable {
    public let solved: Bool
    
    public init(solved: Bool) {
        self.solved = solved
    }
}
