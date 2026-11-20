# MILESTONE ROADMAP: iyou_mobile_swift

---

## Milestone 1: Phase 1 Scaffolding & Core Foundations (COMPLETE)
- [x] **Headless Core Architecture (`IYouEnclaveCore`):**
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

## Milestone 2: `DidRust.xcframework` UniFFI Parity & Persona Derivation
- [ ] Add `did_rust` git submodule pinned to commit `1a7034a0965d53eeced6d1b1ff384de587ac9e0c`.
- [ ] Compile `DidRust.xcframework` for `aarch64-apple-ios` and `aarch64-apple-ios-sim`.
- [ ] Replace `DeterministicMockDidRustBridge` with live UniFFI FFI calls:
  - [ ] Persona derivation (`SHA-256(root_seed || LE(N))`).
  - [ ] Multicodec `did:key:` (`0xed01`) encoding.
  - [ ] RFC 8785 JCS canonical JSON serialization and Ed25519 signature generation.
- [ ] Verify test suite against live `did_rust` binary.

---

## Milestone 3: End-to-End Scanner, Universal Links & Live IdP Handshake
- [ ] Implement live `AVCaptureSession` in `QRScannerSheetView` with automatic QR bounding box detection.
- [ ] Configure Apple App Site Association (`apple-app-site-association`) on `https://iyou.me`.
- [ ] Test live end-to-end handshake against development `iyou_idp` instance:
  - [ ] Browser generates OOB QR.
  - [ ] iOS scans and signs with Face ID.
  - [ ] Browser polls `/auth/mobile-verify/` and receives `200 {"solved": true}` promotion.
- [ ] RFC-002 Airlock invite redemption workflow in UI.

---

## Milestone 4: Desktop Pairing, Sovereign Contacts & Relay Telemetry
- [ ] Implement `iyou_home` desktop pairing QR scan ("Link Mobile Enclave"):
  - [ ] Decrypt AES-GCM pairing payload.
  - [ ] Seal 32-byte root seed into Hardware Keychain without iCloud sync.
- [ ] Local Sovereign Contact Enclave:
  - [ ] Persistent encrypted `contacts.json` storage in hardware keychain or encrypted SQLite.
  - [ ] Contact verification and petname management UI.
- [ ] Real-time `wss://relay.iyou.me` status telemetry and background push notification wakeups.
