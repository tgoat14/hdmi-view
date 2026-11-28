import SwiftUI
import MetalKit
import CoreVideo
import QuartzCore

// A single retained frame. Capture replaces this slot, never appending to a queue.
final class FrameMailbox: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: CVPixelBuffer?
    private var arrival = 0.0
    private var serial: UInt64 = 0
    private var consumed: UInt64 = 0
    var incoming = 0; var rendered = 0; var dropped = 0
    var processingMS = 0.0; var ageMS = 0.0
    var dimensions = "—"
    func put(_ frame: CVPixelBuffer) {
        lock.lock(); defer { lock.unlock() }
        if serial != consumed { dropped += 1 }
        buffer = frame; arrival = CACurrentMediaTime(); serial += 1; incoming += 1
        dimensions = "\(CVPixelBufferGetWidth(frame)) × \(CVPixelBufferGetHeight(frame))"
    }
    func take() -> (CVPixelBuffer, Double, UInt64)? {
        lock.lock(); defer { lock.unlock() }
        guard let buffer, serial != consumed else { return nil }; consumed = serial
        return (buffer, arrival, serial)
    }
    func record(start: Double, arrival: Double) { lock.lock(); rendered += 1; processingMS = (CACurrentMediaTime() - start)*1000; ageMS = (CACurrentMediaTime()-arrival)*1000; lock.unlock() }
    func drop() { lock.lock(); dropped += 1; lock.unlock() }
    func clear() { lock.lock(); buffer = nil; consumed = serial; lock.unlock() }
    func snapshot() -> (Int, Int, Int, String, Double, Double) { lock.lock(); defer { lock.unlock() }; return (incoming, rendered, dropped, dimensions, processingMS, ageMS) }
}

struct MetalSurface: NSViewRepresentable {
    let mailbox: FrameMailbox
    let aspect: String
    let mode: String
    let active: Bool
    func makeCoordinator() -> VideoRenderer { VideoRenderer(mailbox: mailbox) }
    func makeNSView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator.device)
        view.clearColor = MTLClearColorMake(0,0,0,1); view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true; view.preferredFramesPerSecond = 60
        view.delegate = context.coordinator; context.coordinator.configure(view, mode: mode)
        return view
    }
    func updateNSView(_ view: MTKView, context: Context) { context.coordinator.aspect = aspect; context.coordinator.configure(view, mode: mode); view.isPaused = !active }
}

