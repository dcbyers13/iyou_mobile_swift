import SwiftUI
import IYouEnclaveCore

public struct VaultDashboardView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.openURL) private var openURL
    
    @State private var isShowingScanner = false
    
    public init() {}
    
    public var body: some View {
        Group {
            if env.state.status == .uninitialized {
                EnclaveOnboardingView()
            } else {
                dashboardContent
            }
        }
        .sheet(isPresented: $isShowingScanner) {
            QRScannerSheetView()
                .environment(env)
        }
        .sheet(isPresented: Binding(
            get: { env.state.pendingChallenge != nil },
            set: { if !$0 { Task { await env.handleIntent(.rejectChallenge) } } }
        )) {
            if let challenge = env.state.pendingChallenge {
                ChallengeApprovalSheet(
                    challenge: challenge,
                    onScanAirlockRequested: {
                        isShowingScanner = true
                    }
                )
                .environment(env)
            }
        }
        .sheet(isPresented: Binding(
            get: { env.state.pendingInvite != nil },
            set: { if !$0 { env.state.pendingInvite = nil } }
        )) {
            if let invite = env.state.pendingInvite {
                AirlockInviteSheet(invite: invite)
                    .environment(env)
            }
        }
    }
    
    private var dashboardContent: some View {
        NavigationStack {
            ZStack {
                EcosystemTheme.canvasBackground
                    .ignoresSafeArea()
                
                ScrollView {
                    VStack(spacing: 20) {
                        // Header / Lock Status
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("iyou pocket enclave")
                                    .font(.headline)
                                    .foregroundStyle(EcosystemTheme.textPrimary)
                                Text(env.state.isUnlocked ? "Hardware Enclave Active" : "Hardware Enclave Locked")
                                    .font(.caption)
                                    .foregroundStyle(env.state.isUnlocked ? EcosystemTheme.enclaveEmerald : EcosystemTheme.enclaveRose)
                            }
                            Spacer()
                            Button {
                                Task {
                                    if env.state.isUnlocked {
                                        await env.handleIntent(.lockImmediately)
                                    } else {
                                        await env.handleIntent(.unlockWithBiometrics)
                                    }
                                }
                            } label: {
                                Image(systemName: env.state.isUnlocked ? "lock.open.fill" : "lock.fill")
                                    .font(.title2)
                                    .foregroundStyle(env.state.isUnlocked ? EcosystemTheme.enclaveEmerald : EcosystemTheme.enclaveRose)
                                    .padding(8)
                                    .background(EcosystemTheme.cardBackground)
                                    .clipShape(Circle())
                            }
                        }
                        .padding(.horizontal)
                        
                        // Challenge Success Banner (if active)
                        if case .challengeSuccess(let nextUrl) = env.state.status {
                            VStack(spacing: 12) {
                                HStack {
                                    Image(systemName: "checkmark.seal.fill")
                                        .font(.title2)
                                        .foregroundStyle(EcosystemTheme.enclaveEmerald)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Sovereign Tier Promoted")
                                            .font(.subheadline)
                                            .fontWeight(.bold)
                                            .foregroundStyle(EcosystemTheme.textPrimary)
                                        Text("Out-of-band presentation successfully verified.")
                                            .font(.caption2)
                                            .foregroundStyle(EcosystemTheme.textSecondary)
                                    }
                                    Spacer()
                                }
                                
                                HStack(spacing: 8) {
                                    if let nextUrl {
                                        Button {
                                            openURL(nextUrl)
                                        } label: {
                                            HStack(spacing: 4) {
                                                Image(systemName: "arrow.up.right.square")
                                                Text("Open \(nextUrl.host ?? "Service")")
                                            }
                                            .font(.caption)
                                            .fontWeight(.semibold)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .background(EcosystemTheme.enclaveEmerald)
                                            .foregroundStyle(.white)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                        }
                                    }
                                    
                                    Button("Dismiss") {
                                        Task {
                                            await env.handleIntent(.dismissChallengeSuccess)
                                        }
                                    }
                                    .font(.caption)
                                    .fontWeight(.medium)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(EcosystemTheme.cardBackground)
                                    .foregroundStyle(EcosystemTheme.textPrimary)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                            }
                            .padding()
                            .background(EcosystemTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(EcosystemTheme.enclaveEmerald.opacity(0.6), lineWidth: 1)
                            )
                            .padding(.horizontal)
                        }
                        
                        // Active Signer Persona Card
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("ACTIVE SIGNER (LEVEL \(env.state.activePersona.level))")
                                    .font(.caption2)
                                    .fontWeight(.bold)
                                    .foregroundStyle(EcosystemTheme.enclaveAccentBlue)
                                Spacer()
                                Text(env.state.activePersona.label)
                                    .font(.caption2)
                                    .foregroundStyle(EcosystemTheme.textSecondary)
                            }
                            
                            Text(env.state.activePersona.didKey)
                                .font(.system(.footnote, design: .monospaced))
                                .foregroundStyle(EcosystemTheme.textPrimary)
                                .lineLimit(2)
                                .minimumScaleFactor(0.8)
                        }
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(EcosystemTheme.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                        )
                        .padding(.horizontal)
                        
                        // Persona Selector (Strictly Level 1 & Level 2+; Level 0 excluded)
                        VStack(alignment: .leading, spacing: 10) {
                            Text("PERSONA SELECTOR")
                                .font(.caption2)
                                .fontWeight(.bold)
                                .foregroundStyle(EcosystemTheme.textMuted)
                                .padding(.horizontal)
                            
                            ForEach(env.state.availablePersonas) { persona in
                                Button {
                                    Task {
                                        await env.handleIntent(.selectPersona(persona))
                                    }
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(persona.label)
                                                .font(.subheadline)
                                                .foregroundStyle(EcosystemTheme.textPrimary)
                                            Text(persona.didKey.prefix(22) + "...")
                                                .font(.caption2)
                                                .foregroundStyle(EcosystemTheme.textMuted)
                                        }
                                        Spacer()
                                        if persona == env.state.activePersona {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(EcosystemTheme.enclaveAccentBlue)
                                        }
                                    }
                                    .padding()
                                    .background(EcosystemTheme.cardBackground)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                                .padding(.horizontal)
                            }
                        }
                        
                        // Grace Window Selector
                        VStack(alignment: .leading, spacing: 8) {
                            Text("BIOMETRIC GRACE WINDOW")
                                .font(.caption2)
                                .fontWeight(.bold)
                                .foregroundStyle(EcosystemTheme.textMuted)
                                .padding(.horizontal)
                            
                            Picker("Grace Window", selection: Binding(
                                get: { env.state.graceWindow },
                                set: { newWindow in
                                    Task {
                                        await env.handleIntent(.setGraceWindow(newWindow))
                                    }
                                }
                            )) {
                                ForEach(GraceWindowDuration.allCases, id: \.self) { duration in
                                    Text(duration.displayName).tag(duration)
                                }
                            }
                            .pickerStyle(.segmented)
                            .padding(.horizontal)
                        }
                        
                        // Actions
                        HStack(spacing: 12) {
                            Button {
                                isShowingScanner = true
                            } label: {
                                Label("Scan Challenge", systemImage: "qrcode.viewfinder")
                                    .frame(maxWidth: .infinity)
                                    .padding()
                                    .background(EcosystemTheme.enclaveAccentBlue)
                                    .foregroundStyle(.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                            
                            Button {
                                Task {
                                    await env.handleIntent(.purgeMemory)
                                }
                            } label: {
                                Label("Panic Lock", systemImage: "bolt.shield.fill")
                                    .frame(maxWidth: .infinity)
                                    .padding()
                                    .background(EcosystemTheme.enclaveRose)
                                    .foregroundStyle(.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                        }
                        .padding(.horizontal)
                        
                        // Status & Errors
                        if let msg = env.state.statusMessage {
                            Text(msg)
                                .font(.footnote)
                                .foregroundStyle(EcosystemTheme.enclaveEmerald)
                                .padding(.horizontal)
                        }
                        if let err = env.state.error {
                            Text(err.description)
                                .font(.footnote)
                                .foregroundStyle(EcosystemTheme.enclaveRose)
                                .padding(.horizontal)
                        }
                    }
                    .padding(.vertical)
                }
            }
        }
    }
}
