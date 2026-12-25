import MetalKit
import SwiftUI

/// The eye alone, drawn by the graphics chip.
struct EyeView: UIViewRepresentable {
    let unit: CGFloat
    /// From the eye to what it looks at.
    let look: CGSize
    let time: Double
    /// How far up the lid is: 1 is wide open.
    var open = 1.0

    private var size: CGSize { CGSize(width: unit * 3.2, height: unit * 2.05) }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ShaderPicture, context: Context) -> CGSize? { size }

    func makeUIView(context: Context) -> ShaderPicture { ShaderPicture(EyeDrawing.shared?.eye) }

    func updateUIView(_ picture: ShaderPicture, context: Context) {
        let far = max(1, hypot(look.width, look.height))
        picture.look = ShaderPicture.Look(
            size: SIMD2(Float(size.width), Float(size.height)), unit: Float(unit), time: Float(time),
            gaze: SIMD2(Float(look.width / far * 0.3), Float(look.height / far * 0.1)), open: Float(open)
        )
        picture.setNeedsDisplay()
    }
}

/// The broken ring of the pause. It never changes, so it is drawn only when its size does.
struct RingView: UIViewRepresentable {
    func makeUIView(context: Context) -> ShaderPicture { ShaderPicture(EyeDrawing.shared?.ring) }
    func updateUIView(_ picture: ShaderPicture, context: Context) {}
}

final class ShaderPicture: MTKView {
    /// The same fields, in the same order, as in Eye.msl. The ring does not read them.
    struct Look {
        var size = SIMD2<Float>.zero
        var unit: Float = 1
        var time: Float = 0
        var gaze = SIMD2<Float>.zero
        var open: Float = 1
    }

    var look = Look()
    private let pipeline: (any MTLRenderPipelineState)?

    init(_ pipeline: (any MTLRenderPipelineState)?) {
        self.pipeline = pipeline
        super.init(frame: .zero, device: EyeDrawing.shared?.device)
        // One picture for every update, and none on its own.
        isPaused = true
        enableSetNeedsDisplay = true
        isOpaque = false
        backgroundColor = .clear
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        isUserInteractionEnabled = false
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError("Not used") }

    override func draw(_ rect: CGRect) {
        guard let drawing = EyeDrawing.shared, let pipeline, let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let commands = drawing.queue.makeCommandBuffer(), let encoder = commands.makeRenderCommandEncoder(descriptor: pass)
        else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&look, length: MemoryLayout<Look>.stride, index: 0)
        encoder.setFragmentTexture(drawing.clouds, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }
}

/// What the eye and the ring share. Nil where the graphics chip cannot be used.
///
/// The drawings are compiled here and not by Xcode, which would need a separate
/// download of the Metal tools: whoever wants to build the app needs only Xcode.
@MainActor
private final class EyeDrawing {
    static let shared = EyeDrawing()

    let device: any MTLDevice
    let queue: any MTLCommandQueue
    let clouds: any MTLTexture
    /// Each one is compiled the first time somebody sees it.
    private(set) lazy var eye = pipeline("Eye")
    private(set) lazy var ring = pipeline("Ring")

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let clouds = Self.makeClouds(device) else { return nil }
        (self.device, self.queue, self.clouds) = (device, queue, clouds)
    }

    /// The file `Eye.msl` holds `eye_corner` and `eye_color`, and so on.
    private func pipeline(_ name: String) -> (any MTLRenderPipelineState)? {
        guard let file = Bundle.main.url(forResource: name, withExtension: "msl"), let source = try? String(contentsOf: file, encoding: .utf8),
              let library = try? device.makeLibrary(source: source, options: nil) else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: name.lowercased() + "_corner")
        descriptor.fragmentFunction = library.makeFunction(name: name.lowercased() + "_color")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        return try? device.makeRenderPipelineState(descriptor: descriptor)
    }

    /// Clouds that repeat at the edges.
    private static func makeClouds(_ device: any MTLDevice) -> (any MTLTexture)? {
        let side = 256
        var values = [Float](repeating: 0, count: side * side)
        var seed = 7
        func random() -> Float {
            seed = seed * 16_807 % 2_147_483_647
            return Float(Double(seed) / 2_147_483_647)
        }
        for (cells, strength) in [(8, Float(0.5)), (16, 0.27), (32, 0.15), (64, 0.08)] {
            let grid = (0..<cells * cells).map { _ in random() }
            for y in 0..<side {
                for x in 0..<side {
                    let (fx, fy) = (Float(x * cells) / Float(side), Float(y * cells) / Float(side))
                    let (i, j) = (Int(fx), Int(fy))
                    let (a, b) = (fx - Float(i), fy - Float(j))
                    let (sa, sb) = (a * a * (3 - 2 * a), b * b * (3 - 2 * b))
                    let (right, below) = ((i + 1) % cells, (j + 1) % cells)
                    let top = grid[j * cells + i] * (1 - sa) + grid[j * cells + right] * sa
                    let bottom = grid[below * cells + i] * (1 - sa) + grid[below * cells + right] * sa
                    values[y * side + x] += strength * (top * (1 - sb) + bottom * sb)
                }
            }
        }
        let bytes = values.map { UInt8(max(0, min(255, $0 * 255))) }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: side, height: side, mipmapped: false)
        let texture = device.makeTexture(descriptor: descriptor)
        texture?.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0, withBytes: bytes, bytesPerRow: side)
        return texture
    }
}
