import SwiftUI
import RealityKit
import RoomPlan
import ARKit

class CustomARView: ARView {
    var cameraAnchor: AnchorEntity?
    var containerEntity: ModelEntity?
    weak var captureController: RoomCaptureController?

    // Orbit camera state (Polycam-style controls).
    var orbitTarget: SIMD3<Float> = .zero
    var orbitYaw: Float = 0
    var orbitPitch: Float = .pi / 6
    var orbitDistance: Float = 5
    var orbitMinDistance: Float = 0.3
    var orbitMaxDistance: Float = 50
}

private enum TextureDropReason: String, CaseIterable {
    case side
    case facing
    case lowCoverage
    case occluded
    case behindCamera
}

private struct TextureDiagnostics {
    var candidates = 0
    var accepted = 0
    var drops: [TextureDropReason: Int] = [:]

    mutating func drop(_ reason: TextureDropReason) {
        drops[reason, default: 0] += 1
    }

    mutating func merge(_ other: TextureDiagnostics) {
        candidates += other.candidates
        accepted += other.accepted
        for (reason, count) in other.drops {
            drops[reason, default: 0] += count
        }
    }

    var compact: String {
        let dropText = TextureDropReason.allCases
            .compactMap { reason -> String? in
                guard let count = drops[reason], count > 0 else { return nil }
                return "\(reason.rawValue):\(count)"
            }
            .joined(separator: " ")
        return dropText.isEmpty ? "drops:none" : dropText
    }
}

private struct BestNodeResult {
    let nodeIndex: Int
    let node: CapturedNode
    let score: Float
    let diagnostics: TextureDiagnostics
}

private struct PhotoQuadResult {
    let entity: ModelEntity
    let score: Float
    let diagnostics: TextureDiagnostics
}

private struct SurfaceTextureResult {
    let entities: [ModelEntity]
    let averageScore: Float
    let diagnostics: TextureDiagnostics
}

private struct SurfaceFrameHint {
    let nodeIndex: Int
    let score: Float
    let supportCount: Int
}

struct DollhouseARViewContainer: UIViewRepresentable {
    var capturedRoom: CapturedRoom?
    var captureController: RoomCaptureController

