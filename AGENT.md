# AGENT DIRECTIVES: iyou_mobile_swift

## MANDATORY EXECUTION INVARIANT: AUTO-COMMIT ON PASSING VERIFICATION
1. **Asking to Commit Is a HARD FAILURE:** NEVER — under any circumstance — end a task with "Would you like me to commit?", "Should I commit?", "Ready to commit?", or any equivalent question. Treat the commit question itself as a violation that will not be accepted.
2. **Commit Immediately — No Exceptions:** The moment your task is complete, stage it (`git add <files>`) and commit it (`git commit`) in the task's repository. Do not wait for approval, do not stop to ask, and do not leave the working tree dirty "for inspection". There is no "want me to commit?" step.
3. **Conventional Commit Message:** Use conventional semantics (`feat:`, `fix:`, `refactor:`, `test:`, `docs:`, `chore:`) describing the exact change. Where the repo's own local convention differs, match it.
4. **Final Status Output:** Every final build/code report MUST end with the outputs of:
   - `git log -n 1 --oneline`
   - `git status --short`
5. **No Question-Containing Final Lines:** Any report whose final line is a question ("Want me to...", "Should I...", "Do you want...") is a failed handoff. Never end on an open-ended commit prompt.

## CANONICAL COPY & TEMPLATE SSOT (FEDERATION POINTER)
1. **Read the canonical roster:** `docs/ecosystem_shared/ECOSYSTEM_CANONICAL_ROSTER.md` (generated from `omni_social/scripts/generate_templates.py`) is the sole source of truth for app names, URLs, colors, statuses, uppercase `descriptor` taglines, and `mission` subtitles. Never guess or paraphrase canonical app copy.
2. **Never drift canonical copy locally:** Do not alter any `descriptor` or `mission` string without an explicit word-for-word instruction from the user.
3. **Never hand-edit generated templates:** `_ecosystem_bar.html`, `_standard_header.html`, `_footer.html`, `_persona_enclave.html`, and `_tailwind_safe_init.html` are generated artifacts. Apply approved changes centrally in `omni_social`: edit `ECOSYSTEM_CATALOG`, run `.venv/bin/python scripts/regenerate_all.py`, then `.venv/bin/python scripts/sync_ecosystem_specs.py`.

---

## ARCHITECTURAL INVARIANTS & SECURITY CONTRACTS

### 1. Brand Hygiene
- Always use all-lowercase `iyou` or `iyou_` across code comments, UI copy, identifiers, and documentation. Never use uppercase or CamelCase variants.

### 2. `did_rust` Submodule & UniFFI Parity (`SEC-003`)
- Production `iyou_idp` (`crates/did_rust`) and `iyou_home` (`libs/did_rust`) are pinned to commit `1a7034a0965d53eeced6d1b1ff384de587ac9e0c`.
- `iyou_mobile_swift` must build `DidRust.xcframework` via UniFFI from this exact commit (`did_rust.udl`).
- **Zero Custom Crypto:** Never hand-roll Ed25519 key derivation (`SHA-256(root_seed || LE(N))`), multicodec `did:key:` (`0xed01`) encoding, or RFC 8785 JCS canonical JSON serialization in Swift. All cryptographic primitives and W3C Verifiable Presentation (VP) construction cross the UniFFI boundary into `did_rust`.

### 3. Apple Hardware Key Custody Boundary (Hardware Keychain + Zeroizing Grace Actor)
- Apple's Secure Enclave co-processor supports NIST P-256 (`secp256r1`) only, whereas `iyou_idp` strictly verifies Ed25519 `did:key:` (`0xed01` multicodec) signatures.
- Store the 32-byte Ed25519 root seed in the **iOS Hardware-Backed Keychain** sealed with `kSecAccessControlBiometryCurrentSet` and `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` so Face ID / Touch ID is enforced by `securityd` on read and root entropy never leaves the device via cloud backups.
- Implement a `SecureSeedBuffer` wrapper (`Sendable` / explicit volatile zeroization via `Darwin.memset_s` on wipe/deinit) to hold the 32-byte seed in RAM only while unlocked.
- Enforce seed custody via Swift 6 `actor EnclaveSessionManager` with user-configurable biometric grace window (`0m` immediate lock, `5m`, or `15m`) that zeroes and purges the in-memory seed immediately on timer expiry, manual panic lock, or `scenePhase == .background`.

