import MetalKit
import SwiftUI

/// The eye alone, drawn by the graphics chip.
///
/// The drawing is compiled here and not by Xcode, which would need a separate
/// download of the Metal tools: whoever wants to build the app needs only Xcode.
struct EyeView: UIViewRepresentable {
    let unit: CGFloat
    /// From the eye to what it looks at.
    let look: CGSize
    let time: Double

    private var size: CGSize { CGSize(width: unit * 3.2, height: unit * 2.05) }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Picture, context: Context) -> CGSize? { size }

    func makeUIView(context: Context) -> Picture { Picture() }

    func updateUIView(_ picture: Picture, context: Context) {
        let far = max(1, hypot(look.width, look.height))
        picture.look = Look(
            size: SIMD2(Float(size.width), Float(size.height)), unit: Float(unit), time: Float(time),
            gaze: SIMD2(Float(look.width / far * 0.3), Float(look.height / far * 0.1))
        )
        picture.setNeedsDisplay()
    }

    /// The same fields, in the same order, as in Eye.msl.
    struct Look {
        var size = SIMD2<Float>.zero
        var unit: Float = 1
        var time: Float = 0
        var gaze = SIMD2<Float>.zero
    }

    final class Picture: MTKView {
        var look = Look()

        init() {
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
            guard let drawing = EyeDrawing.shared, let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
                  let commands = drawing.queue.makeCommandBuffer(), let encoder = commands.makeRenderCommandEncoder(descriptor: pass)
            else { return }
            encoder.setRenderPipelineState(drawing.pipeline)
            encoder.setFragmentBytes(&look, length: MemoryLayout<Look>.stride, index: 0)
            encoder.setFragmentTexture(drawing.clouds, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            commands.present(drawable)
            commands.commit()
        }
    }
}

/// What every picture of the eye shares. Nil where the graphics chip cannot be used.
@MainActor
private struct EyeDrawing {
    let device: any MTLDevice
    let queue: any MTLCommandQueue
    let pipeline: any MTLRenderPipelineState
    let clouds: any MTLTexture

    static let shared: EyeDrawing? = {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let file = Bundle.main.url(forResource: "Eye", withExtension: "msl"), let source = try? String(contentsOf: file, encoding: .utf8),
              let library = try? device.makeLibrary(source: source, options: nil), let clouds = makeClouds(device) else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "eye_corner")
        descriptor.fragmentFunction = library.makeFunction(name: "eye_color")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        return EyeDrawing(device: device, queue: queue, pipeline: pipeline, clouds: clouds)
    }()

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
