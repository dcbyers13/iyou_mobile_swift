import SwiftUI
import IYouEnclaveCore

/// Interactive pairing confirmation sheet for desktop-to-mobile seed synchronization.
public struct DesktopPairingSheetView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    
    public let initialPayloadUri: String
    @State private var activePayloadUri: String
    @State private var pin: String = ""
    @State private var isProcessing: Bool = false
    @State private var previewDid: String? = nil
    @State private var localError: String? = nil
    @State private var isShowingScanner: Bool = false
    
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
                            
                            Text("Pair your physical iPhone with iyou_home desktop using your offline QR code and 6-character PIN.")
                                .font(.footnote)
                                .multilineTextAlignment(.center)
                                .foregroundStyle(EcosystemTheme.textSecondary)
                                .padding(.horizontal, 24)
                        }
                        
                        // STEP 1: Scan iyou_home QR Code
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("STEP 1: PAIRING QR CODE")
                                    .font(.caption2)
                                    .fontWeight(.bold)
                                    .foregroundStyle(EcosystemTheme.textMuted)
                                Spacer()
                            }
                            
                            if activePayloadUri.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Button {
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
                                Text("STEP 2: VERIFICATION CODE")
                                    .font(.caption2)
                                    .fontWeight(.bold)
                                    .foregroundStyle(EcosystemTheme.textMuted)
                                Spacer()
                            }
                            
                            TextField("e.g. VFGDS7", text: $pin)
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
                        
                        // Preview Persona if Decrypted
                        if let previewDid {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Image(systemName: "checkmark.shield.fill")
                                        .foregroundStyle(EcosystemTheme.enclaveEmerald)
                                    Text("DECRYPTED LEVEL 1 PERSONA")
                                        .font(.caption2)
                                        .fontWeight(.bold)
                                        .foregroundStyle(EcosystemTheme.enclaveEmerald)
                                }
                                Text(previewDid)
                                    .font(.system(.footnote, design: .monospaced))
                                    .foregroundStyle(EcosystemTheme.textPrimary)
                                    .lineLimit(2)
                            }
                            .padding()
                            .background(EcosystemTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(EcosystemTheme.enclaveEmerald.opacity(0.5), lineWidth: 1)
                            )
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
                                confirmPairing()
                            } label: {
                                HStack {
                                    if isProcessing {
                                        ProgressView()
                                            .tint(.white)
                                            .padding(.trailing, 4)
                                    } else {
                                        Image(systemName: "key.fill")
                                    }
                                    Text("Seal into Hardware Keychain")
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
                            .disabled(isActionDisabled || isProcessing)
                            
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
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        Task {
                            await env.handleIntent(.dismissPairing)
                            dismiss()
                        }
                    }
                    .foregroundStyle(EcosystemTheme.enclaveAccentViolet)
                }
            }
            .sheet(isPresented: $isShowingScanner) {
                QRScannerSheetView { scannedString in
                    activePayloadUri = scannedString
                    localError = nil
                    isShowingScanner = false
                }
                .environment(env)
            }
        }
    }
    
    private var isActionDisabled: Bool {
        activePayloadUri.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        pin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    
    private func confirmPairing() {
        let cleanUri = activePayloadUri.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUri.isEmpty else {
            localError = EnclaveError.missingPairingPayload.localizedDescription
            return
        }
        
        let cleanPin = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPin.isEmpty else {
            localError = EnclaveError.invalidPairingPin.localizedDescription
            return
        }
        
        isProcessing = true
        localError = nil
        
        Task {
            do {
                let decryptedBytes = try env.cryptoBridge.decryptPairingPayload(payloadUri: cleanUri, pin: cleanPin)
                let seedBuffer = SecureSeedBuffer(bytes: decryptedBytes)
                let persona = try env.cryptoBridge.derivePersona(rootSeed: seedBuffer, index: 1)
                previewDid = persona.didKey
                
                await env.handleIntent(.pairDesktop(payloadUri: cleanUri, pin: cleanPin))
                isProcessing = false
                
                if env.state.error == nil {
                    dismiss()
                }
            } catch {
                isProcessing = false
                localError = error.localizedDescription
            }
        }
    }
}