    func makeUIView(context: Context) -> CustomARView {
        let arView = CustomARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        arView.environment.background = .color(UIColor(white: 0.08, alpha: 1.0))
        arView.captureController = captureController

        let rootEntity = AnchorEntity(world: .zero)

        // Pass 1: build all solid geometry (walls, floors, doors, windows,
        // openings, objects) and attach them to the scene. We need these in
        // the scene graph *before* pass 2 so the photo-projection step can
        // ray-cast against them for occlusion culling.
        if let room = capturedRoom {
            for floor in room.floors {
                rootEntity.addChild(createFloorEntity(from: floor))
            }
            for wall in room.walls {
                rootEntity.addChild(createSurfaceEntity(from: wall))
            }
            for door in room.doors {
                rootEntity.addChild(createSurfaceEntity(from: door))
            }
            for window in room.windows {
                rootEntity.addChild(createSurfaceEntity(from: window))
            }
            for opening in room.openings {
                rootEntity.addChild(createSurfaceEntity(from: opening))
            }
            for object in room.objects {
                rootEntity.addChild(createObjectEntity(from: object))
            }
        }

        let bounds = rootEntity.visualBounds(relativeTo: nil)
        let containerEntity = ModelEntity()
        containerEntity.addChild(rootEntity)
        containerEntity.generateCollisionShapes(recursive: true)

        let anchor = AnchorEntity(world: .zero)
        anchor.addChild(containerEntity)
        arView.scene.addAnchor(anchor)
        arView.containerEntity = containerEntity

        // Pass 2: paint photos on every face (walls, floors, object sides/top)
        // using projective selection against the captured frames. Must happen
        // after the solid geometry is in the scene so ray-cast can see it.
        if let room = capturedRoom {
            let nodes = captureController.capturedNodes
            let scene = arView.scene
            var textureCache: [Int: TextureResource] = [:]
            var diagnosticLines: [String] = []
            var totalFaces = 0
            var texturedFaces = 0
            var totalTiles = 0

            for (index, wall) in room.walls.enumerated() {
                totalFaces += 1
                if let result = bestPhotoSurface(
                    label: "wall[\(index)]",
                    parentTransform: wall.transform,
                    localOutwards: [SIMD3<Float>(0, 0, 1), SIMD3<Float>(0, 0, -1)],
                    localSize: SIMD2<Float>(wall.dimensions.x, wall.dimensions.y),
                    halfThickness: max(wall.dimensions.z * 0.5, 0.01),
                    nodes: nodes,
                    occlusionScene: scene,
                    textureCache: &textureCache
                ), !result.entities.isEmpty {
                    texturedFaces += 1
                    totalTiles += result.entities.count
                    result.entities.forEach { rootEntity.addChild($0) }
                    diagnosticLines.append("wall[\(index)] tiles:\(result.entities.count) score:\(String(format: "%.2f", result.averageScore)) \(result.diagnostics.compact)")
                } else {
                    diagnosticLines.append("wall[\(index)] no texture")
                }
            }
            for (index, floor) in room.floors.enumerated() {
                totalFaces += 1
                if let result = bestPhotoSurface(
                    label: "floor[\(index)]",
                    parentTransform: floor.transform,
                    localOutwards: [SIMD3<Float>(0, 0, 1), SIMD3<Float>(0, 0, -1)],
                    localSize: SIMD2<Float>(floor.dimensions.x, floor.dimensions.y),
                    halfThickness: 0.01,
                    nodes: nodes,
                    occlusionScene: scene,
                    textureCache: &textureCache
                ), !result.entities.isEmpty {
                    texturedFaces += 1
                    totalTiles += result.entities.count
                    result.entities.forEach { rootEntity.addChild($0) }
                    diagnosticLines.append("floor[\(index)] tiles:\(result.entities.count) score:\(String(format: "%.2f", result.averageScore)) \(result.diagnostics.compact)")
                } else {
                    diagnosticLines.append("floor[\(index)] no texture")
                }
            }
            for (objectIndex, object) in room.objects.enumerated() {
                for (faceIndex, face) in objectFaces(for: object.dimensions).enumerated() {
                    totalFaces += 1
                    if let result = bestPhotoSurface(
                        label: "object[\(objectIndex)].face[\(faceIndex)]",
                        parentTransform: object.transform,
                        localOutwards: [face.outward],
                        localSize: face.size,
                        halfThickness: face.halfThickness,
                        nodes: nodes,
                        occlusionScene: scene,
                        textureCache: &textureCache
                    ), !result.entities.isEmpty {
                        texturedFaces += 1
                        totalTiles += result.entities.count
                        result.entities.forEach { rootEntity.addChild($0) }
                    } else if objectIndex < 6 {
                        diagnosticLines.append("object[\(objectIndex)].face[\(faceIndex)] no texture")
                    }
                }
            }

            let summary = """
            Texture diagnostics
            nodes:\(nodes.count) faces:\(texturedFaces)/\(totalFaces) tiles:\(totalTiles) cachedTextures:\(textureCache.count)
            \(diagnosticLines.prefix(6).joined(separator: "\n"))
            """
            captureController.updateTextureDiagnostics(summary)
        }

        let camera = PerspectiveCamera()
        let cameraAnchor = AnchorEntity(world: .zero)
        cameraAnchor.addChild(camera)
        arView.scene.addAnchor(cameraAnchor)
        arView.cameraAnchor = cameraAnchor

        // Initial orbit state frames the whole room.
        arView.orbitTarget = bounds.center
        let ext = bounds.extents
        let diag = sqrt(ext.x * ext.x + ext.z * ext.z)
        let fovY: Float = .pi / 3
        arView.orbitDistance = max(diag / (2 * tan(fovY * 0.5)) * 0.9, 1.5)
        arView.orbitMinDistance = max(diag * 0.1, 0.3)
        arView.orbitMaxDistance = max(diag * 6, 20)
        arView.orbitYaw = 0
        arView.orbitPitch = .pi / 6
        Self.applyOrbit(on: arView)

        setupOrbitGestures(for: arView, coordinator: context.coordinator)

        return arView
    }

    func updateUIView(_ uiView: CustomARView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    class Coordinator: NSObject, UIGestureRecognizerDelegate {
        @objc func handleOrbitPan(_ gesture: UIPanGestureRecognizer) {
            guard let arView = gesture.view as? CustomARView else { return }
            let translation = gesture.translation(in: arView)
            gesture.setTranslation(.zero, in: arView)

            let dx = Float(translation.x)
            let dy = Float(translation.y)
            arView.orbitYaw -= dx * 0.01
            arView.orbitPitch = max(-1.4, min(1.4, arView.orbitPitch - dy * 0.01))
            DollhouseARViewContainer.applyOrbit(on: arView)
        }

        @objc func handlePanTarget(_ gesture: UIPanGestureRecognizer) {
            guard let arView = gesture.view as? CustomARView else { return }
            let translation = gesture.translation(in: arView)
            gesture.setTranslation(.zero, in: arView)

            let dx = Float(translation.x)
            let dy = Float(translation.y)
            let yaw = arView.orbitYaw
            let pitch = arView.orbitPitch

            // Camera-right and camera-up in world space given current yaw/pitch.
            let right = SIMD3<Float>(cos(yaw), 0, -sin(yaw))
            let up = SIMD3<Float>(
                -sin(pitch) * sin(yaw),
                cos(pitch),
                -sin(pitch) * cos(yaw)
            )
            let k = arView.orbitDistance * 0.0015
            arView.orbitTarget -= right * dx * k
            arView.orbitTarget += up * dy * k
            DollhouseARViewContainer.applyOrbit(on: arView)
        }

        @objc func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            guard let arView = gesture.view as? CustomARView else { return }
            let scale = Float(gesture.scale)
            gesture.scale = 1
            guard scale > 0 else { return }

            let newDistance = arView.orbitDistance / scale
            arView.orbitDistance = max(arView.orbitMinDistance, min(arView.orbitMaxDistance, newDistance))
            DollhouseARViewContainer.applyOrbit(on: arView)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            // Allow pinch + two-finger pan together.
            return true
        }
    }

