import SwiftUI
import RoomPlan

struct ContentView: View {
    @StateObject private var captureController = RoomCaptureController()
    
    var body: some View {
        ZStack {
            switch captureController.appState {
            case .scanning:
                ScanningView(captureController: captureController)
            case .processing:
                ProcessingView()
            case .dollhouse, .virtualTour:
                DollhouseView(captureController: captureController)
            }
        }
        .onAppear {
            captureController.startSession()
        }
    }
}

struct ProcessingView: View {
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 20) {
                ProgressView()
                    .scaleEffect(2)
                    .tint(.white)
                Text("Oda İşleniyor...")
                    .font(.headline)
                    .foregroundColor(.white)
            }
        }
    }
}
