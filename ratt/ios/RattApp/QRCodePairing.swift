// QRCodePairing.swift — Native iOS QR Code Generator (CoreImage) & Camera Scanner (AVFoundation)
// Compatible with iOS 15 and newer. Zero third-party dependencies.

import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins
import AVFoundation
import UniformTypeIdentifiers

public enum RattQRCodeHelper {
    /// Generates a crisp UIImage QR code from a JSON pairing string.
    public static func generateQRImage(from string: String) -> UIImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"

        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    /// Builds the universal RATT QR pairing JSON payload understood by PC, Android, and iOS.
    public static func buildPairingPayload(ip: String, token: String, port: Int = 49211) -> String {
        let dict: [String: Any] = [
            "app": "RATT",
            "v": 2,
            "device": "iOS",
            "ip": ip,
            "port": port,
            "token": token
        ]
        if let data = try? JSONSerialization.data(withJSONObject: dict),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return "{\"app\":\"RATT\",\"v\":2,\"device\":\"iOS\",\"ip\":\"\(ip)\",\"port\":\(port),\"token\":\"\(token)\"}"
    }
}

/// SwiftUI wrapper around AVFoundation QR Code Camera Scanner.
public struct QRScannerSheet: UIViewControllerRepresentable {
    public var onCodeScanned: (String) -> Void
    public var onCancel: () -> Void

    public init(onCodeScanned: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.onCodeScanned = onCodeScanned
        self.onCancel = onCancel
    }

    public func makeUIViewController(context: Context) -> QRScannerViewController {
        let vc = QRScannerViewController()
        vc.onCodeScanned = onCodeScanned
        vc.onCancel = onCancel
        return vc
    }

    public func updateUIViewController(_ uiViewController: QRScannerViewController, context: Context) {}
}

public final class QRScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    public var onCodeScanned: ((String) -> Void)?
    public var onCancel: (() -> Void)?

    private var captureSession: AVCaptureSession?
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var didScan = false

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        setupCamera()
        setupOverlayUI()
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        captureSession?.stopRunning()
    }

    private func setupCamera() {
        let session = AVCaptureSession()
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            showCameraError("Camera access is unavailable. Allow Camera in iOS Settings to scan RATT QR codes.")
            return
        }
        session.addInput(input)

        let metadataOutput = AVCaptureMetadataOutput()
        if session.canAddOutput(metadataOutput) {
            session.addOutput(metadataOutput)
            metadataOutput.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
            metadataOutput.metadataObjectTypes = [.qr]
        }

        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.frame = view.layer.bounds
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)

        self.previewLayer = preview
        self.captureSession = session

        DispatchQueue.global(qos: .userInitiated).async {
            session.startRunning()
        }
    }

    private func setupOverlayUI() {
        let topBar = UIView()
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.backgroundColor = UIColor(white: 0.0, alpha: 0.72)
        view.addSubview(topBar)

        let titleLbl = UILabel()
        titleLbl.translatesAutoresizingMaskIntoConstraints = false
        titleLbl.text = "Scan RATT QR Code (PC / Android / iOS)"
        titleLbl.font = UIFont.boldSystemFont(ofSize: 15)
        titleLbl.textColor = UIColor(red: 0.22, green: 1.0, blue: 0.08, alpha: 1.0)
        topBar.addSubview(titleLbl)

        let closeBtn = UIButton(type: .system)
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        closeBtn.setTitle("Cancel", for: .normal)
        closeBtn.titleLabel?.font = UIFont.boldSystemFont(ofSize: 15)
        closeBtn.setTitleColor(.white, for: .normal)
        closeBtn.addTarget(self, action: #selector(onCloseTapped), for: .touchUpInside)
        topBar.addSubview(closeBtn)

        let frameBox = UIView()
        frameBox.translatesAutoresizingMaskIntoConstraints = false
        frameBox.layer.borderColor = UIColor(red: 0.22, green: 1.0, blue: 0.08, alpha: 1.0).cgColor
        frameBox.layer.borderWidth = 3
        frameBox.layer.cornerRadius = 16
        frameBox.isUserInteractionEnabled = false
        view.addSubview(frameBox)

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: view.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: 96),

            titleLbl.bottomAnchor.constraint(equalTo: topBar.bottomAnchor, constant: -14),
            titleLbl.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: 16),

            closeBtn.bottomAnchor.constraint(equalTo: topBar.bottomAnchor, constant: -10),
            closeBtn.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -16),

            frameBox.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            frameBox.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            frameBox.widthAnchor.constraint(equalToConstant: 240),
            frameBox.heightAnchor.constraint(equalToConstant: 240)
        ])
    }

    private func showCameraError(_ msg: String) {
        let lbl = UILabel()
        lbl.translatesAutoresizingMaskIntoConstraints = false
        lbl.text = msg
        lbl.textColor = .white
        lbl.numberOfLines = 0
        lbl.textAlignment = .center
        lbl.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
        view.addSubview(lbl)
        NSLayoutConstraint.activate([
            lbl.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            lbl.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            lbl.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            lbl.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24)
        ])
    }

    @objc private func onCloseTapped() {
        captureSession?.stopRunning()
        onCancel?()
    }

    public func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard !didScan,
              let obj = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let code = obj.stringValue, !code.isEmpty else {
            return
        }
        didScan = true
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        captureSession?.stopRunning()
        onCodeScanned?(code)
    }
}

/// SwiftUI wrapper for picking any document, audio, video, image, or diagram file losslessly.
public struct DocumentFilePicker: UIViewControllerRepresentable {
    public var onPicked: (URL) -> Void
    public var onCancel: () -> Void

    public init(onPicked: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
        self.onPicked = onPicked
        self.onCancel = onCancel
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(onPicked: onPicked, onCancel: onCancel)
    }

    public func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    public func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    public final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPicked: (URL) -> Void
        let onCancel: () -> Void
        init(onPicked: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
            self.onPicked = onPicked
            self.onCancel = onCancel
        }
        public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let first = urls.first {
                onPicked(first)
            } else {
                onCancel()
            }
        }
        public func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onCancel()
        }
    }
}

/// Native iOS Share / Save to Files / Photos Sheet for lossless synced documents & media.
public struct FileShareSheet: UIViewControllerRepresentable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
    }

    public func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
