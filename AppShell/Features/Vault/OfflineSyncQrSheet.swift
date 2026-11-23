import SwiftUI
import iyou_enclave_core
#if os(iOS)
import UIKit
#endif

/// Modal sheet displaying an offline outbox delta QR bundle for iyou_home synchronization.
public struct OfflineSyncQrSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    
    public let uri: String
    @State private var hasCopied = false
    
    public init(uri: String) {
        self.uri = uri
    }
    
    public var body: some View {
        NavigationStack {
            ZStack {
                EcosystemTheme.canvasBackground(for: env.state.themeMode)
                    .ignoresSafeArea()
                
                ScrollView {
                    VStack(spacing: 24) {
                        VStack(spacing: 8) {
                            Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                                .font(.system(size: 40))
                                .foregroundStyle(EcosystemTheme.accent(for: env.state.accentColor))
                            
                            Text("Offline Vault Sync")
                                .font(.title2)
                                .fontWeight(.bold)
                                .foregroundStyle(EcosystemTheme.textPrimary(for: env.state.themeMode))
                            
                            Text("Scan this QR code with iyou_home or copy the signed delta bundle to sync queued mutations without active relays.")
                                .font(.caption)
                                .foregroundStyle(EcosystemTheme.textSecondary(for: env.state.themeMode))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal)
                        }
                        .padding(.top)
                        
                        // QR Code View
                        VStack(spacing: 16) {
                            QRCodeView(content: uri, size: 240)
                                .shadow(color: EcosystemTheme.accent(for: env.state.accentColor).opacity(0.2), radius: 16, x: 0, y: 6)
                            
                            Text("Signed with Enclave Root Anchor")
                                .font(.caption2)
                                .fontWeight(.semibold)
                                .foregroundStyle(EcosystemTheme.textSecondary(for: env.state.themeMode))
                        }
                        .padding()
                        .background(EcosystemTheme.cardBackground(for: env.state.themeMode))
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(EcosystemTheme.cardBorder(for: env.state.themeMode), lineWidth: 1)
                        )
                        
                        // Action: Copy Bundle URI
                        Button {
                            #if os(iOS)
                            UIPasteboard.general.string = uri
                            let feedback = UINotificationFeedbackGenerator()
                            feedback.notificationOccurred(.success)
                            #endif
                            hasCopied = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                hasCopied = false
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: hasCopied ? "checkmark" : "doc.on.doc.fill")
                                Text(hasCopied ? "Copied to Clipboard" : "Copy Sync Payload")
                                    .fontWeight(.bold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(EcosystemTheme.accent(for: env.state.accentColor))
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .padding(.horizontal)
                    }
                    .padding()
                }
            }
            .navigationTitle("Offline Sync")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(env.state.themeMode == .obsidianDark ? .dark : .light, for: .navigationBar)
            .toolbarBackground(EcosystemTheme.canvasBackground(for: env.state.themeMode), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        Task {
                            await env.handleIntent(.dismissOfflineSyncQr)
                        }
                        dismiss()
                    }
                    .foregroundStyle(EcosystemTheme.accent(for: env.state.accentColor))
                }
            }
        }
    }
}
