import SwiftUI
import iyou_enclave_core
#if os(iOS)
import UIKit
#endif

/// 2-of-3 Inner Circle social recovery issuance ceremony.
///
/// Requires at least three non-revoked `Level0` guardians in `contacts.json`,
/// a fresh biometric / passphrase re-authentication, and produces one sealed
/// (guardian-public-key encrypted) bundle plus one scannable presentation QR per guardian.
public struct SocialRecoverySheetView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    
    @State private var innerCircleCount = 0
    @State private var passphrase = ""
    @State private var isIssuing = false
    @State private var copiedGuardianDid: String?
    
    public init() {}
    
    private var canIssue: Bool {
        innerCircleCount >= 3 && !isIssuing
    }
    
    public var body: some View {
        NavigationStack {
            ZStack {
                EnclaveCanvasBackground(themeMode: env.state.themeMode, wallpaperURL: env.state.backgroundImageURL)
                
                ScrollView {
                    VStack(spacing: 18) {
                        header
                        requirementCard
                        
                        if env.state.unlockMode.requiresPassphrase {
                            SecureField("PIN / Passphrase to re-authenticate", text: $passphrase)
                                .textFieldStyle(.roundedBorder)
                                .padding(.horizontal)
                        }
                        
                        issueButton
                        
                        if let error = env.state.error {
                            Text(error.description)
                                .font(.caption2)
                                .foregroundStyle(EcosystemTheme.enclaveRose)
                                .padding(.horizontal)
                        }
                        
                        if !env.state.recoveryShardBundles.isEmpty {
                            Text("GUARDIAN SHARDS (ANY 2 RECONSTRUCT)")
                                .font(.caption2)
                                .fontWeight(.bold)
                                .foregroundStyle(EcosystemTheme.textMuted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal)
                            
                            ForEach(env.state.recoveryShardBundles, id: \.guardianDid) { bundle in
                                guardianCard(bundle)
                            }
                        }
                    }
                    .padding(.vertical)
                }
            }
            .navigationTitle("Inner Circle Recovery")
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
            .preferredColorScheme(env.state.themeMode == .obsidianDark ? .dark : .light)
            .task {
                let contacts = (try? await env.contactStore.listContacts()) ?? []
                innerCircleCount = contacts.filter { $0.trustLevel == .level0 && !$0.isRevoked }.count
            }
        }
    }
    
    private var header: some View {
        VStack(spacing: 8) {
            Image(systemName: "person.3.sequence.fill")
                .font(.system(size: 44))
                .foregroundStyle(env.accentColor)
            Text("Social Recovery · 2-of-3")
                .font(.headline)
                .fontWeight(.bold)
                .foregroundStyle(EcosystemTheme.textPrimary)
            Text("The 32-byte root seed is split inside the Rust enclave using Shamir GF(256). Each share is sealed to one Inner Circle guardian; any two shares reconstruct your vault.")
                .font(.caption2)
                .multilineTextAlignment(.center)
                .foregroundStyle(EcosystemTheme.textSecondary)
                .padding(.horizontal)
        }
    }
    
    private var requirementCard: some View {
        HStack(spacing: 12) {
            Image(systemName: innerCircleCount >= 3 ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .font(.title2)
                .foregroundStyle(innerCircleCount >= 3 ? EcosystemTheme.enclaveEmerald : EcosystemTheme.enclaveAmber)
            VStack(alignment: .leading, spacing: 2) {
                Text("Level 0 Guardians: \(innerCircleCount)/3")
                    .font(.subheadline)
                    .fontWeight(.bold)
                    .foregroundStyle(EcosystemTheme.textPrimary)
                Text(innerCircleCount >= 3
                     ? "Ready to seal guardian shards."
                     : "Add at least 3 Inner Circle (Level 0) contacts before issuing shards.")
                    .font(.caption2)
                    .foregroundStyle(EcosystemTheme.textSecondary)
            }
            Spacer()
        }
        .padding(12)
        .background(EcosystemTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
        )
        .padding(.horizontal)
    }
    
    private var issueButton: some View {
        Button {
            isIssuing = true
            Task {
                await env.handleIntent(.issueRecoveryShards(passphrase: passphrase.isEmpty ? nil : passphrase))
                isIssuing = false
            }
        } label: {
            HStack {
                if isIssuing { ProgressView().tint(.white) }
                Image(systemName: "key.viewfinder")
                Text("Seal 3 Guardian Shards")
                    .fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity)
            .padding()
            .background(canIssue ? env.accentColor : EcosystemTheme.slate300)
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .disabled(!canIssue)
        .padding(.horizontal)
    }
    
    private func guardianCard(_ bundle: RecoveryShardBundle) -> some View {
        VStack(spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(bundle.guardianName)
                        .font(.subheadline)
                        .fontWeight(.bold)
                        .foregroundStyle(EcosystemTheme.textPrimary)
                    Text(bundle.guardianDid)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(EcosystemTheme.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
            }
            
            QRCodeView(content: bundle.shareUri, size: 180)
            
            Text("Presentation QR — scan at recovery")
                .font(.caption2)
                .foregroundStyle(EcosystemTheme.textMuted)
            
            VStack(alignment: .leading, spacing: 4) {
                Text("ENCRYPTED BUNDLE (SEAL TO GUARDIAN)")
                    .font(.caption2)
                    .fontWeight(.bold)
                    .foregroundStyle(EcosystemTheme.textMuted)
                Text(bundle.encryptedBundle)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(EcosystemTheme.textSecondary)
                    .lineLimit(3)
                
                Button {
                    #if os(iOS)
                    UIPasteboard.general.string = bundle.encryptedBundle
                    copiedGuardianDid = bundle.guardianDid
                    #endif
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: copiedGuardianDid == bundle.guardianDid ? "checkmark" : "doc.on.doc")
                        Text(copiedGuardianDid == bundle.guardianDid ? "Copied" : "Copy Encrypted Bundle")
                    }
                    .font(.caption2)
                    .fontWeight(.semibold)
                }
                .foregroundStyle(env.accentColor)
            }
        }
        .padding(14)
        .background(EcosystemTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
        )
        .padding(.horizontal)
    }
}
