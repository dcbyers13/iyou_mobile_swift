import SwiftUI
import iyou_enclave_core
#if os(iOS)
import UIKit
#endif

public struct ShareIdentityCardSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    
    @State private var trustTier: String = "Level0_5" // "Level0_5" (default) or "Level0"
    @State private var selectedIndices: Set<UInt32> = [1, 2]
    @State private var recipientDid: String = ""
    @State private var signedCardJson: String = ""
    @State private var cardUri: String = ""
    @State private var isSigning: Bool = false
    @State private var hasCopied: Bool = false
    @State private var errorMessage: String? = nil
    
    public init() {}
    
    private var availablePersonas: [Persona] {
        env.state.availablePersonas.filter { !$0.isRootAnchor }
    }
    
    /// Inner Circle (Level 0) always discloses every signable persona (L1 + L2+).
    private var isInnerCircle: Bool { trustTier == "Level0" }
    
    private var allSignableIndices: [UInt32] {
        availablePersonas.map(\.index)
    }
    
    public var body: some View {
        NavigationStack {
            ZStack {
                EnclaveCanvasBackground(themeMode: env.state.themeMode, wallpaperURL: env.state.backgroundImageURL)
                
                ScrollView {
                    VStack(spacing: 20) {
                        // Trust Tier Selector
                        VStack(alignment: .leading, spacing: 8) {
                            Text("TRUST RELATIONSHIP TIER")
                                .font(.caption2)
                                .fontWeight(.bold)
                                .foregroundStyle(EcosystemTheme.textMuted)
                            
                            HStack(spacing: 12) {
                                // Leading (default): Trusted Alliance (Level 0.5) — L0 stays unrevealed
                                Button {
                                    trustTier = "Level0_5"
                                    generateCard()
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text("Trusted Alliance")
                                                .font(.headline)
                                                .fontWeight(.bold)
                                            Spacer()
                                            if trustTier == "Level0_5" {
                                                Image(systemName: "checkmark.circle.fill")
                                            }
                                        }
                                        Text("Level 0.5 · L1 signer reveals select L2 aliases. L0 unrevealed")
                                            .font(.caption2)
                                            .multilineTextAlignment(.leading)
                                    }
                                    .padding(12)
                                    .frame(maxWidth: .infinity)
                                    .background(trustTier == "Level0_5" ? EcosystemTheme.enclaveAmber.opacity(0.15) : EcosystemTheme.cardBackground)
                                    .foregroundStyle(trustTier == "Level0_5" ? EcosystemTheme.enclaveAmber : EcosystemTheme.textSecondary)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(trustTier == "Level0_5" ? EcosystemTheme.enclaveAmber : EcosystemTheme.cardBorder, lineWidth: 1)
                                    )
                                }
                                
                                // Trailing: Inner Circle (Level 0) — irreversible Root Anchor disclosure
                                Button {
                                    trustTier = "Level0"
                                    generateCard()
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text("Inner Circle")
                                                .font(.headline)
                                                .fontWeight(.bold)
                                            Spacer()
                                            if trustTier == "Level0" {
                                                Image(systemName: "checkmark.circle.fill")
                                            }
                                        }
                                        Text("Level 0 Root Anchor · Full attestation of all disclosed personas")
                                            .font(.caption2)
                                            .multilineTextAlignment(.leading)
                                    }
                                    .padding(12)
                                    .frame(maxWidth: .infinity)
                                    .background(trustTier == "Level0" ? EcosystemTheme.enclaveRose.opacity(0.15) : EcosystemTheme.cardBackground)
                                    .foregroundStyle(trustTier == "Level0" ? EcosystemTheme.enclaveRose : EcosystemTheme.textSecondary)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(trustTier == "Level0" ? EcosystemTheme.enclaveRose : EcosystemTheme.cardBorder, lineWidth: 1)
                                    )
                                }
                            }
                        }
                        .padding(.horizontal)
                        
                        // Prominent inline warning: Level 0 disclosure is irreversible.
                        if isInnerCircle {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.title3)
                                        .foregroundStyle(EcosystemTheme.enclaveRose)
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("Permanent Level 0 Root Anchor Exposure")
                                            .font(.subheadline)
                                            .fontWeight(.bold)
                                            .foregroundStyle(EcosystemTheme.enclaveRose)
                                        Text("Inner Circle reveals your permanent Level 0 Root Anchor alongside all personas. Once shared, that link cannot be un-seen—revoking later (Kind 9113) severs future trust, but this peer will still know your Level 0 anchor. Use Trusted Alliance (Level 0.5) to vet peers using only selected Level 2+ aliases.")
                                            .font(.caption2)
                                            .foregroundStyle(EcosystemTheme.textSecondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                            .padding(12)
                            .background(EcosystemTheme.enclaveRose.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(EcosystemTheme.enclaveRose.opacity(0.5), lineWidth: 1)
                            )
                            .padding(.horizontal)
                        }
                        
                        // Select which personas to disclose
                        VStack(alignment: .leading, spacing: 8) {
                            Text("DISCLOSED ALIAS PERSONAS")
                                .font(.caption2)
                                .fontWeight(.bold)
                                .foregroundStyle(EcosystemTheme.textMuted)
                            
                            VStack(spacing: 6) {
                                ForEach(availablePersonas) { persona in
                                    let isDisclosed = selectedIndices.contains(persona.index)
                                    Button {
                                        if isDisclosed {
                                            if selectedIndices.count > 1 {
                                                selectedIndices.remove(persona.index)
                                            }
                                        } else {
                                            selectedIndices.insert(persona.index)
                                        }
                                        generateCard()
                                    } label: {
                                        HStack {
                                            Image(systemName: isDisclosed ? "checkmark.square.fill" : "square")
                                                .foregroundStyle(isDisclosed ? env.accentColor : EcosystemTheme.slate300)
                                            
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(persona.label)
                                                    .font(.subheadline)
                                                    .fontWeight(.semibold)
                                                    .foregroundStyle(EcosystemTheme.textPrimary)
                                                Text("Index \(persona.index) · \(persona.didKey)")
                                                    .font(.system(.caption2, design: .monospaced))
                                                    .foregroundStyle(EcosystemTheme.textSecondary)
                                                    .lineLimit(1)
                                            }
                                            Spacer()
                                        }
                                        .padding(10)
                                        .background(EcosystemTheme.cardBackground)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                    }
                                }
                            }
                            .opacity(isInnerCircle ? 0.55 : 1.0)
                            .disabled(isInnerCircle)
                            
                            if isInnerCircle {
                                Text("All personas are included automatically with Inner Circle (Level 0).")
                                    .font(.caption2)
                                    .foregroundStyle(EcosystemTheme.slate300)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.horizontal)
                        
                        // Card QR Display
                        if !cardUri.isEmpty {
                            VStack(spacing: 16) {
                                QRCodeView(content: cardUri, size: 200)
                                    .shadow(color: EcosystemTheme.enclaveAccentViolet.opacity(0.2), radius: 16, x: 0, y: 6)
                                
                                Text(trustTier == "Level0" ? "Inner Circle W3C Credential" : "Trusted Alliance Credential")
                                    .font(.headline)
                                    .fontWeight(.bold)
                                    .foregroundStyle(EcosystemTheme.textPrimary)
                                
                                Text("Level 0 is an offline trust anchor. Messaging routes to Level 1.")
                                    .font(.caption2)
                                    .foregroundStyle(EcosystemTheme.slate300)
                                
                                Button {
                                    #if os(iOS)
                                    UIPasteboard.general.string = cardUri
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
                                        Text(hasCopied ? "Card Invite Copied!" : "Copy Encrypted Invite String")
                                            .fontWeight(.semibold)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(12)
                                    .background(hasCopied ? EcosystemTheme.enclaveEmerald : EcosystemTheme.enclaveAccentViolet)
                                    .foregroundStyle(.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                }
                            }
                            .padding(20)
                            .background(EcosystemTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16)
                                    .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                            )
                            .padding(.horizontal)
                        } else if isSigning {
                            ProgressView("Generating cryptographic proof inside Rust…")
                                .padding()
                        }
                        
                        if let err = errorMessage {
                            Text(err)
                                .font(.footnote)
                                .foregroundStyle(EcosystemTheme.enclaveRose)
                                .padding(.horizontal)
                        }
                    }
                    .padding(.vertical)
                }
            }
            .navigationTitle("Share Identity Card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(EcosystemTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .foregroundStyle(env.accentColor)
                        .keyboardShortcut(.cancelAction)
                }
            }
            .tint(env.accentColor)
            .task {
                if selectedIndices.isEmpty {
                    selectedIndices = Set(availablePersonas.map(\.index))
                }
                generateCard()
            }
        }
    }
    
    private func generateCard() {
        Task {
            isSigning = true
            errorMessage = nil
            do {
                let seed = try await env.sessionManager.getUnlockedSeed()
                // Inner Circle (Level 0) binds the Root Anchor to every signable persona (L1 + L2+),
                // regardless of the (disabled) checkbox state in the UI.
                let indices = isInnerCircle ? allSignableIndices.sorted() : Array(selectedIndices).sorted()
                let cardJson = try env.cryptoBridge.signDisclosureCard(
                    rootSeed: seed,
                    trustTier: trustTier,
                    disclosedIndices: indices,
                    recipientDid: recipientDid.isEmpty ? nil : recipientDid
                )
                self.signedCardJson = cardJson
                let encoded = cardJson.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? cardJson
                self.cardUri = "iyoucard://claim?card=\(encoded)"
            } catch {
                self.errorMessage = "Failed to sign identity card: \(error.localizedDescription)"
            }
            isSigning = false
        }
    }
}
