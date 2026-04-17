import SwiftUI
import RealityKit
import RoomPlan
import ARKit

class CustomARView: ARView {
    var cameraAnchor: AnchorEntity?
    var containerEntity: ModelEntity?
    var floorEntities: [ModelEntity] = []
    var waypointEntities: [ModelEntity] = []
    var photoSphereEntity: ModelEntity?
    weak var captureController: RoomCaptureController?
    
    // Gestures for Virtual Tour
    var lookPanGesture: UIPanGestureRecognizer?
    var teleportTapGesture: UITapGestureRecognizer?
    
    /// Accumulated yaw (radians) for virtual tour look-around.
    var lookYaw: Float = 0
}

private enum CameraPreset {
    static let dollhousePosition = SIMD3<Float>(0, 5, 7)
    static let dollhouseTarget = SIMD3<Float>(0, 0, 0)
}

struct DollhouseARViewContainer: UIViewRepresentable {
    var capturedRoom: CapturedRoom?
    var captureController: RoomCaptureController
    
    func makeUIView(context: Context) -> CustomARView {
        let arView = CustomARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        arView.environment.background = .color(.black)
        arView.captureController = captureController
        
        let rootEntity = AnchorEntity(world: .zero)
        
        if let room = capturedRoom {
            for wall in room.walls {
                let wallEntity = createEntity(from: wall, color: .white)
                rootEntity.addChild(wallEntity)
            }
            
            for object in room.objects {
                let objectEntity = createEntity(from: object, color: .lightGray)
                rootEntity.addChild(objectEntity)
            }
            
            let floorMesh = MeshResource.generatePlane(width: 20, depth: 20)
            let floorMaterial = SimpleMaterial(color: UIColor.white.withAlphaComponent(0.1), isMetallic: false)
            let floorEntity = ModelEntity(mesh: floorMesh, materials: [floorMaterial])
            floorEntity.name = "teleportFloor"
            floorEntity.generateCollisionShapes(recursive: false)
            floorEntity.position = [0, 0, 0]
            rootEntity.addChild(floorEntity)
            arView.floorEntities.append(floorEntity)
            
            // Add waypoints (flat disc: sphere + Y scale; iOS 17–compatible vs generateCylinder iOS 18+)
            for (index, node) in captureController.capturedNodes.enumerated() {
                let waypointMesh = MeshResource.generateSphere(radius: 0.2)
                let waypointMaterial = SimpleMaterial(color: UIColor.white.withAlphaComponent(0.6), isMetallic: false)
                let waypointEntity = ModelEntity(mesh: waypointMesh, materials: [waypointMaterial])
                waypointEntity.scale = SIMD3<Float>(1, 0.06, 1)
                waypointEntity.name = "waypoint_\(index)"
                
                let cameraTranslation = node.transform.translation
                waypointEntity.position = SIMD3<Float>(cameraTranslation.x, 0.02, cameraTranslation.z)
                waypointEntity.generateCollisionShapes(recursive: false)
                
                // Hide waypoints initially
                waypointEntity.isEnabled = false
                
                rootEntity.addChild(waypointEntity)
                arView.waypointEntities.append(waypointEntity)
            }
        }
        
        let bounds = rootEntity.visualBounds(relativeTo: nil)
        rootEntity.position = -bounds.center
        
        let containerEntity = ModelEntity()
        containerEntity.addChild(rootEntity)
        containerEntity.generateCollisionShapes(recursive: true)
        
        let anchor = AnchorEntity(world: .zero)
        anchor.addChild(containerEntity)
        arView.scene.addAnchor(anchor)
        arView.containerEntity = containerEntity
        
        // Setup Camera
        let camera = PerspectiveCamera()
        let cameraAnchor = AnchorEntity(world: CameraPreset.dollhousePosition)
        cameraAnchor.look(at: CameraPreset.dollhouseTarget, from: CameraPreset.dollhousePosition, relativeTo: nil)
        cameraAnchor.addChild(camera)
        arView.scene.addAnchor(cameraAnchor)
        arView.cameraAnchor = cameraAnchor
        
        setupDollhouseGestures(for: arView)
        setupVirtualTourGestures(for: arView, context: context)
        
        return arView
    }
    
    func updateUIView(_ uiView: CustomARView, context: Context) {
        if captureController.appState == .virtualTour {
            if let cameraAnchor = uiView.cameraAnchor, let container = uiView.containerEntity {
                container.move(to: Transform.identity, relativeTo: nil, duration: 1.0, timingFunction: .easeInOut)
                
                // Enable waypoints
                uiView.waypointEntities.forEach { $0.isEnabled = true }
                
                if let firstNode = captureController.capturedNodes.first,
                   let firstWaypoint = uiView.waypointEntities.first {
                    
                    let waypointWorldPos = firstWaypoint.position(relativeTo: nil)
                    // The waypoint local Y is 0.02, we want to maintain the node's original camera Y
                    let worldY = waypointWorldPos.y + firstNode.transform.translation.y - 0.02
                    
                    var targetTransform = Transform()
                    targetTransform.translation = SIMD3<Float>(waypointWorldPos.x, worldY, waypointWorldPos.z)
                    
                    cameraAnchor.move(to: targetTransform, relativeTo: nil, duration: 1.0, timingFunction: .easeInOut)
                    
                    context.coordinator.showPhotoSphere(in: uiView, with: firstNode.image, at: targetTransform.translation)
                } else {
                    uiView.photoSphereEntity?.isEnabled = false
                }
                
                uiView.gestureRecognizers?.filter { $0 is EntityRotationGestureRecognizer || $0 is EntityScaleGestureRecognizer }.forEach { $0.isEnabled = false }
                
                uiView.lookPanGesture?.isEnabled = true
                uiView.teleportTapGesture?.isEnabled = true
            }
        } else {
            if let cameraAnchor = uiView.cameraAnchor {
                uiView.photoSphereEntity?.isEnabled = false
                
                // Disable waypoints
                uiView.waypointEntities.forEach { $0.isEnabled = false }
                
                var targetTransform = Transform()
                targetTransform.translation = CameraPreset.dollhousePosition
                cameraAnchor.move(to: targetTransform, relativeTo: nil, duration: 1.0, timingFunction: .easeInOut)
                cameraAnchor.look(at: CameraPreset.dollhouseTarget, from: CameraPreset.dollhousePosition, relativeTo: nil)
                
                uiView.gestureRecognizers?.filter { $0 is EntityRotationGestureRecognizer || $0 is EntityScaleGestureRecognizer }.forEach { $0.isEnabled = true }
                
                uiView.lookPanGesture?.isEnabled = false
                uiView.teleportTapGesture?.isEnabled = false
            }
        }
    }
    
