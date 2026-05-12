import Foundation

struct SplatTourAsset {
    let viewerIndexURL: URL
    let readAccessURL: URL
    let contentURL: URL
    let settingsURL: URL
    let posterURL: URL?
}

struct TourJob {
    let id: String
}

enum TourJobStatus {
    case queued(progress: Double)
    case running(progress: Double, message: String)
    case failed(message: String)
    case succeeded(asset: SplatTourAsset)

    var progress: Double {
        switch self {
        case .queued(let progress):
            return progress
        case .running(let progress, _):
            return progress
        case .failed:
            return 0
        case .succeeded:
            return 1
        }
    }
}

enum TourGenerationState {
    case idle
    case exporting
    case uploading
    case processing(progress: Double, message: String)
    case ready(SplatTourAsset)
    case failed(String)

    var isWorking: Bool {
        switch self {
        case .exporting, .uploading, .processing:
            return true
        case .idle, .ready, .failed:
            return false
        }
    }

    var message: String {
        switch self {
        case .idle:
            return "3D tur oluşturulmadı."
        case .exporting:
            return "Capture bundle hazırlanıyor..."
        case .uploading:
            return "3DGS pipeline'a yükleniyor..."
        case .processing(_, let message):
            return message
        case .ready:
            return "3D tur hazır."
        case .failed(let message):
            return message
        }
    }
}

protocol TourGenerationClient {
    func createTour(from bundle: TourCaptureBundle) async throws -> TourJob
    func status(for jobID: String) async throws -> TourJobStatus
}

final class TourGenerationController: ObservableObject {
    @Published private(set) var state: TourGenerationState = .idle
    @Published private(set) var lastBundle: TourCaptureBundle?

    private let client: TourGenerationClient

    init(client: TourGenerationClient = MockTourGenerationClient()) {
        self.client = client
    }

    @MainActor
    func generate(using captureController: RoomCaptureController) async {
        do {
            state = .exporting
            let bundle = try captureController.exportCaptureBundle()
            lastBundle = bundle

            state = .uploading
            let job = try await client.createTour(from: bundle)

            while true {
                let status = try await client.status(for: job.id)
                switch status {
                case .queued(let progress):
                    state = .processing(progress: progress, message: "Sırada bekliyor...")
                case .running(let progress, let message):
                    state = .processing(progress: progress, message: message)
                case .failed(let message):
                    state = .failed(message)
                    return
                case .succeeded(let asset):
                    state = .ready(asset)
                    captureController.appState = .virtualTour
                    return
                }
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    @MainActor
    func loadSampleTour() {
        do {
            state = .ready(try MockTourGenerationClient.sampleAsset())
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}

enum MockTourGenerationError: LocalizedError {
    case missingViewerAsset(String)

    var errorDescription: String? {
        switch self {
        case .missingViewerAsset(let name):
            return "Viewer asset bulunamadı: \(name)"
        }
    }
}

actor MockTourGenerationClient: TourGenerationClient {
    private var pollsByJobID: [String: Int] = [:]

    func createTour(from bundle: TourCaptureBundle) async throws -> TourJob {
        try await Task.sleep(nanoseconds: 350_000_000)
        let job = TourJob(id: bundle.id)
        pollsByJobID[job.id] = 0
        return job
    }

    func status(for jobID: String) async throws -> TourJobStatus {
        try await Task.sleep(nanoseconds: 650_000_000)
        let poll = pollsByJobID[jobID, default: 0] + 1
        pollsByJobID[jobID] = poll

        switch poll {
        case 1:
            return .queued(progress: 0.15)
        case 2:
            return .running(progress: 0.45, message: "Kamera pozları hizalanıyor...")
        case 3:
            return .running(progress: 0.78, message: "SOG viewer çıktısı hazırlanıyor...")
        default:
            return .succeeded(asset: try Self.sampleAsset())
        }
    }

    static func sampleAsset() throws -> SplatTourAsset {
        guard let viewerIndexURL = Bundle.main.url(
            forResource: "index",
            withExtension: "html",
            subdirectory: "SuperSplatViewer"
        ) else {
            throw MockTourGenerationError.missingViewerAsset("SuperSplatViewer/index.html")
        }
        guard let contentURL = Bundle.main.url(
            forResource: "sample",
            withExtension: "ply",
            subdirectory: "SuperSplatViewer"
        ) else {
            throw MockTourGenerationError.missingViewerAsset("SuperSplatViewer/sample.ply")
        }
        guard let settingsURL = Bundle.main.url(
            forResource: "settings",
            withExtension: "json",
            subdirectory: "SuperSplatViewer"
        ) else {
            throw MockTourGenerationError.missingViewerAsset("SuperSplatViewer/settings.json")
        }

        let readAccessURL = viewerIndexURL.deletingLastPathComponent()
        let posterURL = Bundle.main.url(
            forResource: "poster",
            withExtension: "svg",
            subdirectory: "SuperSplatViewer"
        )

        return SplatTourAsset(
            viewerIndexURL: viewerIndexURL,
            readAccessURL: readAccessURL,
            contentURL: contentURL,
            settingsURL: settingsURL,
            posterURL: posterURL
        )
    }
}
