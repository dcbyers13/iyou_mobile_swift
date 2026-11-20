import SwiftUI
import IYouEnclaveCore

public struct ChallengeApprovalSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    public let challenge: AuthChallenge
    
    public init(challenge: AuthChallenge) {
        self.challenge = challenge
    }
    
    public var body: some View {
        NavigationStack {
            ZStack {
                EcosystemTheme.canvasBackground
                    .ignoresSafeArea()
                
                VStack(spacing: 24) {
                    Image(systemName: "shield.checkered")
                        .font(.system(size: 54))
                        .foregroundStyle(EcosystemTheme.enclaveAccentBlue)
                    
                    Text("Out-of-Band Auth Request")
                        .font(.title3)
                        .fontWeight(.bold)
                        .foregroundStyle(EcosystemTheme.textPrimary)
                    
                    VStack(alignment: .leading, spacing: 12) {
                        DetailRow(title: "ORIGIN IDP", value: challenge.idpOrigin.absoluteString)
                        DetailRow(title: "CHALLENGE UUID", value: challenge.challengeId.uuidString)
                        DetailRow(title: "TTL REMAINING", value: "\(Int(challenge.remainingTtl()))s")
                        DetailRow(title: "SIGNER PERSONA", value: "\(env.state.activePersona.label) (Level \(env.state.activePersona.level))")
                    }
                    .padding()
                    .background(EcosystemTheme.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal)
                    
                    Spacer()
                    
                    VStack(spacing: 12) {
                        Button {
                            Task {
                                await env.handleIntent(.approveChallenge(challenge, env.state.activePersona))
                                dismiss()
                            }
                        } label: {
                            Label("Approve & Sign with Face ID", systemImage: "faceid")
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(EcosystemTheme.enclaveAccentBlue)
                                .foregroundStyle(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        
                        Button {
                            Task {
                                await env.handleIntent(.rejectChallenge)
                                dismiss()
                            }
                        } label: {
                            Text("Reject Challenge")
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(EcosystemTheme.cardBackground)
                                .foregroundStyle(EcosystemTheme.enclaveRose)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    .padding(.horizontal)
                }
                .padding(.vertical)
            }
            .navigationTitle("Challenge Approval")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct DetailRow: View {
    let title: String
    let value: String
    
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .fontWeight(.bold)
                .foregroundStyle(EcosystemTheme.textMuted)
            Text(value)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(EcosystemTheme.textPrimary)
        }
    }
}
