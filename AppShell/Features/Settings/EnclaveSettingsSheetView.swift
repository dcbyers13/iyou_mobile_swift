import SwiftUI
import PhotosUI
import iyou_enclave_core

/// Comprehensive sovereign enclave configuration and security settings sheet.
public struct EnclaveSettingsSheetView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    
    @State private var showingDesktopPairing = false
    @State private var showingBackupMigration = false
    @State private var outboxCount: Int = 0
    @State private var relayProbeResults: [String: RelayStatus] = [:]
    @State private var isProbingRelays = false
    
    // Appearance & Photos State
    @State private var selectedPhotoItem: PhotosPickerItem? = nil
    
    // New Persona State
    @State private var showingNewPersonaAlert = false
    @State private var newPersonaNameInput = ""
    @State private var newPersonaHandleInput = ""
    
    // Passphrase Change / Mode Switch Dialog State
    @State private var showingPinPrompt = false
    @State private var targetUnlockMode: EnclaveUnlockMode? = nil
    @State private var currentPinInput = ""
    @State private var newPinInput = ""
    @State private var confirmPinInput = ""
    @State private var pinErrorMessage: String? = nil
    
    // Add Relay State
    @State private var showingAddRelayAlert = false
    @State private var newRelayUrlInput = "wss://"
    
    // Persona Editing State
    @State private var editingPersonaDid: String? = nil
    @State private var editingPersonaLabel = ""
    @State private var editingPersonaHandle = ""
    @State private var personaEditError: String? = nil
    
    // Standalone Backup Reminder State
    @State private var isStandaloneBackupReminderDismissed = false
    
    // Credentials Pocket & Session Revoke State
    @State private var showingCredentialsPocket = false
    @State private var showingRevokeConfirmDialog = false
    @State private var showingRevokePinPrompt = false
    @State private var revokePinInput = ""
    
    // Symmetrical Companion Unpair State (§5.5.4)
    @State private var showingUnpairSheet = false
    @State private var unpairConfirmationInput = ""
    @State private var unpairPinInput = ""
    @State private var unpairErrorMessage: String? = nil
    @State private var isProcessingUnpair = false
    
    public init() {}
    
    public var body: some View {
        NavigationStack {
            ZStack {
                EcosystemTheme.canvasBackground(for: env.state.themeMode)
                    .ignoresSafeArea()
                
                ScrollView {
                    VStack(spacing: 24) {
                        // Section 1: Appearance & Personalization
                        appearanceAndPersonalizationSection
                        
                        // Section 2: Unlock Gate & Security
                        unlockGateSection
                        
                        // Section 3: Credentials Pocket
                        credentialsPocketSection
                        
                        // Section 4: Personas & Accessibility
                        personasAndAccessibilitySection
                        
                        // Section 5: Relay Endpoints
                        relayEndpointsSection
                        
                        // Section 6: Desktop Pairing & Sync
                        desktopPairingAndSyncSection
                        
                        // Section 7: Backup & Device Transfer
                        backupAndDeviceTransferSection
                    }
                    .padding()
                }
            }
            .navigationTitle("Enclave Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(env.state.themeMode == .obsidianDark ? .dark : .light, for: .navigationBar)
            .toolbarBackground(EcosystemTheme.canvasBackground(for: env.state.themeMode), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(EcosystemTheme.accent(for: env.state.accentColor))
                        .keyboardShortcut(.cancelAction)
                }
            }
            .tint(EcosystemTheme.accent(for: env.state.accentColor))
            .task {
                await refreshData()
            }
            .sheet(isPresented: $showingDesktopPairing) {
                DesktopPairingSheetView()
                    .environment(env)
                    .preferredColorScheme(env.state.themeMode == .obsidianDark ? .dark : .light)
            }
            .sheet(isPresented: $showingBackupMigration) {
                VaultBackupMigrationSheet()
                    .environment(env)
                    .preferredColorScheme(env.state.themeMode == .obsidianDark ? .dark : .light)
            }
            .sheet(isPresented: Binding(
                get: { env.state.pendingOfflineSyncUri != nil },
                set: { if !$0 { Task { await env.handleIntent(.dismissOfflineSyncQr) } } }
            )) {
                if let uri = env.state.pendingOfflineSyncUri {
                    OfflineSyncQrSheet(uri: uri)
                        .environment(env)
                        .preferredColorScheme(env.state.themeMode == .obsidianDark ? .dark : .light)
                }
            }
            .sheet(isPresented: $showingCredentialsPocket) {
                CredentialsListSheet()
                    .environment(env)
                    .preferredColorScheme(env.state.themeMode == .obsidianDark ? .dark : .light)
            }
            .sheet(isPresented: $showingUnpairSheet) {
                NavigationStack {
                    ZStack {
                        EcosystemTheme.canvasBackground(for: env.state.themeMode)
                            .ignoresSafeArea()
                        
                        VStack(spacing: 20) {
                            Image(systemName: "exclamationmark.octagon.fill")
                                .font(.system(size: 54))
                                .foregroundStyle(EcosystemTheme.enclaveRose)
                                .padding(.top, 12)
                            
                            Text("Unpair & Wipe This Companion")
                                .font(.title3)
                                .fontWeight(.bold)
                                .foregroundStyle(EcosystemTheme.textPrimary)
                            
                            VStack(alignment: .leading, spacing: 10) {
                                Text("High-Friction Safeguard (§5.5.4)")
                                    .font(.caption)
                                    .fontWeight(.bold)
                                    .foregroundStyle(EcosystemTheme.enclaveRose)
                                
                                Text("This action will:")
                                    .font(.footnote)
                                    .foregroundStyle(EcosystemTheme.textPrimary)
                                
                                VStack(alignment: .leading, spacing: 6) {
                                    Label("Broadcast signed Nostr self-revocation event (kind: 24133)", systemImage: "antenna.radiowaves.left.and.right")
                                    Label("Zeroize root seed from iOS Hardware Keychain", systemImage: "key.slash.fill")
                                    Label("Wipe contacts, credentials, persona cache, and outbox", systemImage: "trash.fill")
                                    Label("Reset client to fresh onboarding state", systemImage: "arrow.counterclockwise")
                                }
                                .font(.caption2)
                                .foregroundStyle(EcosystemTheme.textSecondary)
                            }
                            .padding()
                            .background(EcosystemTheme.cardBackground(for: env.state.themeMode))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(EcosystemTheme.enclaveRose.opacity(0.3), lineWidth: 1)
                            )
                            .padding(.horizontal)
                            
                            if env.state.unlockMode.requiresPassphrase {
                                SecureField("Local PIN / Passphrase", text: $unpairPinInput)
                                    .textFieldStyle(.plain)
                                    .padding(12)
                                    .background(EcosystemTheme.cardBackground(for: env.state.themeMode))
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .stroke(EcosystemTheme.cardBorder(for: env.state.themeMode), lineWidth: 1)
                                    )
                                    .padding(.horizontal)
                            }
                            
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Type UNPAIR to confirm:")
                                    .font(.caption2)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(EcosystemTheme.textSecondary)
                                
                                TextField("UNPAIR", text: $unpairConfirmationInput)
                                    .textFieldStyle(.plain)
                                    .autocorrectionDisabled()
                                    .textInputAutocapitalization(.characters)
                                    .padding(12)
                                    .background(EcosystemTheme.cardBackground(for: env.state.themeMode))
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .stroke(EcosystemTheme.cardBorder(for: env.state.themeMode), lineWidth: 1)
                                    )
                            }
                            .padding(.horizontal)
                            
                            if let err = unpairErrorMessage {
                                Text(err)
                                    .font(.caption2)
                                    .foregroundStyle(EcosystemTheme.enclaveRose)
                                    .padding(.horizontal)
                            }
                            
                            Spacer()
                            
                            Button(role: .destructive) {
                                executeUnpairAndWipe()
                            } label: {
                                HStack {
                                    if isProcessingUnpair {
                                        ProgressView().tint(.white).padding(.trailing, 4)
                                    }
                                    Text("Confirm Unpair & Wipe")
                                        .fontWeight(.bold)
                                }
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(isUnpairButtonDisabled ? EcosystemTheme.cardBorder : EcosystemTheme.enclaveRose)
                                .foregroundStyle(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                            .disabled(isUnpairButtonDisabled || isProcessingUnpair)
                            .padding(.horizontal)
                            .padding(.bottom, 12)
                        }
                    }
                    .navigationTitle("Detachment Safeguard")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { showingUnpairSheet = false }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
            }
            .confirmationDialog(
                "Revoke Active Web Sessions?",
                isPresented: $showingRevokeConfirmDialog,
                titleVisibility: .visible
            ) {
                Button("Revoke All Web Sessions", role: .destructive) {
                    Task {
                        await env.handleIntent(.revokeActiveWebSessions(passphrase: nil))
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This will broadcast a signed invalidation event across relays to immediately terminate all active IdP web sessions for your personas.")
            }
            .alert("Revoke Web Sessions", isPresented: $showingRevokePinPrompt) {
                SecureField("PIN / Passphrase", text: $revokePinInput)
                Button("Revoke Sessions", role: .destructive) {
                    let pass = revokePinInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task {
                        await env.handleIntent(.revokeActiveWebSessions(passphrase: pass))
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Enter your local PIN / passphrase to authenticate session revocation.")
            }
            .alert("Web Sessions Revoked", isPresented: Binding(
                get: { env.state.sessionRevokeSuccess },
                set: { if !$0 { Task { await env.handleIntent(.dismissSessionRevokeSuccess) } } }
            )) {
                Button("OK") {
                    Task {
                        await env.handleIntent(.dismissSessionRevokeSuccess)
                    }
                }
            } message: {
                Text("All active browser sessions across relays have been terminated and queued for desktop sync.")
            }
            .alert("New Contextual Persona (L2)", isPresented: $showingNewPersonaAlert) {
                TextField("Label (e.g. Work, Gaming)", text: $newPersonaNameInput)
                TextField("@handle (optional, 3–30 chars)", text: $newPersonaHandleInput)
                Button("Create") {
                    let name = newPersonaNameInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    let handle = newPersonaHandleInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task {
                        await env.handleIntent(.createContextualPersona(
                            label: name.isEmpty ? nil : name,
                            handle: handle.isEmpty ? nil : handle
                        ))
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Derives next sovereign persona index from root seed. Optional @handle derives <handle>@iyou.me and queues for iyou_home delta sync.")
            }
            .alert("Configure Gate Passphrase", isPresented: $showingPinPrompt) {
                if env.state.unlockMode.requiresPassphrase {
                    SecureField("Current PIN / Passphrase", text: $currentPinInput)
                }
                SecureField("New PIN (min 6 characters)", text: $newPinInput)
                SecureField("Confirm New PIN", text: $confirmPinInput)
                Button("Apply") {
                    applyPinAndModeChange()
                }
                Button("Cancel", role: .cancel) {
                    targetUnlockMode = nil
                }
            } message: {
                Text(pinErrorMessage ?? "Set a 6+ character PIN or alphanumeric passphrase to wrap the hardware root seed.")
            }
            .alert("Add WebSocket Relay", isPresented: $showingAddRelayAlert) {
                TextField("wss://...", text: $newRelayUrlInput)
                Button("Add") {
                    if let url = URL(string: newRelayUrlInput.trimmingCharacters(in: .whitespacesAndNewlines)),
                       url.scheme == "wss" || url.scheme == "ws" {
                        Task {
                            await env.handleIntent(.addRelayEndpoint(url))
                            await probeAllRelays()
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Enter the WebSocket URL of the ecosystem or LAN relay.")
            }
        }
    }
    
    // MARK: - Section: Appearance & Personalization
    
    private var appearanceAndPersonalizationSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "paintpalette.fill")
                    .foregroundStyle(EcosystemTheme.accent(for: env.state.accentColor))
                Text("APPEARANCE & PERSONALIZATION")
                    .font(.caption2)
                    .fontWeight(.bold)
                    .foregroundStyle(EcosystemTheme.textSecondary(for: env.state.themeMode))
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Appearance and Personalization Section")
            
            // Theme Selector
            VStack(alignment: .leading, spacing: 8) {
                Text("Enclave Theme")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(EcosystemTheme.textPrimary(for: env.state.themeMode))
                
                HStack(spacing: 4) {
                    ForEach(EnclaveThemeMode.allCases, id: \.self) { mode in
                        let isSelected = mode == env.state.themeMode
                        Button {
                            Task {
                                await env.handleIntent(.setThemeMode(mode))
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: mode == .obsidianDark ? "moon.stars.fill" : "sun.max.fill")
                                    .font(.system(size: 12))
                                Text(mode.displayName)
                                    .font(.system(size: 13, weight: isSelected ? .bold : .medium))
                            }
                            .foregroundStyle(isSelected ? (mode == .obsidianDark ? Color.white : Color.black) : EcosystemTheme.textSecondary(for: env.state.themeMode))
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(
                                isSelected ?
                                    (mode == .obsidianDark ? Color(red: 30/255, green: 41/255, blue: 59/255) : Color(red: 226/255, green: 232/255, blue: 240/255)) :
                                    Color.clear
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .accessibilityLabel("\(mode.displayName) theme")
                        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : [.isButton])
                    }
                }
                .padding(3)
                .background(EcosystemTheme.subtleWell(for: env.state.themeMode))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(EcosystemTheme.cardBorder(for: env.state.themeMode), lineWidth: 1)
                )
            }
            
            Divider().background(EcosystemTheme.cardBorder(for: env.state.themeMode))
            
            // Signature Accent Row
            VStack(alignment: .leading, spacing: 10) {
                Text("Signature Accent")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(EcosystemTheme.textPrimary(for: env.state.themeMode))
                
                HStack(spacing: 12) {
                    ForEach(EnclaveAccentColor.allCases, id: \.self) { accent in
                        let isSelected = accent == env.state.accentColor
                        let color = EcosystemTheme.accent(for: accent)
                        Button {
                            Task {
                                await env.handleIntent(.setAccentColor(accent))
                            }
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(color)
                                    .frame(width: 36, height: 36)
                                
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(Color.white)
                                }
                            }
                            .overlay(
                                Circle()
                                    .stroke(isSelected ? (env.state.themeMode == .obsidianDark ? Color.white : Color.black) : Color.clear, lineWidth: 2)
                                    .padding(-3)
                            )
                        }
                        .accessibilityLabel("\(accent.displayName) accent")
                        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : [.isButton])
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
            
            Divider().background(EcosystemTheme.cardBorder(for: env.state.themeMode))
            
            // Match Home Screen Icon to Accent Toggle
            Toggle(isOn: Binding(
                get: { env.state.syncAppIconToTheme },
                set: { enabled in
                    Task {
                        await env.handleIntent(.setSyncAppIconToTheme(enabled))
                    }
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Match Home Screen Icon to Accent")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(EcosystemTheme.textPrimary(for: env.state.themeMode))
                    Text("Automatically syncs your iOS home screen icon with the selected signature accent.")
                        .font(.caption2)
                        .foregroundStyle(EcosystemTheme.textSecondary(for: env.state.themeMode))
                }
            }
            .tint(EcosystemTheme.accent(for: env.state.accentColor))
            .accessibilityLabel("Match Home Screen Icon to Accent")
            
            Divider().background(EcosystemTheme.cardBorder(for: env.state.themeMode))
            
            // Advanced Mode Toggle (inversely bound to isSimpleMode)
            Toggle(isOn: Binding(
                get: { !env.state.isSimpleMode },
                set: { advancedEnabled in
                    Task {
                        await env.handleIntent(.setSimpleMode(!advancedEnabled))
                    }
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Advanced Mode")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(EcosystemTheme.textPrimary(for: env.state.themeMode))
                    Text("Show technical DIDs, derivation indices, credentials, and pairing tools.")
                        .font(.caption2)
                        .foregroundStyle(EcosystemTheme.textSecondary(for: env.state.themeMode))
                }
            }
            .tint(EcosystemTheme.accent(for: env.state.accentColor))
            .accessibilityLabel("Advanced Mode Toggle")
            
            Divider().background(EcosystemTheme.cardBorder(for: env.state.themeMode))
            
            // Background Wallpaper Picker & Clear
            VStack(alignment: .leading, spacing: 10) {
                Text("Background Wallpaper")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(EcosystemTheme.textPrimary(for: env.state.themeMode))
                
                Text("Custom frosted background photo for the enclave cockpit.")
                    .font(.caption2)
                    .foregroundStyle(EcosystemTheme.textSecondary(for: env.state.themeMode))
                
                let hasWallpaper = env.state.backgroundImageURL != nil
                let accent = EcosystemTheme.accent(for: env.state.accentColor)
                
                HStack(spacing: 12) {
                    PhotosPicker(
                        selection: $selectedPhotoItem,
                        matching: .images,
                        photoLibrary: .shared()
                    ) {
                        HStack(spacing: 8) {
                            Image(systemName: "photo.badge.plus")
                                .font(.subheadline)
                            Text(hasWallpaper ? "Change Background Photo" : "Choose Background Photo")
                                .font(.subheadline)
                                .fontWeight(.medium)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(accent.opacity(0.15))
                        .foregroundStyle(accent)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(accent.opacity(0.35), lineWidth: 1)
                        )
                    }
                    .accessibilityLabel("Choose background photo")
                    
                    if hasWallpaper {
                        Button(role: .destructive) {
                            Task {
                                await env.handleIntent(.clearBackgroundImage)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "trash")
                                    .font(.subheadline)
                                Text("Remove")
                                    .font(.subheadline)
                                    .fontWeight(.medium)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(Color.red.opacity(0.12))
                            .foregroundStyle(Color.red)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(Color.red.opacity(0.3), lineWidth: 1)
                            )
                        }
                        .accessibilityLabel("Remove wallpaper")
                    }
                }
                .onChange(of: selectedPhotoItem) { _, newItem in
                    guard let newItem else { return }
                    Task {
                        if let data = try? await newItem.loadTransferable(type: Data.self) {
                            await env.handleIntent(.setBackgroundImageData(data))
                        }
                        selectedPhotoItem = nil
                    }
                }
            }
        }
        .padding()
        .background(EcosystemTheme.cardBackground(for: env.state.themeMode))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(EcosystemTheme.cardBorder(for: env.state.themeMode), lineWidth: 1)
        )
    }
    
    // MARK: - Section 1: Unlock Gate & Security
    
    private var unlockGateSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "shield.lefthalf.filled")
                    .foregroundStyle(EcosystemTheme.accent(for: env.state.accentColor))
                Text("UNLOCK GATE & SECURITY")
                    .font(.caption2)
                    .fontWeight(.bold)
                    .foregroundStyle(EcosystemTheme.slate300)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Unlock Gate and Security Section")
            
            VStack(alignment: .leading, spacing: 10) {
                Text("Local Authentication Mode")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(EcosystemTheme.textPrimary)
                
                ForEach(EnclaveUnlockMode.allCases, id: \.self) { mode in
                    Button {
                        if mode == env.state.unlockMode { return }
                        if mode.requiresPassphrase {
                            targetUnlockMode = mode
                            currentPinInput = ""
                            newPinInput = ""
                            confirmPinInput = ""
                            pinErrorMessage = nil
                            showingPinPrompt = true
                        } else {
                            Task {
                                await env.handleIntent(.setUnlockMode(mode, currentPassphrase: nil, newPassphrase: nil))
                            }
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(mode.displayName)
                                    .font(.subheadline)
                                    .foregroundStyle(EcosystemTheme.textPrimary)
                                Text(modeDescription(mode))
                                    .font(.caption2)
                                    .foregroundStyle(EcosystemTheme.textSecondary)
                            }
                            Spacer()
                            if env.state.unlockMode == mode {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(EcosystemTheme.accent(for: env.state.accentColor))
                            }
                        }
                        .padding(10)
                        .background(EcosystemTheme.canvasBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .accessibilityLabel("\(mode.displayName), \(env.state.unlockMode == mode ? "Selected" : "Not selected")")
                }
            }
            
            Divider().background(EcosystemTheme.cardBorder)
            
            // Grace Window Selector
            VStack(alignment: .leading, spacing: 8) {
                Text("Biometric Grace Window")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(EcosystemTheme.textPrimary)
                
                HStack(spacing: 4) {
                    ForEach(GraceWindowDuration.allCases, id: \.self) { duration in
                        let isSelected = duration == env.state.graceWindow
                        Button {
                            Task {
                                await env.handleIntent(.setGraceWindow(duration))
                            }
                        } label: {
                            Text(duration.displayName)
                                .font(.system(size: 12, weight: isSelected ? .bold : .medium))
                                .foregroundStyle(isSelected ? EcosystemTheme.background : EcosystemTheme.slate200)
                                .frame(maxWidth: .infinity, minHeight: 34)
                                .background(isSelected ? Color.white : Color.clear)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .accessibilityLabel("\(duration.displayName) grace window")
                    }
                }
                .padding(3)
                .background(EcosystemTheme.canvasBackground)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(EcosystemTheme.slate700.opacity(0.6), lineWidth: 1)
                )
            }
            
            Divider().background(EcosystemTheme.cardBorder)
            
            // Remote Session Kill-Switch
            VStack(alignment: .leading, spacing: 8) {
                Text("Remote Web Session Revocation")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(EcosystemTheme.textPrimary)
                
                Text("Terminate all active browser sessions across relays for your personas (OMNI-ENCLAVE-SPEC-V1 §4.3). Requires fresh authentication.")
                    .font(.caption2)
                    .foregroundStyle(EcosystemTheme.textSecondary)
                
                Button {
                    if env.state.unlockMode.requiresPassphrase {
                        revokePinInput = ""
                        showingRevokePinPrompt = true
                    } else {
                        showingRevokeConfirmDialog = true
                    }
                } label: {
                    HStack {
                        if env.state.isRevokingSessions {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(0.8)
                            Text("Revoking Sessions...")
                        } else {
                            Image(systemName: "bolt.badge.xmark")
                            Text("Revoke Active Web Sessions")
                        }
                    }
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .background(Color.red.opacity(0.85))
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .disabled(env.state.isRevokingSessions)
            }
            
            Divider().background(EcosystemTheme.cardBorder)
            
            // Symmetrical Companion Unpair (§5.5.4)
            VStack(alignment: .leading, spacing: 8) {
                Text("Companion Node Detachment")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(EcosystemTheme.textPrimary)
                
                Text("Sever relationship with iyou_home desktop. Broadcasts a signed self-revocation event (kind: 24133) and zeroizes all local seeds, contacts, and credentials.")
                    .font(.caption2)
                    .foregroundStyle(EcosystemTheme.textSecondary)
                
                Button {
                    unpairConfirmationInput = ""
                    unpairPinInput = ""
                    unpairErrorMessage = nil
                    showingUnpairSheet = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "xmark.shield.fill")
                        Text("Unpair & Wipe This Companion")
                    }
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .background(EcosystemTheme.enclaveRose.opacity(0.18))
                    .foregroundStyle(EcosystemTheme.enclaveRose)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(EcosystemTheme.enclaveRose.opacity(0.4), lineWidth: 1)
                    )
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
    }
    
    // MARK: - Section 3: Credentials Pocket
    
    private var credentialsPocketSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "person.text.rectangle.fill")
                    .foregroundStyle(EcosystemTheme.accent(for: env.state.accentColor))
                Text("CREDENTIALS POCKET")
                    .font(.caption2)
                    .fontWeight(.bold)
                    .foregroundStyle(EcosystemTheme.slate300)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Credentials Pocket Section")
            
            Button {
                showingCredentialsPocket = true
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Verifiable Credentials")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(EcosystemTheme.textPrimary)
                        Text("\(env.state.storedCredentials.count) credential(s) in pocket")
                            .font(.caption2)
                            .foregroundStyle(EcosystemTheme.textSecondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(EcosystemTheme.textSecondary)
                }
                .padding(12)
                .background(EcosystemTheme.canvasBackground)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding()
        .background(EcosystemTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
        )
    }
    
    // MARK: - Section 2: Personas & Accessibility
    
    private var personasAndAccessibilitySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "person.2.badge.gearshape.fill")
                    .foregroundStyle(EcosystemTheme.enclaveAccentViolet)
                Text("PERSONAS & ACCESSIBILITY")
                    .font(.caption2)
                    .fontWeight(.bold)
                    .foregroundStyle(EcosystemTheme.slate300)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Personas and Accessibility Section")
            
            // Custom Persona Display Names & @handles (RFC-006)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Persona Display Names & @handles")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(EcosystemTheme.textPrimary)
                    Spacer()
                    if env.state.pairedHomeDeviceDid == nil && !env.state.isDependentLeaf {
                        Text("STANDALONE")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(EcosystemTheme.enclaveAmber.opacity(0.18))
                            .foregroundStyle(EcosystemTheme.enclaveAmber)
                            .clipShape(Capsule())
                    }
                }
                
                ForEach(env.state.availablePersonas) { persona in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(persona.label)
                                    .font(.subheadline)
                                    .fontWeight(.medium)
                                    .foregroundStyle(EcosystemTheme.textPrimary)
                                if let handle = persona.handle, !handle.isEmpty {
                                    Text("@\(handle.hasPrefix("@") ? String(handle.dropFirst()) : handle)")
                                        .font(.caption)
                                        .fontWeight(.bold)
                                        .foregroundStyle(EcosystemTheme.accent(for: env.state.accentColor))
                                }
                            }
                            if let nip05 = persona.nip05, !nip05.isEmpty {
                                Text(nip05)
                                    .font(.caption2)
                                    .foregroundStyle(EcosystemTheme.textSecondary)
                            }
                            Text("Level \(persona.level) · \(persona.didKey.prefix(16))...")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(EcosystemTheme.textSecondary)
                        }
                        
                        Spacer()
                        
                        if !persona.isRootAnchor {
                            Button {
                                editingPersonaDid = persona.didKey
                                editingPersonaLabel = persona.label
                                editingPersonaHandle = persona.handle ?? ""
                                personaEditError = nil
                            } label: {
                                Image(systemName: "pencil.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(EcosystemTheme.accent(for: env.state.accentColor))
                            }
                            .accessibilityLabel("Edit profile for \(persona.label)")
                        }
                    }
                    .padding(10)
                    .background(EcosystemTheme.canvasBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                
                if let did = editingPersonaDid {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Display name...", text: $editingPersonaLabel)
                            .textFieldStyle(.plain)
                            .padding(8)
                            .background(EcosystemTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .foregroundStyle(EcosystemTheme.textPrimary)
                        
                        HStack(spacing: 4) {
                            Text("@")
                                .font(.subheadline)
                                .fontWeight(.bold)
                                .foregroundStyle(EcosystemTheme.accent(for: env.state.accentColor))
                            TextField("handle (optional, 3–30 chars)", text: $editingPersonaHandle)
                                .textFieldStyle(.plain)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                                .foregroundStyle(EcosystemTheme.textPrimary)
                        }
                        .padding(8)
                        .background(EcosystemTheme.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        
                        if let preview = try? Persona.normalizeHandle(editingPersonaHandle), let nip05 = preview.nip05 {
                            Text("NIP-05: \(nip05)")
                                .font(.caption2)
                                .foregroundStyle(EcosystemTheme.enclaveEmerald)
                        }
                        
                        if let err = personaEditError {
                            Text(err)
                                .font(.caption2)
                                .foregroundStyle(EcosystemTheme.enclaveRose)
                        }
                        
                        HStack(spacing: 12) {
                            Button("Save") {
                                let label = editingPersonaLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                                let rawHandle = editingPersonaHandle.trimmingCharacters(in: .whitespacesAndNewlines)
                                do {
                                    _ = try Persona.normalizeHandle(rawHandle.isEmpty ? nil : rawHandle)
                                    personaEditError = nil
                                    Task {
                                        await env.handleIntent(.updatePersonaProfile(
                                            didKey: did,
                                            newLabel: label,
                                            handle: rawHandle.isEmpty ? nil : rawHandle
                                        ))
                                        if env.state.error == nil {
                                            editingPersonaDid = nil
                                            await refreshData()
                                        } else {
                                            personaEditError = env.state.error?.localizedDescription
                                        }
                                    }
                                } catch {
                                    personaEditError = error.localizedDescription
                                }
                            }
                            .fontWeight(.semibold)
                            .foregroundStyle(EcosystemTheme.accent(for: env.state.accentColor))
                            
                            Button("Cancel") {
                                personaEditError = nil
                                editingPersonaDid = nil
                            }
                            .foregroundStyle(EcosystemTheme.slate300)
                        }
                    }
                    .padding(10)
                    .background(EcosystemTheme.canvasBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(EcosystemTheme.accent(for: env.state.accentColor).opacity(0.4), lineWidth: 1)
                    )
                    .padding(.top, 4)
                }
                
                Text(env.state.pairedHomeDeviceDid == nil
                     ? "Standalone mode: Level 1 & Level 2+ display names and @handles can be edited locally. Level 0 Root Anchor remains air-gapped."
                     : "Level 2+ edits sync to iyou_home automatically. Level 0 Root Anchor remains air-gapped and non-editable.")
                    .font(.caption2)
                    .foregroundStyle(EcosystemTheme.textMuted)
                
                Button {
                    newPersonaNameInput = ""
                    newPersonaHandleInput = ""
                    showingNewPersonaAlert = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus.circle.fill")
                        Text("+ New Contextual Persona (L2)")
                            .font(.caption)
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(8)
                    .background(EcosystemTheme.cardBackground)
                    .foregroundStyle(EcosystemTheme.accent(for: env.state.accentColor))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(EcosystemTheme.accent(for: env.state.accentColor).opacity(0.4), lineWidth: 1)
                    )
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
    }
    
    // MARK: - Section 3: Relay Endpoints
    
    private var relayEndpointsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .foregroundStyle(EcosystemTheme.enclaveEmerald)
                Text("RELAY ENDPOINTS")
                    .font(.caption2)
                    .fontWeight(.bold)
                    .foregroundStyle(EcosystemTheme.slate300)
                Spacer()
                Button {
                    newRelayUrlInput = "wss://"
                    showingAddRelayAlert = true
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(EcosystemTheme.accent(for: env.state.accentColor))
                }
                .accessibilityLabel("Add Relay URL")
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Relay Endpoints Section")
            
            ForEach(env.state.relayEndpoints, id: \.self) { url in
                let isActive = url == env.state.activeRelayUrl
                let status = relayProbeResults[url.absoluteString] ?? (isActive ? env.state.relayStatus : .offline(reason: "Unchecked"))
                
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(url.absoluteString)
                                .font(.system(.footnote, design: .monospaced))
                                .foregroundStyle(EcosystemTheme.textPrimary)
                                .lineLimit(1)
                            if isActive {
                                Text("ACTIVE")
                                    .font(.system(size: 8, weight: .bold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(EcosystemTheme.enclaveEmerald.opacity(0.2))
                                    .foregroundStyle(EcosystemTheme.enclaveEmerald)
                                    .clipShape(Capsule())
                            }
                        }
                        
                        Text(status.displayText)
                            .font(.caption2)
                            .foregroundStyle(statusColor(status))
                    }
                    
                    Spacer()
                    
                    if !isActive {
                        Button("Select") {
                            Task {
                                await env.handleIntent(.selectRelayEndpoint(url))
                                await probeAllRelays()
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(EcosystemTheme.accent(for: env.state.accentColor))
                        
                        if env.state.relayEndpoints.count > 1 {
                            Button {
                                Task {
                                    await env.handleIntent(.removeRelayEndpoint(url))
                                }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(EcosystemTheme.enclaveRose)
                            }
                            .accessibilityLabel("Remove \(url.absoluteString)")
                        }
                    }
                }
                .padding(10)
                .background(EcosystemTheme.canvasBackground)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            
            Button {
                Task {
                    await probeAllRelays()
                }
            } label: {
                HStack(spacing: 6) {
                    if isProbingRelays {
                        ProgressView().tint(EcosystemTheme.accent(for: env.state.accentColor))
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    Text("Probe All Relays")
                }
                .font(.footnote)
                .fontWeight(.medium)
                .foregroundStyle(EcosystemTheme.accent(for: env.state.accentColor))
            }
            .disabled(isProbingRelays)
        }
        .padding()
        .background(EcosystemTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
        )
    }
    
    // MARK: - Section 4: Desktop Pairing & Outbox Sync
    
    private var desktopPairingAndSyncSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                    .foregroundStyle(EcosystemTheme.accent(for: env.state.accentColor))
                Text("DESKTOP PAIRING & OUTBOX SYNC")
                    .font(.caption2)
                    .fontWeight(.bold)
                    .foregroundStyle(EcosystemTheme.textSecondary(for: env.state.themeMode))
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Desktop Pairing and Outbox Sync Section")
            
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pending Sync Outbox")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(EcosystemTheme.textPrimary(for: env.state.themeMode))
                    
                    let count = env.state.outboxCount > 0 ? env.state.outboxCount : outboxCount
                    Text("\(count) pending mutation(s) queued for iyou_home")
                        .font(.caption2)
                        .foregroundStyle(EcosystemTheme.textSecondary(for: env.state.themeMode))
                }
                
                Spacer()
                
                let count = env.state.outboxCount > 0 ? env.state.outboxCount : outboxCount
                Text("\(count)")
                    .font(.headline)
                    .fontWeight(.bold)
                    .foregroundStyle(count > 0 ? EcosystemTheme.enclaveAmber : EcosystemTheme.enclaveEmerald)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(EcosystemTheme.subtleWell(for: env.state.themeMode))
                    .clipShape(Capsule())
            }
            .padding(10)
            .background(EcosystemTheme.subtleWell(for: env.state.themeMode))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            
            // Sync status and timestamps
            if let lastSynced = env.state.lastSyncedAt {
                HStack(spacing: 6) {
                    Image(systemName: "clock")
                        .font(.caption2)
                    Text("Last synced: \(lastSynced.formatted(date: .omitted, time: .standard))")
                        .font(.caption2)
                }
                .foregroundStyle(EcosystemTheme.textSecondary(for: env.state.themeMode))
            }
            
            let isRelayOffline: Bool = {
                switch env.state.relayStatus {
                case .offline: return true
                default: return false
                }
            }()
            
            if isRelayOffline {
                HStack(spacing: 6) {
                    Image(systemName: "wifi.slash")
                        .font(.caption2)
                    Text("Relays unreachable (offline)")
                        .font(.caption2)
                        .fontWeight(.semibold)
                }
                .foregroundStyle(EcosystemTheme.enclaveRose)
            }
            
            // Action 1: Sync Now Button
            Button {
                Task {
                    await env.handleIntent(.flushHomeSyncOutbox)
                    await refreshData()
                }
            } label: {
                HStack(spacing: 8) {
                    if env.state.isSyncingOutbox {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(0.8)
                        Text("Syncing with Relays...")
                            .fontWeight(.semibold)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                        Text("Sync Now")
                            .fontWeight(.semibold)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(12)
                .background(EcosystemTheme.accent(for: env.state.accentColor))
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .disabled(env.state.isSyncingOutbox)
            .accessibilityLabel("Sync Outbox Now")
            
            // Action 2: Show Offline Sync QR
            let totalPending = max(env.state.outboxCount, outboxCount)
            if totalPending > 0 {
                Button {
                    Task {
                        await env.handleIntent(.generateOfflineSyncQr)
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "qrcode")
                        Text("Show Offline Sync QR")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(12)
                    .background(EcosystemTheme.subtleWell(for: env.state.themeMode))
                    .foregroundStyle(EcosystemTheme.textPrimary(for: env.state.themeMode))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(EcosystemTheme.cardBorder(for: env.state.themeMode), lineWidth: 1)
                    )
                }
                .accessibilityLabel("Show Offline Sync QR")
            }
            
            // Action 3: Pair with Desktop
            Button {
                showingDesktopPairing = true
            } label: {
                HStack {
                    Image(systemName: "desktopcomputer.and.arrow.down")
                    Text("Pair with iyou_home Desktop")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(12)
                .background(EcosystemTheme.subtleWell(for: env.state.themeMode))
                .foregroundStyle(EcosystemTheme.textSecondary(for: env.state.themeMode))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(EcosystemTheme.cardBorder(for: env.state.themeMode), lineWidth: 1)
                )
            }
            .accessibilityLabel("Pair with iyou_home Desktop")
        }
        .padding()
        .background(EcosystemTheme.cardBackground(for: env.state.themeMode))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(EcosystemTheme.cardBorder(for: env.state.themeMode), lineWidth: 1)
        )
    }
    
    // MARK: - Section 5: Backup & Device Transfer
    
    private var backupAndDeviceTransferSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                    .font(.title3)
                    .foregroundStyle(EcosystemTheme.enclaveEmerald)
                Text("Backup & Device Transfer")
                    .font(.headline)
                    .foregroundStyle(EcosystemTheme.textPrimary)
            }
            
            Text("Encrypted mobile-to-mobile vault migration. Export an armored .iyoubackup QR/file or restore an existing enclave without desktop.")
                .font(.caption)
                .foregroundStyle(EcosystemTheme.textSecondary)
            
            if env.state.pairedHomeDeviceDid == nil && !env.state.isDependentLeaf && !isStandaloneBackupReminderDismissed {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(EcosystemTheme.enclaveAmber)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Standalone Mobile Vault")
                                .font(.caption)
                                .fontWeight(.bold)
                                .foregroundStyle(EcosystemTheme.textPrimary)
                            Text("Export an encrypted .iyoubackup to safeguard your keys (you can also use it later to bootstrap a fresh iyou_home desktop install) or pair with iyou_home.")
                                .font(.caption2)
                                .foregroundStyle(EcosystemTheme.textSecondary)
                        }
                        Spacer()
                        Button {
                            isStandaloneBackupReminderDismissed = true
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(EcosystemTheme.textSecondary)
                        }
                        .accessibilityLabel("Dismiss standalone backup reminder")
                    }
                }
                .padding(10)
                .background(EcosystemTheme.enclaveAmber.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(EcosystemTheme.enclaveAmber.opacity(0.35), lineWidth: 1)
                )
            }
            
            Button {
                Task {
                    if !env.state.isUnlocked {
                        await env.handleIntent(.unlockEnclave)
                    }
                    if env.state.isUnlocked {
                        showingBackupMigration = true
                    }
                }
            } label: {
                HStack {
                    Image(systemName: "lock.shield.fill")
                    Text("Vault Backup & Restore")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(12)
                .background(EcosystemTheme.enclaveEmerald)
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .accessibilityLabel("Open Vault Backup and Migration")
        }
        .padding()
        .background(EcosystemTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
        )
    }
    
    // MARK: - Helpers
    
    private func refreshData() async {
        let items = await env.outboxStore.listPendingItems()
        outboxCount = items.count
        await probeAllRelays()
    }
    
    private func probeAllRelays() async {
        isProbingRelays = true
        let results = await env.relayProber.probeAll(relayUrls: env.state.relayEndpoints)
        for (url, status) in results {
            relayProbeResults[url.absoluteString] = status
        }
        isProbingRelays = false
    }
    
    private func applyPinAndModeChange() {
        guard let mode = targetUnlockMode else { return }
        let cleanNew = newPinInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanConfirm = confirmPinInput.trimmingCharacters(in: .whitespacesAndNewlines)
        
        guard cleanNew.count >= 6 else {
            pinErrorMessage = "New PIN must be at least 6 characters"
            showingPinPrompt = true
            return
        }
        guard cleanNew == cleanConfirm else {
            pinErrorMessage = "PINs do not match"
            showingPinPrompt = true
            return
        }
        
        Task {
            await env.handleIntent(.setUnlockMode(
                mode,
                currentPassphrase: currentPinInput.isEmpty ? nil : currentPinInput,
                newPassphrase: cleanNew
            ))
            targetUnlockMode = nil
        }
    }
    
    private func modeDescription(_ mode: EnclaveUnlockMode) -> String {
        switch mode {
        case .biometricOnly:
            return "Touch ID / Face ID directly unlocks seed via Secure Enclave."
        case .passphraseOnly:
            return "Biometrics disabled. Requires local 6+ character PIN."
        case .biometricPlusPassphrase:
            return "2-Factor. Biometric scan required first, local PIN second."
        }
    }
    
    private func statusColor(_ status: RelayStatus) -> Color {
        switch status {
        case .connected: return EcosystemTheme.enclaveEmerald
        case .degraded: return EcosystemTheme.enclaveAmber
        case .offline: return EcosystemTheme.enclaveRose
        }
    }
    
    private var isUnpairButtonDisabled: Bool {
        unpairConfirmationInput.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() != "UNPAIR" ||
        (env.state.unlockMode.requiresPassphrase && unpairPinInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    
    private func executeUnpairAndWipe() {
        isProcessingUnpair = true
        unpairErrorMessage = nil
        Task {
            // Fresh biometric prompt when passphrase is not required
            if !env.state.unlockMode.requiresPassphrase {
                do {
                    let authSuccess = try await env.authenticator.authenticate(reason: "Authorize companion unpair and vault zeroization")
                    guard authSuccess else {
                        unpairErrorMessage = "Biometric authentication rejected"
                        isProcessingUnpair = false
                        return
                    }
                } catch {
                    unpairErrorMessage = "Biometric authentication failed: \(error.localizedDescription)"
                    isProcessingUnpair = false
                    return
                }
            }
            
            // Dispatch unpair and wipe
            await env.handleIntent(.unpairAndWipeCompanion)
            isProcessingUnpair = false
            showingUnpairSheet = false
            dismiss()
        }
    }
}
