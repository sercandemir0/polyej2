import SwiftUI
import RealityKit
import RoomPlan

struct DollhouseView: View {
    @ObservedObject var captureController: RoomCaptureController
    
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            
            DollhouseARViewContainer(capturedRoom: captureController.capturedRoom, captureController: captureController)
                .ignoresSafeArea()
            
            VStack {
                HStack {
                    Button(action: {
                        if captureController.appState == .virtualTour {
                            captureController.appState = .dollhouse
                        } else {
                            captureController.appState = .scanning
                        }
                    }) {
                        HStack {
                            Image(systemName: "chevron.left")
                            Text(captureController.appState == .virtualTour ? "Dollhouse" : "Geri")
                        }
                        .foregroundColor(.white)
                        .padding()
                        .background(Color.white.opacity(0.2))
                        .cornerRadius(8)
                    }
                    
                    Spacer()
                    
                    if captureController.appState == .dollhouse {
                        Button(action: {
                            captureController.export()
                        }) {
                            Image(systemName: "square.and.arrow.up")
                                .foregroundColor(.white)
                                .padding()
                                .background(Color.white.opacity(0.2))
                                .cornerRadius(8)
                        }
                    }
                }
                .padding()
                
                Spacer()
                
                if captureController.appState == .dollhouse {
                    Button(action: {
                        captureController.appState = .virtualTour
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
        }
    }
}
