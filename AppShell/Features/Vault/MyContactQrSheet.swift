import SwiftUI
import iyou_enclave_core
#if os(iOS)
import UIKit
#endif

public struct MyContactQrSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    
    @State private var selectedPersonaDid: String = ""
    @State private var hasCopied: Bool = false
    
    public init() {}
    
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
        if let handle = p.handle, let handleEncoded = handle.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            uri += "&handle=\(handleEncoded)"
        }
        if let nip05 = p.nip05, let nip05Encoded = nip05.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            uri += "&nip05=\(nip05Encoded)"
        }
        return uri
    }
    
    public var body: some View {
        NavigationStack {
            ZStack {
                EcosystemTheme.canvasBackground
                    .ignoresSafeArea()
                
                VStack(spacing: 20) {
                    // Persona Switcher Pills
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
                                                .fill(persona.level == 1 ? EcosystemTheme.enclaveAccentBlue : EcosystemTheme.enclaveAccentViolet)
                                                .frame(width: 8, height: 8)
                                            Text(persona.label)
                                                .font(.caption)
                                                .fontWeight(isSelected ? .bold : .medium)
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(isSelected ? EcosystemTheme.cardBackground : Color.clear)
                                        .foregroundStyle(isSelected ? EcosystemTheme.textPrimary : EcosystemTheme.textSecondary)
                                        .clipShape(Capsule())
                                        .overlay(
                                            Capsule()
                                                .stroke(isSelected ? EcosystemTheme.enclaveAccentBlue : EcosystemTheme.cardBorder, lineWidth: 1)
                                        )
                                    }
                                }
                            }
                            .padding(.horizontal)
                        }
                    }
                    
                    // High-contrast QR card
                    VStack(spacing: 16) {
                        QRCodeView(content: contactUri, size: 220)
                            .shadow(color: EcosystemTheme.enclaveAccentBlue.opacity(0.2), radius: 16, x: 0, y: 6)
                        
                        VStack(spacing: 4) {
                            Text(activeSelectedPersona.label)
                                .font(.headline)
                                .fontWeight(.bold)
                                .foregroundStyle(EcosystemTheme.textPrimary)
                            
                            if let handle = activeSelectedPersona.handle, !handle.isEmpty {
                                Text("@\(handle.hasPrefix("@") ? String(handle.dropFirst()) : handle)")
                                    .font(.subheadline)
                                    .fontWeight(.bold)
                                    .foregroundStyle(EcosystemTheme.enclaveAccentBlue)
                            }
                            
                            if let nip05 = activeSelectedPersona.nip05, !nip05.isEmpty {
                                Text(nip05)
                                    .font(.caption2)
                                    .foregroundStyle(EcosystemTheme.textSecondary)
                            }
                            
                            Text("Level \(activeSelectedPersona.level) · Public Peer Anchor")
                                .font(.caption)
                                .foregroundStyle(EcosystemTheme.slate300)
                            
                            Text(activeSelectedPersona.didKey)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(EcosystemTheme.textMuted)
                                .lineLimit(1)
                                .padding(.horizontal)
                        }
                    }
                    .padding(.vertical, 24)
                    .frame(maxWidth: .infinity)
                    .background(EcosystemTheme.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20)
                            .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                    )
                    .padding(.horizontal)
                    
                    // Copy Link Button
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
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(hasCopied ? EcosystemTheme.enclaveEmerald : EcosystemTheme.enclaveAccentBlue)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .padding(.horizontal)
                    
                    Text("Level 0 Root Anchor is permanently offline. Peers connect directly to your Level 1 public address.")
                        .font(.caption2)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(EcosystemTheme.textMuted)
                        .padding(.horizontal, 24)
                    
                    Spacer()
                }
                .padding(.top, 16)
            }
            .navigationTitle("My Public Contact QR")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(EcosystemTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(EcosystemTheme.enclaveAccentBlue)
                        .keyboardShortcut(.cancelAction)
                }
            }
            .onAppear {
                if selectedPersonaDid.isEmpty {
                    selectedPersonaDid = activeSelectedPersona.didKey
                }
            }
        }
    }
}
