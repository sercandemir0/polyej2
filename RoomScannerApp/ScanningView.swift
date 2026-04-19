import SwiftUI
import RoomPlan

struct ScanningView: View {
    @ObservedObject var captureController: RoomCaptureController
    @State private var isShowingGuidance = true
    
    var body: some View {
        ZStack(alignment: .bottom) {
            RoomCaptureViewContainer(captureController: captureController)
                .ignoresSafeArea()
            
            VStack {
                if isShowingGuidance {
                    VStack(spacing: 10) {
                        Text("Kamerayı odaya doğru tutun")
                            .font(.subheadline)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(Color(UIColor.darkGray).opacity(0.7))
                            .foregroundColor(.white)
                            .clipShape(Capsule())
                        
                        if !captureController.capturedNodes.isEmpty {
                            HStack(spacing: 8) {
                                Image(systemName: "camera.fill")
                                Text("\(captureController.capturedNodes.count) kare yakalandi")
                            }
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.black.opacity(0.65))
                            .foregroundColor(.white)
                            .clipShape(Capsule())
                        }
                    }
                    .padding(.top, 50)
                }
                
                Spacer()
                
                // Stop Button
                Button(action: {
                    captureController.stopSession()
                }) {
                    ZStack {
                        Circle()
                            .stroke(Color.white, lineWidth: 4)
                            .frame(width: 70, height: 70)
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.red)
                            .frame(width: 32, height: 32)
                    }
                }
                .padding(.bottom, 40)
            }
        }
    }
}

struct RoomCaptureViewContainer: UIViewRepresentable {
    var captureController: RoomCaptureController
    
    func makeUIView(context: Context) -> RoomCaptureView {
        let captureView = RoomCaptureView()
        captureController.captureView = captureView
        captureView.delegate = captureController
        captureView.captureSession.delegate = captureController
        captureView.captureSession.arSession.delegate = captureController
        return captureView
    }
    
    func updateUIView(_ uiView: RoomCaptureView, context: Context) {}
}
