import SwiftUI
import RealityKit
import RoomPlan

struct DollhouseView: View {
    @ObservedObject var captureController: RoomCaptureController

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if captureController.appState == .virtualTour {
                VirtualTourView(
                    captureController: captureController,
                    tourController: captureController.tourGenerationController
                )
                    .transition(.opacity)
            } else {
                DollhouseARViewContainer(capturedRoom: captureController.capturedRoom, captureController: captureController)
                    .ignoresSafeArea()
                    .transition(.opacity)
            }

            VStack {
                HStack {
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            if captureController.appState == .virtualTour {
                                captureController.appState = .dollhouse
                            } else {
                                captureController.appState = .scanning
                            }
                        }
                    }) {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.left")
                            Text(captureController.appState == .virtualTour ? "Dollhouse" : "Geri")
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 14)
                        .background(.ultraThinMaterial, in: Capsule())
                    }

                    Spacer()

                    if captureController.appState == .dollhouse {
                        Button(action: {
                            captureController.export()
                        }) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.white)
                                .frame(width: 40, height: 40)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                Spacer()

                if captureController.appState == .dollhouse {
                    VStack(spacing: 12) {
                        TourGenerationPanel(
                            captureController: captureController,
                            tourController: captureController.tourGenerationController
                        )

                        Button(action: {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                captureController.appState = .virtualTour
                            }
                        }) {
                            Text("Virtual Tour")
                                .font(.headline)
                                .foregroundColor(.white)
                                .padding(.vertical, 16)
                                .padding(.horizontal, 40)
                                .background(.ultraThinMaterial)
                                .clipShape(Capsule())
                        }
                    }
                    .padding(.bottom, 40)
                }
            }

            if captureController.appState == .dollhouse,
               !captureController.textureDiagnosticsSummary.isEmpty {
                VStack {
                    Spacer()
                    Text(captureController.textureDiagnosticsSummary)
                        .font(.caption2.monospaced())
                        .foregroundColor(.white)
                        .lineLimit(8)
                        .multilineTextAlignment(.leading)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 12))
                        .padding(.horizontal, 12)
                        .padding(.bottom, 104)
                }
                .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: captureController.appState)
    }
}

private struct TourGenerationPanel: View {
    @ObservedObject var captureController: RoomCaptureController
    @ObservedObject var tourController: TourGenerationController

    var body: some View {
        VStack(spacing: 10) {
            if tourController.state.isWorking {
                ProgressView(value: progress)
                    .tint(.white)
                    .frame(width: 220)
                Text(tourController.state.message)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
            } else if case .failed(let message) = tourController.state {
                Text(message)
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 16)
            }

            HStack(spacing: 12) {
                Button {
                    Task {
                        await tourController.generate(using: captureController)
                    }
                } label: {
                    Label("3D Tour Oluştur", systemImage: "sparkles")
                        .font(.headline)
                        .foregroundColor(.white)
                        .padding(.vertical, 14)
                        .padding(.horizontal, 20)
                        .background(.ultraThinMaterial)
                        .clipShape(Capsule())
                }
                .disabled(tourController.state.isWorking || captureController.capturedNodes.isEmpty)

                Button {
                    tourController.loadSampleTour()
                    withAnimation(.easeInOut(duration: 0.25)) {
                        captureController.appState = .virtualTour
                    }
                } label: {
                    Label("Örnek", systemImage: "play.circle")
                        .font(.headline)
                        .foregroundColor(.white)
                        .padding(.vertical, 14)
                        .padding(.horizontal, 18)
                        .background(.ultraThinMaterial)
                        .clipShape(Capsule())
                }
            }
        }
    }

    private var progress: Double {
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
}
