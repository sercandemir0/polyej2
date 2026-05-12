import Foundation
import RoomPlan
import SwiftUI
import RealityKit
import UIKit
import ARKit

enum AppState {
    case scanning
    case processing
    case dollhouse
    case virtualTour
}

struct CapturedNode {
    let transform: simd_float4x4
    let image: UIImage
    let intrinsics: simd_float3x3
    let imageResolution: CGSize
    let timestamp: TimeInterval
    /// 0..1 sharpness estimate (Laplacian variance on a small luma thumbnail).
    /// Higher = sharper. Used by dollhouse photo-projection to prefer crisp
    /// frames over mildly blurry ones that still passed the motion gate.
    let sharpness: Float
}

class RoomCaptureController: NSObject, ObservableObject, RoomCaptureViewDelegate, RoomCaptureSessionDelegate, NSCoding, ARSessionDelegate {
    @Published var appState: AppState = .scanning
    @Published var capturedRoom: CapturedRoom?
    @Published var capturedNodes: [CapturedNode] = []
    @Published var textureDiagnosticsSummary: String = ""
    let tourGenerationController = TourGenerationController()
    
    var captureSession: RoomCaptureSession?
    var captureView: RoomCaptureView?
    
    private var lastCaptureTime: TimeInterval = 0
    private let captureInterval: TimeInterval = 0.5 // Capture every 0.5 seconds

    // Motion gate: compare the incoming frame against the previous frame we
    // saw (not the last accepted one) so we measure *instantaneous* camera
    // speed rather than cumulative drift. If the user is panning fast the
    // frame is rejected; as soon as they slow down, the next frame is kept.
    private var lastSeenTransform: simd_float4x4?
    private var lastSeenTimestamp: TimeInterval = 0
    private let maxLinearSpeed: Float = 0.5            // m/s
    private let maxAngularSpeed: Float = 90.0 * .pi / 180 // rad/s
    
