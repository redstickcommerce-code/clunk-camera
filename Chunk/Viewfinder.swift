import AVKit
import CoreImage
import MetalKit
import SwiftUI

/// Draws graded camera frames, and listens for the volume buttons.
struct Viewfinder: UIViewRepresentable {
    let camera: Camera
    let onVolumeButton: () -> Void
    let onTwoFingerTap: () -> Void

    func makeUIView(context: Context) -> FrameView {
        let view = FrameView()
        view.onTurn = { [weak camera] in camera?.screenTurned($0) }
        view.onTwoFingerTap = onTwoFingerTap
        camera.onFrame = { [weak view] in view?.show($0) }
        let buttons = AVCaptureEventInteraction { event in
            if event.phase == .ended { onVolumeButton() }
        }
        view.addInteraction(buttons)
        return view
    }

    func updateUIView(_ view: FrameView, context: Context) {
        view.onTwoFingerTap = onTwoFingerTap
    }
}

final class FrameView: MTKView {
    private let commands: MTLCommandQueue?
    private let painter: CIContext?
    private var image: CIImage?
    var onTurn: ((UIInterfaceOrientation) -> Void)?
    var onTwoFingerTap: (() -> Void)?

    init() {
        let gpu = MTLCreateSystemDefaultDevice()
        let queue = gpu?.makeCommandQueue()
        commands = queue
        painter = queue.map { CIContext(mtlCommandQueue: $0, options: [.cacheIntermediates: false]) }
        super.init(frame: .zero, device: gpu)
        framebufferOnly = false
        colorPixelFormat = .bgra8Unorm
        isPaused = true
        enableSetNeedsDisplay = false
        backgroundColor = .black
        let tap = UITapGestureRecognizer(target: self, action: #selector(twoFingers))
        tap.numberOfTouchesRequired = 2
        addGestureRecognizer(tap)
    }

    @objc private func twoFingers() { onTwoFingerTap?() }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("Not used") }

    func show(_ next: CIImage) {
        // Checked every frame because turning from one landscape side to the other changes no sizes.
        if let way = window?.windowScene?.interfaceOrientation { onTurn?(way) }
        image = next
        draw()
    }

    override func draw(_ rect: CGRect) {
        guard let image, let painter, let buffer = commands?.makeCommandBuffer(), let drawable = currentDrawable else { return }
        let size = drawableSize
        guard size.width > 0, image.extent.width > 0 else { return }
        let scale = max(size.width / image.extent.width, size.height / image.extent.height)
        let fitted = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        painter.render(fitted, to: drawable.texture, commandBuffer: buffer,
                       bounds: CGRect(origin: .zero, size: size), colorSpace: Grader.sRGB)
        buffer.present(drawable)
        buffer.commit()
    }
}
