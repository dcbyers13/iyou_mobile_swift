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
    
    enum CodingKeys: String, CodingKey {
        case vp
        case verifiablePresentation = "verifiable_presentation"
        case challenge
    }
    
    public init(vp: VerifiablePresentation, challenge: String) {
        self.vp = vp
        self.verifiablePresentation = vp
        self.challenge = challenge
    }
}

/// Successful response from `POST {idp_origin}/auth/mobile-verify/`.
public struct MobileVerifyResponse: Sendable, Equatable, Codable {
    public let solved: Bool
    
    public init(solved: Bool) {
        self.solved = solved
    }
}
