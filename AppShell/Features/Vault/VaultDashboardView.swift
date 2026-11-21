import SwiftUI
import iyou_enclave_core

public struct VaultDashboardView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.openURL) private var openURL
    
    @State private var isShowingScanner = false
    @State private var isShowingContacts = false
    
    public init() {}
    
    public var body: some View {
        Group {
            if env.state.status == .booting {
                bootingSplashView
            } else if env.state.status == .uninitialized {
                EnclaveOnboardingView()
            } else {
                dashboardContent
            }
        }
        .sheet(isPresented: $isShowingScanner) {
            QRScannerSheetView()
                .environment(env)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $isShowingContacts) {
            ContactsListView()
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
                .preferredColorScheme(.dark)
            }
        }
        .sheet(isPresented: Binding(
            get: { env.state.pendingInvite != nil },
            set: { if !$0 { env.state.pendingInvite = nil } }
        )) {
            if let invite = env.state.pendingInvite {
                AirlockInviteSheet(invite: invite)
                    .environment(env)
                    .preferredColorScheme(.dark)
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
                        // Header / Lock Status & Live Relay Telemetry HUD
                        HStack(alignment: .center, spacing: 12) {
                            Image("EcosystemLogo")
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 36, height: 36)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(EcosystemTheme.enclaveAccentViolet.opacity(0.35), lineWidth: 1)
                                )
                            
                            VStack(alignment: .leading, spacing: 4) {
                                Text("iyou pocket enclave")
                                    .font(.headline)
                                    .foregroundStyle(EcosystemTheme.textPrimary)
                                Text(env.state.isUnlocked ? "Hardware Enclave Active" : "Hardware Enclave Locked")
                                    .font(.caption)
                                    .foregroundStyle(env.state.isUnlocked ? EcosystemTheme.enclaveEmerald : EcosystemTheme.enclaveRose)
                            }
                            
                            Spacer()
                            
                            // Relay HUD Pill
                            Button {
                                Task { await env.handleIntent(.probeRelay) }
                            } label: {
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(relayColor)
                                        .frame(width: 7, height: 7)
                                    Text(env.state.relayStatus.displayText)
                                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(EcosystemTheme.textSecondary)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(EcosystemTheme.cardBackground)
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule().stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                                )
                            }
                            
                            // Lock / Unlock Action
                            Button {
                                Task {
                                    if env.state.isUnlocked {
                                        await env.handleIntent(.lockNow)
                                    } else {
                                        await env.handleIntent(.unlockEnclave)
                                    }
                                }
                            } label: {
                                Image(systemName: env.state.isUnlocked ? "lock.open.fill" : "lock.fill")
                                    .font(.title3)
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
                        
                        // Biometric Grace Window Selector
                        VStack(alignment: .leading, spacing: 8) {
                            Text("BIOMETRIC GRACE WINDOW")
                                .font(.caption2)
                                .fontWeight(.bold)
                                .foregroundStyle(EcosystemTheme.textMuted)
                                .padding(.horizontal)
                            
                            GraceWindowSelectorView(
                                selected: env.state.graceWindow,
                                onSelect: { newWindow in
                                    Task {
                                        await env.handleIntent(.setGraceWindow(newWindow))
                                    }
                                }
                            )
                            .padding(.horizontal)
                        }
                        
                        // Actions Section
                        VStack(spacing: 10) {
                            HStack(spacing: 12) {
                                Button {
                                    isShowingScanner = true
                                } label: {
                                    Label("Scan QR", systemImage: "qrcode.viewfinder")
                                        .frame(maxWidth: .infinity)
                                        .padding()
                                        .background(EcosystemTheme.enclaveAccentBlue)
                                        .foregroundStyle(.white)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                }
                                
                                Button {
                                    isShowingContacts = true
                                } label: {
                                    Label("Contacts", systemImage: "person.2.fill")
                                        .frame(maxWidth: .infinity)
                                        .padding()
                                        .background(EcosystemTheme.cardBackground)
                                        .foregroundStyle(EcosystemTheme.textPrimary)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10)
                                                .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                                        )
                                }
                            }
                            
                            Button {
                                Task {
                                    await env.handleIntent(.purgeMemory)
                                }
                            } label: {
                                Label("Panic Lock", systemImage: "bolt.shield.fill")
                                    .frame(maxWidth: .infinity)
                                    .padding(12)
                                    .background(EcosystemTheme.enclaveRose.opacity(0.15))
                                    .foregroundStyle(EcosystemTheme.enclaveRose)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10)
                                            .stroke(EcosystemTheme.enclaveRose.opacity(0.4), lineWidth: 1)
                                    )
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
    
    private var bootingSplashView: some View {
        ZStack {
            EcosystemTheme.canvasBackground
                .ignoresSafeArea()
            
            VStack(spacing: 20) {
                Image("EcosystemLogo")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 80, height: 80)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(EcosystemTheme.enclaveAccentViolet.opacity(0.35), lineWidth: 1)
                    )
                    .shadow(color: EcosystemTheme.enclaveAccentViolet.opacity(0.2), radius: 12, x: 0, y: 4)
                
                Text("iyou_")
                    .font(.system(size: 28, weight: .bold, design: .monospaced))
                    .foregroundStyle(EcosystemTheme.textPrimary)
                
                HStack(spacing: 8) {
                    ProgressView()
                        .tint(EcosystemTheme.enclaveAccentViolet)
                    Text("Initializing Enclave…")
                        .font(.subheadline)
                        .foregroundStyle(EcosystemTheme.textSecondary)
                }
                .padding(.top, 8)
            }
        }
    }
    
    private var relayColor: Color {
        switch env.state.relayStatus {
        case .connected: return EcosystemTheme.enclaveEmerald
        case .degraded: return EcosystemTheme.enclaveAmber
        case .offline: return EcosystemTheme.enclaveRose
        }
    }
}

/// Custom high-contrast biometric grace window segmented pill selector.
private struct GraceWindowSelectorView: View {
    let selected: GraceWindowDuration
    let onSelect: (GraceWindowDuration) -> Void
    @Namespace private var animation
    
    var body: some View {
        HStack(spacing: 4) {
            ForEach(GraceWindowDuration.allCases, id: \.self) { duration in
                let isSelected = duration == selected
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                        onSelect(duration)
                    }
                } label: {
                    ZStack {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.white)
                                .matchedGeometryEffect(id: "selectedGracePill", in: animation)
                                .shadow(color: Color.black.opacity(0.18), radius: 2, x: 0, y: 1)
                        }
                        
                        Text(duration.displayName)
                            .font(.system(size: 13, weight: isSelected ? .bold : .medium))
                            .foregroundStyle(isSelected ? EcosystemTheme.background : EcosystemTheme.slate200)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .contentShape(Rectangle())
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(EcosystemTheme.cardBackground) // #111827
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(EcosystemTheme.slate700.opacity(0.6), lineWidth: 1) // slate-700/60
        )
    }
}
