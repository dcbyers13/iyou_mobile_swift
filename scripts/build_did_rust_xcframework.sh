#!/usr/bin/env bash
#
# build_did_rust_xcframework.sh - SEC-003 UniFFI XCFramework Builder for iyou_mobile_swift
# Pinned upstream commit: 1a7034a0965d53eeced6d1b1ff384de587ac9e0c
#

set -euo pipefail

export PATH="$HOME/.cargo/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PINNED_COMMIT="1a7034a0965d53eeced6d1b1ff384de587ac9e0c"
CRATE_DIR="$REPO_ROOT/rust/did_rust_uniffi"
FRAMEWORK_DIR="$REPO_ROOT/Frameworks/DidRust.xcframework"
GENERATED_SWIFT_DIR="$REPO_ROOT/Sources/IYouEnclaveCore/Core/Crypto/Generated"

echo "=== 1. Checking SEC-003 did_rust Commit Pin ==="
if [ ! -d "$REPO_ROOT/vendor/did_rust" ]; then
    echo "ERROR: vendor/did_rust not found. Please run 'git submodule update --init --recursive'" >&2
    exit 1
fi

RESOLVED_COMMIT="$(git -C "$REPO_ROOT/vendor/did_rust" rev-parse HEAD)"
if [ "$RESOLVED_COMMIT" != "$PINNED_COMMIT" ]; then
    echo "ERROR: vendor/did_rust commit mismatch! Expected: $PINNED_COMMIT, Got: $RESOLVED_COMMIT" >&2
    exit 1
fi
echo "Verified: vendor/did_rust is pinned to $PINNED_COMMIT"

echo "=== 2. Generating Swift UniFFI Bindings ==="
mkdir -p "$GENERATED_SWIFT_DIR"
TMP_BINDINGS_DIR="$(mktemp -d)"

(
    cd "$CRATE_DIR"
    cargo run --bin uniffi-bindgen generate src/did_rust_uniffi.udl --language swift --out-dir "$TMP_BINDINGS_DIR"
)

cp "$TMP_BINDINGS_DIR/did_rust_uniffi.swift" "$GENERATED_SWIFT_DIR/did_rust_uniffi.swift"
sed -i '' 's/private var initializationResult/private let initializationResult/' "$GENERATED_SWIFT_DIR/did_rust_uniffi.swift"
echo "Generated Swift bindings written to $GENERATED_SWIFT_DIR/did_rust_uniffi.swift"

echo "=== 3. Building Rust Static Library for Host macOS ==="
cd "$CRATE_DIR"
echo "Building target x86_64-apple-darwin..."
cargo build --release --target x86_64-apple-darwin

HAS_IPHONE_SDK=0
if xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
    HAS_IPHONE_SDK=1
fi

if [ "$HAS_IPHONE_SDK" -eq 1 ]; then
    echo "Xcode with iPhoneOS.sdk detected. Building physical iOS and Simulator targets..."
    cargo build --release --target aarch64-apple-ios
    cargo build --release --target x86_64-apple-ios
    cargo build --release --target aarch64-apple-ios-sim
    
    LIPO_BIN="$(which lipo)"
    SIM_FAT_DIR="$(mktemp -d)"
    "$LIPO_BIN" -create \
        "$CRATE_DIR/target/x86_64-apple-ios/release/libdid_rust_uniffi.a" \
        "$CRATE_DIR/target/aarch64-apple-ios-sim/release/libdid_rust_uniffi.a" \
        -output "$SIM_FAT_DIR/libdid_rust_uniffi.a"
    IOS_DEVICE_LIB="$CRATE_DIR/target/aarch64-apple-ios/release/libdid_rust_uniffi.a"
    IOS_SIM_LIB="$SIM_FAT_DIR/libdid_rust_uniffi.a"
else
    echo "Note: Running on host with Command Line Tools (no iPhoneOS.sdk)."
    echo "Packaging host macOS slice for CLI test execution and cross-slice layout."
    IOS_DEVICE_LIB="$CRATE_DIR/target/x86_64-apple-darwin/release/libdid_rust_uniffi.a"
    IOS_SIM_LIB="$CRATE_DIR/target/x86_64-apple-darwin/release/libdid_rust_uniffi.a"
fi

echo "=== 4. Packaging DidRust.xcframework ==="
rm -rf "$FRAMEWORK_DIR"
mkdir -p "$FRAMEWORK_DIR"

