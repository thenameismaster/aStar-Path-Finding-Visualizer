import SwiftUI
import AVFoundation

final class PreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    var onTap: (CGPoint, Bool) -> Void   // device point, isLongPress (lock)

    func makeUIView(context: Context) -> PreviewUIView {
        let v = PreviewUIView()
        v.previewLayer.session = session
        v.previewLayer.videoGravity = .resizeAspectFill
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:)))
        let long = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.long(_:)))
        v.addGestureRecognizer(tap)
        v.addGestureRecognizer(long)
        context.coordinator.view = v
        return v
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {
        context.coordinator.onTap = onTap
    }

    func makeCoordinator() -> Coordinator { Coordinator(onTap: onTap) }

    final class Coordinator: NSObject {
        var onTap: (CGPoint, Bool) -> Void
        weak var view: PreviewUIView?
        init(onTap: @escaping (CGPoint, Bool) -> Void) { self.onTap = onTap }

        @objc func tap(_ g: UITapGestureRecognizer) { send(g, lock: false) }
        @objc func long(_ g: UILongPressGestureRecognizer) { if g.state == .began { send(g, lock: true) } }

        private func send(_ g: UIGestureRecognizer, lock: Bool) {
            guard let v = view else { return }
            let p = v.previewLayer.captureDevicePointConverted(fromLayerPoint: g.location(in: v))
            onTap(p, lock)
        }
    }
}
