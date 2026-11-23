import SwiftUI
import iyou_enclave_core

/// Presentation approval sheet triggered by `iyoucred://present?...` QR scans.
public struct CredentialPresentationSheet: View {
    @Environment(AppEnvironment.self) private var env
    public let request: CredentialPresentationRequest
    
    @State private var selectedPersona: Persona
    @State private var isSubmitting: Bool = false
    @State private var errorMessage: String? = nil
    
    public init(request: CredentialPresentationRequest) {
        self.request = request
        _selectedPersona = State(initialValue: Persona(level: 1, index: 1, didKey: "did:key:pending", label: "Public Persona"))
    }
    
    private var signablePersonas: [Persona] {
        env.state.availablePersonas.filter { $0.level >= 1 && $0.index >= 1 }
    }
    
    private var matchingCredential: StoredCredential? {
        env.state.storedCredentials.first {
            $0.credentialType == request.credentialType || $0.credentialType.contains(request.credentialType)
        }
    }
    
    public var body: some View {
        NavigationStack {
            ZStack {
                EnclaveCanvasBackground(themeMode: env.state.themeMode, wallpaperURL: env.state.backgroundImageURL)
                
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        headerSection
                        requestedCredentialSection
                        signerPersonaSection
                        callbackAudienceSection
                        
                        if let error = errorMessage ?? env.state.error?.localizedDescription {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(Color.red)
                                .padding(8)
                                .background(Color.red.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        
                        actionButtons
                    }
                    .padding()
                }
            }
            .navigationTitle("Selective Presentation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        Task {
                            await env.handleIntent(.rejectCredentialPresentation)
                        }
                    }
                }
            }
            .tint(env.accentColor)
            .onAppear {
                if let current = signablePersonas.first(where: { $0.didKey == env.state.activePersona.didKey }) {
                    selectedPersona = current
                } else if let first = signablePersonas.first {
                    selectedPersona = first
                }
            }
        }
    }
    
    // MARK: - Sections
    
    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "hand.raised.square.fill")
                    .foregroundStyle(EcosystemTheme.accent(for: env.state.accentColor))
                Text("VERIFIABLE PRESENTATION REQUEST")
                    .font(.caption2)
                    .fontWeight(.bold)
                    .foregroundStyle(EcosystemTheme.slate300)
            }
            
            Text("A service is requesting proof of your Verifiable Credential.")
                .font(.subheadline)
                .foregroundStyle(EcosystemTheme.textSecondary)
        }
    }
    
    private var requestedCredentialSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Requested Credential Type")
                .font(.caption)
                .fontWeight(.bold)
                .foregroundStyle(EcosystemTheme.slate300)
            
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(matchingCredential?.title ?? request.credentialType)
                        .font(.headline)
                        .foregroundStyle(EcosystemTheme.textPrimary)
                    
                    Text(request.credentialType)
                        .font(.caption)
                        .foregroundStyle(env.accentColor)
                }
                
                Spacer()
                
                if matchingCredential != nil {
                    Label("In Pocket", systemImage: "checkmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(Color.green)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.green.opacity(0.15))
                        .clipShape(Capsule())
                } else {
                    Label("Attestation Mode", systemImage: "info.circle")
                        .font(.caption2)
                        .foregroundStyle(EcosystemTheme.slate300)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.secondary.opacity(0.15))
                        .clipShape(Capsule())
                }
            }
            .padding(12)
            .background(EcosystemTheme.cardBackground(for: env.state.themeMode, hasWallpaper: env.state.backgroundImageURL != nil))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(EcosystemTheme.cardBorder(for: env.state.themeMode), lineWidth: 1)
            )
        }
    }
    
    private var signerPersonaSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Signer Persona (L1 / L2)")
                .font(.caption)
                .fontWeight(.bold)
                .foregroundStyle(EcosystemTheme.slate300)
            
            Menu {
                ForEach(signablePersonas, id: \.id) { persona in
                    Button {
                        selectedPersona = persona
                    } label: {
                        HStack {
                            Text("\(persona.label) (L\(persona.level))")
                            if persona.id == selectedPersona.id {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(selectedPersona.label)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(EcosystemTheme.textPrimary)
                        Text(selectedPersona.didKey)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(EcosystemTheme.textSecondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption)
                        .foregroundStyle(EcosystemTheme.textSecondary)
                }
                .padding(12)
                .background(EcosystemTheme.cardBackground(for: env.state.themeMode, hasWallpaper: env.state.backgroundImageURL != nil))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(EcosystemTheme.cardBorder(for: env.state.themeMode), lineWidth: 1)
                )
            }
        }
    }
    
    private var callbackAudienceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Audience Callback Endpoint")
                .font(.caption)
                .fontWeight(.bold)
                .foregroundStyle(EcosystemTheme.slate300)
            
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: "network")
                        .foregroundStyle(EcosystemTheme.textSecondary)
                    Text(request.callbackUrl.absoluteString)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(EcosystemTheme.textPrimary)
                }
                
                HStack {
                    Text("Nonce:")
                        .font(.caption2)
                        .foregroundStyle(EcosystemTheme.textSecondary)
                    Text(request.challenge)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(EcosystemTheme.slate300)
                }
            }
            .padding(12)
            .background(EcosystemTheme.cardBackground(for: env.state.themeMode, hasWallpaper: env.state.backgroundImageURL != nil))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(EcosystemTheme.cardBorder(for: env.state.themeMode), lineWidth: 1)
            )
        }
    }
    
    private var actionButtons: some View {
        VStack(spacing: 12) {
            Button {
                isSubmitting = true
                Task {
                    await env.handleIntent(.approveCredentialPresentation(request, selectedPersona))
                    isSubmitting = false
                }
            } label: {
                HStack {
                    if isSubmitting {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: "checkmark.seal.fill")
                        Text("Approve & Present")
                    }
                }
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(EcosystemTheme.accent(for: env.state.accentColor))
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .disabled(isSubmitting)
            
            Button("Reject Request", role: .cancel) {
                Task {
                    await env.handleIntent(.rejectCredentialPresentation)
                }
            }
            .font(.subheadline)
            .foregroundStyle(EcosystemTheme.textSecondary)
        }
        .padding(.top, 10)
    }
}
