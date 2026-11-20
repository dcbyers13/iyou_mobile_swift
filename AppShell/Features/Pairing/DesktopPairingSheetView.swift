import SwiftUI
import IYouEnclaveCore

/// Interactive pairing confirmation sheet for desktop-to-mobile seed synchronization.
public struct DesktopPairingSheetView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    
    public let payloadUri: String
    @State private var pin: String = ""
    @State private var isProcessing: Bool = false
    @State private var previewDid: String? = nil
    @State private var localError: String? = nil
    
    public init(payloadUri: String) {
        self.payloadUri = payloadUri
    }
    
    public var body: some View {
        NavigationStack {
            ZStack {
                EcosystemTheme.canvasBackground
                    .ignoresSafeArea()
                
                VStack(spacing: 24) {
                    // Emblem
                    ZStack {
                        Circle()
                            .fill(EcosystemTheme.enclaveAccentViolet.opacity(0.15))
                            .frame(width: 80, height: 80)
                        
                        Image(systemName: "desktopcomputer.and.arrow.down")
                            .font(.system(size: 40))
                            .foregroundStyle(EcosystemTheme.enclaveAccentViolet)
                    }
                    .padding(.top, 12)
                    
                    VStack(spacing: 6) {
                        Text("Link Mobile Enclave")
                            .font(.title3)
                            .fontWeight(.bold)
                            .foregroundStyle(EcosystemTheme.textPrimary)
                        
                        Text("Enter the 6-character verification code shown on your iyou_home desktop.")
                            .font(.footnote)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(EcosystemTheme.textSecondary)
                            .padding(.horizontal, 24)
                    }
                    
                    // PIN Entry Box
                    VStack(spacing: 12) {
                        Text("DESKTOP PAIRING PIN")
                            .font(.caption2)
                            .fontWeight(.bold)
                            .foregroundStyle(EcosystemTheme.textMuted)
                        
                        TextField("e.g. 8K4N2P", text: $pin)
                            .font(.system(size: 28, weight: .bold, design: .monospaced))
                            .multilineTextAlignment(.center)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.characters)
                            .padding(14)
                            .background(EcosystemTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .foregroundStyle(EcosystemTheme.textPrimary)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                            )
                            .padding(.horizontal, 32)
                    }
                    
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
                        .padding(.horizontal)
                    }
                    
                    // Error Display
                    if let err = localError ?? env.state.error?.description {
                        HStack {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(EcosystemTheme.enclaveRose)
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(EcosystemTheme.enclaveRose)
                        }
                        .padding(.horizontal)
                    }
                    
                    Spacer()
                    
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
                                pin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? EcosystemTheme.textMuted
                                    : EcosystemTheme.enclaveAccentViolet
                            )
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .disabled(pin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isProcessing)
                        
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
                    .padding(.horizontal)
                    .padding(.bottom, 16)
                }
            }
            .navigationTitle("Desktop Pairing")
            .navigationBarTitleDisplayMode(.inline)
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
        }
    }
    
    private func confirmPairing() {
        let cleanPin = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPin.isEmpty else { return }
        
        isProcessing = true
        localError = nil
        
        Task {
            // First attempt decryption to give immediate UI feedback
            do {
                let decryptedBytes = try env.cryptoBridge.decryptPairingPayload(payloadUri: payloadUri, pin: cleanPin)
                let seedBuffer = SecureSeedBuffer(bytes: decryptedBytes)
                let persona = try env.cryptoBridge.derivePersona(rootSeed: seedBuffer, index: 1)
                previewDid = persona.didKey
                
                // Now dispatch to EnclaveStore to seal in Keychain
                await env.handleIntent(.pairDesktop(payloadUri: payloadUri, pin: cleanPin))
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