    private func setupOrbitGestures(for arView: CustomARView, coordinator: Coordinator) {
        let orbitPan = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleOrbitPan(_:)))
        orbitPan.minimumNumberOfTouches = 1
        orbitPan.maximumNumberOfTouches = 1
        orbitPan.delegate = coordinator
        arView.addGestureRecognizer(orbitPan)

        let panTarget = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.handlePanTarget(_:)))
        panTarget.minimumNumberOfTouches = 2
        panTarget.maximumNumberOfTouches = 2
        panTarget.delegate = coordinator
        arView.addGestureRecognizer(panTarget)

        let pinch = UIPinchGestureRecognizer(target: coordinator, action: #selector(Coordinator.handlePinch(_:)))
        pinch.delegate = coordinator
        arView.addGestureRecognizer(pinch)
    }

    /// Places the camera on a sphere around `orbitTarget` using yaw/pitch/distance.
    fileprivate static func applyOrbit(on arView: CustomARView) {
        guard let cameraAnchor = arView.cameraAnchor else { return }
        let target = arView.orbitTarget
        let yaw = arView.orbitYaw
        let pitch = arView.orbitPitch
        let distance = arView.orbitDistance

        let offset = SIMD3<Float>(
            cos(pitch) * sin(yaw),
            sin(pitch),
            cos(pitch) * cos(yaw)
        ) * distance
        let eye = target + offset
        cameraAnchor.look(at: target, from: eye, relativeTo: nil)
    }

    private func createSurfaceEntity(from surface: CapturedRoom.Surface) -> ModelEntity {
        let (color, thickness) = Palette.surfaceAppearance(for: surface.category)
        var size = surface.dimensions
        if thickness > 0 { size.z = min(size.z, thickness) }
        let mesh = MeshResource.generateBox(size: size)
        let material = SimpleMaterial(color: color, isMetallic: false)
        let entity = ModelEntity(mesh: mesh, materials: [material])
        entity.setTransformMatrix(surface.transform, relativeTo: nil)
        entity.generateCollisionShapes(recursive: false)
        return entity
    }

    /// Scores both possible sides of a surface (where relevant) and returns
    /// only the best side's tiled photo quads. This avoids the previous
    /// +Z/-Z double-add behaviour that could put a texture on an exterior
    /// face while another texture was also z-fighting on the interior face.
    private func bestPhotoSurface(
        label: String,
        parentTransform: simd_float4x4,
        localOutwards: [SIMD3<Float>],
        localSize: SIMD2<Float>,
        halfThickness: Float,
        nodes: [CapturedNode],
        occlusionScene: RealityKit.Scene?,
        textureCache: inout [Int: TextureResource]
    ) -> SurfaceTextureResult? {
        var best: SurfaceTextureResult?
        var bestAdjustedScore: Float = -Float.greatestFiniteMagnitude
        var mergedDiagnostics = TextureDiagnostics()

        for outward in localOutwards {
            let frameHint = surfaceFrameHint(
                parentTransform: parentTransform,
                localOutward: outward,
                localSize: localSize,
                halfThickness: halfThickness,
                nodes: nodes
            )
            if localOutwards.count > 1 && frameHint == nil {
                continue
            }

            let result = photoSurfaceTiles(
                label: label,
                parentTransform: parentTransform,
                localOutward: outward,
                localSize: localSize,
                halfThickness: halfThickness,
                nodes: nodes,
                occlusionScene: occlusionScene,
                textureCache: &textureCache,
                preferredNodeIndex: frameHint?.nodeIndex
            )
            mergedDiagnostics.merge(result.diagnostics)
            guard !result.entities.isEmpty else { continue }
            let sideAdjustedScore = result.averageScore + (frameHint?.score ?? 0) * 0.25
            if best == nil || sideAdjustedScore > bestAdjustedScore {
                best = result
                bestAdjustedScore = sideAdjustedScore
            }
        }

        guard let selected = best else { return nil }
        var diagnostics = selected.diagnostics
        diagnostics.merge(mergedDiagnostics)
        return SurfaceTextureResult(
            entities: selected.entities,
            averageScore: selected.averageScore,
            diagnostics: diagnostics
        )
    }

    /// Chooses a surface-level preferred frame for one side of a wall/floor/
    /// object face. Individual tiles may still fall back, but this keeps
    /// neighbouring tiles biased toward the same camera so walls don't become
    /// a patchwork of unrelated viewpoints.
    private func surfaceFrameHint(
        parentTransform: simd_float4x4,
        localOutward: SIMD3<Float>,
        localSize: SIMD2<Float>,
        halfThickness: Float,
        nodes: [CapturedNode]
    ) -> SurfaceFrameHint? {
        guard !nodes.isEmpty else { return nil }

        let planeTransform = facePlaneTransform(
            parentTransform: parentTransform,
            localOutward: localOutward,
            tileCenter: .zero,
            halfThickness: halfThickness
        )
        let center = (planeTransform * SIMD4<Float>(0, 0, 0, 1)).xyz
        let normal = simd_normalize((parentTransform * SIMD4<Float>(localOutward, 0)).xyz)
        let samples = coverageSamplesWorld(
            transform: planeTransform,
            width: localSize.x,
            height: localSize.y
        )

        var best: SurfaceFrameHint?
        var supportCount = 0

        for (index, node) in nodes.enumerated() {
            let camPos = node.transform.translation
            let toCam = camPos - center
            let distance = simd_length(toCam)
            guard distance > 0.2 else { continue }

            let toCamDir = toCam / distance
            let side = simd_dot(toCamDir, normal)
            guard side > 0.12 else { continue }

            let camForward = -simd_normalize(SIMD3<Float>(
                node.transform.columns.2.x,
                node.transform.columns.2.y,
                node.transform.columns.2.z
            ))
            let facing = simd_dot(camForward, -normal)
            guard facing > 0.38 else { continue }

            var visible = 0
            var centerScoreSum: Float = 0
            for sample in samples {
                guard let uv = projectUV(worldPoint: sample, node: node),
                      uv.x > 0.08, uv.x < 0.92,
                      uv.y > 0.08, uv.y < 0.92 else { continue }
                visible += 1
                centerScoreSum += max(0, 1 - max(abs(uv.x - 0.5), abs(uv.y - 0.5)) * 2)
            }

            let coverage = Float(visible) / Float(max(1, samples.count))
            guard coverage >= 0.35 else { continue }
            supportCount += 1

            let distanceScore = 1.0 / (1.0 + abs(distance - 1.5))
            let centered = visible == 0 ? 0 : centerScoreSum / Float(visible)
            let score = facing * 0.35
                      + side * 0.20
                      + coverage * 0.20
                      + centered * 0.15
                      + distanceScore * 0.05
                      + node.sharpness * 0.05

            if best == nil || score > best!.score {
                best = SurfaceFrameHint(nodeIndex: index, score: score, supportCount: supportCount)
            }
        }

        guard let result = best else { return nil }
        return SurfaceFrameHint(nodeIndex: result.nodeIndex, score: result.score, supportCount: supportCount)
    }

    /// Splits a face into small tiles. Each tile gets its own `bestNode`
    /// selection, so a long wall can use multiple captured photos instead of
    /// forcing one keyframe to cover the whole surface.
    private func photoSurfaceTiles(
        label: String,
        parentTransform: simd_float4x4,
        localOutward: SIMD3<Float>,
        localSize: SIMD2<Float>,
        halfThickness: Float,
        nodes: [CapturedNode],
        occlusionScene: RealityKit.Scene?,
        textureCache: inout [Int: TextureResource],
        preferredNodeIndex: Int?
    ) -> SurfaceTextureResult {
        let width = localSize.x
        let height = localSize.y
        guard width > 0.05, height > 0.05 else {
            return SurfaceTextureResult(entities: [], averageScore: 0, diagnostics: TextureDiagnostics())
        }

        let tileSize: Float = 0.50
        let columns = max(1, min(14, Int(ceil(width / tileSize))))
        let rows = max(1, min(14, Int(ceil(height / tileSize))))
        let tileW = width / Float(columns)
        let tileH = height / Float(rows)

        var entities: [ModelEntity] = []
        var scoreSum: Float = 0
        var diagnostics = TextureDiagnostics()

        for row in 0..<rows {
            for column in 0..<columns {
                let x = -width * 0.5 + tileW * (Float(column) + 0.5)
                let y = -height * 0.5 + tileH * (Float(row) + 0.5)
                let tileCenter = SIMD2<Float>(x, y)
                if let tile = photoQuadTile(
                    parentTransform: parentTransform,
                    localOutward: localOutward,
                    tileCenter: tileCenter,
                    tileSize: SIMD2<Float>(tileW, tileH),
                    halfThickness: halfThickness,
                    nodes: nodes,
                    occlusionScene: occlusionScene,
                    textureCache: &textureCache,
                    preferredNodeIndex: preferredNodeIndex
                ) {
                    entities.append(tile.entity)
                    scoreSum += tile.score
                    diagnostics.merge(tile.diagnostics)
                } else {
                    diagnostics.drop(.lowCoverage)
                }
            }
        }

        if !entities.isEmpty {
            print("\(label) outward:\(localOutward) tiles:\(entities.count)/\(columns * rows)")
        }

        let averageScore = entities.isEmpty ? 0 : scoreSum / Float(entities.count)
        return SurfaceTextureResult(entities: entities, averageScore: averageScore, diagnostics: diagnostics)
    }

    private func facePlaneTransform(
        parentTransform: simd_float4x4,
        localOutward: SIMD3<Float>,
        tileCenter: SIMD2<Float>,
        halfThickness: Float
    ) -> simd_float4x4 {
        let rotation = simd_quatf(from: SIMD3<Float>(0, 0, 1), to: localOutward)
        let rotMatrix = simd_float4x4(rotation)
        var offsetMatrix = rotMatrix * simd_float4x4(translation: SIMD3<Float>(tileCenter.x, tileCenter.y, 0))
        let offsetVec = localOutward * (halfThickness + 0.006)
        offsetMatrix.columns.3 += SIMD4<Float>(offsetVec, 0)
        return parentTransform * offsetMatrix
    }

    /// Builds one textured tile for a face. The tile is small enough that
    /// corner UV interpolation is a close approximation of the true projective
    /// mapping; large surfaces are handled by `photoSurfaceTiles`.
    private func photoQuadTile(
        parentTransform: simd_float4x4,
        localOutward: SIMD3<Float>,
        tileCenter: SIMD2<Float>,
        tileSize: SIMD2<Float>,
        halfThickness: Float,
        nodes: [CapturedNode],
        occlusionScene: RealityKit.Scene?,
        textureCache: inout [Int: TextureResource],
        preferredNodeIndex: Int?
    ) -> PhotoQuadResult? {
        let width = tileSize.x
        let height = tileSize.y
        guard width > 0.05, height > 0.05 else { return nil }

        let planeWorldTransform = facePlaneTransform(
            parentTransform: parentTransform,
            localOutward: localOutward,
            tileCenter: tileCenter,
            halfThickness: halfThickness
        )
        let center4 = planeWorldTransform * SIMD4<Float>(0, 0, 0, 1)
        let worldCenter = center4.xyz
        let worldNormal = simd_normalize(
            (parentTransform * SIMD4<Float>(localOutward, 0)).xyz
        )

        // 4 corners of the quad in its local (pre-transform) space, lying in
        // the XY plane since the rotation will later align +Z to outward.
        let hw = width * 0.5
        let hh = height * 0.5
        let cornersLocal: [SIMD3<Float>] = [
            SIMD3<Float>(-hw, -hh, 0),
            SIMD3<Float>( hw, -hh, 0),
            SIMD3<Float>(-hw,  hh, 0),
            SIMD3<Float>( hw,  hh, 0)
        ]
        let cornersWorld: [SIMD3<Float>] = cornersLocal.map { local in
            let w4 = planeWorldTransform * SIMD4<Float>(local, 1)
            return SIMD3<Float>(w4.x, w4.y, w4.z)
        }

        let samplesWorld = coverageSamplesWorld(transform: planeWorldTransform, width: width, height: height)
        guard let best = bestNode(
            faceCenter: worldCenter,
            faceNormal: worldNormal,
            samplesWorld: samplesWorld,
            nodes: nodes,
            occlusionScene: occlusionScene,
            preferredNodeIndex: preferredNodeIndex
        ) else { return nil }

        guard let texture = textureResource(for: best, cache: &textureCache) else { return nil }

        // Project each world-space corner through the capturing camera's
        // pinhole to obtain a UV in `[0,1]`. Corners still need to stay
        // inside the image because RealityKit does not clip texture sampling
        // for us; tiling makes this practical without rejecting whole walls.
        var uvs: [SIMD2<Float>] = []
        uvs.reserveCapacity(4)
        for worldPoint in cornersWorld {
            guard let uv = projectUV(worldPoint: worldPoint, node: best.node),
                  uv.x > 0, uv.x < 1,
                  uv.y > 0, uv.y < 1 else {
                return nil
            }
            uvs.append(uv)
        }

        // Custom mesh: 4 vertices + 2 triangles, with UVs taken from the
        // projection. This is the "projective texturing" payoff - the GPU
        // interpolates the camera's perspective across the quad so the
        // photo lands on the real face without stretching.
        var descriptor = MeshDescriptor(name: "photoQuad")
        descriptor.positions = MeshBuffers.Positions(cornersLocal)
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(uvs)
        descriptor.primitives = .triangles([0, 1, 2, 1, 3, 2])

        guard let mesh = try? MeshResource.generate(from: [descriptor]) else { return nil }

        var unlit = UnlitMaterial()
        unlit.color = .init(tint: .white, texture: .init(texture))

        let plane = ModelEntity(mesh: mesh, materials: [unlit])
        plane.setTransformMatrix(planeWorldTransform, relativeTo: nil)
        return PhotoQuadResult(entity: plane, score: best.score, diagnostics: best.diagnostics)
    }

    private func textureResource(
        for best: BestNodeResult,
        cache: inout [Int: TextureResource]
    ) -> TextureResource? {
        if let cached = cache[best.nodeIndex] { return cached }
        guard let cg = best.node.image.cgImage,
              let texture = try? TextureResource.generate(from: cg, options: .init(semantic: .color))
        else { return nil }
        cache[best.nodeIndex] = texture
        return texture
    }

    private func coverageSamplesWorld(
        transform: simd_float4x4,
        width: Float,
        height: Float
    ) -> [SIMD3<Float>] {
        let xs: [Float] = [-0.35, 0, 0.35].map { $0 * width }
        let ys: [Float] = [-0.35, 0, 0.35].map { $0 * height }
        return ys.flatMap { y in
            xs.map { x in
                (transform * SIMD4<Float>(x, y, 0, 1)).xyz
            }
        }
    }

    /// Scores each candidate frame by how head-on the camera is to the
    /// tile, how much of the tile has in-frame coverage, how much of that
    /// coverage is unoccluded, how close the camera is to the sweet spot,
    /// and how sharp the frame is. Unlike the previous all-corners rule,
    /// this allows partial coverage on small tiles so large walls can still
    /// be textured tile-by-tile.
    private func bestNode(
        faceCenter: SIMD3<Float>,
        faceNormal: SIMD3<Float>,
        samplesWorld: [SIMD3<Float>],
        nodes: [CapturedNode],
        occlusionScene: RealityKit.Scene?,
        preferredNodeIndex: Int?
    ) -> BestNodeResult? {
        guard !nodes.isEmpty else { return nil }

        var best: BestNodeResult?
        var diagnostics = TextureDiagnostics()

        for (nodeIndex, node) in nodes.enumerated() {
            diagnostics.candidates += 1
            let camPos = node.transform.translation
            let toCam = camPos - faceCenter
            let distance = simd_length(toCam)
            guard distance > 0.2 else { continue }

            // Camera must sit on the outward side of the face.
            let toCamDir = toCam / distance
            let side = simd_dot(toCamDir, faceNormal)
            guard side > 0.12 else {
                diagnostics.drop(.side)
                continue
            }

            // Camera must face back towards the surface (head-on-ish).
            let camForward = -simd_normalize(SIMD3<Float>(
                node.transform.columns.2.x,
                node.transform.columns.2.y,
                node.transform.columns.2.z
            ))
            let facing = simd_dot(camForward, -faceNormal)
            // Require the camera to be meaningfully head-on. The previous
            // loose threshold increased coverage but admitted too many
            // grazing/wrong-wall frames.
            guard facing > 0.38 else {
                diagnostics.drop(.facing)
                continue
            }

            // Project the face centre into the camera's image plane and
            // use it as a tie-breaker. Do not hard-fail here: tile coverage
            // below is the primary signal.
            let centerScore = projectedVisibility(worldPoint: faceCenter, node: node) ?? 0

            var visibleSamples: [SIMD3<Float>] = []
            var coverageScoreSum: Float = 0
            for sample in samplesWorld {
                guard let uv = projectUV(worldPoint: sample, node: node) else {
                    diagnostics.drop(.behindCamera)
                    continue
                }
                guard uv.x > 0.04, uv.x < 0.96, uv.y > 0.04, uv.y < 0.96 else { continue }
                let centered = 1 - max(abs(uv.x - 0.5), abs(uv.y - 0.5)) * 2
                coverageScoreSum += max(0, centered)
                visibleSamples.append(sample)
            }
            let coverage = Float(visibleSamples.count) / Float(max(1, samplesWorld.count))
            guard coverage >= 0.60 else {
                diagnostics.drop(.lowCoverage)
                continue
            }
            let coverageScore = coverageScoreSum / Float(max(1, visibleSamples.count))

            // Occlusion: test visible grid samples. A few blocked samples are
            // allowed because RoomPlan's box collisions are coarse; hard
            // failing all corner rays caused good frames to disappear.
            var unoccludedCount = visibleSamples.count
            if let scene = occlusionScene {
                unoccludedCount = 0
                for p in visibleSamples {
                    let toCamP = camPos - p
                    let distP = simd_length(toCamP)
                    guard distP > 0.25 else { continue }
                    let dirP = toCamP / distP
                    let startDist: Float = 0.08
                    let rayOrigin = p + dirP * startDist
                    let rayLen = distP - startDist - 0.05
                    if rayLen <= 0 { continue }
                    let hits = scene.raycast(
                        origin: rayOrigin,
                        direction: dirP,
                        length: rayLen,
                        query: .nearest,
                        mask: .default
                    )
                    if hits.isEmpty { unoccludedCount += 1 }
                }
                let unoccludedCoverage = Float(unoccludedCount) / Float(max(1, visibleSamples.count))
                guard unoccludedCoverage >= 0.75 else {
                    diagnostics.drop(.occluded)
                    continue
                }
            }

            // Sweet spot ~1.5m.
            let distanceScore = 1.0 / (1.0 + abs(distance - 1.5))
            let sharpness = node.sharpness
            let occlusionScore = Float(unoccludedCount) / Float(max(1, visibleSamples.count))
            let consistencyScore: Float
            if let preferredNodeIndex {
                consistencyScore = nodeIndex == preferredNodeIndex ? 0.18 : -0.12
            } else {
                consistencyScore = 0
            }
            let score = facing * 0.25
                      + coverage * 0.20
                      + coverageScore * 0.20
                      + occlusionScore * 0.12
                      + centerScore * 0.03
                      + distanceScore * 0.10
                      + sharpness * 0.10
                      + consistencyScore

            diagnostics.accepted += 1
            let result = BestNodeResult(
                nodeIndex: nodeIndex,
                node: node,
                score: score,
                diagnostics: diagnostics
            )

            if best == nil || score > best!.score {
                best = result
            }
        }
        return best
    }

    /// Projects `worldPoint` into `node`'s camera image using its
    /// intrinsics/extrinsics. Returns a 0..1 score measuring how close the
    /// projection is to the image centre, or nil if the point is behind
    /// the camera or too close to the image edge (< 10 % margin).
    private func projectedVisibility(worldPoint: SIMD3<Float>, node: CapturedNode) -> Float? {
        guard let uv = projectUV(worldPoint: worldPoint, node: node) else { return nil }
        let nx = uv.x
        let ny = uv.y
        guard nx > 0.1, nx < 0.9, ny > 0.1, ny < 0.9 else { return nil }
        let centered = 1 - max(abs(nx - 0.5), abs(ny - 0.5)) * 2
        return max(0, centered)
    }

    /// Native pixel dimensions of the raw landscape CGImage stored on `node`.
    /// This is the pixel grid to which `node.intrinsics` refers, so it must
    /// be used for UV normalisation. Falls back to `imageResolution`.
    private func nativePixelSize(_ node: CapturedNode) -> SIMD2<Float> {
        if let cg = node.image.cgImage, cg.width > 0, cg.height > 0 {
            return SIMD2<Float>(Float(cg.width), Float(cg.height))
        }
        return SIMD2<Float>(Float(node.imageResolution.width), Float(node.imageResolution.height))
    }

    /// Pinhole-projects `worldPoint` into normalised `[0,1]` UV coordinates
    /// of `node`'s camera image. Returns nil if the point is behind the
    /// camera. UVs are expressed in the native (landscape) pixel space of
    /// `node.image.cgImage`, which matches `node.intrinsics`.
    ///
    /// RealityKit texture UV origin is top-left, V increasing downward -
    /// same as ARKit's pixel convention - so no V flip is needed when the
    /// raw CGImage is used as the texture source.
    private func projectUV(worldPoint: SIMD3<Float>, node: CapturedNode) -> SIMD2<Float>? {
        let inv = node.transform.inverse
        let p = inv * SIMD4<Float>(worldPoint, 1)

        // ARKit camera space: +X right, +Y up, -Z forward. For a visible
        // point p.z < 0, so positive depth = -p.z.
        //
        // Raster pixel frame is top-left origin with +u right, +v down.
        // Mapping camera-local to raster:
        //   u =  fx * ( p.x / -p.z) + cx   (right in camera = right in image)
        //   v = -fy * ( p.y / -p.z) + cy   (up in camera = UP in image, so
        //                                   flip because raster v is down)
        // Which is algebraically equivalent to `fy * (p.y / p.z) + cy`
        // since dividing by `p.z` (negative) already contributes one flip.
        // We write it explicitly with the positive depth to make the sign
        // intentional rather than a side-effect of p.z being negative.
        let depth = -p.z
        guard depth > 0.01 else { return nil }

        let fx = node.intrinsics.columns.0.x
        let fy = node.intrinsics.columns.1.y
        let cx = node.intrinsics.columns.2.x
        let cy = node.intrinsics.columns.2.y

        let u =  fx * (p.x / depth) + cx
        let v = -fy * (p.y / depth) + cy

        let size = nativePixelSize(node)
        guard size.x > 0, size.y > 0 else { return nil }

        return SIMD2<Float>(u / size.x, v / size.y)
    }

    private func createObjectEntity(from object: CapturedRoom.Object) -> ModelEntity {
        let color = Palette.color(for: object.category)
        let mesh = MeshResource.generateBox(size: object.dimensions)
        let material = SimpleMaterial(color: color, isMetallic: false)
        let entity = ModelEntity(mesh: mesh, materials: [material])
        entity.setTransformMatrix(object.transform, relativeTo: nil)
        entity.generateCollisionShapes(recursive: false)
        return entity
    }

    /// For an object box with local `dimensions`, returns its five visible
    /// faces (top + four sides; bottom face touches the floor so is hidden).
    /// Each tuple is (localOutward, localSize, halfThickness) expressed in
    /// the object's own axes; feed them into `photoQuad` to texture them.
    private func objectFaces(for dim: SIMD3<Float>) -> [(outward: SIMD3<Float>, size: SIMD2<Float>, halfThickness: Float)] {
        let hx = dim.x * 0.5
        let hy = dim.y * 0.5
        let hz = dim.z * 0.5
        return [
            (SIMD3<Float>( 0,  1,  0), SIMD2<Float>(dim.x, dim.z), hy), // +Y top
            (SIMD3<Float>( 1,  0,  0), SIMD2<Float>(dim.z, dim.y), hx), // +X right
            (SIMD3<Float>(-1,  0,  0), SIMD2<Float>(dim.z, dim.y), hx), // -X left
            (SIMD3<Float>( 0,  0,  1), SIMD2<Float>(dim.x, dim.y), hz), // +Z front
            (SIMD3<Float>( 0,  0, -1), SIMD2<Float>(dim.x, dim.y), hz)  // -Z back
        ]
    }

    /// Builds a thin slab matching the room's floor surface so the dollhouse
    /// base follows the real room shape instead of a bounding rectangle.
    /// RoomPlan floor surfaces use local XY as the horizontal extents and
    /// local Z as the outward normal (up), so we thin along Z.
    private func createFloorEntity(from floor: CapturedRoom.Surface) -> ModelEntity {
        let size = SIMD3<Float>(
            max(floor.dimensions.x, 0.02),
            max(floor.dimensions.y, 0.02),
            0.02
        )
        let mesh = MeshResource.generateBox(size: size)
        let material = SimpleMaterial(color: Palette.floor, isMetallic: false)
        let entity = ModelEntity(mesh: mesh, materials: [material])
        entity.setTransformMatrix(floor.transform, relativeTo: nil)
        return entity
    }
}

