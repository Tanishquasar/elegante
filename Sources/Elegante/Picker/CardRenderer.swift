import Metal
import QuartzCore
import simd

/// Draws any card layout in one pass: rounded cards with a soft shadow and a
/// hairline of light along the edge, as glass has.
final class CardRenderer: PickerScene {
    private struct Uniforms {
        var size: SIMD2<Float>   // pixels
        var scale: Float
        var count: Int32
    }

    private struct Instance {
        var center: SIMD2<Float>  // points, top-left origin
        var half: SIMD2<Float>
        var uvScale: SIMD2<Float>
        var radius: Float
        var angle: Float
        var taper: Float
        var alpha: Float
        var dim: Float
        var rim: Float
        /// 0 once a card fills the screen.
        var hair: Float
    }

    private static let pipeline = PickerGPU.shared.pipeline(source, vertex: "cards_vertex", fragment: "cards_fragment")
    private static let limit = 31

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms { float2 size; float scale; int count; };
    struct Card {
        float2 center; float2 extent; float2 uvScale;
        float radius; float angle; float taper; float alpha; float dim; float rim; float hair;
    };

    vertex float4 cards_vertex(uint id [[vertex_id]]) {
        float2 p = float2((id << 1) & 2, id & 2);
        return float4(p * 2.0 - 1.0, 0.0, 1.0);
    }

    // Into a card's own frame: x right, y down.
    static float2 local(float2 p, constant Card &c) {
        float2 v = p - c.center;
        float s = sin(c.angle), k = cos(c.angle);
        float2 q = float2(v.x * k - v.y * s, v.x * s + v.y * k);
        q.x /= 1.0 + c.taper * 0.5 * clamp(q.y / c.extent.y, -1.0, 1.0);
        return q;
    }

    static float outline(float2 q, constant Card &c) {
        float r = min(c.radius, min(c.extent.x, c.extent.y));
        float2 d = abs(q) - c.extent + r;
        return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - r;
    }

