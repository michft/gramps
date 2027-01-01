// SPDX-License-Identifier: GPL-2.0-or-later
import MetalKit
import SwiftUI

// Matching Swift and Metal layouts. Each instance covers just the bounding box
// of one rounded rectangle, connector or annular sector in chart coordinates.
struct ChartPrimitive {
    var bounds: SIMD4<Float>
    var color: SIMD4<Float>
    var shape: SIMD4<Float>
    var polar: SIMD4<Float>

    init(_ box: CGRect, color: SIMD4<Float>, radius: CGFloat = 0,
         border: Float = 0, sector: SIMD4<Float> = .zero, polar: SIMD4<Float> = .zero) {
        bounds = .init(Float(box.minX), Float(box.minY), Float(box.width), Float(box.height))
        self.color = color
        shape = polar.w > 0 ? sector : .init(Float(radius), border, 0, 0)
        self.polar = polar
    }
}

@MainActor
final class ChartGPU {
    static let shared = MTLCreateSystemDefaultDevice().flatMap { ChartGPU($0) }
    let device: MTLDevice
    let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState

    private init?(_ device: MTLDevice) {
        guard let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        do {
            let library = try device.makeLibrary(source: Self.shader, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "chartVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "chartFragment")
            let target = descriptor.colorAttachments[0]!
            target.pixelFormat = .bgra8Unorm
            target.isBlendingEnabled = true
            target.sourceRGBBlendFactor = .sourceAlpha
            target.destinationRGBBlendFactor = .oneMinusSourceAlpha
            target.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            NSLog("Kinledger Metal pipeline: %@", error.localizedDescription)
            return nil
        }
    }

    func render(_ items: [ChartPrimitive], transform: SIMD4<Float>, viewport: CGSize,
                pass: MTLRenderPassDescriptor) -> MTLCommandBuffer? {
        guard viewport.width > 0, viewport.height > 0,
              let command = queue.makeCommandBuffer(),
              let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(pipeline)
        var camera = transform
        var size = SIMD2(Float(viewport.width), Float(viewport.height))
        encoder.setVertexBytes(&camera, length: 16, index: 1)
        encoder.setVertexBytes(&size, length: 8, index: 2)
        // setVertexBytes accepts up to 4 KiB. Metal owns the transient copy.
        items.withUnsafeBytes { bytes in
            let stride = MemoryLayout<ChartPrimitive>.stride
            var start = 0
            while start < items.count {
                let count = min(4096 / stride, items.count - start)
                encoder.setVertexBytes(bytes.baseAddress!.advanced(by: start * stride),
                                       length: count * stride, index: 0)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4,
                                       instanceCount: count)
                start += count
            }
        }
        encoder.endEncoding()
        return command
    }

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Item { float4 box, color, shape, polar; };
    struct Vertex {
        float4 position [[position]];
        float2 point;
        float4 box, color, shape, polar;
    };
    vertex Vertex chartVertex(uint v [[vertex_id]], uint i [[instance_id]],
                              constant Item *items [[buffer(0)]],
                              constant float4 &camera [[buffer(1)]],
                              constant float2 &viewport [[buffer(2)]]) {
        Item item = items[i];
        float2 corner = float2(v & 1, v >> 1);
        float2 p = item.box.xy + corner * item.box.zw + (corner * 2 - 1) / camera.z;
        float2 clip = (p * camera.z + camera.xy) / viewport * float2(2,-2) + float2(-1,1);
        return {float4(clip,0,1), p, item.box, item.color, item.shape, item.polar};
    }
    fragment float4 chartFragment(Vertex in [[stage_in]]) {
        float pixel = max(fwidth(in.point.x), 0.0001f);
        float dist;
        float3 rgb = in.color.rgb;
        if (in.polar.w > 0) {
            float2 p = in.point - in.polar.xy;
            float radius = length(p);
            float angle = atan2(p.y, p.x) - in.shape.x;
            angle -= floor(angle / (2*M_PI_F)) * (2*M_PI_F);
            dist = max(in.polar.z - radius, radius - in.polar.w);
            if (in.shape.y < 2*M_PI_F - 0.00001f) {
                float gap = angle > in.shape.y ? min(angle - in.shape.y, 2*M_PI_F - angle)
                                               : -min(angle, in.shape.y - angle);
                dist = max(dist, gap * radius + 0.65f * pixel);
            }
        } else {
            float2 halfSize = in.box.zw * 0.5f;
            float2 q = abs(in.point - in.box.xy - halfSize) - halfSize + in.shape.x;
            dist = length(max(q, 0.0f)) + min(max(q.x,q.y),0.0f) - in.shape.x;
            rgb *= 1 - in.shape.y * smoothstep(-2*pixel, -pixel, dist);
        }
        return float4(rgb, in.color.a * (1 - smoothstep(-pixel*0.5f, pixel*0.5f, dist)));
    }
    """
}

final class ChartSurface: MTKView {
    var items: [ChartPrimitive] = []
    var camera = SIMD4<Float>.zero
    var pan: (CGSize) -> Void = { _ in }

    #if os(macOS)
    override func scrollWheel(with event: NSEvent) {
        let factor: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 18
        pan(CGSize(width: event.scrollingDeltaX * factor, height: event.scrollingDeltaY * factor))
    }
    #endif

    override func draw(_ rect: CGRect) {
        guard let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let command = ChartGPU.shared?.render(items, transform: camera,
                    viewport: bounds.size, pass: pass) else { return }
        command.present(drawable)
        command.commit()
    }
}

#if os(macOS)
typealias ChartHost = NSViewRepresentable
#else
typealias ChartHost = UIViewRepresentable
#endif

struct MetalChart: ChartHost {
    let gpu: ChartGPU
    let items: [ChartPrimitive]
    let camera: SIMD4<Float>
    let dark: Bool
    let pan: (CGSize) -> Void

    private func makeSurface() -> ChartSurface {
        let surface = ChartSurface(frame: .zero, device: gpu.device)
        surface.isPaused = true
        surface.enableSetNeedsDisplay = true
        return surface
    }

    private func update(_ surface: ChartSurface) {
        surface.clearColor = dark ? MTLClearColorMake(0.095, 0.1, 0.115, 1)
                                  : MTLClearColorMake(0.966, 0.973, 0.986, 1)
        surface.items = items
        surface.camera = camera
        surface.pan = pan
        #if os(macOS)
        surface.needsDisplay = true
        #else
        surface.setNeedsDisplay()
        #endif
    }

    #if os(macOS)
    func makeNSView(context: Context) -> ChartSurface { makeSurface() }
    func updateNSView(_ view: ChartSurface, context: Context) { update(view) }
    #else
    func makeUIView(context: Context) -> ChartSurface { makeSurface() }
    func updateUIView(_ view: ChartSurface, context: Context) { update(view) }
    #endif
}
