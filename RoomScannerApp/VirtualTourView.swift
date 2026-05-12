import SwiftUI

/// Polycam-style keyframe playback. Instead of rendering a 3D tour, we
/// cross-fade between captured frames and expose a slider + step buttons.
struct VirtualTourView: View {
    @ObservedObject var captureController: RoomCaptureController
    @ObservedObject var tourController: TourGenerationController
    @State private var index: Int = 0
    @State private var previousIndex: Int = 0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch tourController.state {
            case .ready(let asset):
                SplatTourWebView(asset: asset)
                    .ignoresSafeArea()
                viewerBadge
            case .exporting, .uploading, .processing:
                generationState
            case .failed:
                fallbackTour
                generationState
            case .idle:
                fallbackTour
            }
        }
        .onAppear {
            index = 0
            previousIndex = 0
        }
    }

    private var count: Int { captureController.capturedNodes.count }

    private var fallbackTour: some View {
        ZStack {
            if captureController.capturedNodes.isEmpty {
                emptyState
            } else {
                frameStack
                controls
            }
        }
    }

    private var generationState: some View {
        VStack(spacing: 14) {
            switch tourController.state {
            case .exporting, .uploading, .processing:
                ProgressView(value: generationProgress)
                    .tint(.white)
                    .frame(maxWidth: 220)
                Text(tourController.state.message)
                    .font(.headline)
                    .foregroundStyle(.white)
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.yellow)
                Text("3D tur oluşturulamadı")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text(message)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.8))
            default:
                EmptyView()
            }
        }
        .padding(24)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 28)
    }

    private var generationProgress: Double {
        switch tourController.state {
        case .exporting:
            return 0.08
        case .uploading:
            return 0.2
        case .processing(let progress, _):
            return progress
        case .ready:
            return 1
        case .idle, .failed:
            return 0
        }
    }

    private var viewerBadge: some View {
        VStack {
            HStack {
                Spacer()
                Text("SuperSplat Viewer")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            .padding(.top, 16)
            .padding(.trailing, 16)
            Spacer()
        }
        .allowsHitTesting(false)
    }

    private var frameStack: some View {
        let nodes = captureController.capturedNodes
        let safeIndex = min(max(index, 0), max(count - 1, 0))
        let safePrevious = min(max(previousIndex, 0), max(count - 1, 0))
        return ZStack {
            Image(uiImage: nodes[safePrevious].image)
                .resizable()
                .scaledToFill()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .ignoresSafeArea()

            Image(uiImage: nodes[safeIndex].image)
                .resizable()
                .scaledToFill()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .ignoresSafeArea()
                .id(safeIndex)
                .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.25), value: safeIndex)
    }

    private var controls: some View {
        VStack {
            HStack {
                Spacer()
                Text("Frame \(min(index + 1, count)) of \(count)")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                Spacer()
            }
            .padding(.top, 16)

            Spacer()

            HStack(spacing: 20) {
                stepButton(systemName: "chevron.left", delta: -1)

                Slider(
                    value: Binding(
                        get: { Double(index) },
                        set: { newValue in
                            previousIndex = index
                            index = min(max(0, Int(newValue.rounded())), max(count - 1, 0))
                        }
                    ),
                    in: 0...Double(max(count - 1, 0)),
                    step: 1
                )
                .tint(.white)

                stepButton(systemName: "chevron.right", delta: 1)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.bottom, 40)
        }
    }

    private func stepButton(systemName: String, delta: Int) -> some View {
        Button {
            previousIndex = index
            index = min(max(0, index + delta), max(count - 1, 0))
        } label: {
            Image(systemName: systemName)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Color.white.opacity(0.18), in: Circle())
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "camera.metering.unknown")
                .font(.largeTitle)
                .foregroundColor(.white.opacity(0.8))
            Text("Sanal tur için kare yakalanamadı")
                .font(.headline)
                .foregroundColor(.white)
            Text("Tekrar tarayıp odayı daha yavaş dolaşmayı deneyin.")
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundColor(.white.opacity(0.8))
                .padding(.horizontal, 32)
        }
        .padding(24)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 40)
    }
}
