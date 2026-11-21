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
    
    private let handshakeService = PairingHandshakeService()
    private let router = DeepLinkRouter()
    
    public init(payloadUri: String = "") {
        self.initialPayloadUri = payloadUri
        _activePayloadUri = State(initialValue: payloadUri)
    }
    
    public var body: some View {
        NavigationStack {
            ZStack {
                EcosystemTheme.canvasBackground
                    .ignoresSafeArea()
                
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
                                    .foregroundStyle(EcosystemTheme.enclaveAccentBlue)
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
                        
                        // Status Message
                        if let statusMsg = statusMessage {
                            HStack(spacing: 8) {
                                ProgressView()
                                    .tint(EcosystemTheme.enclaveAccentViolet)
                                Text(statusMsg)
                                    .font(.caption)
                                    .foregroundStyle(EcosystemTheme.enclaveAccentBlue)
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
                                    .foregroundStyle(EcosystemTheme.enclaveAccentBlue)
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
                    .foregroundStyle(EcosystemTheme.enclaveAccentViolet)
                    .keyboardShortcut(.cancelAction)
                }
            }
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
        }
    }
    
    private var isActionDisabled: Bool {
        activePayloadUri.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        pin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
        
        isProcessing = true
        localError = nil
        statusMessage = "Starting mobile pairing session..."
        
        Task {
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
            
            await sealDecryptedManifest(manifest)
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
        
        isProcessing = true
        statusMessage = "Decrypting sealed seed from Frame 3 QR..."
        
        Task {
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
                await sealDecryptedManifest(manifest)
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
    
    private func sealDecryptedManifest(_ manifest: PairedVaultManifestFfi) async {
        statusMessage = "Sealing into Hardware Keychain & hydrating manifest..."
        do {
            try await env.store.importManifest(manifest)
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
}
