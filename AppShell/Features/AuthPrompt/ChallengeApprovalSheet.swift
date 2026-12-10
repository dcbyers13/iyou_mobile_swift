import SwiftUI
import iyou_enclave_core

public struct ChallengeApprovalSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    
    public let challenge: AuthChallenge
    public let onScanAirlockRequested: (() -> Void)?
    
    @State private var remainingSeconds: Int
    @State private var isSigning: Bool = false
    @State private var selectedSignerDid: String = ""
    
    private var operationalPersonas: [Persona] {
        env.state.availablePersonas.filter { !$0.isRootAnchor && (1...4).contains($0.level) }
    }
    
    private var selectedSignerPersona: Persona {
        if let picked = operationalPersonas.first(where: { $0.didKey == selectedSignerDid }) {
            return picked
        }
        if !env.state.activePersona.isRootAnchor && (1...4).contains(env.state.activePersona.level) {
            return env.state.activePersona
        }
        return operationalPersonas.first ?? env.state.activePersona
    }
    
    public init(
        challenge: AuthChallenge,
        onScanAirlockRequested: (() -> Void)? = nil
    ) {
        self.challenge = challenge
        self.onScanAirlockRequested = onScanAirlockRequested
        _remainingSeconds = State(initialValue: Int(challenge.remainingTtl()))
    }
    
    public var body: some View {
        NavigationStack {
            ZStack {
                EcosystemTheme.canvasBackground
                    .ignoresSafeArea()
                
                VStack(spacing: 20) {
                    // Shield Emblem
                    ZStack {
                        Circle()
                            .fill(env.accentColor.opacity(0.15))
                            .frame(width: 80, height: 80)
                        
                        Image(systemName: "shield.checkered")
                            .font(.system(size: 44))
                            .foregroundStyle(env.accentColor)
                    }
                    .padding(.top, 8)
                    
                    VStack(spacing: 4) {
                        Text("Out-of-Band Auth Request")
                            .font(.title3)
                            .fontWeight(.bold)
                            .foregroundStyle(EcosystemTheme.textPrimary)
                        
                        Text("An external service is requesting cryptographic authentication.")
                            .font(.caption)
                            .foregroundStyle(EcosystemTheme.textSecondary)
                    }
                    
                    // Challenge Details Card
                    VStack(alignment: .leading, spacing: 14) {
                        DetailRow(
                            title: "TARGET IDP ORIGIN",
                            value: challenge.idpOrigin.absoluteString,
                            badge: "HTTPS VERIFIED",
                            badgeColor: EcosystemTheme.enclaveEmerald
                        )
                        
                        Divider().background(EcosystemTheme.cardBorder)
                        
                        DetailRow(
                            title: "CHALLENGE UUID",
                            value: challenge.challengeId.uuidString
                        )
                        
                        Divider().background(EcosystemTheme.cardBorder)
                        
                        HStack {
                            DetailRow(
                                title: "TTL REMAINING",
                                value: remainingSeconds > 0 ? "\(remainingSeconds)s" : "EXPIRED",
                                valueColor: remainingSeconds > 30 ? EcosystemTheme.enclaveEmerald : EcosystemTheme.enclaveRose
                            )
                            Spacer()
                            if let next = challenge.nextUrl {
                                DetailRow(
                                    title: "DESTINATION",
                                    value: next.host ?? next.absoluteString
                                )
                            }
                        }
                        
                        Divider().background(EcosystemTheme.cardBorder)
                        
                        DetailRow(
                            title: "SIGNER PERSONA",
                            value: "\(selectedSignerPersona.label) (\(selectedSignerPersona.rfc007LevelLabel))",
                            badge: selectedSignerPersona.rfc007LevelLabel,
                            badgeColor: env.accentColor
                        )
                        
                        if operationalPersonas.count > 1 {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(operationalPersonas) { persona in
                                        let isPicked = persona.didKey == selectedSignerPersona.didKey
                                        Button {
                                            selectedSignerDid = persona.didKey
                                        } label: {
                                            HStack(spacing: 5) {
                                                Text(persona.label)
                                                    .font(.caption2)
                                                    .fontWeight(isPicked ? .bold : .medium)
                                                Text(persona.rfc007LevelLabel)
                                                    .font(.system(size: 9, weight: .bold))
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(isPicked ? env.accentColor.opacity(0.25) : EcosystemTheme.cardBorder.opacity(0.5))
                                                    .clipShape(Capsule())
                                            }
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(isPicked ? env.accentColor.opacity(0.15) : Color.clear)
                                            .foregroundStyle(isPicked ? EcosystemTheme.textPrimary : EcosystemTheme.textSecondary)
                                            .clipShape(Capsule())
                                            .overlay(
                                                Capsule()
                                                    .stroke(isPicked ? env.accentColor : EcosystemTheme.cardBorder, lineWidth: 1)
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding()
                    .background(EcosystemTheme.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                    )
                    .padding(.horizontal)
                    
                    // Error / Airlock Notification Banner
                    if let error = env.state.error {
                        VStack(spacing: 8) {
                            HStack {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(EcosystemTheme.enclaveRose)
                                Text(error.description)
                                    .font(.caption2)
                                    .foregroundStyle(EcosystemTheme.textPrimary)
                                Spacer()
                            }
                            
                            if case .airlockBlocked = error {
                                Button {
                                    dismiss()
                                    onScanAirlockRequested?()
                                } label: {
                                    HStack {
                                        Image(systemName: "qrcode.viewfinder")
                                        Text("Scan Airlock Invite QR")
                                    }
                                    .font(.caption)
                                    .fontWeight(.semibold)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(env.accentColor)
                                    .foregroundStyle(.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                            }
                        }
                        .padding()
                        .background(EcosystemTheme.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(EcosystemTheme.enclaveRose.opacity(0.5), lineWidth: 1)
                        )
                        .padding(.horizontal)
                    }
                    
                    Spacer()
                    
                    // Explicit Ceremony Actions (No Silent Auto-Sign)
                    VStack(spacing: 12) {
                        Button {
                            let signer = selectedSignerPersona
                            guard !signer.isRootAnchor else { return }
                            isSigning = true
                            Task {
                                await env.handleIntent(.approveChallenge(challenge, signer))
                                isSigning = false
                                if env.state.error == nil {
                                    dismiss()
                                }
                            }
                        } label: {
                            HStack {
                                if isSigning {
                                    ProgressView()
                                        .tint(.white)
                                        .padding(.trailing, 4)
                                } else {
                                    Image(systemName: "faceid")
                                }
                                Text("Approve & Sign with Face ID")
                                    .fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(
                                (remainingSeconds > 0 && !selectedSignerPersona.isRootAnchor)
                                    ? env.accentColor
                                    : EcosystemTheme.textMuted
                            )
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .disabled(remainingSeconds <= 0 || isSigning || selectedSignerPersona.isRootAnchor)
                        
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
            .navigationTitle("Out-of-Band Auth")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(EcosystemTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Dismiss") {
                        Task {
                            await env.handleIntent(.rejectChallenge)
                            dismiss()
                        }
                    }
                    .foregroundStyle(EcosystemTheme.slate300)
                }
            }
            .onAppear {
                if selectedSignerDid.isEmpty {
                    selectedSignerDid = selectedSignerPersona.didKey
                }
            }
            .task {
                while remainingSeconds > 0 {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if Task.isCancelled { break }
                    remainingSeconds = Int(challenge.remainingTtl())
                }
            }
            .tint(env.accentColor)
        }
    }
}

private struct DetailRow: View {
    let title: String
    let value: String
    var badge: String? = nil
    var badgeColor: Color = EcosystemTheme.slate300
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
