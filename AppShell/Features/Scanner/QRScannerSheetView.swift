import SwiftUI
import AVFoundation
import IYouEnclaveCore

public struct QRScannerSheetView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var manualInputText: String = ""
    
    public init() {}
    
    public var body: some View {
        NavigationStack {
            ZStack {
                EcosystemTheme.canvasBackground
                    .ignoresSafeArea()
                
                VStack(spacing: 20) {
                    // Camera Placeholder / Harness
                    RoundedRectangle(cornerRadius: 16)
                        .fill(EcosystemTheme.cardBackground)
                        .overlay(
                            VStack(spacing: 12) {
                                Image(systemName: "camera.viewfinder")
                                    .font(.system(size: 64))
                                    .foregroundStyle(EcosystemTheme.enclaveAccentBlue)
                                Text("Point camera at iyouauth:// or airlock QR")
                                    .font(.footnote)
                                    .foregroundStyle(EcosystemTheme.textSecondary)
                            }
                        )
                        .frame(height: 280)
                        .padding(.horizontal)
                    
                    // Simulator / Manual Test Harness
                    VStack(alignment: .leading, spacing: 8) {
                        Text("SIMULATOR TEST HARNESS")
                            .font(.caption2)
                            .fontWeight(.bold)
                            .foregroundStyle(EcosystemTheme.textMuted)
                        
                        TextField("Paste iyouauth:// or airlock URI", text: $manualInputText)
                            .textFieldStyle(.plain)
                            .padding()
                            .background(EcosystemTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(EcosystemTheme.textPrimary)
                        
                        HStack {
                            Button("Sample Challenge") {
                                manualInputText = "iyouauth://sign?ch=\(UUID().uuidString)&url=https://idp.iyou.me"
                            }
                            .font(.caption)
                            .foregroundStyle(EcosystemTheme.enclaveAccentBlue)
                            
                            Spacer()
                            
                            Button("Sample Airlock") {
                                manualInputText = "https://iyou.me/airlock/?invite=inv_sampleToken123"
                            }
                            .font(.caption)
                            .foregroundStyle(EcosystemTheme.enclaveAccentViolet)
                        }
                    }
                    .padding(.horizontal)
                    
                    Button {
                        guard !manualInputText.isEmpty else { return }
                        Task {
                            await env.handleIntent(.handleScannedUri(manualInputText))
                            dismiss()
                        }
                    } label: {
                        Text("Process Inbound URI")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(EcosystemTheme.enclaveAccentBlue)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .padding(.horizontal)
                    
                    Spacer()
                }
                .padding(.vertical)
            }
            .navigationTitle("Scan QR")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .foregroundStyle(EcosystemTheme.enclaveAccentBlue)
                }
            }
        }
    }
}
