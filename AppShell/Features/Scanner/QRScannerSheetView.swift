import SwiftUI
import AVFoundation
import iyou_enclave_core

#if os(iOS)
import UIKit
#endif

public struct QRScannerSheetView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    
    public var onScanned: ((String) -> Void)?
    @State private var manualInputText: String = ""
    @State private var hasScanned: Bool = false
    @State private var cameraPermission: AVAuthorizationStatus = .notDetermined
    @State private var isCameraAvailable: Bool = false
    @State private var cameraPosition: AVCaptureDevice.Position = .back
    
    public init(onScanned: ((String) -> Void)? = nil) {
        self.onScanned = onScanned
    }
    
    public var body: some View {
        NavigationStack {
            ZStack {
                EcosystemTheme.canvasBackground
                    .ignoresSafeArea()
                
                VStack(spacing: 16) {
                    // Camera Viewfinder or Simulator Fallback
                    if isCameraAvailable && cameraPermission == .authorized {
                        ZStack {
                            CameraPreviewContainer(position: cameraPosition, onCodeScanned: handleScannedString)
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16)
                                        .stroke(EcosystemTheme.enclaveAccentBlue.opacity(0.6), lineWidth: 2)
                                )
                            
                            // Viewfinder Reticle
                            VStack {
                                Spacer()
                                RoundedRectangle(cornerRadius: 12)
                                    .strokeBorder(
                                        EcosystemTheme.enclaveAccentBlue,
                                        style: StrokeStyle(lineWidth: 3, dash: [16, 8])
                                    )
                                    .frame(width: 220, height: 220)
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel("QR Viewfinder")
                                    .accessibilityHint("Align QR code within this area to scan automatically")
                                Spacer()
                                Text("Align iyouauth:// or airlock QR within frame")
                                    .font(.caption2)
                                    .fontWeight(.medium)
                                    .foregroundStyle(EcosystemTheme.textPrimary)
                                    .padding(8)
                                    .background(EcosystemTheme.cardBackground.opacity(0.85))
                                    .clipShape(Capsule())
                                    .padding(.bottom, 12)
                            }
                        }
                        .frame(height: 280)
                        .padding(.horizontal)
                    } else {
                        // Camera Unavailable / Simulator Notice Card
                        RoundedRectangle(cornerRadius: 16)
                            .fill(EcosystemTheme.cardBackground)
                            .overlay(
                                VStack(spacing: 12) {
                                    Image(systemName: isCameraAvailable ? "camera.badge.ellipsis" : "simulator")
                                        .font(.system(size: 52))
                                        .foregroundStyle(EcosystemTheme.enclaveAccentBlue)
                                    
                                    if !isCameraAvailable {
                                        Text("Camera Hardware Unavailable")
                                            .font(.subheadline)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(EcosystemTheme.textPrimary)
                                        Text("Simulator environment detected. Use the harness below to inject test URIs.")
                                            .font(.caption)
                                            .multilineTextAlignment(.center)
                                            .foregroundStyle(EcosystemTheme.textSecondary)
                                            .padding(.horizontal, 24)
                                    } else {
                                        Text("Camera Access Required")
                                            .font(.subheadline)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(EcosystemTheme.textPrimary)
                                        Button("Grant Camera Permission") {
                                            requestCameraAccess()
                                        }
                                        .font(.footnote)
                                        .foregroundStyle(EcosystemTheme.enclaveAccentBlue)
                                    }
                                }
                                .padding()
                            )
                            .frame(height: 220)
                            .padding(.horizontal)
                    }
                    
                    // Manual / Simulator Test Harness
                    VStack(alignment: .leading, spacing: 10) {
                        Text("OUT-OF-BAND SIMULATOR HARNESS")
                            .font(.caption2)
                            .fontWeight(.bold)
                            .foregroundStyle(EcosystemTheme.textMuted)
                        
                        TextField("Paste iyouauth:// or airlock URI", text: $manualInputText)
                            .textFieldStyle(.plain)
                            .padding(12)
                            .background(EcosystemTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(EcosystemTheme.textPrimary)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                            )
                        
                        HStack(spacing: 8) {
                            Button("Sample Challenge") {
                                manualInputText = "iyouauth://sign?ch=\(UUID().uuidString)&url=https://idp.iyou.me&next=https%3A%2F%2Fiyou.me%2Fdashboard"
                            }
                            .font(.caption2)
                            .fontWeight(.medium)
                            .padding(.vertical, 6)
                            .padding(.horizontal, 8)
                            .background(EcosystemTheme.cardBackground)
                            .foregroundStyle(EcosystemTheme.enclaveAccentBlue)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            
                            Button("Sample Airlock") {
                                manualInputText = "https://iyou.me/airlock/?invite=inv_mockValidRFC002Token"
                            }
                            .font(.caption2)
                            .fontWeight(.medium)
                            .padding(.vertical, 6)
                            .padding(.horizontal, 8)
                            .background(EcosystemTheme.cardBackground)
                            .foregroundStyle(EcosystemTheme.enclaveAccentViolet)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            
                            Button("Sample Contact") {
                                manualInputText = "iyoucontact://add?did=did%3Akey%3Az6MkuAlicePeer456&name=Alice%20Peer&level=1&ver=1"
                            }
                            .font(.caption2)
                            .fontWeight(.medium)
                            .padding(.vertical, 6)
                            .padding(.horizontal, 8)
                            .background(EcosystemTheme.cardBackground)
                            .foregroundStyle(EcosystemTheme.enclaveEmerald)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    .padding(.horizontal)
                    
                    Button {
                        guard !manualInputText.isEmpty else { return }
                        handleScannedString(manualInputText)
                    } label: {
                        Text("Process Inbound URI")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(EcosystemTheme.enclaveAccentBlue)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .padding(.horizontal)
                    .disabled(manualInputText.isEmpty)
                    
                    Spacer()
                }
                .padding(.vertical)
            }
            .navigationTitle("Scan Out-of-Band QR")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(EcosystemTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .foregroundStyle(EcosystemTheme.enclaveAccentBlue)
                        .keyboardShortcut(.cancelAction)
                }
                
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        cameraPosition = (cameraPosition == .back) ? .front : .back
                    } label: {
                        Image(systemName: "camera.rotate.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(EcosystemTheme.textPrimary)
                            .padding(8)
                            .background(EcosystemTheme.cardBackground)
                            .clipShape(Circle())
                            .overlay(
                                Circle().stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                            )
                    }
                    .accessibilityLabel("Flip Camera")
                    .accessibilityHint("Switches between rear and front facing camera for QR scanning")
                    .disabled(!isCameraAvailable)
                }
            }
            .onAppear {
                checkCameraAvailability()
            }
        }
    }
    
    private func checkCameraAvailability() {
        #if os(iOS)
        let device = AVCaptureDevice.default(for: .video)
        isCameraAvailable = (device != nil)
        cameraPermission = AVCaptureDevice.authorizationStatus(for: .video)
        if isCameraAvailable && cameraPermission == .notDetermined {
            requestCameraAccess()
        }
        #else
        isCameraAvailable = false
        cameraPermission = .denied
        #endif
    }
    
    private func requestCameraAccess() {
        #if os(iOS)
        AVCaptureDevice.requestAccess(for: .video) { granted in
            Task { @MainActor in
                self.cameraPermission = granted ? .authorized : .denied
            }
        }
        #endif
    }
    
    private func handleScannedString(_ uriString: String) {
        guard !hasScanned else { return }
        hasScanned = true
        
        #if os(iOS)
        let feedback = UIImpactFeedbackGenerator(style: .medium)
        feedback.impactOccurred()
        #endif
        
        Task {
            if let onScanned {
                onScanned(uriString)
            } else {
                await env.handleIntent(.handleScannedUri(uriString))
            }
            dismiss()
        }
    }
}

