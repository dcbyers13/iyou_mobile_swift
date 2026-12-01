import SwiftUI
import CoreImage.CIFilterBuiltins
#if canImport(UIKit)
import UIKit
#endif
import iyou_enclave_core

/// Interactive pairing confirmation sheet for desktop-to-mobile seed synchronization.
/// Supports dual-mode transport: Online Nostr Relay Handshake with seamless Air-Gapped QR fallback.
public struct DesktopPairingSheetView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    
    public let initialPayloadUri: String
    @State private var activePayloadUri: String
    @State private var pin: String = ""
    @State private var isProcessing: Bool = false
    @State private var previewDid: String? = nil
    @State private var localError: String? = nil
    @State private var statusMessage: String? = nil
    @State private var isShowingScanner: Bool = false
    @State private var isScanningStep3: Bool = false
    
    // Dual-Mode State
    @State private var showOfflineCard: Bool = false
    @State private var offlineSession: MobilePairingSessionFfi? = nil
    @State private var copiedAckUri: Bool = false
    
    // §5.5 Safeguards
    @State private var hasConfirmedConsolidation: Bool = false
    @State private var isShowingExportBackupSheet: Bool = false
    
    private var hasExistingLocalVault: Bool {
        env.state.availablePersonas.contains { $0.didKey != "did:key:z6MkuUninitialized" } ||
        env.state.status != .uninitialized
    }
    
    private let handshakeService = PairingHandshakeService()
    private let router = DeepLinkRouter()
    
    public init(payloadUri: String = "") {
        self.initialPayloadUri = payloadUri
        _activePayloadUri = State(initialValue: payloadUri)
    }
    
    public var body: some View {
        NavigationStack {
            ZStack {
                EnclaveCanvasBackground(themeMode: env.state.themeMode, wallpaperURL: env.state.backgroundImageURL)
                
                ScrollView {
                    VStack(spacing: 22) {
                        // Emblem
                        ZStack {
                            Circle()
                                .fill(EcosystemTheme.enclaveAccentViolet.opacity(0.15))
                                .frame(width: 76, height: 76)
                            
                            Image(systemName: "desktopcomputer.and.arrow.down")
                                .font(.system(size: 38))
                                .foregroundStyle(EcosystemTheme.enclaveAccentViolet)
                        }
                        .padding(.top, 8)
                        
                        VStack(spacing: 6) {
                            Text("Link Mobile Enclave")
                                .font(.title3)
                                .fontWeight(.bold)
                                .foregroundStyle(EcosystemTheme.textPrimary)
                            
                            Text("Pair your physical iPhone with iyou_home desktop using instant relay signaling or air-gapped QR exchange.")
                                .font(.footnote)
                                .multilineTextAlignment(.center)
                                .foregroundStyle(EcosystemTheme.textSecondary)
                                .padding(.horizontal, 24)
                        }
                        
                        // STEP 1: Scan iyou_home QR Code
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("STEP 1: DESKTOP PAIRING QR")
                                    .font(.caption2)
                                    .fontWeight(.bold)
                                    .foregroundStyle(EcosystemTheme.textMuted)
                                Spacer()
                            }
                            
                            if activePayloadUri.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Button {
                                    isScanningStep3 = false
                                    isShowingScanner = true
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "qrcode.viewfinder")
                                            .font(.title3)
                                        Text("Scan iyou_home QR Code")
                                            .fontWeight(.semibold)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 14)
                                    .background(EcosystemTheme.enclaveAccentViolet)
                                    .foregroundStyle(.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .shadow(color: EcosystemTheme.enclaveAccentViolet.opacity(0.3), radius: 8, y: 3)
                                }
                            } else {
                                HStack(spacing: 10) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(EcosystemTheme.enclaveEmerald)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("QR Payload Captured")
                                            .font(.caption)
                                            .fontWeight(.bold)
                                            .foregroundStyle(EcosystemTheme.enclaveEmerald)
                                        Text(activePayloadUri)
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundStyle(EcosystemTheme.textSecondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    Spacer()
                                    Button("Rescan") {
                                        isScanningStep3 = false
                                        isShowingScanner = true
                                    }
                                    .font(.caption)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(env.accentColor)
                                }
                                .padding(12)
                                .background(EcosystemTheme.cardBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(EcosystemTheme.enclaveEmerald.opacity(0.4), lineWidth: 1)
                                )
                            }
                        }
                        .padding(.horizontal, 24)
                        
                        // STEP 2: 6-Character Verification Code / PIN
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("STEP 2: 6-CHARACTER VERIFICATION CODE")
                                    .font(.caption2)
                                    .fontWeight(.bold)
                                    .foregroundStyle(EcosystemTheme.textMuted)
                                Spacer()
                            }
                            
                            TextField("e.g. A6JD3R", text: $pin)
                                .font(.system(size: 26, weight: .bold, design: .monospaced))
                                .multilineTextAlignment(.center)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.characters)
                                .padding(12)
                                .background(EcosystemTheme.cardBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .foregroundStyle(EcosystemTheme.textPrimary)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                                )
                        }
                        .padding(.horizontal, 24)
                        
                        // Offline Step 2 Card (Air-Gapped Mode)
                        if showOfflineCard, let session = offlineSession {
                            VStack(spacing: 16) {
                                HStack {
                                    Image(systemName: "antenna.radiowaves.left.and.right.slash")
                                        .foregroundStyle(EcosystemTheme.enclaveAmber)
                                    Text("AIR-GAPPED QR RESPONSE (STEP 2)")
                                        .font(.caption2)
                                        .fontWeight(.bold)
                                        .foregroundStyle(EcosystemTheme.enclaveAmber)
                                    Spacer()
                                }
                                
                                Text("Hold this QR code up to your desktop webcam to return the ephemeral X25519 public key.")
                                    .font(.caption)
                                    .foregroundStyle(EcosystemTheme.textSecondary)
                                    .multilineTextAlignment(.leading)
                                
                                if let qrImage = renderQrImage(from: session.ackUri) {
                                    qrImage
                                        .interpolation(.none)
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                        .frame(width: 200, height: 200)
                                        .padding(10)
                                        .background(Color.white)
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                        .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
                                }
                                
                                HStack(spacing: 10) {
                                    Button {
                                        #if canImport(UIKit)
                                        UIPasteboard.general.string = session.ackUri
                                        #endif
                                        copiedAckUri = true
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                            copiedAckUri = false
                                        }
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: copiedAckUri ? "checkmark" : "doc.on.doc")
                                            Text(copiedAckUri ? "Copied URI" : "Copy Response URI")
                                                .font(.caption)
                                                .fontWeight(.semibold)
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(10)
                                        .background(EcosystemTheme.cardBackground)
                                        .foregroundStyle(copiedAckUri ? EcosystemTheme.enclaveEmerald : EcosystemTheme.textPrimary)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8)
                                                .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                                        )
                                    }
                                    
                                    Button {
                                        isScanningStep3 = true
                                        isShowingScanner = true
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "qrcode.viewfinder")
                                            Text("Scan Step 3 Sealed QR")
                                                .font(.caption)
                                                .fontWeight(.semibold)
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(10)
                                        .background(EcosystemTheme.enclaveAccentViolet)
                                        .foregroundStyle(.white)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                    }
                                }
                            }
                            .padding()
                            .background(EcosystemTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14)
                                    .stroke(EcosystemTheme.enclaveAmber.opacity(0.4), lineWidth: 1)
                            )
                            .padding(.horizontal, 24)
                        }
                        
                        // §5.5 Custody Distinction & Consolidation Safeguards
                        custodyDistinctionCard
                        
                        if hasExistingLocalVault {
                            consolidationSafeguardCard
                        }
                        
                        // Status Message
                        if let statusMsg = statusMessage {
                            HStack(spacing: 8) {
                                ProgressView()
                                    .tint(EcosystemTheme.enclaveAccentViolet)
                                Text(statusMsg)
                                    .font(.caption)
                                    .foregroundStyle(env.accentColor)
                            }
                            .padding(.horizontal, 24)
                        }
                        
                        // Error Display
                        if let err = localError ?? env.state.error?.localizedDescription {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(EcosystemTheme.enclaveRose)
                                    .padding(.top, 2)
                                Text(err)
                                    .font(.caption)
                                    .foregroundStyle(EcosystemTheme.enclaveRose)
                                    .multilineTextAlignment(.leading)
                            }
                            .padding(.horizontal, 24)
                        }
                        
                        // Action Buttons
                        VStack(spacing: 12) {
                            Button {
                                initiatePairing()
                            } label: {
                                HStack {
                                    if isProcessing {
                                        ProgressView()
                                            .tint(.white)
                                            .padding(.trailing, 4)
                                    } else {
                                        Image(systemName: "key.fill")
                                    }
                                    Text(showOfflineCard ? "Retry Relay Link" : "Pair & Link Enclave")
                                        .fontWeight(.semibold)
                                }
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(
                                    isActionDisabled
                                        ? EcosystemTheme.textMuted
                                        : EcosystemTheme.enclaveEmerald
                                )
                                .foregroundStyle(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                            .keyboardShortcut(.defaultAction)
                            .disabled(isActionDisabled || isProcessing)
                            
                            if !showOfflineCard {
                                Button {
                                    initiateOfflineMode()
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "qrcode")
                                        Text("Air-Gapped / Offline QR")
                                            .font(.footnote)
                                            .fontWeight(.semibold)
                                    }
                                    .foregroundStyle(env.accentColor)
                                }
                                .disabled(isActionDisabled || isProcessing)
                            }
                            
                            Button {
                                Task {
                                    await env.handleIntent(.dismissPairing)
                                    dismiss()
                                }
                            } label: {
                                Text("Cancel")
                                    .fontWeight(.semibold)
                                    .frame(maxWidth: .infinity)
                                    .padding()
                                    .background(EcosystemTheme.cardBackground)
                                    .foregroundStyle(EcosystemTheme.textSecondary)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                                    )
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.top, 8)
                        .padding(.bottom, 16)
                    }
                }
            }
            .navigationTitle("Desktop Pairing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(EcosystemTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        Task {
                            await env.handleIntent(.dismissPairing)
                            dismiss()
                        }
                    }
                    .foregroundStyle(env.accentColor)
                    .keyboardShortcut(.cancelAction)
                }
            }
            .tint(env.accentColor)
            .sheet(isPresented: $isShowingScanner) {
                QRScannerSheetView { scannedString in
                    if isScanningStep3 {
                        isShowingScanner = false
                        handleScannedStep3Payload(scannedString)
                    } else {
                        activePayloadUri = scannedString
                        localError = nil
                        isShowingScanner = false
                    }
                }
                .environment(env)
            }
            .sheet(isPresented: $isShowingExportBackupSheet) {
                VaultBackupMigrationSheet()
                    .environment(env)
            }
        }
    }
    
    private var isActionDisabled: Bool {
        activePayloadUri.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        pin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        (hasExistingLocalVault && !hasConfirmedConsolidation)
    }
    
    private func renderQrImage(from text: String) -> Image? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        guard let cgImg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        #if canImport(UIKit)
        return Image(uiImage: UIImage(cgImage: cgImg))
        #else
        return nil
        #endif
    }
    
    private func initiatePairing() {
        let cleanUri = activePayloadUri.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPin = pin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !cleanUri.isEmpty else {
            localError = EnclaveError.missingPairingPayload.localizedDescription
            return
        }
        guard !cleanPin.isEmpty else {
            localError = EnclaveError.invalidPairingPin.localizedDescription
            return
        }
        if hasExistingLocalVault && !hasConfirmedConsolidation {
            localError = "Please confirm that you understand this replaces your existing local identity, or export a backup first."
            return
        }
        
        isProcessing = true
        localError = nil
        statusMessage = "Authenticating hardware biometrics..."
        
        Task {
            // Fresh biometric/hardware re-authentication per §5.5.1
            do {
                let freshAuth = try await env.authenticator.authenticate(reason: "Authorize full root seed custody pairing with iyou_home")
                guard freshAuth else {
                    localError = "Biometric authentication required to ingest full root seed pairing manifest"
                    isProcessing = false
                    statusMessage = nil
                    return
                }
            } catch {
                localError = "Hardware authentication failed: \(error.localizedDescription)"
                isProcessing = false
                statusMessage = nil
                return
            }
            
            statusMessage = "Starting mobile pairing session..."
            // Check if activePayloadUri is Frame 1 format
            if let url = URL(string: cleanUri),
               let route = try? router.parse(url: url),
               case .pairingFrame1(let frame) = route {
                await executeDualModeRelayHandshake(frame: frame, cleanPin: cleanPin)
            } else {
                // Fallback to direct single-frame decryption
                await executeDirectDecryption(cleanUri: cleanUri, cleanPin: cleanPin)
            }
        }
    }
    
    private func initiateOfflineMode() {
        let cleanUri = activePayloadUri.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPin = pin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        
        guard let url = URL(string: cleanUri),
              let route = try? router.parse(url: url),
              case .pairingFrame1(let frame) = route else {
            localError = "Please scan a valid iyou_home Frame 1 pairing QR code first."
            return
        }
        
        do {
            let tempDid = env.state.activePersona.didKey != "did:key:z6MkuUninitialized"
                ? env.state.activePersona.didKey
                : "did:key:z6MkuMobileCompanion"
            let session = try env.cryptoBridge.beginMobilePairing(
                frameId: frame.frameId,
                deviceDid: tempDid,
                deviceName: "iPhone",
                verificationCode: cleanPin
            )
            self.offlineSession = session
            self.showOfflineCard = true
            self.localError = nil
            self.statusMessage = nil
        } catch {
            localError = error.localizedDescription
        }
    }
    
    private func executeDualModeRelayHandshake(frame: DesktopPairingFrame, cleanPin: String) async {
        do {
            let tempDid = env.state.activePersona.didKey != "did:key:z6MkuUninitialized"
                ? env.state.activePersona.didKey
                : "did:key:z6MkuMobileCompanion"
            let deviceName = "iPhone"
            
            let session = try env.cryptoBridge.beginMobilePairing(
                frameId: frame.frameId,
                deviceDid: tempDid,
                deviceName: deviceName,
                verificationCode: cleanPin
            )
            self.offlineSession = session
            
            statusMessage = "Connecting to relay.iyou.me (4s timeout)..."
            
            let sealedEnvelope = try await handshakeService.attemptRelayHandshake(
                relayUrl: frame.relayUrl,
                frameId: frame.frameId,
                session: session,
                deviceDid: tempDid,
                deviceName: deviceName,
                verificationCode: cleanPin,
                timeoutSeconds: 4.0,
                cryptoBridge: env.cryptoBridge
            )
            
            statusMessage = "Relay envelope received. Decrypting root seed..."
            
            let sealedJson = "{\"frame_id\":\"\(sealedEnvelope.frameId)\",\"device_did\":\"\(sealedEnvelope.deviceDid)\",\"iv_b64\":\"\(sealedEnvelope.ivB64)\",\"ciphertext_b64\":\"\(sealedEnvelope.ciphertextB64)\"}"
            
            let manifest = try env.cryptoBridge.completeMobilePairing(
                sessionId: session.sessionId,
                desktopX25519PubHex: frame.desktopX25519Hex,
                desktopNonceHex: frame.nonceHex,
                deviceDid: tempDid,
                sealedPayload: sealedJson
            )
            
            let pairedHomeDid = frame.homeDid ?? "iyou_home:\(frame.desktopX25519Hex.prefix(16))"
            await sealDecryptedManifest(manifest, pairedHomeDeviceDid: pairedHomeDid)
        } catch {
            isProcessing = false
            statusMessage = nil
            showOfflineCard = true
            localError = "Relay unreachable or timed out (4s). Switched to Air-Gapped QR Mode."
        }
    }
    
    private func handleScannedStep3Payload(_ sealedPayload: String) {
        guard let session = offlineSession else {
            localError = "No active pairing session found. Please restart pairing."
            return
        }
        let cleanUri = activePayloadUri.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: cleanUri),
              let route = try? router.parse(url: url),
              case .pairingFrame1(let frame) = route else {
            localError = "Missing Frame 1 parameters"
            return
        }
        
        if hasExistingLocalVault && !hasConfirmedConsolidation {
            localError = "Please confirm that you understand this replaces your existing local identity, or export a backup first."
            return
        }
        
        isProcessing = true
        statusMessage = "Authenticating biometrics to ingest sealed seed..."
        
        Task {
            do {
                let freshAuth = try await env.authenticator.authenticate(reason: "Authorize ingesting sealed root seed from iyou_home")
                guard freshAuth else {
                    localError = "Biometric authentication required to ingest sealed root seed"
                    isProcessing = false
                    statusMessage = nil
                    return
                }
            } catch {
                localError = "Hardware authentication failed: \(error.localizedDescription)"
                isProcessing = false
                statusMessage = nil
                return
            }
            
            do {
                let tempDid = env.state.activePersona.didKey != "did:key:z6MkuUninitialized"
                    ? env.state.activePersona.didKey
                    : "did:key:z6MkuMobileCompanion"
                
                let manifest = try env.cryptoBridge.completeMobilePairing(
                    sessionId: session.sessionId,
                    desktopX25519PubHex: frame.desktopX25519Hex,
                    desktopNonceHex: frame.nonceHex,
                    deviceDid: tempDid,
                    sealedPayload: sealedPayload.trimmingCharacters(in: .whitespacesAndNewlines)
                )
                let pairedHomeDid = frame.homeDid ?? "iyou_home:\(frame.desktopX25519Hex.prefix(16))"
                await sealDecryptedManifest(manifest, pairedHomeDeviceDid: pairedHomeDid)
            } catch {
                isProcessing = false
                statusMessage = nil
                localError = "Step 3 decryption failed: \(error.localizedDescription)"
            }
        }
    }
    
    private func executeDirectDecryption(cleanUri: String, cleanPin: String) async {
        do {
            let decryptedBytes = try env.cryptoBridge.decryptPairingPayload(payloadUri: cleanUri, pin: cleanPin)
            await sealDecryptedSeed(bytes: decryptedBytes)
        } catch {
            isProcessing = false
            statusMessage = nil
            localError = error.localizedDescription
        }
    }
    
    private func sealDecryptedManifest(_ manifest: PairedVaultManifestFfi, pairedHomeDeviceDid: String? = nil) async {
        statusMessage = "Sealing into Hardware Keychain & hydrating manifest..."
        do {
            try await env.store.importManifest(manifest, pairedHomeDeviceDid: pairedHomeDeviceDid)
            env.state = await env.store.getState()
            isProcessing = false
            statusMessage = nil
            dismiss()
        } catch {
            isProcessing = false
            statusMessage = nil
            localError = "Failed to import manifest: \(error.localizedDescription)"
        }
    }
    
    private func sealDecryptedSeed(bytes: [UInt8]) async {
        statusMessage = "Sealing into Hardware Keychain..."
        await env.handleIntent(.importSeedBytes(bytes))
        isProcessing = false
        statusMessage = nil
        
        if env.state.error == nil {
            dismiss()
        }
    }
    
    // MARK: - Custody Distinction Card (§5.5.1)
    
    private var custodyDistinctionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "shield.lefthalf.filled")
                    .foregroundStyle(EcosystemTheme.enclaveAmber)
                Text("PAIRING TRUST BOUNDARY (SPEC §5.5)")
                    .font(.caption2)
                    .fontWeight(.bold)
                    .foregroundStyle(EcosystemTheme.enclaveAmber)
            }
            
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(EcosystemTheme.enclaveEmerald)
                        .font(.caption)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Full Companion Pairing (PairingManifestV2)")
                            .font(.caption)
                            .fontWeight(.bold)
                            .foregroundStyle(EcosystemTheme.textPrimary)
                        Text("Transfers 32-byte root seed custody, granting full multi-device mirror status with Level 0 Anchor derivation access.")
                            .font(.caption2)
                            .foregroundStyle(EcosystemTheme.textSecondary)
                    }
                }
                
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(EcosystemTheme.slate300)
                        .font(.caption)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Dependent Leaf (RFC-005) vs. Auth (iyouauth)")
                            .font(.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(EcosystemTheme.slate300)
                        Text("Dependent leaves hold non-custodial child keypairs; out-of-band login signs single-use challenges with zero seed transfer.")
                            .font(.caption2)
                            .foregroundStyle(EcosystemTheme.textSecondary)
                    }
                }
            }
        }
        .padding()
        .background(EcosystemTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
        )
        .padding(.horizontal, 24)
    }

    // MARK: - Consolidation Safeguard Card (§5.5.2)
    
    private var consolidationSafeguardCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(EcosystemTheme.enclaveRose)
                Text("CONSOLIDATE WITH IYOU_HOME (§5.5.2)")
                    .font(.caption2)
                    .fontWeight(.bold)
                    .foregroundStyle(EcosystemTheme.enclaveRose)
            }
            
            Text("Adopting iyou_home's canonical root replaces this device's existing local root seed. Sovereign privacy is achieved through derived Level 2+ personas under a single root rather than fragmented standalone roots.")
                .font(.caption2)
                .foregroundStyle(EcosystemTheme.textSecondary)
            
            Button {
                isShowingExportBackupSheet = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.doc.fill")
                    Text("Export .iyoubackup First")
                        .font(.caption)
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(8)
                .background(EcosystemTheme.cardBackground)
                .foregroundStyle(env.accentColor)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(env.accentColor.opacity(0.5), lineWidth: 1)
                )
            }
            
            Toggle(isOn: $hasConfirmedConsolidation) {
                Text("I understand this replaces my existing local identity")
                    .font(.caption2)
                    .fontWeight(.semibold)
                    .foregroundStyle(EcosystemTheme.textPrimary)
            }
            .toggleStyle(SwitchToggleStyle(tint: env.accentColor))
        }
        .padding()
        .background(EcosystemTheme.enclaveRose.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(EcosystemTheme.enclaveRose.opacity(0.4), lineWidth: 1)
        )
        .padding(.horizontal, 24)
    }
}
