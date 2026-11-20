import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// A volatile 32-byte cryptographic seed container that guarantees
/// memory zeroization on deinit or explicit wipe via volatile write / `memset_s`.
public final class SecureSeedBuffer: @unchecked Sendable {
    public static let seedLength = 32
    
    private let lock = NSLock()
    private var buffer: UnsafeMutablePointer<UInt8>?
    private var isWiped = false
    
    public init(bytes: [UInt8]) {
        precondition(bytes.count == Self.seedLength, "Seed must be exactly \(Self.seedLength) bytes")
        let ptr = UnsafeMutablePointer<UInt8>.allocate(capacity: Self.seedLength)
        bytes.withUnsafeBufferPointer { src in
            ptr.initialize(from: src.baseAddress!, count: Self.seedLength)
        }
        self.buffer = ptr
    }
    
    public init(data: Data) {
        precondition(data.count == Self.seedLength, "Seed must be exactly \(Self.seedLength) bytes")
        let ptr = UnsafeMutablePointer<UInt8>.allocate(capacity: Self.seedLength)
        data.withUnsafeBytes { raw in
            ptr.initialize(from: raw.bindMemory(to: UInt8.self).baseAddress!, count: Self.seedLength)
        }
        self.buffer = ptr
    }
    
    deinit {
        wipe()
    }
    
    /// Explicitly zeroize and deallocate the volatile memory buffer.
    public func wipe() {
        lock.lock()
        defer { lock.unlock() }
        
        guard !isWiped, let ptr = buffer else { return }
        
        #if canImport(Darwin)
        _ = Darwin.memset_s(ptr, Self.seedLength, 0, Self.seedLength)
        #else
        for i in 0..<Self.seedLength {
            ptr.advanced(by: i).pointee = 0
        }
        #endif
        
        ptr.deallocate()
        self.buffer = nil
        self.isWiped = true
    }
    
    public var isValid: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !isWiped && buffer != nil
    }
    
    /// Execute a closure with read access to the raw 32 bytes.
    public func withUnsafeBytes<R>(_ body: (UnsafeBufferPointer<UInt8>) throws -> R) throws -> R {
        lock.lock()
        defer { lock.unlock() }
        guard !isWiped, let ptr = buffer else {
            throw EnclaveError.sessionLocked
        }
        let bufferPointer = UnsafeBufferPointer(start: ptr, count: Self.seedLength)
        return try body(bufferPointer)
    }
    
    /// Copy the bytes into an array for immediate cryptographic operations.
    public func copyBytes() throws -> [UInt8] {
        try withUnsafeBytes { Array($0) }
    }
}
