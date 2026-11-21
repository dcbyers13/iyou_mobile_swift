# DEVELOPER GUIDE: iyou_mobile_swift

Welcome to `iyou_mobile_swift`, the native iOS Pocket Enclave and Sovereign Companion for the `iyou` ecosystem. This guide provides step-by-step instructions for engineers, including those new to iOS or Swift development.

---

## 1. Prerequisites & Environment Setup

### Required Tools
- **macOS Sonoma (14.0+) or macOS Sequoia (15.0+)**
- **Swift 6+ Toolchain:** Included with Command Line Tools or Xcode 16+.
- **Rust Toolchain (1.95+):** Installed via `rustup`.
- **Xcode 16+ / Xcode 16.4 (Optional for GUI / Required for iOS Simulator & Device Deployment):** Download from the Mac App Store or Apple Developer Portal.
- **XcodeGen (Recommended for Generating `.xcodeproj`):**
  Install via MacPorts:
  ```bash
  sudo port install xcodegen
  ```
  Or via Homebrew:
  ```bash
  brew install xcodegen
  ```

### Verify Local Toolchain
```bash
swift --version
rustc --version
which xcodebuild
```

---

## 2. Architecture & Repository Structure

`iyou_mobile_swift` is strictly bifurcated into two layers:

```text
iyou_mobile_swift/
├── Package.swift                    # Swift Package Manager spec for iyou_enclave_core
├── project.yml                      # XcodeGen spec for iOS SwiftUI app
├── vendor/
│   └── did_rust/                    # Upstream cryptographic core submodule (pinned to 1a7034a0965d53eeced6d1b1ff384de587ac9e0c)
├── rust/
│   └── did_rust_uniffi/             # UniFFI wrapper crate exposing clean Swift bindings
├── Frameworks/
│   └── DidRust.xcframework/         # Multi-slice XCFramework (macOS, iOS device, iOS simulator)
├── Sources/
│   └── iyou_enclave_core/           # Pure headless core (0 UIKit / 0 SwiftUI imports)
│       ├── Domain/                  # Models, MVI State, and Use Cases
│       └── Core/                    # Crypto actors, Network client, DeepLinkRouter, Generated UniFFI
├── AppShell/                        # iOS SwiftUI Application Shell
│   ├── App/                         # Entrypoint (@main) and Composition Root (AppEnvironment)
│   ├── Security/                    # iOS Keychain (Security.framework) & LocalAuthentication (LAContext)
│   ├── Features/                    # Vault Dashboard, QR Scanner, Auth Prompt sheets
│   └── UI/Theme/                    # Dark slate ecosystem theme tokens
└── Tests/
    └── iyou_enclave_core_tests/     # Unit, Concurrency, and Live UniFFI Parity test suite
```

### Why Pure Headless Core?
- **100% CLI Verification:** `iyou_enclave_core` compiles and tests instantly on macOS CLI without launching Xcode or simulators.
- **1:1 Kotlin Parity:** Every domain model, MVI state, intent, and use case in `iyou_enclave_core` mirrors directly into `iyou_mobile_kotlin` on Android.

---

## 3. Building & Testing from CLI

### One-Step Automated Rust UniFFI Compilation
Before building the Swift package, compile and package `DidRust.xcframework` using the automated build script:
```bash
cd ~/CODE_BASE/iyou_mobile_swift
./scripts/build_did_rust_xcframework.sh
```
This script:
1. Verifies `vendor/did_rust` is pinned to commit `1a7034a0965d53eeced6d1b1ff384de587ac9e0c` (`SEC-003`).
2. Generates Swift UniFFI bindings in `Sources/iyou_enclave_core/Core/Crypto/Generated/did_rust_uniffi.swift`.
3. Builds the native Rust static library.
4. Packages `Frameworks/DidRust.xcframework` with slices for macOS host (`x86_64`), iOS physical device (`aarch64`), and iOS Simulator (`arm64`/`x86_64`).

