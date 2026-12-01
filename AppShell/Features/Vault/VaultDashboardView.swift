import SwiftUI
import iyou_enclave_core
#if os(iOS)
import UIKit
#endif

public struct VaultDashboardView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.openURL) private var openURL
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    
    // Navigation & Sheet Triggers
    @State private var isShowingScanner = false
    @State private var isShowingContacts = false
    @State private var isShowingSettings = false
    @State private var isShowingMyContactQr = false
    @State private var isShowingBackupSheet = false
    @State private var isShowingPairingSheet = false
    @State private var isShowingSocialRecovery = false
    @State private var isBackupReminderDismissed = false
    @State private var isShowingNewPersonaAlert = false
    @State private var newPersonaLabel = ""
    @State private var newPersonaHandle = ""
    @State private var isShowingUnlockPinPrompt = false
    @State private var unlockPinInput = ""
    @State private var simpleModeSelectedPersonaId = ""
    
    // Tablet Split-Cockpit Selection
    @State private var selectedTabletPane: TabletDetailPane = .myQr
    @State private var isShowingCredentialsPocket = false
    
    public enum TabletDetailPane: Hashable {
        case myQr
        case contacts
        case settings
        case shareCard
        case pairing
        case credentials
    }
    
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
                .tint(env.accentColor)
                .preferredColorScheme(env.state.themeMode == .obsidianDark ? .dark : .light)
        }
        .sheet(isPresented: $isShowingContacts) {
            ContactsListView()
                .environment(env)
                .tint(env.accentColor)
                .preferredColorScheme(env.state.themeMode == .obsidianDark ? .dark : .light)
        }
        .sheet(isPresented: $isShowingMyContactQr) {
            MyContactQrSheet()
                .environment(env)
                .tint(env.accentColor)
                .preferredColorScheme(env.state.themeMode == .obsidianDark ? .dark : .light)
        }
        .sheet(isPresented: $isShowingBackupSheet) {
            VaultBackupMigrationSheet()
                .environment(env)
                .tint(env.accentColor)
                .preferredColorScheme(env.state.themeMode == .obsidianDark ? .dark : .light)
        }
        .sheet(isPresented: $isShowingPairingSheet) {
            DesktopPairingSheetView()
                .environment(env)
                .tint(env.accentColor)
                .preferredColorScheme(env.state.themeMode == .obsidianDark ? .dark : .light)
        }
        .sheet(isPresented: $isShowingSettings) {
            EnclaveSettingsSheetView()
                .environment(env)
                .tint(env.accentColor)
                .preferredColorScheme(env.state.themeMode == .obsidianDark ? .dark : .light)
        }
        .sheet(isPresented: $isShowingSocialRecovery) {
            SocialRecoverySheetView()
                .environment(env)
                .tint(env.accentColor)
                .preferredColorScheme(env.state.themeMode == .obsidianDark ? .dark : .light)
        }
        .sheet(isPresented: Binding(
            get: { env.state.isUnlocked && !env.state.hasCompletedGraceWindowSetup },
            set: { isPresented in
                if !isPresented && !env.state.hasCompletedGraceWindowSetup {
                    Task {
                        await env.handleIntent(.completeInitialGraceWindowSetup(env.state.graceWindow))
                    }
                }
            }
        )) {
            FirstUseGraceWindowSheet()
                .environment(env)
                .tint(env.accentColor)
                .preferredColorScheme(env.state.themeMode == .obsidianDark ? .dark : .light)
        }
        .alert("New Contextual Persona (L2)", isPresented: $isShowingNewPersonaAlert) {
            TextField("Label (e.g. Work, Gaming)", text: $newPersonaLabel)
            TextField("@handle (optional, 3–30 chars)", text: $newPersonaHandle)
            Button("Create") {
                let name = newPersonaLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                let handle = newPersonaHandle.trimmingCharacters(in: .whitespacesAndNewlines)
                Task {
                    await env.handleIntent(.createContextualPersona(
                        label: name.isEmpty ? nil : name,
                        handle: handle.isEmpty ? nil : handle
                    ))
                }
            }
            .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Derives next sovereign persona index from root seed. Optional @handle derives <handle>@iyou.me and queues for iyou_home delta sync.")
        }
        .sheet(isPresented: Binding(
            get: { env.state.pendingPairingUri != nil },
            set: { if !$0 { Task { await env.handleIntent(.dismissPairing) } } }
        )) {
            if let uri = env.state.pendingPairingUri {
                DesktopPairingSheetView(payloadUri: uri)
                    .environment(env)
                    .tint(env.accentColor)
                    .preferredColorScheme(env.state.themeMode == .obsidianDark ? .dark : .light)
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
                .tint(env.accentColor)
                .preferredColorScheme(env.state.themeMode == .obsidianDark ? .dark : .light)
            }
        }
        .sheet(isPresented: Binding(
            get: { env.state.pendingInvite != nil },
            set: { if !$0 { env.state.pendingInvite = nil } }
        )) {
            if let invite = env.state.pendingInvite {
                AirlockInviteSheet(invite: invite)
                    .environment(env)
                    .tint(env.accentColor)
                    .preferredColorScheme(env.state.themeMode == .obsidianDark ? .dark : .light)
            }
        }
        .sheet(isPresented: Binding(
            get: { env.state.pendingOfflineSyncUri != nil },
            set: { if !$0 { Task { await env.handleIntent(.dismissOfflineSyncQr) } } }
        )) {
            if let uri = env.state.pendingOfflineSyncUri {
                OfflineSyncQrSheet(uri: uri)
                    .environment(env)
                    .tint(env.accentColor)
                    .preferredColorScheme(env.state.themeMode == .obsidianDark ? .dark : .light)
            }
        }
        .sheet(isPresented: $isShowingCredentialsPocket) {
            CredentialsListSheet()
                .environment(env)
                .tint(env.accentColor)
                .preferredColorScheme(env.state.themeMode == .obsidianDark ? .dark : .light)
        }
        .sheet(isPresented: Binding(
            get: { env.state.pendingCredentialPresentation != nil },
            set: { if !$0 { Task { await env.handleIntent(.rejectCredentialPresentation) } } }
        )) {
            if let req = env.state.pendingCredentialPresentation {
                CredentialPresentationSheet(request: req)
                    .environment(env)
                    .tint(env.accentColor)
                    .preferredColorScheme(env.state.themeMode == .obsidianDark ? .dark : .light)
            }
        }
        .sheet(isPresented: Binding(
            get: { env.state.pendingCredentialImport != nil },
            set: { if !$0 { Task { await env.handleIntent(.dismissCredentialImport) } } }
        )) {
            if let proposal = env.state.pendingCredentialImport {
                CredentialImportSheet(proposal: proposal)
                    .environment(env)
                    .tint(env.accentColor)
                    .preferredColorScheme(env.state.themeMode == .obsidianDark ? .dark : .light)
            }
        }
        .alert("Unlock Enclave", isPresented: $isShowingUnlockPinPrompt) {
            SecureField("PIN / Passphrase", text: $unlockPinInput)
            Button("Unlock") {
                let pass = unlockPinInput.trimmingCharacters(in: .whitespacesAndNewlines)
                Task {
                    await env.handleIntent(.unlockWithPassphrase(pass))
                }
            }
            .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
                .keyboardShortcut(.cancelAction)
        } message: {
            Text("Enter your local PIN or passphrase to unlock the hardware root seed.")
        }
        .onChange(of: env.state.activePersona.id) { _, newId in
            simpleModeSelectedPersonaId = newId
        }
        .onAppear {
            simpleModeSelectedPersonaId = env.state.activePersona.id
        }
    }
    
    // MARK: - Root Dashboard Content
    
    private var dashboardContent: some View {
        Group {
            if horizontalSizeClass == .regular {
                tabletSplitCockpit
            } else {
                compactDashboardLayout
            }
        }
    }
    
    // MARK: - Tablet Split-Cockpit Layout (Regular Width)
    
    private var tabletSplitCockpit: some View {
        NavigationStack {
            ZStack {
                EnclaveCanvasBackground(themeMode: env.state.themeMode, wallpaperURL: env.state.backgroundImageURL)
                
                HStack(spacing: 0) {
                    // Left Column (~380pt Sidebar)
                    ScrollView {
                        VStack(spacing: 18) {
                            headerView(isTablet: true)
                            unbackedVaultPill
                            inboundBanners
                            
                            if env.state.isSimpleMode {
                                simpleModeContent(isTablet: true)
                            } else {
                                powerModeLeftColumn
                            }
                        }
                        .padding(.vertical)
                    }
                    .frame(width: 380)
                    .background(EcosystemTheme.cardBackground(for: env.state.themeMode, hasWallpaper: env.state.backgroundImageURL != nil))
                    
                    Divider()
                        .overlay(EcosystemTheme.cardBorder(for: env.state.themeMode))
                    
                    // Right Detail Workspace
                    ZStack {
                        EnclaveCanvasBackground(themeMode: env.state.themeMode, wallpaperURL: env.state.backgroundImageURL)
                        
                        detailWorkspace
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }
    
    // MARK: - Compact Phone Layout (Compact Width)
    
    private var compactDashboardLayout: some View {
        NavigationStack {
            ZStack {
                EnclaveCanvasBackground(themeMode: env.state.themeMode, wallpaperURL: env.state.backgroundImageURL)
                
                ScrollView {
                    VStack(spacing: 20) {
                        headerView(isTablet: false)
                        unbackedVaultPill
                        inboundBanners
                        
                        if env.state.isSimpleMode {
                            simpleModeContent(isTablet: false)
                        } else {
                            powerModeContent
                        }
                    }
                    .padding(.vertical)
                }
            }
        }
    }
    
    // MARK: - Right Detail Workspace for Tablet
    
    @ViewBuilder
    private var detailWorkspace: some View {
        switch selectedTabletPane {
        case .myQr:
            TabletMyContactQrPane()
                .environment(env)
        case .contacts:
            ContactsListView()
                .environment(env)
        case .settings:
            EnclaveSettingsSheetView()
                .environment(env)
        case .shareCard:
            ShareIdentityCardSheet()
                .environment(env)
        case .pairing:
            DesktopPairingSheetView()
                .environment(env)
        case .credentials:
            CredentialsListSheet()
                .environment(env)
        }
    }
    
    // MARK: - Left Column (Power Mode) for Tablet
    
    private var powerModeLeftColumn: some View {
        VStack(spacing: 16) {
            challengeSuccessBanner
            activeSignerCard
            personaSelectorSection
            actionButtonsSection(isTablet: true)
            statusAndErrorSection
        }
    }
    
    // MARK: - Power Mode for Compact Phone
    
    private var powerModeContent: some View {
        VStack(spacing: 18) {
            challengeSuccessBanner
            activeSignerCard
            personaSelectorSection
            actionButtonsSection(isTablet: false)
            statusAndErrorSection
        }
    }
    
    // MARK: - Header & Telemetry HUD
    
    private var posturePulseColor: Color {
        if env.state.isUnlocked {
            return Color(red: 0x10 / 255.0, green: 0xB9 / 255.0, blue: 0x81 / 255.0) // #10B981 Emerald
        } else if env.state.status == .locked {
            return Color(red: 0xF5 / 255.0, green: 0x9E / 255.0, blue: 0x0B / 255.0) // #F59E0B Amber
        } else {
            return Color(red: 0xEF / 255.0, green: 0x44 / 255.0, blue: 0x44 / 255.0) // #EF4444 Crimson
        }
    }
    
    private var posturePulseText: String {
        switch env.state.status {
        case .unlocked(let expiresAt):
            if let expiresAt {
                let diffSecs = max(0, Int(expiresAt.timeIntervalSince(Date())))
                let mins = max(1, (diffSecs + 59) / 60)
                return "Unlocked · \(mins)m left"
            } else if env.state.graceWindow == .immediate {
                return "Unlocked · Immediate"
            } else {
                let mins = max(1, Int(env.state.graceWindow.seconds / 60))
                return "Unlocked · \(mins)m left"
            }
        case .locked:
            return "Enclave Locked"
        case .booting:
            return "Enclave Booting"
        case .uninitialized:
            return "Uninitialized"
        case .challengeSuccess:
            return "Unlocked · Verified"
        }
    }
    
    private func headerView(isTablet: Bool) -> some View {
        HStack(alignment: .center, spacing: isTablet ? 10 : 6) {
            Image("EcosystemLogo")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 36, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(EcosystemTheme.accent(for: env.state.accentColor).opacity(0.35), lineWidth: 1)
                )
            
            VStack(alignment: .leading, spacing: 4) {
                Text("iyou pocket enclave")
                    .font(.headline)
                    .foregroundStyle(EcosystemTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                
                HStack(spacing: 5) {
                    Circle()
                        .fill(posturePulseColor)
                        .frame(width: 7, height: 7)
                        .shadow(color: posturePulseColor.opacity(0.8), radius: 3)
                    Text(posturePulseText)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(posturePulseColor)
                        .lineLimit(1)
                }
            }
            
            Spacer(minLength: 4)
            
            if !env.state.isSimpleMode {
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
                .accessibilityLabel("Relay Status: \(env.state.relayStatus.displayText)")
                .accessibilityHint("Tap to probe relay telemetry endpoint")
            }
            
            // Dedicated One-Tap "Lock Now" / "Unlock" Action
            Button {
                if env.state.isUnlocked {
                    Task { await env.handleIntent(.panicLock) }
                } else {
                    triggerUnlockFlow()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: env.state.isUnlocked ? "lock.fill" : "lock.open.fill")
                        .font(.system(size: 11, weight: .semibold))
                    if env.state.isUnlocked {
                        Text("Lock Now")
                            .font(.system(size: 11, weight: .bold))
                    }
                }
                .foregroundStyle(env.state.isUnlocked ? EcosystemTheme.enclaveRose : EcosystemTheme.enclaveEmerald)
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(EcosystemTheme.cardBackground)
                .clipShape(Capsule())
                .overlay(
                    Capsule().stroke(env.state.isUnlocked ? EcosystemTheme.enclaveRose.opacity(0.4) : EcosystemTheme.enclaveEmerald.opacity(0.4), lineWidth: 1)
                )
            }
            .accessibilityLabel(env.state.isUnlocked ? "Lock Sovereign Enclave" : "Unlock Sovereign Enclave")
            .accessibilityHint(env.state.isUnlocked ? "Locks the hardware enclave and purges volatile seed from memory." : "Authenticates with biometrics or PIN to unlock hardware seed.")
            .accessibilityValue(env.state.isUnlocked ? "Unlocked" : "Locked")
            
            // Settings Gear Button — high-contrast paired tokens so it never washes out on light canvases
            Button {
                if isTablet {
                    selectedTabletPane = .settings
                } else {
                    isShowingSettings = true
                }
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.body)
                    .foregroundStyle(EcosystemTheme.settingsGearIcon(for: env.state.themeMode))
                    .padding(8)
                    .background(EcosystemTheme.settingsGearSurface(for: env.state.themeMode))
                    .clipShape(Circle())
                    .overlay(
                        Circle().stroke(EcosystemTheme.settingsGearBorder(for: env.state.themeMode), lineWidth: 1)
                    )
            }
            .accessibilityLabel("Enclave Settings")
            .accessibilityHint("Opens configuration, backup, unlock modes, and relay preferences.")
        }
        .padding(.horizontal)
    }
    
    // MARK: - Standalone / Unbacked Vault Gentle Reminder Pill
    
    @ViewBuilder
    private var unbackedVaultPill: some View {
        let isStandaloneUnpaired = env.state.pairedHomeDeviceDid == nil
        let shouldShow = (isStandaloneUnpaired || !env.state.isBackedUp) && !isBackupReminderDismissed && env.state.isUnlocked && !env.state.isDependentLeaf
        if shouldShow {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: env.state.isBackedUp ? "laptopcomputer.and.iphone" : "exclamationmark.shield.fill")
                        .font(.title3)
                        .foregroundStyle(EcosystemTheme.enclaveAmber)
                    
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isStandaloneUnpaired ? "Standalone Mobile Vault" : "Vault Not Backed Up")
                            .font(.subheadline)
                            .fontWeight(.bold)
                            .foregroundStyle(EcosystemTheme.textPrimary)
                        Text(isStandaloneUnpaired
                             ? "Export an encrypted .iyoubackup (can also bootstrap a fresh iyou_home desktop) or pair with iyou_home."
                             : "Export an encrypted .iyoubackup or pair with iyou_home.")
                            .font(.caption2)
                            .foregroundStyle(EcosystemTheme.textSecondary)
                    }
                    
                    Spacer()
                    
                    Button {
                        isBackupReminderDismissed = true
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(EcosystemTheme.textSecondary)
                            .padding(4)
                    }
                    .accessibilityLabel("Dismiss backup reminder")
                }
                
                HStack(spacing: 8) {
                    Button {
                        isShowingBackupSheet = true
                    } label: {
                        Text("Export .iyoubackup")
                            .font(.caption2)
                            .fontWeight(.bold)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(EcosystemTheme.enclaveAmber)
                            .foregroundStyle(.black)
                            .clipShape(Capsule())
                    }
                    
                    if isStandaloneUnpaired {
                        Button {
                            if horizontalSizeClass == .regular {
                                selectedTabletPane = .pairing
                            } else {
                                isShowingPairingSheet = true
                            }
                        } label: {
                            Text("Pair iyou_home")
                                .font(.caption2)
                                .fontWeight(.semibold)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(EcosystemTheme.cardBackground)
                                .foregroundStyle(EcosystemTheme.textPrimary)
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule().stroke(EcosystemTheme.enclaveAmber.opacity(0.45), lineWidth: 1)
                                )
                        }
                    }
                }
            }
            .padding(10)
            .background(EcosystemTheme.enclaveAmber.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(EcosystemTheme.enclaveAmber.opacity(0.35), lineWidth: 1)
            )
            .padding(.horizontal)
        }
    }
    
    // MARK: - Inbound Banners
    
    @ViewBuilder
    private var inboundBanners: some View {
        // 1. Inbound Contact Proposal
        if let proposal = env.state.pendingContactProposal {
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: "person.badge.plus")
                        .font(.title2)
                        .foregroundStyle(env.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Add \(proposal.name) as Level 1 Peer?")
                            .font(.subheadline)
                            .fontWeight(.bold)
                            .foregroundStyle(EcosystemTheme.textPrimary)
                        Text(proposal.did)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(EcosystemTheme.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                
                HStack(spacing: 8) {
                    Button {
                        Task {
                            await env.handleIntent(.confirmAddContact(proposal))
                        }
                    } label: {
                        Text("Add Peer")
                            .font(.caption)
                            .fontWeight(.semibold)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(env.accentColor)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .keyboardShortcut(.defaultAction)
                    
                    Button("Dismiss") {
                        Task {
                            await env.handleIntent(.dismissContactProposal)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(EcosystemTheme.textSecondary)
                    .padding(.horizontal, 12)
                }
            }
            .padding()
            .background(EcosystemTheme.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(env.accentColor, lineWidth: 1)
            )
            .padding(.horizontal)
        }

        // 2. Inbound Disclosure Card Banner
        if let cardJson = env.state.pendingDisclosureCard {
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: "person.text.rectangle")
                        .font(.title2)
                        .foregroundStyle(EcosystemTheme.enclaveAccentViolet)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Project Zero Disclosure Card Scanned")
                            .font(.subheadline)
                            .fontWeight(.bold)
                            .foregroundStyle(EcosystemTheme.textPrimary)
                        Text("W3C Attestation available to import into contacts.")
                            .font(.caption2)
                            .foregroundStyle(EcosystemTheme.textSecondary)
                    }
                    Spacer()
                }
                
                HStack(spacing: 8) {
                    Button {
                        Task {
                            await env.handleIntent(.claimDisclosureCard(cardJson: cardJson))
                        }
                    } label: {
                        Text("Claim Credential")
                            .font(.caption)
                            .fontWeight(.semibold)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(EcosystemTheme.enclaveAccentViolet)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .keyboardShortcut(.defaultAction)
                    
                    Button("Dismiss") {
                        Task {
                            await env.handleIntent(.dismissDisclosureCard)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(EcosystemTheme.textSecondary)
                    .padding(.horizontal, 12)
                }
            }
            .padding()
            .background(EcosystemTheme.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(EcosystemTheme.enclaveAccentViolet, lineWidth: 1)
            )
            .padding(.horizontal)
        }
        
        // 3. Inbound Delegated Leaf Proposal Banner
        if let proposal = env.state.pendingDependentProposal {
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: "person.crop.square.filled.and.at.rectangle")
                        .font(.title2)
                        .foregroundStyle(env.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Import Delegated Leaf Enclave?")
                            .font(.subheadline)
                            .fontWeight(.bold)
                            .foregroundStyle(EcosystemTheme.textPrimary)
                        Text("Delegated leaf for \(proposal.petname) with guardian \(proposal.guardianDid.prefix(16))...")
                            .font(.caption2)
                            .foregroundStyle(EcosystemTheme.textSecondary)
                    }
                    Spacer()
                }
                
                HStack(spacing: 8) {
                    Button {
                        Task {
                            await env.handleIntent(.importDependentBundle(proposal))
                        }
                    } label: {
                        Text("Import Leaf")
                            .font(.caption)
                            .fontWeight(.semibold)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(env.accentColor)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .keyboardShortcut(.defaultAction)
                    
                    Button("Dismiss") {
                        Task {
                            await env.handleIntent(.dismissDependentProposal)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(EcosystemTheme.textSecondary)
                    .padding(.horizontal, 12)
                }
            }
            .padding()
            .background(EcosystemTheme.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(env.accentColor, lineWidth: 1)
            )
            .padding(.horizontal)
        }
    }
    
    // MARK: - Challenge Success Banner
    
    @ViewBuilder
    private var challengeSuccessBanner: some View {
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
    }
    
    // MARK: - Active Signer Card
    
    private var activeSignerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("ACTIVE SIGNER (LEVEL \(env.state.activePersona.level))")
                    .font(.caption2)
                    .fontWeight(.bold)
                    .foregroundStyle(env.accentColor)
                Spacer()
                HStack(spacing: 6) {
                    Text(env.state.activePersona.label)
                        .font(.caption2)
                        .foregroundStyle(EcosystemTheme.textSecondary)
                    if let handle = env.state.activePersona.handle, !handle.isEmpty {
                        Text("@\(handle.hasPrefix("@") ? String(handle.dropFirst()) : handle)")
                            .font(.caption2)
                            .fontWeight(.bold)
                            .foregroundStyle(env.accentColor)
                    }
                }
            }
            
            Text(env.state.activePersona.didKey)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(EcosystemTheme.textPrimary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            
            if env.state.isDependentLeaf {
                HStack(spacing: 6) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.caption2)
                        .foregroundStyle(EcosystemTheme.enclaveAmber)
                    Text("Delegated Leaf Enclave · Guardian: \(env.state.guardianDid.map { $0.prefix(16) + "..." } ?? "Active")")
                        .font(.caption2)
                        .foregroundStyle(EcosystemTheme.enclaveAmber)
                }
                .padding(.top, 2)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                EcosystemTheme.cardBackground(for: env.state.themeMode, hasWallpaper: env.state.backgroundImageURL != nil)
                env.accentColor.opacity(0.10)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(env.accentColor.opacity(0.35), lineWidth: 1)
        )
        .padding(.horizontal)
    }
    
    // MARK: - Persona Selector
    
    private var personaSelectorSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("PERSONA SELECTOR")
                .font(.caption2)
                .fontWeight(.bold)
                .foregroundStyle(EcosystemTheme.textMuted)
                .padding(.horizontal)
            
            ForEach(env.state.availablePersonas) { persona in
                let isSelected = persona == env.state.activePersona
                Button {
                    Task {
                        await env.handleIntent(.selectPersona(persona))
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(persona.label)
                                    .font(.subheadline)
                                    .foregroundStyle(EcosystemTheme.textPrimary)
                                if let handle = persona.handle, !handle.isEmpty {
                                    Text("@\(handle.hasPrefix("@") ? String(handle.dropFirst()) : handle)")
                                        .font(.caption)
                                        .fontWeight(.bold)
                                        .foregroundStyle(env.accentColor)
                                }
                            }
                            Text(persona.didKey.prefix(22) + "...")
                                .font(.caption2)
                                .foregroundStyle(EcosystemTheme.textMuted)
                        }
                        Spacer()
                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(env.accentColor)
                        }
                    }
                    .padding()
                    .background(
                        ZStack {
                            EcosystemTheme.cardBackground(for: env.state.themeMode, hasWallpaper: env.state.backgroundImageURL != nil)
                            if isSelected {
                                env.accentColor.opacity(0.08)
                            }
                        }
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(isSelected ? env.accentColor.opacity(0.4) : EcosystemTheme.cardBorder(for: env.state.themeMode), lineWidth: 1)
                    )
                }
                .padding(.horizontal)
                .accessibilityLabel("\(persona.label), Level \(persona.level) Persona")
                .accessibilityHint(isSelected ? "Active signing persona." : "Double tap to select this persona as active signer.")
                .accessibilityValue(isSelected ? "Active Signer" : "Inactive")
            }
            
            // "+ New Contextual Persona (L2)" Button (hidden if dependent leaf)
            if !env.state.isDependentLeaf {
                Button {
                    newPersonaLabel = ""
                    newPersonaHandle = ""
                    isShowingNewPersonaAlert = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "plus.circle.fill")
                        Text("+ New Contextual Persona (L2)")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(12)
                    .background(EcosystemTheme.cardBackground)
                    .foregroundStyle(env.accentColor)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(env.accentColor.opacity(0.4), lineWidth: 1)
                    )
                }
                .padding(.horizontal)
            }
        }
    }
    
    // MARK: - Action Buttons Section
    
    private func actionButtonsSection(isTablet: Bool) -> some View {
        VStack(spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    scanQrButton
                    myQrButton(isTablet: isTablet)
                    pairDeviceButton(isTablet: isTablet)
                    contactsButton(isTablet: isTablet)
                    credentialsButton(isTablet: isTablet)
                }
                
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        scanQrButton
                        myQrButton(isTablet: isTablet)
                    }
                    HStack(spacing: 8) {
                        pairDeviceButton(isTablet: isTablet)
                        contactsButton(isTablet: isTablet)
                    }
                    credentialsButton(isTablet: isTablet)
                }
            }
            
            if env.state.isUnlocked {
                Button {
                    Task {
                        await env.handleIntent(.panicLock)
                    }
                } label: {
                    Label("Panic Lock", systemImage: "bolt.shield.fill")
                        .font(.subheadline)
                        .fontWeight(.semibold)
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
                .accessibilityLabel("Panic Lock Enclave")
                .accessibilityHint("Immediately purges all volatile keys, locks the hardware session, and engages step-up lock protection.")
            } else {
                VStack(spacing: 8) {
                    if env.state.isStepUpLockActive {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.shield.fill")
                                .foregroundStyle(EcosystemTheme.enclaveAmber)
                            Text("Step-Up Protection Active — Passphrase Required")
                                .font(.caption2)
                                .fontWeight(.bold)
                                .foregroundStyle(EcosystemTheme.enclaveAmber)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(EcosystemTheme.enclaveAmber.opacity(0.12))
                        .clipShape(Capsule())
                        .overlay(
                            Capsule().stroke(EcosystemTheme.enclaveAmber.opacity(0.3), lineWidth: 1)
                        )
                    } else if env.state.unlockMode == .biometricOnly && env.state.hasConfiguredPin {
                        Button {
                            Task {
                                await env.handleIntent(.elevateStepUpLock)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "shield.lefthalf.filled")
                                Text("Step-Up Lock (Require PIN)")
                                    .font(.caption2)
                                    .fontWeight(.bold)
                            }
                            .foregroundStyle(EcosystemTheme.enclaveAmber)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(EcosystemTheme.cardBackground)
                            .clipShape(Capsule())
                            .overlay(
                                Capsule().stroke(EcosystemTheme.enclaveAmber.opacity(0.4), lineWidth: 1)
                            )
                        }
                        .accessibilityLabel("Step-Up Lock")
                        .accessibilityHint("Elevates lock protection to require PIN on next unlock")
                    }
                    
                    Button {
                        triggerUnlockFlow()
                    } label: {
                        Label("Unlock Enclave", systemImage: "lock.open.fill")
                            .font(.headline)
                            .fontWeight(.bold)
                            .frame(maxWidth: .infinity)
                            .padding(14)
                            .background(EcosystemTheme.enclaveEmerald)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .shadow(color: EcosystemTheme.enclaveEmerald.opacity(0.3), radius: 8, y: 3)
                    }
                    .accessibilityLabel("Unlock Enclave")
                    .accessibilityHint("Triggers biometric scan or passphrase entry to unlock sovereign session")
                }
            }
            
            Button {
                isShowingSocialRecovery = true
            } label: {
                Label("Social Recovery (2-of-3)", systemImage: "person.3.sequence.fill")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .padding(12)
                    .background(EcosystemTheme.cardBackground)
                    .foregroundStyle(EcosystemTheme.textPrimary)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                    )
            }
            .accessibilityLabel("Inner Circle Social Recovery")
            .accessibilityHint("Seal Shamir guardian shards to at least three Level 0 Inner Circle contacts.")
        }
        .padding(.horizontal)
    }
    
    private var scanQrButton: some View {
        Button {
            isShowingScanner = true
        } label: {
            Label("Scan QR", systemImage: "qrcode.viewfinder")
                .frame(maxWidth: .infinity)
                .padding()
                .background(env.accentColor)
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .accessibilityLabel("Scan Out-of-Band QR Code")
        .accessibilityHint("Opens camera viewfinder to scan authentication or pairing QR codes.")
    }
    
    private func myQrButton(isTablet: Bool) -> some View {
        Button {
            if isTablet {
                selectedTabletPane = .myQr
            } else {
                isShowingMyContactQr = true
            }
        } label: {
            Label("My QR", systemImage: "qrcode")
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
        .accessibilityLabel("My Public Contact QR")
        .accessibilityHint("Shows your Level 1 or 2 public contact QR card for peers to scan.")
    }

    private func pairDeviceButton(isTablet: Bool) -> some View {
        Button {
            if isTablet {
                selectedTabletPane = .pairing
            } else {
                isShowingPairingSheet = true
            }
        } label: {
            Label("Pair Device", systemImage: "link.badge.plus")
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
        .accessibilityLabel("Pair Companion Device")
        .accessibilityHint("Opens pairing flow to connect with iyou_home desktop enclave.")
    }
    
    private func contactsButton(isTablet: Bool) -> some View {
        Button {
            if isTablet {
                selectedTabletPane = .contacts
            } else {
                isShowingContacts = true
            }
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
        .accessibilityLabel("Peer Contacts")
        .accessibilityHint("Opens contacts list and identity cards.")
    }
    
    private func credentialsButton(isTablet: Bool) -> some View {
        Button {
            if isTablet {
                selectedTabletPane = .credentials
            } else {
                isShowingCredentialsPocket = true
            }
        } label: {
            Label("Credentials", systemImage: "person.text.rectangle")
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
        .accessibilityLabel("Credentials Pocket")
        .accessibilityHint("Opens portable Verifiable Credentials pocket.")
    }
    
    // MARK: - Status & Error
    
    @ViewBuilder
    private var statusAndErrorSection: some View {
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
    
    // MARK: - Simple Mode Content
    
    private var signablePersonas: [Persona] {
        let available = env.state.availablePersonas.filter { !$0.isRootAnchor }
        if available.isEmpty {
            return [env.state.activePersona]
        }
        return available
    }

    private var simplePersonaSelectionBinding: Binding<String> {
        Binding<String>(
            get: {
                if !simpleModeSelectedPersonaId.isEmpty && signablePersonas.contains(where: { $0.id == simpleModeSelectedPersonaId }) {
                    return simpleModeSelectedPersonaId
                }
                return env.state.activePersona.id
            },
            set: { newId in
                simpleModeSelectedPersonaId = newId
                guard let target = signablePersonas.first(where: { $0.id == newId }),
                      target.id != env.state.activePersona.id else { return }
                #if os(iOS)
                let generator = UIImpactFeedbackGenerator(style: .light)
                generator.prepare()
                generator.impactOccurred()
                #endif
                Task {
                    await env.handleIntent(.selectPersona(target))
                }
            }
        )
    }

    private func personaTierPillText(for persona: Persona) -> String {
        if persona.level == 1 || persona.index == 1 {
            return "Main Identity (L1)"
        } else {
            return "Contextual Profile (L\(persona.level > 0 ? persona.level : Int(persona.index)))"
        }
    }

    private func cyclePersonaNext() {
        let personas = signablePersonas
        guard personas.count > 1,
              let currentIndex = personas.firstIndex(where: { $0.id == env.state.activePersona.id }) else { return }
        let nextIndex = (currentIndex + 1) % personas.count
        selectPersonaWithHaptic(personas[nextIndex])
    }

    private func cyclePersonaPrevious() {
        let personas = signablePersonas
        guard personas.count > 1,
              let currentIndex = personas.firstIndex(where: { $0.id == env.state.activePersona.id }) else { return }
        let prevIndex = (currentIndex - 1 + personas.count) % personas.count
        selectPersonaWithHaptic(personas[prevIndex])
    }

    private func selectPersonaWithHaptic(_ target: Persona) {
        guard target.id != env.state.activePersona.id else { return }
        simpleModeSelectedPersonaId = target.id
        #if os(iOS)
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.prepare()
        generator.impactOccurred()
        #endif
        Task {
            await env.handleIntent(.selectPersona(target))
        }
    }

    private func triggerUnlockFlow() {
        if env.state.unlockMode.requiresPassphrase || (env.state.isStepUpLockActive && env.state.hasConfiguredPin) {
            unlockPinInput = ""
            isShowingUnlockPinPrompt = true
        } else {
            Task { await env.handleIntent(.requestUnlock) }
        }
    }

    private func simplePersonaCard(persona: Persona) -> some View {
        let isSelected = persona.id == env.state.activePersona.id
        let isLocked = env.state.isLocked || !env.state.isUnlocked
        return VStack(spacing: 12) {
            // Tier Pill
            Text(personaTierPillText(for: persona))
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(isSelected ? env.accentColor : EcosystemTheme.textSecondary(for: env.state.themeMode))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(isSelected ? env.accentColor.opacity(0.15) : EcosystemTheme.cardBackground(for: env.state.themeMode, hasWallpaper: env.state.backgroundImageURL != nil))
                .clipShape(Capsule())
                .overlay(
                    Capsule().stroke(isSelected ? env.accentColor.opacity(0.4) : EcosystemTheme.cardBorder(for: env.state.themeMode), lineWidth: 1)
                )

            // Friendly Icon with active badge
            Image(systemName: isLocked ? "lock.circle.fill" : (isSelected ? "person.crop.circle.badge.checkmark" : "person.crop.circle"))
                .font(.system(size: 56))
                .foregroundStyle(isLocked ? EcosystemTheme.enclaveAmber : (isSelected ? env.accentColor : EcosystemTheme.textSecondary(for: env.state.themeMode).opacity(0.7)))

            // Display Label
            VStack(spacing: 2) {
                Text(persona.label)
                    .font(.title2)
                    .fontWeight(.bold)
                    .foregroundStyle(EcosystemTheme.textPrimary(for: env.state.themeMode))
                    .lineLimit(1)
                
                if let handle = persona.handle, !handle.isEmpty {
                    Text("@\(handle.hasPrefix("@") ? String(handle.dropFirst()) : handle)")
                        .font(.subheadline)
                        .fontWeight(.bold)
                        .foregroundStyle(env.accentColor)
                }
            }

            // Enclave Status
            Text(isLocked ? "Hardware Enclave Locked · Tap to unlock vault" : "Hardware Enclave Unlocked")
                .font(.subheadline)
                .fontWeight(isLocked ? .semibold : .regular)
                .foregroundStyle(isLocked ? EcosystemTheme.enclaveRose : EcosystemTheme.enclaveEmerald)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)

            // Active Signer Pulse / Checkmark
            if isSelected {
                HStack(spacing: 5) {
                    Circle()
                        .fill(isLocked ? EcosystemTheme.enclaveAmber : EcosystemTheme.enclaveEmerald)
                        .frame(width: 7, height: 7)
                        .shadow(color: (isLocked ? EcosystemTheme.enclaveAmber : EcosystemTheme.enclaveEmerald).opacity(0.8), radius: 3)
                    Text(isLocked ? "Tap Card to Unlock" : "Active Signer")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(isLocked ? EcosystemTheme.enclaveAmber : EcosystemTheme.enclaveEmerald)
                }
            } else {
                Text("Swipe to Activate")
                    .font(.caption2)
                    .foregroundStyle(EcosystemTheme.textMuted)
            }
        }
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity)
        .background(
            ZStack {
                EcosystemTheme.cardBackground(for: env.state.themeMode, hasWallpaper: env.state.backgroundImageURL != nil)
                if isSelected {
                    env.accentColor.opacity(0.08)
                }
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(isSelected ? env.accentColor.opacity(0.5) : EcosystemTheme.cardBorder(for: env.state.themeMode), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if isLocked {
                #if os(iOS)
                let generator = UIImpactFeedbackGenerator(style: .medium)
                generator.prepare()
                generator.impactOccurred()
                #endif
                triggerUnlockFlow()
            } else if !isSelected {
                selectPersonaWithHaptic(persona)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(persona.label), \(personaTierPillText(for: persona))")
        .accessibilityValue(isLocked ? "Locked" : (isSelected ? "Active Signer" : "Inactive"))
        .accessibilityHint(isLocked ? "Double tap to unlock vault." : (signablePersonas.count > 1 ? "Swipe up or down with one finger to cycle personas." : ""))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                cyclePersonaNext()
            case .decrement:
                cyclePersonaPrevious()
            @unknown default:
                break
            }
        }
    }
    
    private func simpleModeContent(isTablet: Bool) -> some View {
        let hasWallpaper = env.state.backgroundImageURL != nil
        return VStack(spacing: 18) {
            Spacer().frame(height: 4)
            
            // Swipeable Friendly Persona Card
            TabView(selection: simplePersonaSelectionBinding) {
                ForEach(signablePersonas) { persona in
                    simplePersonaCard(persona: persona)
                        .tag(persona.id)
                        .padding(.horizontal)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 256)
            
            // Paging Indicator Dots & Hint (when more than 1 persona)
            if signablePersonas.count > 1 {
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        ForEach(signablePersonas) { p in
                            Circle()
                                .fill(p.id == env.state.activePersona.id ? env.accentColor : EcosystemTheme.cardBorder(for: env.state.themeMode))
                                .frame(width: p.id == env.state.activePersona.id ? 8 : 6, height: p.id == env.state.activePersona.id ? 8 : 6)
                                .animation(.easeInOut(duration: 0.2), value: env.state.activePersona.id)
                        }
                    }
                    .accessibilityHidden(true)
                    
                    Text("Swipe card to switch identity")
                        .font(.caption2)
                        .foregroundStyle(EcosystemTheme.textSecondary(for: env.state.themeMode))
                        .accessibilityHidden(true)
                }
                .padding(.top, -6)
            }
            
            // Action Bar: Scan QR + My QR
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    Button {
                        isShowingScanner = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "qrcode.viewfinder")
                                .font(.title3)
                            Text("Scan QR")
                                .font(.headline)
                                .fontWeight(.bold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(env.accentColor)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    
                    Button {
                        if isTablet {
                            selectedTabletPane = .myQr
                        } else {
                            isShowingMyContactQr = true
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "qrcode")
                                .font(.title3)
                            Text("My QR")
                                .font(.headline)
                                .fontWeight(.bold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(EcosystemTheme.cardBackground(for: env.state.themeMode, hasWallpaper: hasWallpaper))
                        .foregroundStyle(EcosystemTheme.textPrimary(for: env.state.themeMode))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14)
                                .stroke(EcosystemTheme.cardBorder(for: env.state.themeMode), lineWidth: 1)
                        )
                    }
                }
                
                VStack(spacing: 10) {
                    Button {
                        isShowingScanner = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "qrcode.viewfinder")
                            Text("Scan QR")
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(env.accentColor)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    Button {
                        if isTablet {
                            selectedTabletPane = .myQr
                        } else {
                            isShowingMyContactQr = true
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "qrcode")
                            Text("My QR")
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(EcosystemTheme.cardBackground(for: env.state.themeMode, hasWallpaper: hasWallpaper))
                        .foregroundStyle(EcosystemTheme.textPrimary(for: env.state.themeMode))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(EcosystemTheme.cardBorder(for: env.state.themeMode), lineWidth: 1)
                        )
                    }
                }
            }
            .padding(.horizontal)
            
            // High-Contrast Peer Contacts Pill
            Button {
                if isTablet {
                    selectedTabletPane = .contacts
                } else {
                    isShowingContacts = true
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "person.2.fill")
                        .foregroundStyle(env.accentColor)
                    Text("Peer Contacts")
                        .fontWeight(.semibold)
                        .foregroundStyle(EcosystemTheme.textPrimary(for: env.state.themeMode))
                }
                .font(.subheadline)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(EcosystemTheme.cardBackground(for: env.state.themeMode, hasWallpaper: hasWallpaper))
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke(EcosystemTheme.cardBorder(for: env.state.themeMode), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(env.state.themeMode == .auditorDaylight ? 0.08 : 0.2), radius: 4, y: 2)
            }
            .accessibilityLabel("Open Peer Contacts")
            
            // Bottom Thumb-Zone Vault Lock / Unlock Action Bar
            simpleModeBottomLockBar
                .padding(.horizontal)
            
            statusAndErrorSection
        }
    }
    
    @ViewBuilder
    private var simpleModeBottomLockBar: some View {
        let hasWallpaper = env.state.backgroundImageURL != nil
        if env.state.isUnlocked {
            Button {
                Task {
                    await env.handleIntent(.panicLock)
                }
            } label: {
                Label("Lock Vault", systemImage: "bolt.shield.fill")
                    .font(.headline)
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .padding(14)
                    .background(EcosystemTheme.enclaveRose.opacity(0.16))
                    .foregroundStyle(EcosystemTheme.enclaveRose)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(EcosystemTheme.enclaveRose.opacity(0.45), lineWidth: 1)
                    )
            }
            .accessibilityLabel("Lock Vault")
            .accessibilityHint("Immediately locks your vault, purges volatile keys, and engages step-up protection.")
        } else {
            VStack(spacing: 8) {
                if env.state.isStepUpLockActive {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.shield.fill")
                            .foregroundStyle(EcosystemTheme.enclaveAmber)
                        Text("Step-Up Protection Active — Passphrase Required")
                            .font(.caption2)
                            .fontWeight(.bold)
                            .foregroundStyle(EcosystemTheme.enclaveAmber)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(EcosystemTheme.cardBackground(for: env.state.themeMode, hasWallpaper: hasWallpaper))
                    .clipShape(Capsule())
                    .overlay(
                        Capsule().stroke(EcosystemTheme.enclaveAmber.opacity(0.45), lineWidth: 1)
                    )
                } else if env.state.unlockMode == .biometricOnly && env.state.hasConfiguredPin {
                    Button {
                        Task {
                            await env.handleIntent(.elevateStepUpLock)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "shield.lefthalf.filled")
                            Text("Step-Up Lock (Require PIN)")
                                .font(.caption2)
                                .fontWeight(.bold)
                        }
                        .foregroundStyle(EcosystemTheme.enclaveAmber)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(EcosystemTheme.cardBackground(for: env.state.themeMode, hasWallpaper: hasWallpaper))
                        .clipShape(Capsule())
                        .overlay(
                            Capsule().stroke(EcosystemTheme.enclaveAmber.opacity(0.45), lineWidth: 1)
                        )
                    }
                    .accessibilityLabel("Step-Up Lock")
                    .accessibilityHint("Elevates lock protection to require PIN on next unlock.")
                }
                
                Button {
                    triggerUnlockFlow()
                } label: {
                    Label("Unlock Vault", systemImage: "lock.open.fill")
                        .font(.headline)
                        .fontWeight(.bold)
                        .frame(maxWidth: .infinity)
                        .padding(14)
                        .background(EcosystemTheme.enclaveEmerald)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .shadow(color: EcosystemTheme.enclaveEmerald.opacity(0.3), radius: 8, y: 3)
                }
                .accessibilityLabel("Unlock Vault")
                .accessibilityHint("Triggers biometric scan or passphrase entry to unlock your sovereign vault.")
            }
        }
    }
    
    // MARK: - Booting View
    
    private var bootingSplashView: some View {
        ZStack {
            EnclaveCanvasBackground(themeMode: env.state.themeMode, wallpaperURL: env.state.backgroundImageURL)
            
            VStack(spacing: 20) {
                Image("EcosystemLogo")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 80, height: 80)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(EcosystemTheme.accent(for: env.state.accentColor).opacity(0.35), lineWidth: 1)
                    )
                    .shadow(color: EcosystemTheme.accent(for: env.state.accentColor).opacity(0.2), radius: 12, x: 0, y: 4)
                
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

// MARK: - Tablet My Contact QR Detail Pane

private struct TabletMyContactQrPane: View {
    @Environment(AppEnvironment.self) private var env
    @State private var selectedPersonaDid: String = ""
    @State private var hasCopied: Bool = false
    @State private var hasCopiedDid: Bool = false
    
    private var shareablePersonas: [Persona] {
        env.state.availablePersonas.filter { !$0.isRootAnchor }
    }
    
    private var activeSelectedPersona: Persona {
        shareablePersonas.first { $0.didKey == selectedPersonaDid }
            ?? shareablePersonas.first { $0.isPublicPersona }
            ?? shareablePersonas.first
            ?? env.state.activePersona
    }
    
    private var contactUri: String {
        let p = activeSelectedPersona
        let didEncoded = p.didKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? p.didKey
        let nameEncoded = p.label.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? p.label
        var uri = "iyoucontact://add?did=\(didEncoded)&name=\(nameEncoded)&level=\(p.level)&ver=1"
        if let pubkey = p.nostrPubkeyHex {
            uri += "&pubkey=\(pubkey)"
        }
        if let handle = p.handle, !handle.isEmpty,
           let handleEncoded = handle.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            uri += "&handle=\(handleEncoded)"
        }
        if let nip05 = p.nip05, !nip05.isEmpty,
           let nip05Encoded = nip05.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            uri += "&nip05=\(nip05Encoded)"
        }
        return uri
    }
    
    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                // Header
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("My Public Contact QR")
                            .font(.title2)
                            .fontWeight(.bold)
                            .foregroundStyle(EcosystemTheme.textPrimary)
                        Text("Share your Level 1 public address or Level 2 contextual identity.")
                            .font(.subheadline)
                            .foregroundStyle(EcosystemTheme.textSecondary)
                    }
                    Spacer()
                }
                .padding(.horizontal)
                .padding(.top, 16)
                
                // Persona Switcher (if multiple personas available)
                if shareablePersonas.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(shareablePersonas) { persona in
                                let isSelected = persona.didKey == activeSelectedPersona.didKey
                                Button {
                                    selectedPersonaDid = persona.didKey
                                } label: {
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(isSelected ? env.accentColor : EcosystemTheme.textSecondary)
                                            .frame(width: 8, height: 8)
                                        Text(persona.label)
                                            .font(.caption)
                                            .fontWeight(isSelected ? .bold : .medium)
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(isSelected ? EcosystemTheme.cardBackground : Color.clear)
                                    .foregroundStyle(isSelected ? EcosystemTheme.textPrimary : EcosystemTheme.textSecondary)
                                    .clipShape(Capsule())
                                    .overlay(
                                        Capsule()
                                            .stroke(isSelected ? env.accentColor : EcosystemTheme.cardBorder, lineWidth: 1)
                                    )
                                }
                            }
                        }
                        .padding(.horizontal)
                    }
                }
                
                // Main QR Card
                HStack(alignment: .center, spacing: 32) {
                    QRCodeView(content: contactUri, size: 220)
                        .shadow(color: env.accentColor.opacity(0.2), radius: 16, x: 0, y: 6)
                    
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(activeSelectedPersona.label)
                                .font(.title3)
                                .fontWeight(.bold)
                                .foregroundStyle(EcosystemTheme.textPrimary)
                            
                            if let handle = activeSelectedPersona.handle, !handle.isEmpty {
                                Text("@\(handle.hasPrefix("@") ? String(handle.dropFirst()) : handle)")
                                    .font(.subheadline)
                                    .fontWeight(.bold)
                                    .foregroundStyle(env.accentColor)
                            }
                            
                            if let nip05 = activeSelectedPersona.nip05, !nip05.isEmpty {
                                Text(nip05)
                                    .font(.caption2)
                                    .foregroundStyle(EcosystemTheme.textSecondary)
                            }
                            
                            Text("Level \(activeSelectedPersona.level) · Public Peer Anchor")
                                .font(.subheadline)
                                .foregroundStyle(EcosystemTheme.slate300)
                        }
                        
                        Button {
                            #if os(iOS)
                            UIPasteboard.general.string = contactUri
                            let feedback = UINotificationFeedbackGenerator()
                            feedback.notificationOccurred(.success)
                            #endif
                            hasCopied = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                hasCopied = false
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: hasCopied ? "checkmark" : "doc.on.doc")
                                Text(hasCopied ? "Link Copied!" : "Copy Contact Link")
                                    .fontWeight(.semibold)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(hasCopied ? EcosystemTheme.enclaveEmerald : env.accentColor)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(EcosystemTheme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                )
                .padding(.horizontal)
                
                // Active Signer Inspector
                VStack(alignment: .leading, spacing: 14) {
                    Text("IDENTITY KEY INSPECTOR")
                        .font(.caption2)
                        .fontWeight(.bold)
                        .foregroundStyle(EcosystemTheme.textMuted)
                    
                    VStack(alignment: .leading, spacing: 6) {
                        Text("DID Multicodec (ed25519-pub 0xed01)")
                            .font(.caption2)
                            .foregroundStyle(EcosystemTheme.textSecondary)
                        
                        HStack {
                            Text(activeSelectedPersona.didKey)
                                .font(.system(.footnote, design: .monospaced))
                                .foregroundStyle(EcosystemTheme.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            Button {
                                #if os(iOS)
                                UIPasteboard.general.string = activeSelectedPersona.didKey
                                #endif
                                hasCopiedDid = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                    hasCopiedDid = false
                                }
                            } label: {
                                Image(systemName: hasCopiedDid ? "checkmark" : "doc.on.doc")
                                    .font(.caption)
                                    .foregroundStyle(hasCopiedDid ? EcosystemTheme.enclaveEmerald : env.accentColor)
                            }
                        }
                    }
                    .padding(12)
                    .background(EcosystemTheme.background)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    
                    Text("Level 0 Root Anchor is permanently air-gapped. Peers communicate directly with your Level 1 public identity.")
                        .font(.caption2)
                        .foregroundStyle(EcosystemTheme.textMuted)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(EcosystemTheme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                )
                .padding(.horizontal)
            }
            .padding(.bottom, 24)
        }
    }
}