#if os(iOS)
/// UIViewRepresentable wrapping AVCaptureSession and AVCaptureMetadataOutput.
private struct CameraPreviewContainer: UIViewRepresentable {
    let position: AVCaptureDevice.Position
    let onCodeScanned: (String) -> Void
    
    func makeUIView(context: Context) -> CameraPreviewView {
        let view = CameraPreviewView()
        view.onCodeScanned = onCodeScanned
        view.setCameraPosition(position)
        view.startSession()
        return view
    }
    
    func updateUIView(_ uiView: CameraPreviewView, context: Context) {
        uiView.setCameraPosition(position)
    }
    
    static func dismantleUIView(_ uiView: CameraPreviewView, coordinator: ()) {
        uiView.stopSession()
    }
}

/// Serial-queue controller owning AVCaptureSession to guarantee Swift 6 concurrency safety.
private final class CaptureSessionController: @unchecked Sendable {
    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "me.iyou.mobile.camera.session", qos: .userInitiated)
    private var currentPosition: AVCaptureDevice.Position = .back
    private var currentInput: AVCaptureDeviceInput?
    
    func configure(delegate: AVCaptureMetadataOutputObjectsDelegate, delegateQueue: DispatchQueue) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: self.currentPosition)
                ?? AVCaptureDevice.default(for: .video)
            guard let device,
                  let input = try? AVCaptureDeviceInput(device: device) else {
                return
            }
            
            self.session.beginConfiguration()
            if self.session.canAddInput(input) {
                self.session.addInput(input)
                self.currentInput = input
            }
            
            let metadataOutput = AVCaptureMetadataOutput()
            if self.session.canAddOutput(metadataOutput) {
                self.session.addOutput(metadataOutput)
                metadataOutput.setMetadataObjectsDelegate(delegate, queue: delegateQueue)
                metadataOutput.metadataObjectTypes = [.qr]
            }
            self.session.commitConfiguration()
        }
    }
    
    func setCameraPosition(_ position: AVCaptureDevice.Position) {
        sessionQueue.async { [weak self] in
            guard let self, self.currentPosition != position else { return }
            let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
                ?? AVCaptureDevice.default(for: .video)
            guard let device,
                  let newInput = try? AVCaptureDeviceInput(device: device) else {
                return
            }
            
            self.session.beginConfiguration()
            if let currentInput = self.currentInput {
                self.session.removeInput(currentInput)
            }
            if self.session.canAddInput(newInput) {
                self.session.addInput(newInput)
                self.currentInput = newInput
                self.currentPosition = position
            } else if let currentInput = self.currentInput {
                self.session.addInput(currentInput)
            }
            self.session.commitConfiguration()
        }
    }
    
    func start() {
        sessionQueue.async { [weak self] in
            guard let self, !self.session.isRunning else { return }
            self.session.startRunning()
        }
    }
    
    func stop() {
        sessionQueue.async { [weak self] in
            guard let self, self.session.isRunning else { return }
            self.session.stopRunning()
        }
    }
}

