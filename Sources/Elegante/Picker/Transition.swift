import AppKit
import Metal
import QuartzCore
import simd

/// How the picker leaves after applying. `open` is Core Animation's, in PickerExit.
enum TransitionStyle: String, CaseIterable {
    case open, wipe, warp, breakUp, sand, random

    var title: String {
        switch self {
        case .breakUp: return "Break Up"
        default: return rawValue.capitalized
        }
    }

    /// `random` picks one of the others.
    var resolved: TransitionStyle {
        self == .random ? Self.allCases.filter { $0 != .random }.randomElement()! : self
    }

    var next: TransitionStyle {
        Self.allCases[(Self.allCases.firstIndex(of: self)! + 1) % Self.allCases.count]
    }
}

/// Draws the old wallpaper coming apart, to uncover the new one beneath it. Its
/// first frame is identical to what the desktop was showing.
final class TransitionView: NSView {
    private struct Uniforms {
        var size: SIMD2<Float>   // points
        var uvScale: SIMD2<Float>
        var grid: SIMD2<Int32>
        var progress: Float
        var mode: Int32
    }

    private static let pipeline: MTLRenderPipelineState = {
        let device = PickerGPU.shared.device
        do {
            let library = try device.makeLibrary(source: source, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "leave_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: "leave_fragment")
            let color = descriptor.colorAttachments[0]!
            color.pixelFormat = .bgra8Unorm
            color.isBlendingEnabled = true // pieces overlap as they fly
            color.sourceRGBBlendFactor = .one
            color.sourceAlphaBlendFactor = .one
            color.destinationRGBBlendFactor = .oneMinusSourceAlpha
            color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            fatalError("Elegante: could not build a shader: \(error)")
        }
    }()

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float2 size;
        float2 uvScale;
        int2 grid;
        float progress;
        int mode;          // 1 wipe, 2 warp, 3 break up, 4 sand
    };

    struct Piece {
        float4 position [[position]];
        float2 at;         // where this bit of picture started, 0…1, top left origin
        float alpha;
    };

