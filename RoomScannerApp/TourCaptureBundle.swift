import CoreGraphics
import Foundation
import RoomPlan
import simd
import UIKit

struct TourCaptureBundle {
    let id: String
    let directoryURL: URL
    let manifestURL: URL
}

struct TourCaptureManifest: Codable {
    let schemaVersion: Int
    let id: String
    let createdAt: String
    let frameCount: Int
    let roomUSDZPath: String
    let roomMetadataPath: String
    let framesDirectory: String
    let frames: [TourCaptureFrameManifest]
}

struct TourCaptureFrameManifest: Codable {
    let index: Int
    let imagePath: String
    let timestamp: TimeInterval
    let width: Int
    let height: Int
    let sharpness: Float
    let cameraToWorldTransform: [[Float]]
    let intrinsics: [[Float]]
}

struct TourRoomMetadata: Codable {
    let wallCount: Int
    let floorCount: Int
    let doorCount: Int
    let windowCount: Int
    let openingCount: Int
    let objectCount: Int
}

enum TourCaptureBundleError: LocalizedError {
    case missingRoom
    case noFrames
    case unableToEncodeFrame(Int)

    var errorDescription: String? {
        switch self {
        case .missingRoom:
            return "Oda verisi hazır değil."
        case .noFrames:
            return "3D tur üretmek için yakalanmış kare yok."
        case .unableToEncodeFrame(let index):
            return "Frame \(index) JPEG olarak yazılamadı."
        }
    }
}

final class TourCaptureBundleExporter {
    private let fileManager: FileManager
    private let encoder: JSONEncoder

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
        self.encoder = JSONEncoder()
        self.encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    }

    func export(room: CapturedRoom?, nodes: [CapturedNode]) throws -> TourCaptureBundle {
        guard let room else { throw TourCaptureBundleError.missingRoom }
        guard !nodes.isEmpty else { throw TourCaptureBundleError.noFrames }

        let id = UUID().uuidString
        let rootURL = try toursRootURL()
        let bundleURL = rootURL.appendingPathComponent("TourCapture-\(id)", isDirectory: true)
        let framesURL = bundleURL.appendingPathComponent("frames", isDirectory: true)

        try fileManager.createDirectory(at: framesURL, withIntermediateDirectories: true)

        let roomURL = bundleURL.appendingPathComponent("room.usdz")
        try room.export(to: roomURL, exportOptions: .parametric)

        let roomMetadata = TourRoomMetadata(
            wallCount: room.walls.count,
            floorCount: room.floors.count,
            doorCount: room.doors.count,
            windowCount: room.windows.count,
            openingCount: room.openings.count,
            objectCount: room.objects.count
        )
        let roomMetadataURL = bundleURL.appendingPathComponent("room.json")
        try encoder.encode(roomMetadata).write(to: roomMetadataURL, options: .atomic)

        let frameManifests = try nodes.enumerated().map { index, node in
            let imageName = String(format: "frame_%04d.jpg", index)
            let imageURL = framesURL.appendingPathComponent(imageName)
            guard let jpegData = node.image.jpegData(compressionQuality: 0.9) else {
                throw TourCaptureBundleError.unableToEncodeFrame(index)
            }
            try jpegData.write(to: imageURL, options: .atomic)

            return TourCaptureFrameManifest(
                index: index,
                imagePath: "frames/\(imageName)",
                timestamp: node.timestamp,
                width: Int(node.imageResolution.width),
                height: Int(node.imageResolution.height),
                sharpness: node.sharpness,
                cameraToWorldTransform: node.transform.rowMajorArray,
                intrinsics: node.intrinsics.rowMajorArray
            )
        }

        let manifest = TourCaptureManifest(
            schemaVersion: 1,
            id: id,
            createdAt: ISO8601DateFormatter().string(from: Date()),
            frameCount: frameManifests.count,
            roomUSDZPath: "room.usdz",
            roomMetadataPath: "room.json",
            framesDirectory: "frames",
            frames: frameManifests
        )
        let manifestURL = bundleURL.appendingPathComponent("manifest.json")
        try encoder.encode(manifest).write(to: manifestURL, options: .atomic)

        return TourCaptureBundle(id: id, directoryURL: bundleURL, manifestURL: manifestURL)
    }

    private func toursRootURL() throws -> URL {
        let documents = try fileManager.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let root = documents.appendingPathComponent("TourCaptures", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}

private extension simd_float4x4 {
    var rowMajorArray: [[Float]] {
        [
            [columns.0.x, columns.1.x, columns.2.x, columns.3.x],
            [columns.0.y, columns.1.y, columns.2.y, columns.3.y],
            [columns.0.z, columns.1.z, columns.2.z, columns.3.z],
            [columns.0.w, columns.1.w, columns.2.w, columns.3.w]
        ]
    }
}

private extension simd_float3x3 {
    var rowMajorArray: [[Float]] {
        [
            [columns.0.x, columns.1.x, columns.2.x],
            [columns.0.y, columns.1.y, columns.2.y],
            [columns.0.z, columns.1.z, columns.2.z]
        ]
    }
}