    func makeCoordinator() -> Coordinator {
        Coordinator()
    }
    
    class Coordinator: NSObject {
        @objc func handleLookPan(_ gesture: UIPanGestureRecognizer) {
            guard let arView = gesture.view as? CustomARView, let cameraAnchor = arView.cameraAnchor else { return }
            if gesture.state == .changed {
                let translation = gesture.translation(in: arView)
                let dx = Float(translation.x) * 0.005
                arView.lookYaw -= dx
                gesture.setTranslation(.zero, in: arView)
                cameraAnchor.transform.rotation = simd_quatf(angle: arView.lookYaw, axis: [0, 1, 0])
            }
        }
        
        @objc func handleTeleportTap(_ gesture: UITapGestureRecognizer) {
            guard let arView = gesture.view as? CustomARView, let cameraAnchor = arView.cameraAnchor else { return }
            let location = gesture.location(in: arView)
            
            if let hit = arView.hitTest(location).first {
                if hit.entity.name.hasPrefix("waypoint_") {
                    let indexStr = hit.entity.name.replacingOccurrences(of: "waypoint_", with: "")
                    if let index = Int(indexStr), let controller = arView.captureController, index < controller.capturedNodes.count {
                        let node = controller.capturedNodes[index]
                        
                        let waypointWorldPos = hit.entity.position(relativeTo: nil)
                        let worldY = waypointWorldPos.y + node.transform.translation.y - 0.02
                        
                        var targetTransform = cameraAnchor.transform
                        targetTransform.translation = SIMD3<Float>(waypointWorldPos.x, worldY, waypointWorldPos.z)
                        
                        cameraAnchor.move(to: targetTransform, relativeTo: nil, duration: 0.5, timingFunction: .easeInOut)
                        
                        showPhotoSphere(in: arView, with: node.image, at: targetTransform.translation)
                    }
                }
            }
        }
        
        func showPhotoSphere(in arView: CustomARView, with image: UIImage, at position: SIMD3<Float>) {
            if arView.photoSphereEntity == nil {
                let mesh = MeshResource.generateSphere(radius: 4.0)
                let material = UnlitMaterial()
                arView.photoSphereEntity = ModelEntity(mesh: mesh, materials: [material])
                arView.photoSphereEntity?.scale = SIMD3<Float>(-1, 1, 1)
                
                if let container = arView.containerEntity {
                    container.addChild(arView.photoSphereEntity!)
                }
            }
            
            if let cgImage = image.cgImage {
                do {
                    let texture = try TextureResource.generate(from: cgImage, options: .init(semantic: .color))
                    var material = UnlitMaterial()
                    material.color = .init(tint: .white, texture: .init(texture))
                    arView.photoSphereEntity?.model?.materials = [material]
                } catch {
                    print("Error creating texture: \(error)")
                }
            }
            
            arView.photoSphereEntity?.position = position
            arView.photoSphereEntity?.isEnabled = true
        }
    }
    
    private func setupDollhouseGestures(for arView: CustomARView) {
        if let containerEntity = arView.containerEntity {
            arView.installGestures([.rotation, .scale], for: containerEntity)
        }
    }
    
    private func setupVirtualTourGestures(for arView: CustomARView, context: Context) {
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleLookPan(_:)))
        pan.isEnabled = false
        arView.addGestureRecognizer(pan)
        arView.lookPanGesture = pan
        
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTeleportTap(_:)))
        tap.isEnabled = false
        arView.addGestureRecognizer(tap)
        arView.teleportTapGesture = tap
    }
    
    private func createEntity(from surface: CapturedRoom.Surface, color: UIColor) -> ModelEntity {
        let mesh = MeshResource.generateBox(size: surface.dimensions)
        let material = SimpleMaterial(color: color, isMetallic: false)
        let entity = ModelEntity(mesh: mesh, materials: [material])
        entity.setTransformMatrix(surface.transform, relativeTo: nil)
        entity.generateCollisionShapes(recursive: false)
        return entity
    }
    
    private func createEntity(from object: CapturedRoom.Object, color: UIColor) -> ModelEntity {
        let mesh = MeshResource.generateBox(size: object.dimensions)
        let material = SimpleMaterial(color: color, isMetallic: false)
        let entity = ModelEntity(mesh: mesh, materials: [material])
        entity.setTransformMatrix(object.transform, relativeTo: nil)
        entity.generateCollisionShapes(recursive: false)
        return entity
    }
}

extension simd_float4x4 {
    var translation: SIMD3<Float> {
        SIMD3<Float>(columns.3.x, columns.3.y, columns.3.z)
    }
}