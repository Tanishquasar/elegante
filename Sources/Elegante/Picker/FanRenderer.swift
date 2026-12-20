import Metal
import QuartzCore
import simd

/// Draws the whole fan in one full-screen pass.
final class FanRenderer: PickerScene {
    private struct Uniforms {
        var size: SIMD2<Float>
        var hub: SIMD2<Float>
        var lineWidth: Float
        var lineAlpha: Float
        var wedges: Int32
        var axis: SIMD2<Float>
        var spin: Float
        var low: Float
    }

    /// Kept once built; rebuilding it would slow every open.
    private static let pipeline = PickerGPU.shared.pipeline(source, vertex: "fan_vertex", fragment: "fan_fragment")

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float2 size;       // drawable, pixels
        float2 hub;        // pixels, top-left origin
        float lineWidth;   // pixels
        float lineAlpha;
        int wedges;
        float2 axis;       // the way the fan faces, y up
        float spin;        // how far the fan has turned on its way out
        float low;         // nothing is drawn before this angle
    };

    vertex float4 fan_vertex(uint id [[vertex_id]]) {
        float2 p = float2((id << 1) & 2, id & 2);
        return float4(p * 2.0 - 1.0, 0.0, 1.0);
    }

    fragment float4 fan_fragment(float4 position [[position]],
                                 constant Uniforms &u [[buffer(0)]],
                                 constant float *angles [[buffer(1)]],
                                 constant float2 *uvScale [[buffer(2)]],
                                 array<texture2d<float>, 21> images [[texture(0)]]) {
        float2 v = position.xy - u.hub;
        float r = length(v);
        float2 w = float2(v.x, -v.y);
        float theta = atan2(w.x * u.axis.y - w.y * u.axis.x, dot(w, u.axis)) - u.spin;
        int n = u.wedges;

        // Anti-aliased coverage of the whole fan.
        float outside = max(max(angles[0], u.low) - theta, theta - angles[n]);
        float coverage = saturate(0.5 - r * sin(clamp(outside, -1.5, 1.5)));
        if (coverage <= 0.0) return float4(0.0);

        int j = 0;
        while (j < n - 1 && theta >= angles[j + 1]) j++;

        constexpr sampler s(address::clamp_to_edge, filter::linear);
        float2 uv = (position.xy / u.size - 0.5) * uvScale[j] + 0.5;
        float3 color = images[j].sample(s, uv, level(0)).rgb;

        float edge = min(abs(theta - angles[j]), abs(theta - angles[j + 1]));
        // All the way round, the two ends meet and want a divider too.
        if (angles[0] <= -M_PI_F && angles[n] >= M_PI_F) edge = min(edge, M_PI_F - abs(theta));
        float line = saturate(u.lineWidth * 0.5 + 0.5 - r * sin(min(edge, 1.5))) * u.lineAlpha;
        color = mix(color, float3(0.92), line);
        return float4(color, 1.0) * coverage;   // premultiplied
    }
    """

    let layer = CALayer()
    private let metal = PickerGPU.shared.makeLayer()
    private let blob = HubBlob()
    var chrome: ChromeView? { blob.view }
    /// Lags behind the blob while the hub is dragged.
    private var tail: CGPoint?
    private let gpu = PickerGPU.shared
    /// Holding the bitmap keeps its identity from being reused while cached.
    private var textures: [ObjectIdentifier: (bitmap: Bitmap, texture: MTLTexture)] = [:]
    private var layout: FanLayout?
    private var hub: FanHub?

    init() {
        layer.addSublayer(metal)
    }

    func item(at point: CGPoint) -> Int? {
        guard let hub else { return nil }
        return layout?.item(atAngle: Float(hub.angle(to: point)))
    }

    func wanted(at item: Int, count: Int, size: CGSize) -> [Int] {
        Array(item - FanLayout.reach...item + FanLayout.reach)
    }

    func render(_ state: PickerState, images: PickerImages) -> Bool {
        // The springs drive everything; Core Animation mustn't add its own easing.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let hub = state.fan
        self.hub = hub
        let pixels = CGSize(width: state.size.width * state.scale, height: state.size.height * state.scale)
        if metal.drawableSize != pixels {
            metal.frame = CGRect(origin: .zero, size: state.size)
            metal.contentsScale = state.scale
            metal.drawableSize = pixels
        }

        let layout = FanLayout(scroll: state.scroll, open: state.open, expand: state.expand,
                               spread: hub.spread, cover: hub.cover(in: state.size))
        self.layout = layout

        let focused = Int(state.scroll.rounded())
        let center = hub.badgeCenter(in: state.size, diameter: HubBlob.diameter)
        var drag = tail ?? center
        let follow = state.still ? 1 : min(1, CGFloat(state.dt) * 14)
        drag = CGPoint(x: drag.x + (center.x - drag.x) * follow, y: drag.y + (center.y - drag.y) * follow)
        // Never so far that the droplet comes away from the disc.
        let far = hypot(drag.x - center.x, drag.y - center.y), limit = HubBlob.diameter * 0.62
        if far > limit {
            drag = CGPoint(x: center.x + (drag.x - center.x) * limit / far, y: center.y + (drag.y - center.y) * limit / far)
        }
        let trailing = hypot(center.x - drag.x, center.y - drag.y) > 2
        tail = trailing ? drag : center
        // It draws back into the hub as the fan turns away.
        let size = max(0, min(1, state.open)) * (1 - state.expand) * max(0, 1 - state.spin * 2.2)
        blob.show(center: center, tail: tail!, in: state.size, index: images.index(focused), count: images.items.count,
                  favorite: state.favorites.contains(images.wallpaper(focused).url.path),
                  palette: state.palette, size: CGFloat(size), scale: state.scale)

        var needsAnotherFrame = trailing
        var used: Set<ObjectIdentifier> = []
        var bound: [MTLTexture] = []
        var scales: [SIMD2<Float>] = []
        let viewAspect = Float(pixels.width / pixels.height)
        var uploadedLarge = false

        for item in layout.items {
            var bitmap = images.best(item)
            // A screen-sized upload costs a few ms, so allow one per frame.
            if let large = bitmap, large.width > ThumbnailCache.thumbPixels, textures[ObjectIdentifier(large)] == nil {
                if uploadedLarge {
                    // Meanwhile the half-size one, if it's already on the GPU.
                    bitmap = images.card(item, size: images.halfSize)
                        .flatMap { textures[ObjectIdentifier($0)] == nil ? nil : $0 } ?? images.thumb(item)
                    needsAnotherFrame = true
                } else {
                    uploadedLarge = true
                }
            }
            guard let bitmap, let texture = texture(for: bitmap) else {
                bound.append(gpu.placeholder)
                scales.append(SIMD2(1, 1))
                continue
            }
            used.insert(ObjectIdentifier(bitmap))
            bound.append(texture)
            // Aspect-fill the screen, the same way the desktop will show it.
            let aspect = Float(bitmap.width) / Float(bitmap.height)
            scales.append(viewAspect > aspect ? SIMD2(1, aspect / viewAspect) : SIMD2(viewAspect / aspect, 1))
        }
        textures = textures.filter { used.contains($0.key) }

        guard let drawable = metal.nextDrawable(), let commands = gpu.queue.makeCommandBuffer() else { return true }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return true }

        // Turning out of the way: far enough to clear every corner it covers.
        let cover = min(hub.cover(in: state.size), .pi) + 0.02

        var uniforms = Uniforms(
            size: SIMD2(Float(pixels.width), Float(pixels.height)),
            // Metal counts from the top, views from the bottom.
            hub: SIMD2(Float(hub.point.x * state.scale), Float((state.size.height - hub.point.y) * state.scale)),
            lineWidth: Float(state.scale),
            lineAlpha: Float(0.75 * (1 - state.expand)),
            wedges: Int32(layout.items.count),
            axis: SIMD2(Float(cos(hub.facing)), Float(sin(hub.facing))),
            spin: Float(state.spin * (2 * cover + 0.04)),
            low: state.spin > 0 ? Float(-cover) : -10)
        encoder.setRenderPipelineState(Self.pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        layout.boundaries.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 1) }
        scales.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 2) }
        encoder.setFragmentTextures(bound, range: 0..<bound.count)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
        return needsAnotherFrame
    }

    private func texture(for bitmap: Bitmap) -> MTLTexture? {
        let key = ObjectIdentifier(bitmap)
        if let hit = textures[key] { return hit.texture }
        guard let texture = gpu.texture(bitmap) else { return nil }
        textures[key] = (bitmap, texture)
        return texture
    }
}