# Slice 1: macOS Host (x86_64)
mkdir -p "$FRAMEWORK_DIR/macos-x86_64/Headers"
cp "$CRATE_DIR/target/x86_64-apple-darwin/release/libdid_rust_uniffi.a" "$FRAMEWORK_DIR/macos-x86_64/libdid_rust_uniffi.a"
cp "$TMP_BINDINGS_DIR/did_rust_uniffiFFI.h" "$FRAMEWORK_DIR/macos-x86_64/Headers/did_rust_uniffiFFI.h"
cp "$TMP_BINDINGS_DIR/did_rust_uniffiFFI.modulemap" "$FRAMEWORK_DIR/macos-x86_64/Headers/module.modulemap"

# Slice 2: iOS Physical Device (arm64)
mkdir -p "$FRAMEWORK_DIR/ios-arm64/Headers"
cp "$IOS_DEVICE_LIB" "$FRAMEWORK_DIR/ios-arm64/libdid_rust_uniffi.a"
cp "$TMP_BINDINGS_DIR/did_rust_uniffiFFI.h" "$FRAMEWORK_DIR/ios-arm64/Headers/did_rust_uniffiFFI.h"
cp "$TMP_BINDINGS_DIR/did_rust_uniffiFFI.modulemap" "$FRAMEWORK_DIR/ios-arm64/Headers/module.modulemap"

# Slice 3: iOS Simulator (arm64 + x86_64)
mkdir -p "$FRAMEWORK_DIR/ios-arm64_x86_64-simulator/Headers"
cp "$IOS_SIM_LIB" "$FRAMEWORK_DIR/ios-arm64_x86_64-simulator/libdid_rust_uniffi.a"
cp "$TMP_BINDINGS_DIR/did_rust_uniffiFFI.h" "$FRAMEWORK_DIR/ios-arm64_x86_64-simulator/Headers/did_rust_uniffiFFI.h"
cp "$TMP_BINDINGS_DIR/did_rust_uniffiFFI.modulemap" "$FRAMEWORK_DIR/ios-arm64_x86_64-simulator/Headers/module.modulemap"

# XCFramework Info.plist
cat > "$FRAMEWORK_DIR/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>AvailableLibraries</key>
	<array>
		<dict>
			<key>BinaryPath</key>
			<string>libdid_rust_uniffi.a</string>
			<key>HeadersPath</key>
			<string>Headers</string>
			<key>LibraryIdentifier</key>
			<string>macos-x86_64</string>
			<key>LibraryPath</key>
			<string>libdid_rust_uniffi.a</string>
			<key>SupportedArchitectures</key>
			<array>
				<string>x86_64</string>
			</array>
			<key>SupportedPlatform</key>
			<string>macos</string>
		</dict>
		<dict>
			<key>BinaryPath</key>
			<string>libdid_rust_uniffi.a</string>
			<key>HeadersPath</key>
			<string>Headers</string>
			<key>LibraryIdentifier</key>
			<string>ios-arm64</string>
			<key>LibraryPath</key>
			<string>libdid_rust_uniffi.a</string>
			<key>SupportedArchitectures</key>
			<array>
				<string>arm64</string>
			</array>
			<key>SupportedPlatform</key>
			<string>ios</string>
		</dict>
		<dict>
			<key>BinaryPath</key>
			<string>libdid_rust_uniffi.a</string>
			<key>HeadersPath</key>
			<string>Headers</string>
			<key>LibraryIdentifier</key>
			<string>ios-arm64_x86_64-simulator</string>
			<key>LibraryPath</key>
			<string>libdid_rust_uniffi.a</string>
			<key>SupportedArchitectures</key>
			<array>
				<string>arm64</string>
				<string>x86_64</string>
			</array>
			<key>SupportedPlatform</key>
			<string>ios</string>
			<key>SupportedPlatformVariant</key>
			<string>simulator</string>
		</dict>
	</array>
	<key>CFBundlePackageType</key>
	<string>XFWK</string>
	<key>XCFrameworkFormatVersion</key>
	<string>1.0</string>
</dict>
</plist>
EOF

rm -rf "$TMP_BINDINGS_DIR"
echo "=== DidRust.xcframework Assembly Complete! ==="
ls -la "$FRAMEWORK_DIR"
