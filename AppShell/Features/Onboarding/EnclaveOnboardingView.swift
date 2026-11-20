import SwiftUI
import IYouEnclaveCore

/// First-boot onboarding view presented when no hardware seed exists in the iOS Keychain.
public struct EnclaveOnboardingView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var isCreating = false
    @State private var showingPairingSheet = false
    @State private var showingScanner = false
    
    public init() {}
    
    public var body: some View {
        NavigationStack {
            ZStack {
                EcosystemTheme.canvasBackground
                    .ignoresSafeArea()
                
                VStack(spacing: 32) {
                    Spacer()
                    
                    // Enclave Shield Emblem
                    ZStack {
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [
                                        EcosystemTheme.enclaveAccentBlue.opacity(0.3),
                                        Color.clear
                                    ],
                                    center: .center,
                                    startRadius: 20,
                                    endRadius: 90
                                )
                            )
                            .frame(width: 180, height: 180)
                        
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 72))
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [
                                        EcosystemTheme.enclaveAccentBlue,
                                        EcosystemTheme.enclaveAccentViolet
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    }
                    
                    // Title & Description
                    VStack(spacing: 8) {
                        Text("iyou pocket enclave")
                            .font(.title2)
                            .fontWeight(.bold)
                            .foregroundStyle(EcosystemTheme.textPrimary)
                        
                        Text("Sovereign hardware-backed identity companion & out-of-band authenticator.")
                            .font(.footnote)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(EcosystemTheme.textSecondary)
                            .padding(.horizontal, 32)
                    }
                    
                    // Architectural Highlights
                    VStack(spacing: 14) {
                        FeatureRow(
                            icon: "key.fill",
                            title: "Hardware Key Custody",
                            description: "32-byte Ed25519 root seed sealed in iOS Keychain with biometrics."
                        )
                        FeatureRow(
                            icon: "person.crop.circle.badge.checkmark",
                            title: "Project Zero Personas",
                            description: "Root Anchor (L0) air-gapped; Public Persona (L1) signs OOB challenges."
                        )
                        FeatureRow(
                            icon: "cpu.fill",
                            title: "Zero Custom Crypto",
                            description: "Upstream did_rust engine executes canonical W3C presentation signing."
                        )
                    }
                    .padding()
                    .background(EcosystemTheme.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16)
                            .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                    )
                    .padding(.horizontal)
                    
                    Spacer()
                    
                    // Action Buttons
                    VStack(spacing: 12) {
                        Button {
                            isCreating = true
                            Task {
                                await env.handleIntent(.createNewEnclave)
                                isCreating = false
                            }
                        } label: {
                            HStack {
                                if isCreating {
                                    ProgressView()
                                        .tint(.white)
                                        .padding(.trailing, 4)
                                } else {
                                    Image(systemName: "sparkles")
                                }
                                Text("Create Sovereign Enclave")
                                    .fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(EcosystemTheme.enclaveAccentBlue)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .disabled(isCreating)
                        
                        Button {
                            showingPairingSheet = true
                        } label: {
                            HStack {
                                Image(systemName: "qrcode.viewfinder")
                                Text("Pair with iyou_home Desktop")
                                    .fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(EcosystemTheme.cardBackground)
                            .foregroundStyle(EcosystemTheme.textPrimary)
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
            .sheet(isPresented: $showingPairingSheet) {
                DesktopPairingInfoSheet(onScanPairingRequested: {
                    showingScanner = true
                })
            }
            .sheet(isPresented: $showingScanner) {
                QRScannerSheetView()
                    .environment(env)
            }
            .sheet(isPresented: Binding(
                get: { env.state.pendingPairingUri != nil },
                set: { if !$0 { Task { await env.handleIntent(.dismissPairing) } } }
            )) {
                if let uri = env.state.pendingPairingUri {
                    DesktopPairingSheetView(payloadUri: uri)
                        .environment(env)
                }
            }
        }
    }
}

private struct FeatureRow: View {
    let icon: String
    let title: String
    let description: String
    
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(EcosystemTheme.enclaveAccentBlue)
                .frame(width: 28)
            
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(EcosystemTheme.textPrimary)
                Text(description)
                    .font(.caption2)
                    .foregroundStyle(EcosystemTheme.textSecondary)
            }
            Spacer()
        }
    }
}

private struct DesktopPairingInfoSheet: View {
    @Environment(\.dismiss) private var dismiss
    var onScanPairingRequested: (() -> Void)? = nil
    
    var body: some View {
        NavigationStack {
            ZStack {
                EcosystemTheme.canvasBackground
                    .ignoresSafeArea()
                
                VStack(spacing: 24) {
                    Image(systemName: "desktopcomputer.and.arrow.down")
                        .font(.system(size: 64))
                        .foregroundStyle(EcosystemTheme.enclaveAccentViolet)
                    
                    Text("Link Mobile Enclave")
                        .font(.title3)
                        .fontWeight(.bold)
                        .foregroundStyle(EcosystemTheme.textPrimary)
                    
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Milestone 4 Pairing Protocol")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(EcosystemTheme.enclaveAccentBlue)
                        
                        Text("1. Open iyou_home Desktop on your Mac/Linux workstation.")
                            .font(.footnote)
                            .foregroundStyle(EcosystemTheme.textSecondary)
                        
                        Text("2. Navigate to Settings -> Pocket Enclave -> Link Mobile Companion.")
                            .font(.footnote)
                            .foregroundStyle(EcosystemTheme.textSecondary)
                        
                        Text("3. Scan the encrypted pairing QR to import your 32-byte root seed directly into the iOS Hardware Keychain without cloud backups.")
                            .font(.footnote)
                            .foregroundStyle(EcosystemTheme.textSecondary)
                    }
                    .padding()
                    .background(EcosystemTheme.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal)
                    
                    Spacer()
                    
                    VStack(spacing: 12) {
                        Button {
                            dismiss()
                            onScanPairingRequested?()
                        } label: {
                            HStack {
                                Image(systemName: "qrcode.viewfinder")
                                Text("Scan Pairing QR")
                                    .fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(EcosystemTheme.enclaveAccentViolet)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        
                        Button("Dismiss") {
                            dismiss()
                        }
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
                    .padding(.horizontal)
                }
                .padding(.vertical)
            }
            .navigationTitle("Desktop Pairing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .foregroundStyle(EcosystemTheme.enclaveAccentBlue)
                }
            }
        }
    }
}
