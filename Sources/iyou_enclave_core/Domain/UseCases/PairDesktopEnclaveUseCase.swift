import Foundation

/// Protocol for pairing a mobile enclave with an iyou_home desktop instance.
public protocol PairDesktopEnclaveUseCaseProtocol: Sendable {
    func execute(payloadUri: String, pin: String) async throws -> Persona
}

/// PairDesktopEnclaveUseCase enforces:
/// 1. Payload validation (non-empty URI and 6-character PIN).
/// 2. Cryptographic decryption of root seed via `DidRustBridgeProtocol` across UniFFI.
/// 3. Sealing decrypted 32-byte root seed into `SeedStoreProtocol` (Hardware-Backed Keychain).
/// 4. Derivation of Level 1 Public Persona matching iyou_home identity.
public final class PairDesktopEnclaveUseCase: PairDesktopEnclaveUseCaseProtocol {
    private let seedStore: SeedStoreProtocol
    private let cryptoBridge: DidRustBridgeProtocol
    
    public init(seedStore: SeedStoreProtocol, cryptoBridge: DidRustBridgeProtocol) {
        self.seedStore = seedStore
        self.cryptoBridge = cryptoBridge
    }
    
    public func execute(payloadUri: String, pin: String) async throws -> Persona {
        let cleanUri = payloadUri.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUri.isEmpty else {
            throw EnclaveError.missingPairingPayload
        }
        
        let cleanPin = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPin.isEmpty else {
            throw EnclaveError.invalidPairingPin
        }
        
        // 1. Decrypt 32-byte root seed via Rust UniFFI
        let seedBytes = try cryptoBridge.decryptPairingPayload(payloadUri: cleanUri, pin: cleanPin)
        guard seedBytes.count == 32 else {
            throw EnclaveError.cryptoBridgeFailed("Decrypted seed buffer must be exactly 32 bytes")
        }
        
        // 2. Persist in hardware-backed keychain
        let seedBuffer = SecureSeedBuffer(bytes: seedBytes)
        try await seedStore.saveSeed(seedBuffer)
        
        // 3. Derive Level 1 Public Persona
        return try cryptoBridge.derivePersona(rootSeed: seedBuffer, index: 1)
    }
}