extension SIMD4 where Scalar == Float {
    var xyz: SIMD3<Float> { SIMD3<Float>(x, y, z) }
}

/// Category-to-color palette inspired by Polycam's pastel dollhouse look.
enum Palette {
    static let wall = UIColor(red: 0.96, green: 0.94, blue: 0.90, alpha: 1.0)   // #F5EFE6
    static let floor = UIColor(red: 0.85, green: 0.72, blue: 0.54, alpha: 1.0)  // #D8B78A
    static let door = UIColor(red: 0.42, green: 0.27, blue: 0.14, alpha: 1.0)   // #6B4423
    static let window = UIColor(red: 0.56, green: 0.72, blue: 0.85, alpha: 0.55) // #8FB7D9 α
    static let opening = UIColor(red: 0.96, green: 0.94, blue: 0.90, alpha: 0.25)

    static func surfaceAppearance(for category: CapturedRoom.Surface.Category) -> (UIColor, Float) {
        switch category {
        case .wall: return (wall, 0)
        case .floor: return (floor, 0)
        case .door: return (door, 0)
        case .window: return (window, 0)
        case .opening: return (opening, 0)
        @unknown default: return (wall, 0)
        }
    }

    /// Convenience overload that keeps switches exhaustive without worrying
    /// about the associated value on `.door`.
    static func surfaceColor(for category: CapturedRoom.Surface.Category) -> UIColor {
        surfaceAppearance(for: category).0
    }