    static float hash(float2 p) {
        return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453);
    }

    vertex Piece leave_vertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                              constant Uniforms &u [[buffer(0)]]) {
        const float2 corners[6] = { {0,0}, {1,0}, {0,1}, {1,0}, {1,1}, {0,1} };
        float2 cell = float2(iid % u.grid.x, iid / u.grid.x);
        float2 cells = float2(u.grid);
        float2 corner = corners[vid % 6];
        float2 at = (cell + corner) / cells;
        float2 p = at * u.size;
        float alpha = 1.0;
        float t = u.progress;

        if (u.mode == 3) {
            // Two triangles to a tile, each going its own way.
            float side = vid / 3;
            float2 middle = (cell + (side == 0 ? float2(1.0 / 3.0) : float2(2.0 / 3.0))) / cells * u.size;
            float2 out = (middle / u.size - 0.5) * 2.0;
            float random = hash(cell + side * 17.0);
            float k = saturate((t - 0.4 * length(out) / 1.42 - 0.15 * random) / 0.45);
            float angle = (random - 0.5) * 2.4 * k;
            float2 q = (p - middle) * (1.0 - 0.6 * k);
            q = float2(q.x * cos(angle) - q.y * sin(angle), q.x * sin(angle) + q.y * cos(angle));
            p = middle + q + out * k * k * u.size.y * 0.22 + float2(0.0, k * k * u.size.y * 0.18);
            alpha = 1.0 - k;
        } else if (u.mode == 4) {
            // Grains slide away from the bottom first.
            float random = hash(cell);
            float delay = 0.45 * (1.0 - (cell.y + 0.5) / cells.y) + 0.2 * random;
            float k = saturate((t - delay) / 0.35);
            p += float2((hash(cell.yx) - 0.5) * 60.0 * k, k * k * u.size.y * (0.2 + 0.3 * random));
            alpha = 1.0 - k;
        }

        Piece out;
        out.position = float4(p.x / u.size.x * 2.0 - 1.0, 1.0 - p.y / u.size.y * 2.0, 0.0, 1.0);
        out.at = at;
        out.alpha = alpha;
        return out;
    }

    fragment float4 leave_fragment(Piece in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                                   texture2d<float> image [[texture(0)]]) {
        constexpr sampler s(address::clamp_to_edge, filter::linear);
        float2 at = in.at;
        float alpha = in.alpha, line = 0.0;
        float t = u.progress;

        if (u.mode == 1) {
            // A slanted edge crossing from the left.
            float lean = 0.21 * u.size.y;
            float x = at.x * u.size.x - (1.0 - at.y) * lean + lean;
            float edge = t * (u.size.x + lean + 4.0) - 2.0;
            alpha = saturate(x - edge);
            line = saturate(2.0 - abs(x - edge)) * smoothstep(0.0, 0.05, t) * 0.75;
        } else if (u.mode == 2) {
            float2 v = (at - 0.5) * float2(u.size.x / u.size.y, 1.0);
            float r = length(v);
            float ripple = sin(r * 28.0 - t * 14.0) * 0.035 * t;
            at += v / max(r, 0.001) * ripple;
            alpha = 1.0 - smoothstep(0.0, 1.0, saturate(t * 1.5 - 0.5 + 0.35 * (1.0 - r)));
        }

        float3 color = image.sample(s, (at - 0.5) * u.uvScale + 0.5).rgb;
        float4 result = float4(color, 1.0) * alpha;
        return result * (1.0 - line) + float4(float3(0.92), 1.0) * line;
    }
    """

    private let metal = PickerGPU.shared.makeLayer()
    private let style: TransitionStyle
    private let texture: MTLTexture
    private var link: CADisplayLink?
    private var started: CFTimeInterval?
    private var done: (() -> Void)?
    private var moving: (() -> Void)?
    private let duration = 0.85

    init?(style: TransitionStyle, bitmap: Bitmap, size: CGSize, scale: CGFloat) {
        guard let texture = PickerGPU.shared.texture(bitmap) else { return nil }
        self.style = style
        self.texture = texture
        super.init(frame: CGRect(origin: .zero, size: size))
        metal.frame = bounds
        metal.contentsScale = scale
        metal.drawableSize = CGSize(width: size.width * scale, height: size.height * scale)
        layer = metal
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    func showFirstFrame() { draw(progress: 0) }

    /// `moving` is called once, when the effect's frames are on their way.
    func run(moving: @escaping () -> Void, done: @escaping () -> Void) {
        self.moving = moving
        self.done = done
        let link = displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
        // In case no frames arrive (a display going to sleep, say).
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.finish() }
    }

    func stop() {
        link?.invalidate() // the link retains its target
        link = nil
        moving = nil
        done = nil
    }

    private func finish() {
        let done = done
        stop()
        done?()
    }

    @objc private func tick(_ link: CADisplayLink) {
        // A short beat first, for the cover underneath to reach the screen. Timed
        // from the first frame, so a stall before it skips nothing.
        let started = started ?? link.timestamp + 0.08
        self.started = started
        let t = max(0, min(1, (link.timestamp - started) / duration))
        draw(progress: Float(t * t * (3 - 2 * t)))
        if t > 0 {
            moving?()
            moving = nil
        }
        if t >= 1 { finish() }
    }

    private func draw(progress: Float) {
        let size = bounds.size
        guard size.width > 0, let drawable = metal.nextDrawable(),
              let commands = PickerGPU.shared.queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }

        let grid: SIMD2<Int32>
        let mode: Int32
        switch style {
        case .wipe: (grid, mode) = (SIMD2(1, 1), 1)
        case .warp: (grid, mode) = (SIMD2(1, 1), 2)
        case .breakUp: (grid, mode) = (SIMD2(12, 8), 3)
        default: (grid, mode) = (SIMD2(Int32(size.width / 5), Int32(size.height / 5)), 4)
        }
        let view = Float(size.width / size.height), image = Float(texture.width) / Float(texture.height)
        var uniforms = Uniforms(
            size: SIMD2(Float(size.width), Float(size.height)),
            uvScale: view > image ? SIMD2(1, image / view) : SIMD2(view / image, 1),
            grid: grid, progress: progress, mode: mode)
        encoder.setRenderPipelineState(Self.pipeline)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6,
                               instanceCount: Int(grid.x * grid.y))
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }
}
