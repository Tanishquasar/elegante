import AppKit
import Metal
import QuartzCore
import simd

/// The theme picker: one blade per theme, each showing its slice of the screen
/// recolored. The GPU grades a single copy of the wallpaper, so every blade is
/// sharp and only one image is held.
final class PinwheelRenderer: PickerScene {
    private struct Uniforms {
        var size: SIMD2<Float>
        var hub: SIMD2<Float>
        var uvScale: SIMD2<Float>
        var radius: Float
        var twist: Float
        var spin: Float
        var reveal: Float
        var lineWidth: Float
        var lineAlpha: Float
        var focusMiddle: Float
        var focusHalf: Float
        var focus: Int32
        var blades: Int32
        var custom: Int32
        var split: Float      // pixels
        var splitAlpha: Float
        var slant: Float
    }

    private static let pipeline = PickerGPU.shared.pipeline(source, vertex: "pinwheel_vertex", fragment: "pinwheel_fragment")

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float2 size;       // drawable, pixels
        float2 hub;        // pixels, top-left origin
        float2 uvScale;    // aspect fill
        float radius;      // hub to corner
        float twist;
        float spin;
        float reveal;      // radius drawn so far
        float lineWidth;
        float lineAlpha;
        float focusMiddle;
        float focusHalf;   // reaches pi when the focus takes the screen
        int focus;
        int blades;
        int custom;        // the focused blade uses its own grade
        float split;       // left of this shows the untouched picture
        float splitAlpha;
        float slant;
    };

    vertex float4 pinwheel_vertex(uint id [[vertex_id]]) {
        float2 p = float2((id << 1) & 2, id & 2);
        return float4(p * 2.0 - 1.0, 0.0, 1.0);
    }

    fragment float4 pinwheel_fragment(float4 position [[position]],
                                      constant Uniforms &u [[buffer(0)]],
                                      constant float *angles [[buffer(1)]],
                                      texture2d<float> image [[texture(0)]],
                                      array<texture3d<float>, 24> grades [[texture(1)]],
                                      texture3d<float> custom [[texture(25)]]) {
        const float turn = 2.0 * M_PI_F;
        float2 v = position.xy - u.hub;
        float r = length(v);
        float coverage = saturate(u.reveal - r + 0.5);
        if (coverage <= 0.0) return float4(0.0);

        float theta = fract((atan2(v.x, -v.y) - u.spin - u.twist * r / u.radius) / turn) * turn;
        int n = u.blades;
        int j = 0;
        while (j < n - 1 && theta >= angles[j + 1]) j++;

        // Shortest way around to the middle of the focused blade.
        float fromFocus = abs(fract((theta - u.focusMiddle) / turn + 0.5) - 0.5) * turn;
        bool focused = fromFocus < u.focusHalf;
        float edge;
        if (focused) {
            j = u.focus;
            edge = u.focusHalf - fromFocus;
        } else {
            edge = min(min(theta - angles[j], angles[j + 1] - theta), fromFocus - u.focusHalf);
        }

        constexpr sampler s(address::clamp_to_edge, filter::linear);
        float2 uv = (position.xy / u.size - 0.5) * u.uvScale + 0.5;
        float3 original = image.sample(s, uv, level(0)).rgb;
        // Sample between the centers of the end texels.
        float3 at = original.bgr * (32.0 / 33.0) + 0.5 / 33.0;
        float3 color = (u.custom != 0 && j == u.focus) ? custom.sample(s, at, level(0)).rgb
                                                       : grades[j].sample(s, at, level(0)).rgb;

        float line = saturate(u.lineWidth * 0.5 + 0.5 - r * sin(clamp(edge, 0.0, 1.5))) * u.lineAlpha;
        color = mix(color, float3(0.92), line);
        // A heavier rim picks out the focused blade.
        float rim = r * sin(min(abs(fromFocus - u.focusHalf), 1.5));
        color = mix(color, float3(1.0), saturate(u.lineWidth * 1.75 + 0.5 - rim) * (u.lineAlpha / 0.75));
        if (u.splitAlpha > 0.0) {
            // A slanted before and after.
            float side = position.x - (u.split - (position.y - u.size.y * 0.5) * u.slant);
            color = mix(original, color, saturate(side + 0.5));
            color = mix(color, float3(0.92), saturate(u.lineWidth + 0.5 - abs(side)) * u.splitAlpha);
        }
        return float4(color, 1.0) * coverage;   // premultiplied
    }
    """

    let layer = CALayer()
    private let metal = PickerGPU.shared.makeLayer()
    private let hub = PinwheelHub()
    private let pane = GlassPane(radius: PinwheelHub.diameter / 2)
    let chrome: ChromeView? = ChromeView()
    private let gpu = PickerGPU.shared
    private var grades: [MTLTexture] = []
    /// The adjusted grade of the focused blade, baked as it changes.
    private var custom: (grade: Grade, texture: MTLTexture)?
    private var baking: Grade?
    private let bakery = DispatchQueue(label: "elegante.grade", qos: .userInteractive)
    private let bakedLock = NSLock()
    private var baked: (grade: Grade, table: ColorGrade)?
    private var image: (bitmap: Bitmap, texture: MTLTexture)?
    private var layout: PinwheelLayout?
    private var size = CGSize.zero
    private var scroll = 0.0

    init() {
        layer.addSublayer(metal)
        pane.canvas.addSublayer(hub)
        chrome!.addSubview(pane)
        chrome!.isHidden = true // until the first frame places it
    }

    func item(at point: CGPoint) -> Int? {
        guard let layout else { return nil }
        let center = PinwheelLayout.hub(in: size)
        guard hypot(point.x - center.x, point.y - center.y) > PinwheelHub.diameter / 2 else { return nil }
        let count = layout.boundaries.count - 1
        let blade = layout.blade(at: point, in: size)
        // The equivalent item number nearest to where we are, so it turns the short way.
        let turns = ((scroll - Double(blade)) / Double(count)).rounded()
        return blade + Int(turns) * count
    }

    func wanted(at item: Int, count: Int, size: CGSize) -> [Int] { [item] }

    func render(_ state: PickerState, images: PickerImages) -> Bool {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let pixels = CGSize(width: state.size.width * state.scale, height: state.size.height * state.scale)
        if metal.drawableSize != pixels {
            metal.frame = CGRect(origin: .zero, size: state.size)
            metal.contentsScale = state.scale
            metal.drawableSize = pixels
        }
        guard let drawable = metal.nextDrawable(), let commands = gpu.queue.makeCommandBuffer() else { return true }
        draw(state, images: images, into: drawable.texture, commands: commands)
        commands.present(drawable)
        commands.commit()
        return baking != nil
    }

    /// Bakes off the main thread, one at a time and always toward the newest
    /// request, so dragging stays fluid.
    private func bake(_ wanted: Grade?) {
        bakedLock.lock()
        let ready = baked
        baked = nil
        bakedLock.unlock()
        if let ready {
            custom = (ready.grade, gpu.texture(ready.table))
            baking = nil
        }
        guard let wanted else {
            custom = nil
            return
        }
        guard baking == nil, custom?.grade != wanted else { return }
        baking = wanted
        bakery.async { [self] in
            let table = ColorGrade(wanted.theme, look: wanted.look)
            bakedLock.lock()
            baked = (wanted, table)
            bakedLock.unlock()
        }
    }

    /// Draws into any texture of the screen's pixel size, and updates the hub.
    func draw(_ state: PickerState, images: PickerImages, into target: MTLTexture, commands: MTLCommandBuffer) {
        size = state.size
        scroll = state.scroll
        let count = images.items.count
        if grades.count != count { grades = Self.grades(images.items.map(\.theme)) }

        let layout = PinwheelLayout(count: count, scroll: state.scroll)
        self.layout = layout

        // Every item is the same file; the themes are applied on the GPU.
        let original = Wallpaper(url: images.wallpaper(0).url)
        let bitmap = images.cache.screenImage(original, width: images.pixelWidth, height: images.pixelHeight)
            ?? images.cache.thumb(original)
        if let bitmap, bitmap !== image?.bitmap, let texture = gpu.texture(bitmap) { image = (bitmap, texture) }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        defer { encoder.endEncoding() }
        guard let image else { return }

        let width = Float(target.width), height = Float(target.height)
        let radius = Float(PinwheelLayout.radius(in: state.size) * state.scale)
        let aspect = Float(image.bitmap.width) / Float(image.bitmap.height), view = width / height
        bake(state.grade)
        let studio = Float(max(0, min(1, state.studio)))
        // The studio is the focused blade, opened out over the whole screen.
        let open = Float(state.open), expand = max(Float(state.expand), studio)
        let low = layout.boundaries[layout.focus], high = layout.boundaries[layout.focus + 1]
        var uniforms = Uniforms(
            size: SIMD2(width, height),
            hub: SIMD2(width / 2, height * Float(PinwheelLayout.hubDepth)),   // from the top
            uvScale: view > aspect ? SIMD2(1, aspect / view) : SIMD2(view / aspect, 1),
            radius: radius,
            twist: PinwheelLayout.twist * (1 - expand),
            // Upright, plus a spin into place that goes a little past and back.
            spin: layout.spin(in: state.size, twist: PinwheelLayout.twist * (1 - expand))
                - 1.6 * (1 - open) * (1 - 2 * open) * (1 - expand),
            reveal: max(0, open) * (radius + 2),
            lineWidth: Float(state.scale),
            lineAlpha: 0.75 * (1 - expand),
            focusMiddle: (low + high) / 2,
            focusHalf: (high - low) / 2 + (Float.pi + 0.01 - (high - low) / 2) * expand,
            focus: Int32(layout.focus),
            blades: Int32(count),
            // Outside the studio, never show another scheme's table while baking.
            custom: custom != nil && state.grade != nil && (studio > 0 || custom?.grade.theme == state.grade?.theme) ? 1 : 0,
            split: Float(state.split) * width,
            splitAlpha: studio,
            slant: Float(Studio.slant))

        encoder.setRenderPipelineState(Self.pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        layout.boundaries.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 1) }
        encoder.setFragmentTexture(image.texture, index: 0)
        encoder.setFragmentTextures(grades, range: 1..<(1 + grades.count))
        encoder.setFragmentTexture(custom?.texture ?? grades[0], index: 25)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        let theme = images.wallpaper(layout.focus).theme
        let d = PinwheelHub.diameter, center = PinwheelLayout.hub(in: state.size)
        chrome!.frame = CGRect(origin: .zero, size: state.size)
        chrome!.match(state.palette)
        pane.frame = CGRect(x: center.x - d / 2, y: center.y - d / 2, width: d, height: d)
        pane.tint = state.palette.fillColor
        hub.position = CGPoint(x: d / 2, y: d / 2)
        // Out of the way early, so only the picture finishes the move.
        chrome!.alphaValue = CGFloat(max(0, min(1, state.open)) * max(0, 1 - 2.5 * Double(expand)))
        chrome!.isHidden = chrome!.alphaValue < 0.005
        hub.show(name: theme?.name ?? "Original", kind: theme?.isLight == true ? "Light" : "Dark",
                 index: layout.focus, count: count, palette: state.palette, scale: state.scale)
        hub.showStrength(theme == nil ? nil : state.grade.map { CGFloat($0.look.strength) })
    }

    private static func grades(_ themes: [Theme?]) -> [MTLTexture] {
        var grades = [ColorGrade?](repeating: nil, count: themes.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: themes.count) { i in
            let grade = ColorGrade(themes[i])
            lock.lock()
            grades[i] = grade
            lock.unlock()
        }
        return grades.map { PickerGPU.shared.texture($0!) }
    }
}

/// The disc at the middle of the pinwheel naming the focused theme.
final class PinwheelHub: CALayer {
    static let diameter: CGFloat = 156

    private let title = CATextLayer()
    private let kind = CATextLayer()
    private let number = CATextLayer()
    private let hint = CATextLayer()
    private let ring = CAShapeLayer()

    override init() {
        super.init()
        let d = Self.diameter
        bounds = CGRect(x: 0, y: 0, width: d, height: d)
        place(kind, y: 101, height: 14, font: UI.font(11, .semibold))
        place(title, y: 67, height: 22, font: UI.font(15, .bold))
        place(number, y: 43, height: 14, font: .monospacedDigitSystemFont(ofSize: 10, weight: .semibold))
        place(hint, y: 21, height: 15, font: UI.font(11, .semibold))
        hint.string = "E  Studio"

        // Strength, clockwise from twelve o'clock.
        let path = CGMutablePath()
        path.addArc(center: CGPoint(x: d / 2, y: d / 2), radius: d / 2 - 4,
                    startAngle: .pi / 2, endAngle: -.pi * 1.5, clockwise: true)
        ring.path = path
        ring.fillColor = nil
        ring.lineWidth = 4
        ring.lineCap = .round
        ring.opacity = 0
        addSublayer(ring)
    }

    /// The ring appears once strength has been turned with ⌥-scroll.
    func showStrength(_ strength: CGFloat?) {
        ring.opacity = strength == nil ? 0 : 1
        ring.strokeEnd = strength ?? 1
        if let strength { number.string = "Strength \(Int((strength * 100).rounded()))" }
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }

    private func place(_ text: CATextLayer, y: CGFloat, height: CGFloat, font: NSFont) {
        text.frame = CGRect(x: 0, y: y, width: Self.diameter, height: height)
        text.font = font
        text.fontSize = font.pointSize
        text.alignmentMode = .center
        addSublayer(text)
    }

    func show(name: String, kind side: String, index: Int, count: Int, palette: UIPalette, scale: CGFloat) {
        for text in [title, kind, number, hint] {
            text.contentsScale = scale
            text.foregroundColor = text === title || text === hint ? palette.inkColor : palette.ink(0.7)
        }
        ring.strokeColor = palette.accentColor
        title.string = name
        kind.string = side
        number.string = "\(index + 1) / \(count)"
    }
}
