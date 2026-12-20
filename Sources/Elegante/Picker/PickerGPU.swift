import Metal
import QuartzCore

/// The device and command queue, made on first use and kept: they're small.
final class PickerGPU {
    static let shared = PickerGPU()

    let device = MTLCreateSystemDefaultDevice()!
    let queue: MTLCommandQueue
    let placeholder: MTLTexture

    private init() {
        queue = device.makeCommandQueue()!
        let one = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        placeholder = device.makeTexture(descriptor: one)!
        var gray: UInt32 = 0xFF22_2222
        placeholder.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &gray, bytesPerRow: 4)
    }

    /// Shaders compile at runtime: the Command Line Tools have no offline `metal`.
    func pipeline(_ source: String, vertex: String, fragment: String) -> MTLRenderPipelineState {
        do {
            let library = try device.makeLibrary(source: source, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            return try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            fatalError("Elegante: could not build a shader: \(error)")
        }
    }

    /// A transparent layer, so the desktop shows where nothing is drawn.
    func makeLayer() -> CAMetalLayer {
        let layer = CAMetalLayer()
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.isOpaque = false
        return layer
    }

    func texture(_ bitmap: Bitmap) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: bitmap.width, height: bitmap.height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, bitmap.width, bitmap.height), mipmapLevel: 0,
                        withBytes: bitmap.pixels, bytesPerRow: bitmap.bytesPerRow)
        return texture
    }

    /// A color grade as a 3D lookup texture: blue across, green down, red deep.
    func texture(_ grade: ColorGrade) -> MTLTexture {
        let side = ColorGrade.side
        let descriptor = MTLTextureDescriptor()
        descriptor.textureType = .type3D
        descriptor.pixelFormat = .bgra8Unorm
        (descriptor.width, descriptor.height, descriptor.depth) = (side, side, side)
        descriptor.usage = .shaderRead
        var bgra = [UInt8](repeating: 255, count: side * side * side * 4)
        for i in 0..<(side * side * side) {
            for k in 0..<3 { bgra[i * 4 + k] = grade.table[i * 3 + k] }
        }
        let texture = device.makeTexture(descriptor: descriptor)!
        texture.replace(region: MTLRegionMake3D(0, 0, 0, side, side, side), mipmapLevel: 0, slice: 0,
                        withBytes: bgra, bytesPerRow: side * 4, bytesPerImage: side * side * 4)
        return texture
    }
}
