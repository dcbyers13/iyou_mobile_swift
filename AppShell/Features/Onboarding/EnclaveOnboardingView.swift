import SwiftUI
import iyou_enclave_core

/// First-boot onboarding view presented when no hardware seed exists in the iOS Keychain.
public struct EnclaveOnboardingView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var isCreating = false
    @State private var showingPairingSheet = false
    @State private var showingScanner = false
    @State private var showingRecoverySheet = false
    @State private var isScanningShard = false
    @State private var shardInputs = ["", ""]
    @State private var isRecovering = false
    
    public init() {}
    
    public var body: some View {
        NavigationStack {
            ZStack {
                EcosystemTheme.canvasBackground
                    .ignoresSafeArea()
                
                if horizontalSizeClass == .regular {
                    tabletSplitLayout
                } else {
                    compactLayout
                }
            }
            .sheet(isPresented: $showingPairingSheet) {
                DesktopPairingInfoSheet(onScanPairingRequested: {
                    showingScanner = true
                })
                .environment(env)
                .preferredColorScheme(.dark)
            }
            .sheet(isPresented: $showingScanner) {
                QRScannerSheetView()
                    .environment(env)
                    .preferredColorScheme(.dark)
            }
            .sheet(isPresented: Binding(
                get: { env.state.pendingPairingUri != nil },
                set: { if !$0 { Task { await env.handleIntent(.dismissPairing) } } }
            )) {
                if let uri = env.state.pendingPairingUri {
                    DesktopPairingSheetView(payloadUri: uri)
                        .environment(env)
                        .preferredColorScheme(.dark)
                }
            }
            .sheet(isPresented: $showingRecoverySheet) {
                innerCircleRecoverySheet
            }
            .sheet(isPresented: $isScanningShard) {
                QRScannerSheetView { uri in
                    if let emptyIndex = shardInputs.firstIndex(where: { $0.isEmpty }) {
                        shardInputs[emptyIndex] = uri
                    }
                    isScanningShard = false
                }
                .environment(env)
                .preferredColorScheme(.dark)
            }
            .onChange(of: env.state.pendingRecoveryShardUri) { _, uri in
                guard let uri else { return }
                if let emptyIndex = shardInputs.firstIndex(where: { $0.isEmpty }) {
                    shardInputs[emptyIndex] = uri
                }
            }
        }
    }
    
    private var compactLayout: some View {
        VStack(spacing: 32) {
            Spacer()
            
            // Ecosystem Brand Logo Mark
            Image("EcosystemLogo")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 88, height: 88)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(env.accentColor.opacity(0.4), lineWidth: 1.5)
                )
                .shadow(color: env.accentColor.opacity(0.25), radius: 16, x: 0, y: 8)
            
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
            actionButtons
                .padding(.horizontal)
                .padding(.bottom, 16)
        }
    }
    
    private var tabletSplitLayout: some View {
        HStack(spacing: 40) {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 16) {
                    Image("EcosystemLogo")
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(env.accentColor.opacity(0.4), lineWidth: 1.5)
                        )
                    
                    VStack(alignment: .leading, spacing: 4) {
                        Text("iyou pocket enclave")
                            .font(.title)
                            .fontWeight(.bold)
                            .foregroundStyle(EcosystemTheme.textPrimary)
                        Text("Sovereign hardware identity companion")
                            .font(.subheadline)
                            .foregroundStyle(EcosystemTheme.textSecondary)
                    }
                }
                
                VStack(spacing: 16) {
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
            }
            .frame(maxWidth: 420)
            
            VStack(spacing: 20) {
                Spacer()
                
                Text("Get Started")
                    .font(.title2)
                    .fontWeight(.bold)
                    .foregroundStyle(EcosystemTheme.textPrimary)
                
                Text("Create a new sovereign vault locally on this device, or link your existing identity from iyou_home.")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(EcosystemTheme.textSecondary)
                    .padding(.horizontal, 24)
                
                actionButtons
                    .frame(maxWidth: 360)
                
                Spacer()
            }
            .padding()
            .background(EcosystemTheme.cardBackground.opacity(0.5))
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .overlay(
                RoundedRectangle(cornerRadius: 20)
                    .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
            )
            .frame(maxWidth: 400)
        }
        .padding(32)
        .frame(maxWidth: 900)
    }
    
    private var actionButtons: some View {
        VStack(spacing: 14) {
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
                .background(env.accentColor)
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .keyboardShortcut(.defaultAction)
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
            
            Button {
                showingRecoverySheet = true
            } label: {
                HStack {
                    Image(systemName: "person.3.sequence.fill")
                    Text("Recover via Inner Circle (2-of-3 Shards)")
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
    }
    
    private var innerCircleRecoverySheet: some View {
        NavigationStack {
            ZStack {
                EcosystemTheme.canvasBackground
                    .ignoresSafeArea()
                
                ScrollView {
                    VStack(spacing: 18) {
                        VStack(spacing: 8) {
                            Image(systemName: "person.3.sequence.fill")
                                .font(.system(size: 48))
                                .foregroundStyle(env.accentColor)
                            Text("Recover via Inner Circle")
                                .font(.headline)
                                .fontWeight(.bold)
                                .foregroundStyle(EcosystemTheme.textPrimary)
                            Text("Scan or paste any two guardian recovery shards. The 32-byte root seed is reconstructed inside the Rust enclave and sealed into this device's hardware Keychain.")
                                .font(.caption2)
                                .multilineTextAlignment(.center)
                                .foregroundStyle(EcosystemTheme.textSecondary)
                                .padding(.horizontal)
                        }
                        
                        ForEach(0..<2, id: \.self) { index in
                            VStack(alignment: .leading, spacing: 6) {
                                Text("GUARDIAN SHARD \(index + 1)")
                                    .font(.caption2)
                                    .fontWeight(.bold)
                                    .foregroundStyle(EcosystemTheme.textMuted)
                                TextField("iyourecover://shard?bundle=...", text: $shardInputs[index])
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(.caption2, design: .monospaced))
                                    .autocorrectionDisabled()
                            }
                        }
                        
                        Button {
                            isScanningShard = true
                        } label: {
                            Label("Scan Shard QR", systemImage: "qrcode.viewfinder")
                                .font(.subheadline)
                                .fontWeight(.semibold)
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
                        
                        if let error = env.state.error {
                            Text(error.description)
                                .font(.caption2)
                                .foregroundStyle(EcosystemTheme.enclaveRose)
                                .multilineTextAlignment(.center)
                        }
                        
                        Button {
                            isRecovering = true
                            Task {
                                let inputs = shardInputs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                                await env.handleIntent(.recoverFromShards(inputs))
                                isRecovering = false
                            }
                        } label: {
                            HStack {
                                if isRecovering { ProgressView().tint(.white) }
                                Image(systemName: "key.fill")
                                Text("Reconstruct & Initialize Vault")
                                    .fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(canRecover ? env.accentColor : EcosystemTheme.slate300)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .disabled(!canRecover)
                    }
                    .padding()
                }
            }
            .navigationTitle("Inner Circle Recovery")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(EcosystemTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showingRecoverySheet = false }
                        .foregroundStyle(env.accentColor)
                }
            }
            .tint(env.accentColor)
            .preferredColorScheme(.dark)
        }
    }
    
    private var canRecover: Bool {
        !isRecovering && shardInputs.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count >= 2
    }
}

private struct FeatureRow: View {
    @Environment(AppEnvironment.self) private var env
    let icon: String
    let title: String
    let description: String
    
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(env.accentColor)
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
    @Environment(AppEnvironment.self) private var env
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
                        .foregroundStyle(env.accentColor)
                    
                    Text("Link Mobile Enclave")
                        .font(.title3)
                        .fontWeight(.bold)
                        .foregroundStyle(EcosystemTheme.textPrimary)
                    
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Milestone 4 Pairing Protocol")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(env.accentColor)
                        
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
                            .background(env.accentColor)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .keyboardShortcut(.defaultAction)
                        
                        Button("Dismiss") {
                            dismiss()
                        }
                        .keyboardShortcut(.cancelAction)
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
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(EcosystemTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .foregroundStyle(env.accentColor)
                }
            }
            .tint(env.accentColor)
        }
    }
}