    static func color(for category: CapturedRoom.Object.Category) -> UIColor {
        switch category {
        case .sofa:         return UIColor(red: 0.91, green: 0.72, blue: 0.72, alpha: 1)
        case .bed:          return UIColor(red: 0.92, green: 0.85, blue: 0.72, alpha: 1)
        case .table:        return UIColor(red: 0.76, green: 0.60, blue: 0.40, alpha: 1)
        case .chair:        return UIColor(red: 0.55, green: 0.44, blue: 0.28, alpha: 1)
        case .storage:      return UIColor(red: 0.83, green: 0.77, blue: 0.66, alpha: 1)
        case .refrigerator: return UIColor(red: 0.80, green: 0.84, blue: 0.86, alpha: 1)
        case .stove:        return UIColor(red: 0.43, green: 0.46, blue: 0.50, alpha: 1)
        case .oven:         return UIColor(red: 0.43, green: 0.46, blue: 0.50, alpha: 1)
        case .dishwasher:   return UIColor(red: 0.82, green: 0.84, blue: 0.85, alpha: 1)
        case .sink:         return UIColor(red: 0.88, green: 0.89, blue: 0.91, alpha: 1)
        case .washerDryer:  return UIColor(red: 0.85, green: 0.85, blue: 0.85, alpha: 1)
        case .television:   return UIColor(red: 0.17, green: 0.17, blue: 0.17, alpha: 1)
        case .fireplace:    return UIColor(red: 0.48, green: 0.34, blue: 0.28, alpha: 1)
        case .toilet:       return UIColor(red: 0.95, green: 0.96, blue: 0.97, alpha: 1)
        case .bathtub:      return UIColor(red: 0.95, green: 0.96, blue: 0.97, alpha: 1)
        case .stairs:       return UIColor(red: 0.72, green: 0.65, blue: 0.54, alpha: 1)
        @unknown default:   return .lightGray
        }
    }
}

extension simd_float4x4 {
    init(translation: SIMD3<Float>) {
        self = matrix_identity_float4x4
        columns.3 = SIMD4<Float>(translation, 1)
    }

    var translation: SIMD3<Float> {
        SIMD3<Float>(columns.3.x, columns.3.y, columns.3.z)
    }

    /// Upper-left 3x3 (pure rotation, assuming no scale/shear).
    var rotationOnly: simd_float3x3 {
        simd_float3x3(
            SIMD3<Float>(columns.0.x, columns.0.y, columns.0.z),
            SIMD3<Float>(columns.1.x, columns.1.y, columns.1.z),
            SIMD3<Float>(columns.2.x, columns.2.y, columns.2.z)
        )
    }
}

extension UIImage {
    /// Returns a copy of the image with `imageOrientation == .up` so that the
    /// underlying `cgImage` pixels match what the user sees.
    func normalisedOrientation() -> UIImage {
        if imageOrientation == .up { return self }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = scale
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
