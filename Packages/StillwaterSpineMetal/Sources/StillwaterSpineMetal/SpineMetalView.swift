import AppKit
import MetalKit
import QuartzCore

/// A transparent Metal view that draws whatever its frame driver poses, once per display frame.
///
/// `sampleCount`, `preferredFramesPerSecond` and `framebufferOnly` can be changed at any time;
/// the render pipelines follow the view's pixel format and sample count on the next frame.
@MainActor
public final class SpineMetalView: MTKView {
    public let controller: SpineFrameDriver
    let renderer: SpineMetalRenderer
    let commandQueue: MTLCommandQueue
    private var lastFrameTime: CFTimeInterval?
    /// True once a frame has been submitted; captures before that return nil.
    public private(set) var hasDrawnFrame = false

    public init(controller: SpineFrameDriver, device: MTLDevice? = nil) throws {
        guard let device = device ?? MTLCreateSystemDefaultDevice() else { throw SpineGraphicsError.noMetalDevice }
        guard let queue = device.makeCommandQueue() else { throw SpineGraphicsError.commandQueueUnavailable }
        self.controller = controller
        commandQueue = queue
        renderer = try SpineMetalRenderer(device: device)
        super.init(frame: .zero, device: device)
        colorPixelFormat = controller.blendSpace.drawablePixelFormat
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        layer?.isOpaque = false
        autoResizeDrawable = true
    }

    @available(*, unavailable)
    required init(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Whether the skeleton keeps moving on screen. While false, neither animation time nor drawing advances,
    /// for example while the window is covered or the user paused; resuming restarts the frame clock so time
    /// does not jump.
    public var isRunning: Bool {
        get { !isPaused }
        set {
            if newValue { lastFrameTime = nil }
            isPaused = !newValue
        }
    }

    /// The skeleton-space rectangle shown in the view. Changing it reframes the next frame, so shrinking the
    /// character can reveal art beyond the original frame.
    public var visibleRegion: CGRect {
        get { controller.visibleRegion }
        set { controller.visibleRegion = newValue }
    }

    override public func draw(_: NSRect) {
        guard let pass = currentRenderPassDescriptor,
              let drawable = currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer()
        else { return }
        let now = CACurrentMediaTime()
        let delta = lastFrameTime.map { Float(max(0, now - $0)) } ?? 0
        lastFrameTime = now
        controller.prepareFrame(delta: delta, viewSize: bounds.size)
        encode(into: pass, commandBuffer: commandBuffer)
        commandBuffer.present(drawable)
        commandBuffer.commit()
        hasDrawnFrame = true
        controller.finishFrame()
    }

    func encode(into pass: MTLRenderPassDescriptor, commandBuffer: MTLCommandBuffer) {
        do {
            try renderer.encode(
                controller.frameSource,
                transform: SpineCameraFit(camera: controller.visibleRegion, viewSize: bounds.size).clipTransform,
                pass: pass,
                target: (colorPixelFormat, sampleCount),
                commandBuffer: commandBuffer
            )
        } catch {
            NSLog("Spine frame was not drawn: %@", String(describing: error))
        }
    }
}
