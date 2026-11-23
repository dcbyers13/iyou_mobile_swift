import SwiftUI
import iyou_enclave_core

/// Sheet displaying an inbound Verifiable Credential import request from `iyoucred://import?vc=...`.
public struct CredentialImportSheet: View {
    @Environment(AppEnvironment.self) private var env
    public let proposal: CredentialImportProposal
    
    @State private var parsedCred: StoredCredential? = nil
    @State private var isImporting: Bool = false
    @State private var importError: String? = nil
    
    public init(proposal: CredentialImportProposal) {
        self.proposal = proposal
    }
    
    public var body: some View {
        NavigationStack {
            ZStack {
                EnclaveCanvasBackground(themeMode: env.state.themeMode, wallpaperURL: env.state.backgroundImageURL)
                
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        headerSection
                        
                        if let cred = parsedCred {
                            credentialCard(cred)
                        } else if let error = importError {
                            errorView(error)
                        } else {
                            ProgressView("Reading Credential...")
                                .padding()
                        }
                        
                        actionButtons
                    }
                    .padding()
                }
            }
            .navigationTitle("Import Credential")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        Task {
                            await env.handleIntent(.dismissCredentialImport)
                        }
                    }
                }
            }
            .tint(env.accentColor)
            .onAppear {
                parsePayload()
            }
        }
    }
    
    private func parsePayload() {
        do {
            parsedCred = try StoredCredential.parse(from: proposal.vcJson)
        } catch {
            importError = error.localizedDescription
        }
    }
    
    // MARK: - Sections
    
    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "arrow.down.doc.fill")
                    .foregroundStyle(EcosystemTheme.accent(for: env.state.accentColor))
                Text("VERIFIABLE CREDENTIAL IMPORT")
                    .font(.caption2)
                    .fontWeight(.bold)
                    .foregroundStyle(EcosystemTheme.slate300)
            }
            
            Text("Review and import this issued credential into your sovereign pocket.")
                .font(.subheadline)
                .foregroundStyle(EcosystemTheme.textSecondary)
        }
    }
    
    private func credentialCard(_ cred: StoredCredential) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(cred.title)
                    .font(.title3)
                    .fontWeight(.bold)
                    .foregroundStyle(EcosystemTheme.textPrimary)
                
                Text(cred.credentialType)
                    .font(.caption)
                    .fontWeight(.medium)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(env.accentColor.opacity(0.18))
                    .foregroundStyle(env.accentColor)
                    .clipShape(Capsule())
            }
            
            Divider().overlay(EcosystemTheme.cardBorder(for: env.state.themeMode))
            
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Issuer:")
                        .font(.caption)
                        .foregroundStyle(EcosystemTheme.textSecondary)
                    Text(shortenDid(cred.issuerDid))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(EcosystemTheme.slate300)
                }
                
                HStack {
                    Text("Subject:")
                        .font(.caption)
                        .foregroundStyle(EcosystemTheme.textSecondary)
                    Text(shortenDid(cred.subjectDid))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(EcosystemTheme.slate300)
                }
                
                HStack {
                    Text("Validity:")
                        .font(.caption)
                        .foregroundStyle(EcosystemTheme.textSecondary)
                    Text(cred.formattedValidity)
                        .font(.caption)
                        .foregroundStyle(cred.isExpired ? Color.red : Color.green)
                }
            }
        }
        .padding(14)
        .background(EcosystemTheme.cardBackground(for: env.state.themeMode, hasWallpaper: env.state.backgroundImageURL != nil))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(EcosystemTheme.cardBorder(for: env.state.themeMode), lineWidth: 1)
        )
    }
    
    private func errorView(_ error: String) -> some View {
        Text("Failed to parse credential: \(error)")
            .font(.caption)
            .foregroundStyle(Color.red)
            .padding()
            .background(Color.red.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }
    
    private var actionButtons: some View {
        VStack(spacing: 12) {
            Button {
                isImporting = true
                Task {
                    await env.handleIntent(.importCredential(proposal.vcJson))
                    isImporting = false
                }
            } label: {
                HStack {
                    if isImporting {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: "plus.circle.fill")
                        Text("Import to Pocket")
                    }
                }
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(EcosystemTheme.accent(for: env.state.accentColor))
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .disabled(isImporting || parsedCred == nil)
            
            Button("Dismiss", role: .cancel) {
                Task {
                    await env.handleIntent(.dismissCredentialImport)
                }
            }
            .font(.subheadline)
            .foregroundStyle(EcosystemTheme.textSecondary)
        }
        .padding(.top, 10)
    }
    
    private func shortenDid(_ did: String) -> String {
        guard did.count > 20 else { return did }
        return "\(did.prefix(12))...\(did.suffix(6))"
    }
}