### Build Headless Core
```bash
swift build
```

### Run Full Test Suite
```bash
swift test
```

All unit and cryptographic parity tests run under Swift 6 strict concurrency (`-strict-concurrency=complete`) with zero warnings.

---

## 4. Running on iOS Simulator & Physical iPhone

### Generate the Xcode Project
If you have `xcodegen` installed:
```bash
xcodegen generate
open iyou_mobile_swift.xcodeproj
```

If you do not have `xcodegen`, you can open the project directory in Xcode directly as a Swift Package:
```bash
xed .
```

### Running on a Physical Device (Free "Personal Team")
You do **not** need a $99/year paid Apple Developer Program account to test on your own iPhone:
1. Connect your iPhone via USB.
2. In Xcode, navigate to **Settings > Accounts** and sign in with your personal Apple ID.
3. In the project settings under **Signing & Capabilities**:
   - Select your target: `iyou_mobile_app`.
   - Under **Team**, select your `Personal Team` (e.g. `Jane Doe (Personal Team)`).
   - Bundle Identifier is locked to `me.iyou.mobile` (or add a personal suffix if needed for your team).
   - Display Name is locked to `iyou_`.
   - **Personal Team Note:** The `com.apple.developer.associated-domains` entitlement is omitted by default so free Personal Team provisioning profiles sign immediately without capability provisioning errors. When ready for production deployment with a paid $99/year Apple Developer account, re-add `applinks:iyou.me` to `AppShell/iyou_mobile_swift.entitlements` and `project.yml`.
4. Select your connected iPhone from the scheme destination picker and click **Run (Cmd+R)**.
5. On your iPhone, if prompted: navigate to **Settings > General > VPN & Device Management** and tap **Trust [Your Apple ID]**.

---

## 5. URL Schemes & Universal Links

### Custom URL Schemes: `iyouauth://` & `iyoupair://`
- Configured in `AppShell/Info.plist` and `project.yml` under `CFBundleURLTypes`.
- Routes:
  - `iyouauth://sign?ch=<challenge_uuid>&url=<idp_origin>&next=<base64>`
  - `iyoupair://v1?salt=<hex>&nonce=<hex>&ct=<hex>` (encrypted desktop pairing)
  - `iyouhome://pair?frame_id=<uuid>&x25519=<hex>&nonce=<hex>&ver=1`

### Universal Links: `https://iyou.me/airlock/`
- Intercepts RFC-002 Airlock invite tokens (`https://iyou.me/airlock/?invite=<token>`) for offline capability inspection.
- When enrolled in the paid Apple Developer Program, re-enable `com.apple.developer.associated-domains` (`applinks:iyou.me`).

### Testing Out-of-Band Flows via iOS Simulator CLI
You can test deep links and Universal Links directly into a booted iOS Simulator using `simctl`:

```bash
# 1. Trigger an out-of-band authentication challenge (iyouauth://sign)
CHALLENGE_UUID=$(uuidgen)
NEXT_B64=$(echo -n "https://iyou.me/dashboard" | base64)
xcrun simctl openurl booted "iyouauth://sign?ch=${CHALLENGE_UUID}&url=https://idp.iyou.me&next=${NEXT_B64}"

# 2. Trigger an RFC-002 Sovereign Airlock Universal Link
xcrun simctl openurl booted "https://iyou.me/airlock/?invite=inv_sampleAirlockToken123"

# 3. Trigger an iyou_home Desktop Pairing QR (iyoupair://v1)
xcrun simctl openurl booted "iyoupair://v1?salt=0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20&nonce=0102030405060708090a0b0c&ct=deadbeefcafebabe"
```
When triggered, `iyou_mobile_app` receives the URL via `.onOpenURL` and routes it to `AppEnvironment.handleIntent(.handleScannedUri(...))`, presenting the corresponding approval or invite sheet.
