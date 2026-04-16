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
}

class RoomCaptureController: NSObject, ObservableObject, RoomCaptureViewDelegate, NSCoding, ARSessionDelegate {
    @Published var appState: AppState = .scanning
    @Published var capturedRoom: CapturedRoom?
    @Published var capturedNodes: [CapturedNode] = []
    
    var captureSession: RoomCaptureSession?
    var captureView: RoomCaptureView?
    
    private var lastCaptureTime: TimeInterval = 0
    private let captureInterval: TimeInterval = 1.0 // Capture every 1 second
    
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
        lastCaptureTime = 0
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
    
    // MARK: - ARSessionDelegate
    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard appState == .scanning else { return }
        
        let currentTime = Date().timeIntervalSince1970
        if currentTime - lastCaptureTime >= captureInterval {
            lastCaptureTime = currentTime
            
            // Convert CVPixelBuffer to UIImage
            let pixelBuffer = frame.capturedImage
            let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
            let context = CIContext(options: nil)
            
            if let cgImage = context.createCGImage(ciImage, from: ciImage.extent) {
                // Determine orientation based on interface orientation
                let orientation: UIImage.Orientation = .right // Default for landscape sensor in portrait UI
                let image = UIImage(cgImage: cgImage, scale: 1.0, orientation: orientation)
                
                let node = CapturedNode(transform: frame.camera.transform, image: image)
                DispatchQueue.main.async {
                    self.capturedNodes.append(node)
                    
                    // Add subtle haptic feedback
                    let generator = UIImpactFeedbackGenerator(style: .light)
                    generator.prepare()
                    generator.impactOccurred()
                }
            }
        }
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