    fragment float4 cards_fragment(float4 position [[position]], constant Uniforms &u [[buffer(0)]],
                                   constant Card *cards [[buffer(1)]],
                                   array<texture2d<float>, 31> images [[texture(0)]]) {
        constexpr sampler s(address::clamp_to_edge, filter::linear);
        float2 p = position.xy / u.scale;
        float4 out = float4(0.0);
        for (int i = 0; i < u.count; i++) {
            constant Card &c = cards[i];
            float2 q = local(p, c);
            float d = outline(q, c);
            if (d > 40.0) continue;
            float shade = 0.32 * exp(-max(d, 0.0) / 11.0) * c.alpha * saturate(d * u.scale + 0.5);
            out = out * (1.0 - shade) + float4(0.0, 0.0, 0.0, shade);
            float a = saturate(0.5 - d * u.scale) * c.alpha;
            if (a <= 0.0) continue;
            float2 uv = q / (2.0 * c.extent) * c.uvScale + 0.5;
            float3 color = images[i].sample(s, uv, level(0)).rgb * (1.0 - c.dim);
            // A faint hairline on every card, brighter and wider on the focus.
            color = mix(color, float3(1.0), max(0.2 * saturate((d + 1.0) * u.scale) * c.hair,
                                                0.85 * saturate((d + 2.0) * u.scale) * c.rim));
            out = out * (1.0 - a) + float4(color, 1.0) * a;
        }
        return out;
    }
    """

    let layer = CALayer()
    private let metal = PickerGPU.shared.makeLayer()
    private let gpu = PickerGPU.shared
    private var textures: [ObjectIdentifier: (bitmap: Bitmap, texture: MTLTexture)] = [:]
    private var cards: [Card] = []
    let layout: CardLayout

    init(_ layout: CardLayout) {
        self.layout = layout
        layer.addSublayer(metal)
    }

    func wanted(at item: Int, count: Int, size: CGSize) -> [Int] {
        layout.wanted(at: item, count: count, size: size)
    }

    /// The topmost card under a point.
    func item(at point: CGPoint) -> Int? {
        cards.reversed().first { $0.alpha > 0.4 && $0.contains(point) }?.item
    }

    func render(_ state: PickerState, images: PickerImages) -> Bool {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let pixels = CGSize(width: state.size.width * state.scale, height: state.size.height * state.scale)
        layer.frame = CGRect(origin: .zero, size: state.size)
        if metal.drawableSize != pixels {
            metal.frame = CGRect(origin: .zero, size: state.size)
            metal.contentsScale = state.scale
            metal.drawableSize = pixels
        }

        let count = images.items.count
        let context = CardContext(scroll: state.scroll, target: state.target, count: count,
                                  size: state.size, velocity: state.velocity, dt: state.dt, still: state.still)
        let focus = Int(state.scroll.rounded())
        var cards = layout.cards(context)
        let expand = CGFloat(state.expand)
        let open = CGFloat(max(0, min(1.2, state.open)))
        let home = CGPoint(x: state.size.width / 2, y: state.size.height / 2)
        for i in cards.indices {
            var card = cards[i]
            // Drops out of one in the middle, the focus first.
            let late = min(0.4, 0.07 * CGFloat(abs(Double(card.item) - state.scroll)))
            let p = max(0, min(1.06, (open - late) / (1 - late)))
            if !state.still && p != 1 {
                card.center = CGPoint(x: home.x + (card.center.x - home.x) * p, y: home.y + (card.center.y - home.y) * p)
                let grow = 0.25 + 0.75 * p
                card.size = CGSize(width: card.size.width * grow, height: card.size.height * grow)
                card.angle *= p
            }
            card.alpha *= min(1, max(0, (state.still ? open : p * 2)))
            if expand > 0 {
                if card.item == focus {
                    let full = state.size
                    card.center = CGPoint(x: card.center.x + (home.x - card.center.x) * expand,
                                          y: card.center.y + (home.y - card.center.y) * expand)
                    card.size = CGSize(width: card.size.width + (full.width - card.size.width) * expand,
                                       height: card.size.height + (full.height - card.size.height) * expand)
                    card.radius *= 1 - expand
                    card.angle *= 1 - expand
                    card.taper *= 1 - expand
                    card.dim *= 1 - expand
                    card.alpha = 1
                    card.depth = 1000
                } else {
                    card.alpha *= 1 - expand
                }
            }
            cards[i] = card
        }
        cards = Array(cards.filter { $0.alpha > 0.005 }.sorted { $0.depth < $1.depth }.suffix(Self.limit))
        self.cards = cards

        var instances: [Instance] = []
        var bound: [MTLTexture] = []
        var used: Set<ObjectIdentifier> = []
        var again = false
        var uploadedLarge = false
        for card in cards {
            let full = card.item == focus && expand >= 0.999
            let near = abs(card.item - state.target) <= 2
            var bitmap = full ? images.screenImage(card.item)
                : near ? images.card(card.item, size: images.halfSize) ?? images.thumb(card.item)
                : images.thumb(card.item)
            if card.item == focus && expand > 0 { bitmap = images.screenImage(card.item) ?? bitmap }
            if bitmap == nil { bitmap = images.thumb(card.item) }
            // A large upload costs a few ms, so allow one per frame.
            if let large = bitmap, large.width > ThumbnailCache.thumbPixels, textures[ObjectIdentifier(large)] == nil {
                if uploadedLarge {
                    bitmap = images.thumb(card.item) ?? large
                    again = true
                } else {
                    uploadedLarge = true
                }
            }
            var texture = gpu.placeholder
            var aspect = Float(card.size.width / max(1, card.size.height))
            if let bitmap, let uploaded = self.texture(for: bitmap) {
                used.insert(ObjectIdentifier(bitmap))
                texture = uploaded
                aspect = Float(bitmap.width) / Float(bitmap.height)
            }
            bound.append(texture)
            let shape = Float(card.size.width / max(1, card.size.height))
            instances.append(Instance(
                center: SIMD2(Float(card.center.x), Float(state.size.height - card.center.y)),
                half: SIMD2(Float(card.size.width / 2), Float(card.size.height / 2)),
                uvScale: shape > aspect ? SIMD2(1, aspect / shape) : SIMD2(shape / aspect, 1),
                radius: Float(card.radius), angle: Float(card.angle), taper: Float(card.taper),
                alpha: Float(card.alpha), dim: Float(card.dim),
                rim: Float(card.item == focus ? max(0, 1 - abs(Double(card.item) - state.scroll) * 2) * Double(1 - expand) : 0),
                hair: Float(1 - expand)))
        }
        textures = textures.filter { used.contains($0.key) }

        guard let drawable = metal.nextDrawable(), let commands = gpu.queue.makeCommandBuffer() else { return true }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return true }
        var uniforms = Uniforms(
            size: SIMD2(Float(pixels.width), Float(pixels.height)), scale: Float(state.scale),
            count: Int32(instances.count))
        encoder.setRenderPipelineState(Self.pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        if !instances.isEmpty {
            instances.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 1) }
            encoder.setFragmentTextures(bound, range: 0..<bound.count)
            encoder.setFragmentTextures(Array(repeating: gpu.placeholder, count: Self.limit - bound.count),
                                        range: bound.count..<Self.limit)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
        return again || layout.isMoving
    }

    private func texture(for bitmap: Bitmap) -> MTLTexture? {
        let key = ObjectIdentifier(bitmap)
        if let hit = textures[key] { return hit.texture }
        guard let texture = gpu.texture(bitmap) else { return nil }
        textures[key] = (bitmap, texture)
        return texture
    }
}