private final class CameraPreviewView: UIView, AVCaptureMetadataOutputObjectsDelegate {
    var onCodeScanned: ((String) -> Void)?
    private let sessionController = CaptureSessionController()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        setupCapture()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupCapture()
    }
    
    private func setupCapture() {
        let layer = AVCaptureVideoPreviewLayer(session: sessionController.session)
        layer.videoGravity = .resizeAspectFill
        self.layer.addSublayer(layer)
        self.previewLayer = layer
        
        sessionController.configure(
            delegate: self,
            delegateQueue: DispatchQueue(label: "me.iyou.mobile.camera.metadata", qos: .userInitiated)
        )
    }
    
    func setCameraPosition(_ position: AVCaptureDevice.Position) {
        sessionController.setCameraPosition(position)
    }
    
    override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer?.frame = bounds
    }
    
    func startSession() {
        sessionController.start()
    }
    
    func stopSession() {
        sessionController.stop()
    }
    
    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard let object = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              object.type == .qr,
              let stringValue = object.stringValue else {
            return
        }
        Task { @MainActor [weak self] in
            self?.onCodeScanned?(stringValue)
        }
    }
}
#else
private struct CameraPreviewContainer: View {
    let position: Any? = nil
    let onCodeScanned: (String) -> Void
    var body: some View {
        Color.black
    }
}
#endif
