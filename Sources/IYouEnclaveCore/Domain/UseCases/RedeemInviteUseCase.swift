import Foundation

/// Use case protocol for validating and inspecting RFC-002 Airlock invite tokens.
public protocol RedeemInviteUseCaseProtocol: Sendable {
    func execute(token: String) async throws -> AirlockInvite
}

public final class RedeemInviteUseCase: RedeemInviteUseCaseProtocol {
    private let cryptoBridge: DidRustBridgeProtocol
    
    public init(cryptoBridge: DidRustBridgeProtocol) {
        self.cryptoBridge = cryptoBridge
    }
    
    public func execute(token: String) async throws -> AirlockInvite {
        let invite = try cryptoBridge.inspectAirlockInvite(token: token)
        guard invite.isValid() else {
            throw EnclaveError.airlockBlocked("Invite token has expired")
        }
        return invite
    }
}
