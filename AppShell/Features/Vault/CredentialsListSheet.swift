import SwiftUI
import iyou_enclave_core
#if os(iOS)
import UIKit
#endif

/// Sheet displaying portable W3C Verifiable Credentials stored in the Pocket Enclave pocket.
public struct CredentialsListSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    
    @State private var inspectingCredential: StoredCredential? = nil
    @State private var credentialToDelete: StoredCredential? = nil
    @State private var copiedId: String? = nil
    
    public init() {}
    
    public var body: some View {
        NavigationStack {
            ZStack {
                EnclaveCanvasBackground(themeMode: env.state.themeMode, wallpaperURL: env.state.backgroundImageURL)
                
                if env.state.storedCredentials.isEmpty {
                    emptyStateView
                } else {
                    credentialsList
                }
            }
            .navigationTitle("Credentials Pocket")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        dismiss()
                    }
                    .font(.body)
                    .foregroundStyle(EcosystemTheme.accent(for: env.state.accentColor))
                }
            }
            .tint(env.accentColor)
            .sheet(item: $inspectingCredential) { cred in
                CredentialDetailSheet(credential: cred)
                    .environment(env)
                    .preferredColorScheme(env.state.themeMode == .obsidianDark ? .dark : .light)
            }
            .confirmationDialog(
                "Delete Credential?",
                isPresented: Binding(
                    get: { credentialToDelete != nil },
                    set: { if !$0 { credentialToDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Delete Credential", role: .destructive) {
                    if let cred = credentialToDelete {
                        Task {
                            await env.handleIntent(.deleteStoredCredential(cred.id))
                        }
                    }
                    credentialToDelete = nil
                }
                Button("Cancel", role: .cancel) {
                    credentialToDelete = nil
                }
            } message: {
                Text("Are you sure you want to delete '\(credentialToDelete?.title ?? "this credential")'? This action cannot be undone.")
            }
            .onAppear {
                Task {
                    await env.handleIntent(.loadStoredCredentials)
                }
            }
        }
    }
    
    // MARK: - Empty State
    
    private var emptyStateView: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.text.rectangle")
                .font(.system(size: 48))
                .foregroundStyle(EcosystemTheme.textSecondary)
            
            Text("No Credentials Stored")
                .font(.headline)
                .foregroundStyle(EcosystemTheme.textPrimary)
            
            Text("Verifiable Credentials imported via iyoucred:// QR codes or synced from iyou_home will appear here.")
                .font(.subheadline)
                .foregroundStyle(EcosystemTheme.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
    }
    
    // MARK: - Credentials List
    
    private var credentialsList: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                ForEach(env.state.storedCredentials) { cred in
                    credentialRow(cred)
                }
            }
            .padding()
        }
    }
    
    private func credentialRow(_ cred: StoredCredential) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(cred.title)
                        .font(.headline)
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
                
                Spacer()
                
                // Status Badge
                HStack(spacing: 4) {
                    Circle()
                        .fill(cred.isExpired ? Color.red : Color.green)
                        .frame(width: 7, height: 7)
                    Text(cred.isExpired ? "Expired" : "Valid")
                        .font(.caption2)
                        .fontWeight(.bold)
                        .foregroundStyle(cred.isExpired ? Color.red : Color.green)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background((cred.isExpired ? Color.red : Color.green).opacity(0.12))
                .clipShape(Capsule())
            }
            
            // Issuer & Subject
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("Issuer:")
                        .font(.caption2)
                        .foregroundStyle(EcosystemTheme.textSecondary)
                    Text(shortenDid(cred.issuerDid))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(EcosystemTheme.slate300)
                }
                
                HStack {
                    Text("Subject:")
                        .font(.caption2)
                        .foregroundStyle(EcosystemTheme.textSecondary)
                    Text(shortenDid(cred.subjectDid))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(EcosystemTheme.slate300)
                }
            }
            
            Divider()
                .overlay(EcosystemTheme.cardBorder(for: env.state.themeMode))
            
            // Actions: Inspect & Delete
            HStack {
                Text(cred.formattedValidity)
                    .font(.caption2)
                    .foregroundStyle(EcosystemTheme.textSecondary)
                
                Spacer()
                
                Button {
                    inspectingCredential = cred
                } label: {
                    Label("Inspect", systemImage: "doc.text.magnifyingglass")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(EcosystemTheme.accent(for: env.state.accentColor))
                }
                
                Button {
                    credentialToDelete = cred
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundStyle(Color.red.opacity(0.85))
                }
                .padding(.leading, 8)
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
    
    private func shortenDid(_ did: String) -> String {
        guard did.count > 20 else { return did }
        return "\(did.prefix(12))...\(did.suffix(6))"
    }
}

// MARK: - Credential Detail Inspector

public struct CredentialDetailSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    
    public let credential: StoredCredential
    @State private var hasCopied: Bool = false
    
    public init(credential: StoredCredential) {
        self.credential = credential
    }
    
    public var body: some View {
        NavigationStack {
            ZStack {
                EnclaveCanvasBackground(themeMode: env.state.themeMode, wallpaperURL: env.state.backgroundImageURL)
                
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        // Header Details
                        VStack(alignment: .leading, spacing: 8) {
                            Text(credential.title)
                                .font(.title3)
                                .fontWeight(.bold)
                                .foregroundStyle(EcosystemTheme.textPrimary)
                            
                            Text("Type: \(credential.credentialType)")
                                .font(.subheadline)
                                .foregroundStyle(EcosystemTheme.textSecondary)
                            
                            Text("ID: \(credential.id)")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(EcosystemTheme.slate300)
                        }
                        
                        Divider().overlay(EcosystemTheme.cardBorder(for: env.state.themeMode))
                        
                        // Raw JSON Inspector
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("W3C VC PAYLOAD")
                                    .font(.caption2)
                                    .fontWeight(.bold)
                                    .foregroundStyle(EcosystemTheme.slate300)
                                
                                Spacer()
                                
                                Button {
                                    #if os(iOS)
                                    UIPasteboard.general.string = credential.rawVcJson
                                    #endif
                                    hasCopied = true
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                        hasCopied = false
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: hasCopied ? "checkmark" : "doc.on.doc")
                                        Text(hasCopied ? "Copied" : "Copy JSON")
                                    }
                                    .font(.caption2)
                                    .foregroundStyle(EcosystemTheme.accent(for: env.state.accentColor))
                                }
                            }
                            
                            ScrollView(.horizontal, showsIndicators: true) {
                                Text(credential.rawVcJson)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(EcosystemTheme.slate200)
                                    .padding(10)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(EcosystemTheme.canvasBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding()
                }
            }
            .navigationTitle("Inspect Credential")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        dismiss()
                    }
                }
            }
        }
    }
}
