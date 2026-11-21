# MILESTONE ROADMAP: iyou_mobile_swift

---

## Milestone 1: Phase 1 Scaffolding & Core Foundations (COMPLETE)
- [x] **Headless Core Architecture (`iyou_enclave_core`):**
  - [x] SPM package definition with Swift 6 strict concurrency (`-strict-concurrency=complete`).
  - [x] Pure Foundation domain models: `Persona`, `AuthChallenge`, `AirlockInvite`, `VerifiablePresentation`, `TrustedContact`, `EnclaveError`.
  - [x] Platform-agnostic MVI state & intent definitions (`EnclaveViewState`, `EnclaveIntent`, `GraceWindowDuration`).
- [x] **Hardware Custody & Memory Zeroization:**
  - [x] `SecureSeedBuffer` volatile 32-byte seed container with explicit volatile wipe (`memset_s`).
  - [x] `SeedStoreProtocol` & `BiometricAuthenticatorProtocol` abstractions.
  - [x] `EnclaveSessionManager` Swift 6 actor enforcing `0m` / `5m` / `15m` grace windows and background memory purges.
- [x] **Inbound Routing & Outbound Handshake:**
  - [x] `DeepLinkRouter` parsing `iyouauth://sign` (with 300s TTL and HTTPS validation) and `https://iyou.me/airlock/?invite=...`.
  - [x] `IdpVerifyClient` enforcing strict HTTP status code mappings (`SEC-001`: 200, 400, 401, 403).
  - [x] `SignChallengeUseCase` enforcing Level 0 Root Anchor restrictions.
- [x] **iOS SwiftUI Application Shell (`AppShell`):**
  - [x] Dark slate ecosystem theme tokens (`#0B0F19` canvas, slate-100 text, blue/violet enclave accents).
  - [x] `KeychainSeedStore` with `kSecAccessControlBiometryCurrentSet` & `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`.
  - [x] `LocalBiometricAuthenticator` Face ID / Touch ID integration.
  - [x] `VaultDashboardView`, `QRScannerSheetView`, `ChallengeApprovalSheet`.
  - [x] `XcodeGen` specification (`project.yml`), `Info.plist`, and entitlements.
- [x] **Comprehensive Test Suite:**
  - [x] `DeepLinkRouterTests` verifying URL validation, TTL expiry, and malformed inputs.
  - [x] `EnclaveSessionManagerTests` verifying 0m/5m/15m grace windows, background purge, and memory zeroization.
  - [x] `SignChallengeUseCaseTests` verifying Level 0 block, Level 1 sign, and HTTP 200/400/401/403 mapping.

---

## Milestone 2: `DidRust.xcframework` UniFFI Parity & Persona Derivation (COMPLETE)
- [x] **Submodule Pinning (`SEC-003`):**
  - [x] `vendor/did_rust` git submodule pinned to exact commit `1a7034a0965d53eeced6d1b1ff384de587ac9e0c`.
- [x] **UniFFI Bridge Crate (`rust/did_rust_uniffi`):**
  - [x] Cryptographic key derivation (`SHA-256(root_seed || LE(N))`) via `did_rust::crypto::derive_ed25519_did`.
  - [x] Multicodec `did:key:` (`0xed01`) encoding and public key hex generation.
  - [x] RFC 8785 JSON Canonicalization Scheme (JCS) payload hashing via `did_rust::canonical::canonicalize_json`.
  - [x] W3C Verifiable Presentation construction and Ed25519 signature generation.
  - [x] Level 0 Root Anchor structural domain guard (routine signing rejected).
  - [x] Full memory zeroization on drop (`Zeroizing<[u8; 32]>`).
  - [x] RFC-002 Airlock invitation token parsing.
- [x] **Automated XCFramework Build Pipeline:**
  - [x] `scripts/build_did_rust_xcframework.sh` assembling universal `DidRust.xcframework`.
  - [x] Host macOS (`x86_64-apple-darwin`), iOS Physical Device (`aarch64-apple-ios`), and iOS Simulator (`arm64` + `x86_64`) slices.
- [x] **Live Swift Integration:**
  - [x] `LiveDidRustBridge` implementing `DidRustBridgeProtocol` via generated UniFFI bindings.
  - [x] `AppEnvironment` wired to `LiveDidRustBridge`.
  - [x] `Package.swift` linking `did_rust_uniffiFFI` binary target.
- [x] **Cross-Ecosystem Test Parity (`LiveDidRustParityTests`):**
  - [x] Deterministic derivation vector verification (L0, L1, L2 `did:key:z6Mk...` matching `did_rust`).
  - [x] Cryptographic VP signature generation and local verification.
  - [x] Rejection of Level 0 signing and tampered VP detection.

---

## Milestone 3: End-to-End Scanner, Universal Links & Live IdP Handshake (COMPLETE)
- [x] Implement live `AVCaptureSession` in `QRScannerSheetView` with automatic QR detection, camera permissions, and simulator fallback harness.
- [x] First-boot `EnclaveOnboardingView` presenting Sovereign Enclave initialization (`createNewEnclave`) and desktop pairing sheet.
- [x] Out-of-band `ChallengeApprovalSheet` with explicit user ceremony (Face ID button, TTL countdown, HTTPS origin verification, and HTTP 403 Airlock recovery).
- [x] RFC-002 `AirlockInviteSheet` for invitation token inspection and browser redemption.
- [x] `EnclaveStore` platform-agnostic MVI orchestrator handling lifecycle (`.uninitialized`, `.locked`, `.unlocked`, `.challengeSuccess`).
- [x] `Milestone3HandshakeTests` end-to-end integration test suite verifying onboarding, real `did_rust` UniFFI VP signing, IdP 200/403 mappings, and memory purge.

---

## Milestone 4: Desktop Pairing, Sovereign Contacts & Relay Telemetry (COMPLETE)
- [x] Implement `iyou_home` desktop pairing QR scan ("Link Mobile Enclave"):
  - [x] Decrypt AES-256-GCM / HKDF-SHA256 pairing payload inside native Rust `did_rust_uniffi`.
  - [x] Seal 32-byte root seed into Hardware Keychain without iCloud sync (`kSecAccessControlBiometryCurrentSet`).
  - [x] `DesktopPairingSheetView` with 6-character PIN input, preview fingerprint, and cancellation.
- [x] Local Sovereign Contact Enclave:
  - [x] `PeerContact` & `TrustLevel` (`Level0`, `Level0_5`, `Level1`) with 1:1 schema parity to `contacts.json`.
  - [x] Persistent JSON storage via thread-safe `ContactStore` actor with mutual filtering and import/export.
  - [x] `ContactsListView` dark slate UI with trust tier badges and contact management.
- [x] Real-time `wss://relay.iyou.me` status telemetry:
  - [x] `RelayProber` connectivity & latency probing.
  - [x] Live latency HUD pill on `VaultDashboardView` with manual tap refresh.
- [x] Xcode 16.4 & `project.yml` readiness with `iyouauth` and `iyoupair` URL schemes.
- [x] `Milestone4Tests` covering pairing round-trip, PIN rejection, contact persistence, and relay transitions.
