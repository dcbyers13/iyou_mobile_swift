# DEVELOPER GUIDE: iyou_mobile_swift

Welcome to `iyou_mobile_swift`, the native iOS Pocket Enclave and Sovereign Companion for the `iyou` ecosystem. This guide provides step-by-step instructions for engineers, including those new to iOS or Swift development.

---

## 1. Prerequisites & Environment Setup

### Required Tools
- **macOS Sonoma (14.0+) or macOS Sequoia (15.0+)**
- **Swift 6+ Toolchain:** Included with Command Line Tools or Xcode 16+.
- **Xcode 16+ (Optional for GUI / Required for iOS Simulator & Device Deployment):** Download from the Mac App Store or Apple Developer Portal.
- **XcodeGen (Optional):** Used to generate `.xcodeproj` files from `project.yml`.
  ```bash
  brew install xcodegen
  ```

### Verify Local Toolchain
```bash
swift --version
which xcodebuild
```

---

## 2. Architecture & Repository Structure

`iyou_mobile_swift` is strictly bifurcated into two layers:

```text
iyou_mobile_swift/
├── Package.swift                    # Swift Package Manager spec for IYouEnclaveCore
├── project.yml                      # XcodeGen spec for iOS SwiftUI app
├── Sources/
│   └── IYouEnclaveCore/             # Pure headless core (0 UIKit / 0 SwiftUI imports)
│       ├── Domain/                  # Models, MVI State, and Use Cases
│       └── Core/                    # Crypto actors, Network client, DeepLinkRouter
├── AppShell/                        # iOS SwiftUI Application Shell
│   ├── App/                         # Entrypoint (@main) and Composition Root (AppEnvironment)
│   ├── Security/                    # iOS Keychain (Security.framework) & LocalAuthentication (LAContext)
│   ├── Features/                    # Vault Dashboard, QR Scanner, Auth Prompt sheets
│   └── UI/Theme/                    # Dark slate ecosystem theme tokens
└── Tests/
    └── IYouEnclaveCoreTests/        # Unit & Concurrency test suite
```

### Why Pure Headless Core?
- **100% CLI Verification:** `IYouEnclaveCore` compiles and tests instantly on macOS CLI without launching Xcode or simulators.
- **1:1 Kotlin Parity:** Every domain model, MVI state, intent, and use case in `IYouEnclaveCore` mirrors directly into `iyou_mobile_kotlin` on Android.

---

## 3. Building & Testing from CLI

### Build Headless Core
```bash
cd ~/CODE_BASE/iyou_mobile_swift
swift build
```

### Run Unit Tests
```bash
swift test
```

All tests run under Swift 6 strict concurrency (`-strict-concurrency=complete`) with zero warnings.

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
   - Select your target: `IYouMobileApp`.
   - Under **Team**, select your `Personal Team` (e.g. `Jane Doe (Personal Team)`).
   - Bundle Identifier defaults to `me.iyou.mobile` (or customize if needed for personal prefix).
4. Select your connected iPhone from the scheme destination picker and click **Run (Cmd+R)**.
5. On your iPhone, if prompted: navigate to **Settings > General > VPN & Device Management** and tap **Trust [Your Apple ID]**.

---

## 5. Compiling `DidRust.xcframework` via UniFFI (`SEC-003`)

In production, all cryptographic operations (Ed25519 derivation, `did:key:` multicodec `0xed01` formatting, and RFC 8785 canonical JSON serialization) are executed inside `did_rust`.

### Submodule Pinning
Upstream commit pin: `1a7034a0965d53eeced6d1b1ff384de587ac9e0c`.

```bash
# Add submodule (when linking upstream repo)
git submodule add ssh://iyou@qnap:/share/homes/iyou/repos/did_rust.git Sources/did_rust
cd Sources/did_rust
git checkout 1a7034a0965d53eeced6d1b1ff384de587ac9e0c
```

### Building the XCFramework
UniFFI generates Swift bindings from `did_rust.udl`:
```bash
# Install cargo targets for Apple platforms
rustup target add aarch64-apple-ios            # Physical iOS devices
rustup target add aarch64-apple-ios-sim        # Apple Silicon Simulator
rustup target add x86_64-apple-ios             # Intel Simulator
rustup target add aarch64-apple-darwin         # macOS host

# Compile static libraries
cargo build --release --target aarch64-apple-ios
cargo build --release --target aarch64-apple-ios-sim

# Generate Swift bindings using uniffi-bindgen
cargo run --bin uniffi-bindgen generate src/did_rust.udl --language swift --out-dir Sources/IYouEnclaveCore/Generated

# Package xcframework using xcodebuild
xcodebuild -create-xcframework \
  -library target/aarch64-apple-ios/release/libdid_rust.a -headers include/ \
  -library target/aarch64-apple-ios-sim/release/libdid_rust.a -headers include/ \
  -output Frameworks/DidRust.xcframework
```

---

## 6. URL Schemes & Universal Links

### Custom URL Scheme: `iyouauth://`
- Configured in `AppShell/Info.plist` under `CFBundleURLTypes`.
- Routes:
  - `iyouauth://sign?ch=<challenge_uuid>&url=<idp_origin>&next=<base64>`
  - `iyouauth://pair?payload=<encrypted_seed_data>`

### Universal Links: `https://iyou.me/airlock/`
- Configured in `AppShell/iyou_mobile_swift.entitlements` under `com.apple.developer.associated-domains` (`applinks:iyou.me`).
- Intercepts RFC-002 Airlock invite tokens (`https://iyou.me/airlock/?invite=<token>`) for offline capability inspection.
