import SwiftUI
import iyou_enclave_core
#if os(iOS)
import UIKit
#endif

/// First-use setup modal presenting high-contrast auto-lock timer options per OMNI-ENCLAVE-UI-V1.
/// Appears once upon initial enclave unlock (after creation, desktop pairing, or backup restore).
public struct FirstUseGraceWindowSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    
    @State private var selectedDuration: GraceWindowDuration = .fiveMinutes
    
    public init() {}
    
    public var body: some View {
        NavigationStack {
            ZStack {
                EcosystemTheme.canvasBackground
                    .ignoresSafeArea()
                
                VStack(spacing: 24) {
                    // Header Lock Emblem & Typography
                    VStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(EcosystemTheme.enclaveAccentViolet.opacity(0.15))
                                .frame(width: 64, height: 64)
                            Image(systemName: "timer")
                                .font(.system(size: 28, weight: .semibold))
                                .foregroundStyle(EcosystemTheme.enclaveAccentViolet)
                        }
                        .padding(.top, 8)
                        
                        Text("Choose Your Auto-Lock Timer")
                            .font(.title2)
                            .fontWeight(.bold)
                            .foregroundStyle(EcosystemTheme.textPrimary)
                            .multilineTextAlignment(.center)
                        
                        Text("Set how long your enclave stays unlocked after authenticating. You can change this anytime in Settings.")
                            .font(.subheadline)
                            .foregroundStyle(EcosystemTheme.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                    }
                    
                    // Options List
                    VStack(spacing: 12) {
                        optionCard(
                            duration: .immediate,
                            title: "Immediate (0m)",
                            badge: nil,
                            description: "Locks immediately when leaving the app or switching tasks.",
                            systemImage: "bolt.shield.fill"
                        )
                        
                        optionCard(
                            duration: .fiveMinutes,
                            title: "5 Minutes",
                            badge: "Recommended",
                            description: "Stays unlocked for 5 minutes of inactivity before requiring authentication.",
                            systemImage: "timer"
                        )
                        
                        optionCard(
                            duration: .fifteenMinutes,
                            title: "15 Minutes",
                            badge: nil,
                            description: "Longer grace period for continuous multi-tasking across apps.",
                            systemImage: "clock.arrow.circlepath"
                        )
                    }
                    .padding(.horizontal, 20)
                    
                    Spacer()
                    
                    // Primary Action Button
                    Button {
                        confirmAndDismiss()
                    } label: {
                        Text("Confirm & Continue")
                            .font(.headline)
                            .fontWeight(.bold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(EcosystemTheme.enclaveAccentViolet)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .shadow(color: EcosystemTheme.enclaveAccentViolet.opacity(0.3), radius: 8, y: 4)
                    }
                    .keyboardShortcut(.defaultAction)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 16)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Skip") {
                        confirmAndDismiss()
                    }
                    .font(.subheadline)
                    .foregroundStyle(EcosystemTheme.textSecondary)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            selectedDuration = env.state.graceWindow
        }
        .onDisappear {
            if !env.state.hasCompletedGraceWindowSetup {
                Task {
                    await env.handleIntent(.completeInitialGraceWindowSetup(selectedDuration))
                }
            }
        }
    }
    
    // MARK: - Option Card View
    
    private func optionCard(
        duration: GraceWindowDuration,
        title: String,
        badge: String?,
        description: String,
        systemImage: String
    ) -> some View {
        let isSelected = selectedDuration == duration
        
        return Button {
            #if os(iOS)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            #endif
            selectedDuration = duration
        } label: {
            HStack(alignment: .top, spacing: 14) {
                // Leading Icon
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(isSelected ? EcosystemTheme.enclaveAccentViolet : EcosystemTheme.textSecondary)
                    .frame(width: 28, height: 28)
                    .padding(.top, 2)
                
                // Text Content
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(title)
                            .font(.headline)
                            .foregroundStyle(EcosystemTheme.textPrimary)
                        
                        if let badge {
                            Text(badge)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(EcosystemTheme.enclaveEmerald)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(EcosystemTheme.enclaveEmerald.opacity(0.15))
                                .clipShape(Capsule())
                        }
                    }
                    
                    Text(description)
                        .font(.footnote)
                        .foregroundStyle(EcosystemTheme.textSecondary)
                        .lineLimit(2)
                }
                
                Spacer()
                
                // Selection Radio Indicator
                ZStack {
                    Circle()
                        .stroke(isSelected ? EcosystemTheme.enclaveAccentViolet : EcosystemTheme.cardBorder, lineWidth: 2)
                        .frame(width: 22, height: 22)
                    if isSelected {
                        Circle()
                            .fill(EcosystemTheme.enclaveAccentViolet)
                            .frame(width: 12, height: 12)
                    }
                }
                .padding(.top, 4)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(EcosystemTheme.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(isSelected ? EcosystemTheme.enclaveAccentViolet : EcosystemTheme.cardBorder, lineWidth: isSelected ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(badge ?? "")")
        .accessibilityValue(description)
        .accessibilityHint(isSelected ? "Currently selected option." : "Double tap to choose this auto-lock duration.")
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
    
    // MARK: - Actions
    
    private func confirmAndDismiss() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #endif
        let duration = selectedDuration
        Task {
            await env.handleIntent(.completeInitialGraceWindowSetup(duration))
            dismiss()
        }
    }
}