final class VideoRenderer: NSObject, MTKViewDelegate {
    let device = MTLCreateSystemDefaultDevice()
    let mailbox: FrameMailbox
    var aspect = "Fit"
    private var cache: CVMetalTextureCache!
    private var queue: MTLCommandQueue!
    var pipeline: MTLRenderPipelineState!
    private let inFlight = DispatchSemaphore(value: 1)
    private(set) var failure: String?
    init(mailbox: FrameMailbox) {
        self.mailbox = mailbox; super.init()
        guard let device else { failure = "Metal is unavailable on this Mac."; return }
        queue = device.makeCommandQueue(); CVMetalTextureCacheCreate(nil,nil,device,nil,&cache)
        let shader = """
        #include <metal_stdlib>
        using namespace metal;
        struct V { float4 position [[position]]; float2 uv; };
        vertex V vertexMain(uint id [[vertex_id]], constant float2 &scale [[buffer(0)]]) {
            float2 p[4] = {float2(-1,-1),float2(1,-1),float2(-1,1),float2(1,1)};
            V o; o.position=float4(p[id]*scale,0,1); o.uv=float2((p[id].x+1)*0.5,(1-p[id].y)*0.5); return o;
        }
        fragment float4 fragmentMain(V v [[stage_in]], texture2d<float> y [[texture(0)]], texture2d<float> uv [[texture(1)]], constant float4 &conversion [[buffer(0)]]) {
            constexpr sampler s(filter::linear, address::clamp_to_edge);
            float l=(y.sample(s,v.uv).r-conversion.x)*conversion.y;
            float2 c=(uv.sample(s,v.uv).rg-float2(128.0/255.0))*conversion.z;
            float kr=conversion.w; float kb=kr>0.25 ? 0.114 : 0.0722; float kg=1-kr-kb;
            return float4(l+2*(1-kr)*c.y,l-2*kb*(1-kb)/kg*c.x-2*kr*(1-kr)/kg*c.y,l+2*(1-kb)*c.x,1);
        }
        """
        do {
            let lib = try device.makeLibrary(source: shader, options: nil)
            let desc = MTLRenderPipelineDescriptor(); desc.vertexFunction = lib.makeFunction(name: "vertexMain"); desc.fragmentFunction = lib.makeFunction(name: "fragmentMain"); desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try device.makeRenderPipelineState(descriptor: desc)
        } catch { failure = error.localizedDescription; NSLog("Metal setup failed: %@", error.localizedDescription) }
    }
    func configure(_ view: MTKView, mode: String) {
        if let layer = view.layer as? CAMetalLayer { layer.maximumDrawableCount = 2; layer.allowsNextDrawableTimeout = true; layer.displaySyncEnabled = mode != "Lowest Latency" }
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        guard pipeline != nil, inFlight.wait(timeout: .now()) == .success else { return }
        guard let (frame, arrival, _) = mailbox.take() else { inFlight.signal(); return }
        let start = CACurrentMediaTime()
        guard CVPixelBufferGetPlaneCount(frame) == 2 else { mailbox.drop(); inFlight.signal(); return }
        var yRef: CVMetalTexture?; var uvRef: CVMetalTexture?
        let w=CVPixelBufferGetWidth(frame), h=CVPixelBufferGetHeight(frame)
        CVMetalTextureCacheCreateTextureFromImage(nil,cache,frame,nil,.r8Unorm,w,h,0,&yRef)
        CVMetalTextureCacheCreateTextureFromImage(nil,cache,frame,nil,.rg8Unorm,w/2,h/2,1,&uvRef)
        guard let yRef, let uvRef, let y=CVMetalTextureGetTexture(yRef), let uv=CVMetalTextureGetTexture(uvRef), let drawable=view.currentDrawable, let pass=view.currentRenderPassDescriptor, let command=queue.makeCommandBuffer(), let encoder=command.makeRenderCommandEncoder(descriptor: pass) else { mailbox.drop(); inFlight.signal(); return }
        let source=Float(w)/Float(h), target=Float(view.drawableSize.width/max(1,view.drawableSize.height))
        var scale=SIMD2<Float>(1,1)
        if aspect == "Fit" { scale = source > target ? SIMD2(1,target/source) : SIMD2(source/target,1) }
        if aspect == "Fill" { scale = source > target ? SIMD2(source/target,1) : SIMD2(1,target/source) }
        let full=CVPixelBufferGetPixelFormatType(frame) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        let matrix=CVBufferCopyAttachment(frame,kCVImageBufferYCbCrMatrixKey,nil) as? String
        var conversion=SIMD4<Float>(full ? 0 : 16/255, full ? 1 : 255/219, full ? 1 : 255/224, matrix == (kCVImageBufferYCbCrMatrix_ITU_R_601_4 as String) ? 0.299 : 0.2126)
        encoder.setRenderPipelineState(pipeline); encoder.setVertexBytes(&scale,length:MemoryLayout.size(ofValue:scale),index:0)
        encoder.setFragmentTexture(y,index:0); encoder.setFragmentTexture(uv,index:1); encoder.setFragmentBytes(&conversion,length:MemoryLayout.size(ofValue:conversion),index:0)
        encoder.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4); encoder.endEncoding(); command.present(drawable)
        command.addCompletedHandler { [self, frame, yRef, uvRef] _ in
            _ = (frame,yRef,uvRef); mailbox.record(start:start,arrival:arrival); inFlight.signal()
        }; command.commit()
    }
}