    override init() {
        super.init()
        // Setup will be handled when the view appears to ensure Window/ViewController is ready
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func encode(with coder: NSCoder) {
    }
    
    func startSession() {
        appState = .scanning
        capturedRoom = nil
        capturedNodes = []
        textureDiagnosticsSummary = ""
        lastCaptureTime = 0
        lastSeenTransform = nil
        lastSeenTimestamp = 0
        let sessionConfig = RoomCaptureSession.Configuration()
        captureView?.captureSession.run(configuration: sessionConfig)
    }
    
    func stopSession() {
        appState = .processing
        captureView?.captureSession.stop()
    }
    
    func export() {
        guard let capturedRoom = capturedRoom else { return }
        
        let fileManager = FileManager.default
        let documentDirectory = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        let destinationURL = documentDirectory.appendingPathComponent("ScannedRoom-\(UUID().uuidString).usdz")
        
        do {
            try capturedRoom.export(to: destinationURL, exportOptions: .parametric)
            
            // Present ShareSheet
            if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
               let window = windowScene.windows.first,
               let rootViewController = window.rootViewController {
                let activityVC = UIActivityViewController(activityItems: [destinationURL], applicationActivities: nil)
                
                // For iPad support
                if let popover = activityVC.popoverPresentationController {
                    popover.sourceView = window
                    popover.sourceRect = CGRect(x: window.bounds.midX, y: window.bounds.midY, width: 0, height: 0)
                    popover.permittedArrowDirections = []
                }
                
                rootViewController.present(activityVC, animated: true)
            }
        } catch {
            print("Export failed: \(error.localizedDescription)")
        }
    }

    func updateTextureDiagnostics(_ summary: String) {
        print(summary)
        DispatchQueue.main.async {
            self.textureDiagnosticsSummary = summary
        }
    }

    func exportCaptureBundle() throws -> TourCaptureBundle {
        try TourCaptureBundleExporter().export(room: capturedRoom, nodes: capturedNodes)
    }
    
    private func captureFrame(_ frame: ARFrame) {
        guard appState == .scanning else { return }

        let transform = frame.camera.transform
        let frameTs = frame.timestamp

        // Estimate current camera speed from the previous frame we saw.
        let slowEnough = isSlowEnough(transform: transform, timestamp: frameTs)

        // Always remember the latest frame so the next speed estimate is
        // relative to something ~1/60 s old (instantaneous), regardless of
        // whether we accept or skip this one.
        lastSeenTransform = transform
        lastSeenTimestamp = frameTs

        let currentTime = Date().timeIntervalSince1970
        guard currentTime - lastCaptureTime >= captureInterval else { return }
        guard slowEnough else { return }

        let pixelBuffer = frame.capturedImage
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let context = CIContext(options: nil)

        guard let cgImage = context.createCGImage(ciImage, from: ciImage.extent) else { return }

        // Store the image with `.up` orientation so `image.cgImage` pixels
        // line up 1:1 with `frame.camera.intrinsics` (both are in the
        // landscape sensor frame). The dollhouse projective UV pipeline
        // reads the raw cgImage directly, so no display-oriented rotation
        // is needed or wanted here.
        let image = UIImage(cgImage: cgImage, scale: 1.0, orientation: .up)
        let sharpness = Self.sharpnessScore(for: cgImage)

        let node = CapturedNode(
            transform: transform,
            image: image,
            intrinsics: frame.camera.intrinsics,
            imageResolution: frame.camera.imageResolution,
            timestamp: frame.timestamp,
            sharpness: sharpness
        )

        lastCaptureTime = currentTime

        DispatchQueue.main.async {
            self.capturedNodes.append(node)

            let generator = UIImpactFeedbackGenerator(style: .light)
            generator.prepare()
            generator.impactOccurred()
        }
    }

    /// Downsamples `cgImage` to a tiny grayscale thumbnail and returns a
    /// 0..1 sharpness score based on the variance of a 3x3 Laplacian
    /// response. Cheap (~1 ms) and effective at discriminating blurry shots
    /// from crisp ones.
    private static func sharpnessScore(for cgImage: CGImage) -> Float {
        let w = 160
        let h = 120
        var bytes = [UInt8](repeating: 0, count: w * h)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &bytes,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return 0.5 }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        var sum: Double = 0
        var sumSq: Double = 0
        var count = 0
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let c = Int(bytes[y * w + x])
                let up = Int(bytes[(y - 1) * w + x])
                let dn = Int(bytes[(y + 1) * w + x])
                let lf = Int(bytes[y * w + x - 1])
                let rt = Int(bytes[y * w + x + 1])
                let lap = Double(up + dn + lf + rt - 4 * c)
                sum += lap
                sumSq += lap * lap
                count += 1
            }
        }
        guard count > 0 else { return 0.5 }
        let mean = sum / Double(count)
        let variance = sumSq / Double(count) - mean * mean
        // tanh(variance / 400) compresses into 0..1. Empirically ~0.3 for
        // motion-blurred frames, ~0.8+ for crisp indoor shots.
        return Float(tanh(variance / 400.0))
    }

    /// Returns true when the camera's *instantaneous* linear and angular
    /// speed (measured against the previously seen frame) are below the
    /// motion-blur thresholds. Returns true on the very first frame so we
    /// don't starve the capture pipeline on startup.
    private func isSlowEnough(transform: simd_float4x4, timestamp: TimeInterval) -> Bool {
        guard let last = lastSeenTransform else { return true }
        let dt = Float(max(timestamp - lastSeenTimestamp, 1e-3))

        let dp = simd_length(transform.translation - last.translation)
        let linearSpeed = dp / dt

        let q0 = simd_quatf(last.rotationOnly)
        let q1 = simd_quatf(transform.rotationOnly)
        let dotValue = min(1, max(-1, abs(simd_dot(q0.vector, q1.vector))))
        let angle = 2 * acos(dotValue)
        let angularSpeed = angle / dt

        return linearSpeed < maxLinearSpeed && angularSpeed < maxAngularSpeed
    }

    // MARK: - ARSessionDelegate
    // Single source of truth for frame capture: every ARKit frame (~60 Hz)
    // flows through here. The motion gate + `captureInterval` inside
    // `captureFrame` handle throttling, so we don't need a second hook on
    // `RoomCaptureSessionDelegate.captureSession(_:didUpdate:)` - adding it
    // just caused duplicate processing and non-deterministic selection.
    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        captureFrame(frame)
    }

    // MARK: - RoomCaptureSessionDelegate
    func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        // Intentionally empty. RoomPlan's room updates don't carry a
        // guaranteed-fresh ARFrame, and capture is already driven by
        // `ARSessionDelegate` above.
    }
    
    // MARK: - RoomCaptureViewDelegate
    func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool {
        if let error = error {
            print("Capture failed: \(error.localizedDescription)")
            return false
        }
        
        // Asynchronously generate final room data
        Task {
            do {
                let builder = RoomBuilder(options: [.beautifyObjects])
                let finalRoom = try await builder.capturedRoom(from: roomDataForProcessing)
                
                DispatchQueue.main.async {
                    self.capturedRoom = finalRoom
                    self.appState = .dollhouse
                }
            } catch {
                print("Failed to build room: \(error)")
            }
        }
        
        return false // Tell the view not to present its default post-capture UI
    }
}
