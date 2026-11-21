import SwiftUI
import iyou_enclave_core

public struct AirlockInviteSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    
    public let invite: AirlockInvite
    @State private var isVerifying = false
    
    public init(invite: AirlockInvite) {
        self.invite = invite
    }
    
    public var body: some View {
        NavigationStack {
            ZStack {
                EcosystemTheme.canvasBackground
                    .ignoresSafeArea()
                
                VStack(spacing: 20) {
                    // Emblem
                    ZStack {
                        Circle()
                            .fill(EcosystemTheme.enclaveAccentViolet.opacity(0.15))
                            .frame(width: 80, height: 80)
                        
                        Image(systemName: "key.radiowaves.forward")
                            .font(.system(size: 40))
                            .foregroundStyle(EcosystemTheme.enclaveAccentViolet)
                    }
                    .padding(.top, 8)
                    
                    VStack(spacing: 4) {
                        Text("Sovereign Airlock Invite")
                            .font(.title3)
                            .fontWeight(.bold)
                            .foregroundStyle(EcosystemTheme.textPrimary)
                        
                        Text("RFC-002 invitation token received via Universal Link.")
                            .font(.caption)
                            .foregroundStyle(EcosystemTheme.textSecondary)
                    }
                    
                    // Token Details Card
                    VStack(alignment: .leading, spacing: 14) {
                        DetailRow(
                            title: "SPONSOR DID",
                            value: invite.sponsorDid,
                            badge: "SPONSOR",
                            badgeColor: EcosystemTheme.enclaveAccentViolet
                        )
                        
                        Divider().background(EcosystemTheme.cardBorder)
                        
                        DetailRow(
                            title: "INVITE SCOPE",
                            value: invite.scope
                        )
                        
                        Divider().background(EcosystemTheme.cardBorder)
                        
                        DetailRow(
                            title: "STATUS & VALIDITY",
                            value: invite.isValid() ? "Valid Token" : "Token Expired",
                            badge: invite.isValid() ? "ACTIVE" : "EXPIRED",
                            badgeColor: invite.isValid() ? EcosystemTheme.enclaveEmerald : EcosystemTheme.enclaveRose,
                            valueColor: invite.isValid() ? EcosystemTheme.enclaveEmerald : EcosystemTheme.enclaveRose
                        )
                    }
                    .padding()
                    .background(EcosystemTheme.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                    )
                    .padding(.horizontal)
                    
                    Spacer()
                    
                    // Action Buttons
                    VStack(spacing: 12) {
                        Button {
                            let airlockUrlString = "https://iyou.me/airlock/?invite=\(invite.rawToken)"
                            if let url = URL(string: airlockUrlString) {
                                openURL(url)
                            }
                            dismiss()
                        } label: {
                            HStack {
                                Image(systemName: "safari")
                                Text("Redeem in Sovereign Browser")
                                    .fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(EcosystemTheme.enclaveAccentViolet)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        
                        Button {
                            isVerifying = true
                            Task {
                                await env.handleIntent(.redeemInvite(invite))
                                isVerifying = false
                                dismiss()
                            }
                        } label: {
                            HStack {
                                if isVerifying {
                                    ProgressView()
                                        .tint(.white)
                                        .padding(.trailing, 4)
                                } else {
                                    Image(systemName: "checkmark.shield")
                                }
                                Text("Verify Token in Enclave")
                                    .fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(EcosystemTheme.cardBackground)
                            .foregroundStyle(EcosystemTheme.textPrimary)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                            )
                        }
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 16)
                }
            }
            .navigationTitle("Airlock Invitation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(EcosystemTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        dismiss()
                    }
                    .foregroundStyle(EcosystemTheme.slate300)
                }
            }
        }
    }
}

private struct DetailRow: View {
    let title: String
    let value: String
    var badge: String? = nil
    var badgeColor: Color = EcosystemTheme.enclaveAccentBlue
    var valueColor: Color = EcosystemTheme.textPrimary
    
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                    .font(.caption2)
                    .fontWeight(.bold)
                    .foregroundStyle(EcosystemTheme.textMuted)
                
                if let badge {
                    Text(badge)
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(badgeColor.opacity(0.2))
                        .foregroundStyle(badgeColor)
                        .clipShape(Capsule())
                }
            }
            
            Text(value)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(valueColor)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
    }
}