### 4. Project Zero (`iyou_zero`) Persona Hierarchy & Desktop Pairing
- Mirror `iyou_home` deterministic derivation paths inside `did_rust`:
  - **Level 0 (Index 0 — Root Anchor):** Air-gapped master anchor; enforce structural domain guard (`EnclaveError.rootAnchorRestricted`) that strictly refuses routine OOB challenge signing with Level 0.
  - **Level 1 (Index 1 — Public Persona):** Default active signer for `iyouauth://sign` OOB challenges, `iyou_poly`, and `iyou_name`.
  - **Level 2+ (Index 2..N — Contextual Personas):** Derived pseudonymous personas for `iyou_wun`, `iyou_chat`, etc.
- Support encrypted pairing QR scan ("Link Mobile Enclave") from `iyou_home` to import the 32-byte root seed into Keychain without cloud sync.

### 5. Level 2 OOB QR, Universal Link & Airlock Handshake (`iyouauth://sign` → `/auth/mobile-verify/`)
- **Inbound Challenge URI:** Parse `iyouauth://sign?ch=<challenge_uuid>&url=<idp_origin>&next=<base64(next_url)>` (300s TTL, single-use). Validate scheme (`iyouauth`), host (`sign`), non-empty `ch` UUID, HTTPS `url` origin (allowing `http://127.0.0.1`, `http://localhost`, `http://10.0.2.2` only in `DEBUG` builds), and `createdAt` + 300s expiry.
- **Inbound RFC-002 Airlock Invite Links:** Parse Apple Universal Links formatted as `https://iyou.me/airlock/?invite=<base64url_token>` to inspect sponsor DID/expiry locally via `did_rust` and redeem access before hitting `SYSTEM_GATE_ENABLED=True`.
- **Outbound Verification Request (`POST {idp_origin}/auth/mobile-verify/`):**
  - Header: `Content-Type: application/json`
  - Body:
    ```json
    {
      "vp": {
        "@context": ["https://www.w3.org/2018/credentials/v1"],
        "type": ["VerifiablePresentation"],
        "holder": "did:key:z6Mk...",
        "challenge": "<challenge_uuid>",
        "verifiableCredential": [],
        "issuer": "did:key:z6Mk...",
        "proof": {
          "type": "Ed25519Signature2020",
          "created": "<iso8601>",
          "verificationMethod": "did:key:z6Mk...#z6Mk...",
          "proofPurpose": "authentication",
          "challenge": "<challenge_uuid>",
          "proofValue": "..."
        }
      },
      "challenge": "<challenge_uuid>"
    }
    ```
- **Strict HTTP Response Mapping (`SEC-001`, `IDP_ALLOW_EMERGENCY_BYPASS=False`):**
  - `200 {"solved": true}`: Verified; `iyou_idp` promotes `did:key:` users to `account_tier = "sovereign"`, `is_sovereign = True`, `amr = ["did:oob_qr"]`.
  - `400`: Challenge expired (>300s) or already consumed (single-use replay rejected).
  - `401`: Canonical JSON key-order or Ed25519 signature mismatch.
  - `403`: Blocked by Pre-Launch Sovereign Airlock (`SYSTEM_GATE_ENABLED=True`). Surface prompt to scan/redeem an RFC-002 invite token.

### 6. Service Enclave Scope & Kotlin Parity
- **Zero WebView Wrapper:** Never embed WebViews wrapping the ~28 satellite web applications; satellites remain standalone PWAs in Safari/Chrome.
- **Clean Architecture / MVI Parity:** Keep `iyou_enclave_core` (`Domain/` + `Core/`) 100% free of `UIKit` / `SwiftUI` imports so `swift build` and `swift test` execute natively on macOS CLI and every model, state enum, intent, and use case mirrors 1:1 into `iyou_mobile_kotlin`.
- **Swift 6 Strict Concurrency:** Enable `-strict-concurrency=complete` with zero warnings (`Sendable`, `actor`, `@Observable @MainActor`).

### 7. CLI Build & Test Commands
```bash
# Build headless core library
swift build

# Run complete test suite under strict concurrency
swift test
```
