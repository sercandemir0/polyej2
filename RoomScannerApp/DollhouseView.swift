import SwiftUI
import RealityKit
import RoomPlan

struct DollhouseView: View {
    @ObservedObject var captureController: RoomCaptureController

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if captureController.appState == .virtualTour {
                VirtualTourView(captureController: captureController)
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
