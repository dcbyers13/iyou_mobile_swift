import SwiftUI
import iyou_enclave_core
#if os(iOS)
import UIKit
#endif

public struct VaultBackupMigrationSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    
    public enum Tab: String, CaseIterable {
        case exportBackup = "Export Backup"
        case restoreBackup = "Restore from Backup"
    }
    
    @State private var selectedTab: Tab = .exportBackup
    
    // Export State
    @State private var exportPassphrase: String = ""
    @State private var confirmPassphrase: String = ""
    @State private var encryptedBackupString: String = ""
    @State private var isExporting: Bool = false
    @State private var exportError: String? = nil
    @State private var hasCopied: Bool = false
    
    // Restore State
    @State private var importPayloadInput: String = ""
    @State private var importPassphrase: String = ""
    @State private var isImporting: Bool = false
    @State private var importError: String? = nil
    @State private var importSuccess: Bool = false
    
    public init() {}
    
    public var body: some View {
        NavigationStack {
            ZStack {
                EcosystemTheme.canvasBackground
                    .ignoresSafeArea()
                
                ScrollView {
                    VStack(spacing: 20) {
                        Picker("Tab", selection: $selectedTab) {
                            ForEach(Tab.allCases, id: \.self) { tab in
                                Text(tab.rawValue).tag(tab)
                            }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal)
                        
                        if selectedTab == .exportBackup {
                            exportSection
                        } else {
                            restoreSection
                        }
                    }
                    .padding(.vertical)
                }
            }
            .navigationTitle("Backup & Migration")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(EcosystemTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .foregroundStyle(EcosystemTheme.enclaveAccentBlue)
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
    }
    
    // MARK: - Export Section
    
    private var exportSection: some View {
        VStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("VAULT ENCRYPTION PASSPHRASE")
                    .font(.caption2)
                    .fontWeight(.bold)
                    .foregroundStyle(EcosystemTheme.textMuted)
                
                SecureField("Passphrase (min 6 characters)", text: $exportPassphrase)
                    .textFieldStyle(.plain)
                    .padding(12)
                    .background(EcosystemTheme.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(EcosystemTheme.textPrimary)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                    )
                
                SecureField("Confirm Passphrase", text: $confirmPassphrase)
                    .textFieldStyle(.plain)
                    .padding(12)
                    .background(EcosystemTheme.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(EcosystemTheme.textPrimary)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                    )
            }
            .padding(.horizontal)
            
            Button {
                executeExport()
            } label: {
                HStack(spacing: 8) {
                    if isExporting {
                        ProgressView().tint(.white)
                    }
                    Text("Encrypt & Generate Backup QR")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding()
                .background(EcosystemTheme.enclaveAccentBlue)
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .padding(.horizontal)
            .disabled(isExporting || exportPassphrase.count < 6)
            
            if let err = exportError {
                Text(err)
                    .font(.footnote)
                    .foregroundStyle(EcosystemTheme.enclaveRose)
                    .padding(.horizontal)
            }
            
            if !encryptedBackupString.isEmpty {
                VStack(spacing: 16) {
                    QRCodeView(content: encryptedBackupString, size: 220)
                        .shadow(color: EcosystemTheme.enclaveAccentBlue.opacity(0.2), radius: 16, x: 0, y: 6)
                    
                    Text("Encrypted Phone-to-Phone Transfer QR")
                        .font(.headline)
                        .fontWeight(.bold)
                        .foregroundStyle(EcosystemTheme.textPrimary)
                    
                    Text("Scan from another device running iyou_mobile or save the armored .iyoubackup payload.")
                        .font(.caption2)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(EcosystemTheme.textSecondary)
                        .padding(.horizontal)
                    
                    Button {
                        #if os(iOS)
                        UIPasteboard.general.string = encryptedBackupString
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
                            Text(hasCopied ? "Payload Copied!" : "Copy .iyoubackup Payload")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(12)
                        .background(hasCopied ? EcosystemTheme.enclaveEmerald : EcosystemTheme.cardBackground)
                        .foregroundStyle(hasCopied ? .white : EcosystemTheme.textPrimary)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                        )
                    }
                    .padding(.horizontal)
                }
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity)
                .background(EcosystemTheme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                )
                .padding(.horizontal)
            }
        }
    }
    
    // MARK: - Restore Section
    
    private var restoreSection: some View {
        VStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("ENCRYPTED .IYOUBACKUP PAYLOAD")
                    .font(.caption2)
                    .fontWeight(.bold)
                    .foregroundStyle(EcosystemTheme.textMuted)
                
                TextField("Paste encrypted JSON or scan payload...", text: $importPayloadInput, axis: .vertical)
                    .lineLimit(4...8)
                    .textFieldStyle(.plain)
                    .padding(12)
                    .background(EcosystemTheme.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(EcosystemTheme.textPrimary)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                    )
                
                Text("BACKUP PASSPHRASE")
                    .font(.caption2)
                    .fontWeight(.bold)
                    .foregroundStyle(EcosystemTheme.textMuted)
                    .padding(.top, 8)
                
                SecureField("Enter original passphrase", text: $importPassphrase)
                    .textFieldStyle(.plain)
                    .padding(12)
                    .background(EcosystemTheme.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(EcosystemTheme.textPrimary)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                    )
            }
            .padding(.horizontal)
            
            Button {
                executeRestore()
            } label: {
                HStack(spacing: 8) {
                    if isImporting {
                        ProgressView().tint(.white)
                    }
                    Text("Restore Sovereign Vault")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding()
                .background(EcosystemTheme.enclaveAccentViolet)
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .padding(.horizontal)
            .disabled(isImporting || importPayloadInput.isEmpty || importPassphrase.isEmpty)
            
            if let err = importError {
                Text(err)
                    .font(.footnote)
                    .foregroundStyle(EcosystemTheme.enclaveRose)
                    .padding(.horizontal)
            }
            
            if importSuccess {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(EcosystemTheme.enclaveEmerald)
                    Text("Vault Restored Successfully!")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(EcosystemTheme.enclaveEmerald)
                }
                .padding()
            }
        }
    }
    
    // MARK: - Actions
    
    private func executeExport() {
        guard exportPassphrase == confirmPassphrase else {
            exportError = "Passphrases do not match"
            return
        }
        Task {
            isExporting = true
            exportError = nil
            do {
                if !env.state.isUnlocked {
                    await env.handleIntent(.unlockEnclave)
                }
                let seed = try await env.sessionManager.getUnlockedSeed()
                let personasData = try JSONEncoder().encode(env.state.availablePersonas)
                let personasJson = String(data: personasData, encoding: .utf8) ?? "[]"
                let contactsData = try await env.contactStore.exportContactsJson()
                let contactsJson = String(data: contactsData, encoding: .utf8) ?? "[]"
                
                let encrypted = try env.cryptoBridge.exportVaultBackup(
                    rootSeed: seed,
                    personasJson: personasJson,
                    contactsJson: contactsJson,
                    passphrase: exportPassphrase
                )
                self.encryptedBackupString = encrypted
                await env.handleIntent(.markVaultBackedUp)
            } catch {
                self.exportError = "Export failed: \(error.localizedDescription)"
            }
            isExporting = false
        }
    }
    
    private func executeRestore() {
        Task {
            isImporting = true
            importError = nil
            importSuccess = false
            do {
                let manifest = try env.cryptoBridge.importVaultBackup(
                    backupPayload: importPayloadInput,
                    passphrase: importPassphrase
                )
                try await env.store.importManifest(manifest)
                await env.handleIntent(.markVaultBackedUp)
                self.importSuccess = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    dismiss()
                }
            } catch {
                self.importError = "Restore failed: \(error.localizedDescription)"
            }
            isImporting = false
        }
    }
}
