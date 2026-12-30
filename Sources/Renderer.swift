import Foundation
import MetalKit
import simd

enum RenderError: LocalizedError {
    case failure(String)
    var errorDescription: String? { if case let .failure(s) = self { return s }; return nil }
}
struct ProbeReport: Codable {
    let gpu: String
    let os: String
    let apple9: Bool
    let supportsRaytracing: Bool
    let supportsRaytracingFromRender: Bool
    var selfTestPassed = false
    var hitDistance: Float? = nil
    var missPassed = false
    var rangePassed = false
    var sceneAccelerationBytes = 0
    var triangles = 0
    var error: String? = nil
}

final class Renderer: NSObject, MTKViewDelegate {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let mesh: MTLBuffer
    let vertexCount: Int
    let geometryPSO: MTLRenderPipelineState
    let shadowPSO: MTLRenderPipelineState
    let screenPSO: MTLRenderPipelineState
    let rasterPSO: MTLComputePipelineState
    let depthState: MTLDepthStencilState
    let shadow: MTLTexture
    var rtPSO: MTLComputePipelineState?
    var sceneAS: MTLAccelerationStructure?
    private var targets: [MTLTexture] = []
    private var depth: MTLTexture?
    private var inFlight = false
    private var lastCompletion: Double?
    private var lastDraw = CACurrentMediaTime()
    private var durations: [Double] = []
    private var gpuTimes: [Double] = []
    private var rows: [String] = []
    private var lastHUD = 0.0
    private var start = CACurrentMediaTime()
    private var angle: Float = 0.9
    private var tilt: Float = 0.55
    private var radius: Float = 34
    private var target = SIMD3<Float>(0,3,0)
    private var sunTime: Float = 0
    private var frame = 0
    var animatedSun = true
    var internalHeight = 480
    var useRT = false
    var readyForRT: Bool { sceneAS != nil && rtPSO != nil && report.selfTestPassed }
    private(set) var report: ProbeReport
    var onHUD: ((String)->Void)?
    var onError: ((String)->Void)?
    var thermalPaused = false

    init(view: MTKView, device: MTLDevice) throws {
        precondition(MemoryLayout<Vertex>.stride == 48 && MemoryLayout<FrameUniforms>.stride == 144)
        self.device = device
        guard let queue = device.makeCommandQueue(), let lib = device.makeDefaultLibrary() else {
            throw RenderError.failure("Missing command queue or compiled Metal library.")
        }
        self.queue = queue
        self.report = ProbeReport(gpu: device.name, os: ProcessInfo.processInfo.operatingSystemVersionString,
                                  apple9: device.supportsFamily(.apple9), supportsRaytracing: device.supportsRaytracing,
                                  supportsRaytracingFromRender: device.supportsRaytracingFromRender)
        let vertices = World.generate()
        vertexCount = vertices.count
        guard let mesh = vertices.withUnsafeBytes({ ptr in device.makeBuffer(bytes:ptr.baseAddress!,length:ptr.count,options:.storageModeShared) }) else {
            throw RenderError.failure("Mesh allocation failed.")
        }
        self.mesh = mesh
        mesh.label = "Voxel exposed faces"
        func fn(_ name: String) throws -> MTLFunction {
            guard let f = lib.makeFunction(name:name) else { throw RenderError.failure("Missing shader \(name)") }; return f
        }
        let g = MTLRenderPipelineDescriptor()
        g.label = "G-buffer"
        g.vertexFunction = try fn("geometryVertex"); g.fragmentFunction = try fn("geometryFragment")
        g.colorAttachments[0].pixelFormat = .rgba32Float
        g.colorAttachments[1].pixelFormat = .rgba16Float
        g.colorAttachments[2].pixelFormat = .rgba16Float
        g.depthAttachmentPixelFormat = .depth32Float
        geometryPSO = try device.makeRenderPipelineState(descriptor:g)
        let s = MTLRenderPipelineDescriptor()
        s.label = "Raster shadow map"
        s.vertexFunction = try fn("shadowVertex"); s.depthAttachmentPixelFormat = .depth32Float
        shadowPSO = try device.makeRenderPipelineState(descriptor:s)
        let p = MTLRenderPipelineDescriptor()
        p.vertexFunction = try fn("screenVertex"); p.fragmentFunction = try fn("screenFragment")
        p.colorAttachments[0].pixelFormat = view.colorPixelFormat
        screenPSO = try device.makeRenderPipelineState(descriptor:p)
        rasterPSO = try device.makeComputePipelineState(function:fn("rasterLighting"))
        let ds = MTLDepthStencilDescriptor()
        ds.depthCompareFunction = .less; ds.isDepthWriteEnabled = true
        guard let state = device.makeDepthStencilState(descriptor:ds) else { throw RenderError.failure("Depth state failure") }
        depthState = state
        let sd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.depth32Float,width:1024,height:1024,mipmapped:false)
        sd.usage = [.renderTarget,.shaderRead]; sd.storageMode = .private
        guard let shadow = device.makeTexture(descriptor:sd) else { throw RenderError.failure("Shadow allocation failure") }
        self.shadow = shadow
        super.init()
        report.triangles = vertexCount/3
        // Probe failure is nonfatal: the raster path remains available.
        if device.supportsRaytracing {
            do {
                let selfTest = try device.makeComputePipelineState(function:fn("intersectionTest"))
                try runSelfTest(selfTest)
                if report.selfTestPassed {
                    rtPSO = try device.makeComputePipelineState(function:fn("rtLighting"))
                    sceneAS = try buildAS(mesh, count:vertexCount, stride:MemoryLayout<Vertex>.stride)
                    report.sceneAccelerationBytes = sceneAS?.size ?? 0
                    useRT = true
                }
            } catch { report.error = error.localizedDescription; sceneAS = nil; useRT = false }
        } else { report.error = "Metal ray tracing unavailable on this device." }
        do { try saveProbe() } catch { print("Probe report write failed: \(error)") }
    }
    private func buildAS(_ buffer: MTLBuffer, count: Int, stride: Int) throws -> MTLAccelerationStructure {
        let g = MTLAccelerationStructureTriangleGeometryDescriptor()
        g.vertexBuffer = buffer; g.vertexStride = stride; g.vertexFormat = .float3
        g.triangleCount = count/3; g.opaque = true
        let desc = MTLPrimitiveAccelerationStructureDescriptor()
        desc.geometryDescriptors = [g]
        let sizes = device.accelerationStructureSizes(descriptor:desc)
        guard let structure = device.makeAccelerationStructure(size:sizes.accelerationStructureSize),
              let scratch = device.makeBuffer(length:max(1,sizes.buildScratchBufferSize),options:.storageModePrivate),
              let cmd = queue.makeCommandBuffer(), let enc = cmd.makeAccelerationStructureCommandEncoder() else {
            throw RenderError.failure("Acceleration structure allocation/encoder failure.")
        }
        enc.build(accelerationStructure:structure,descriptor:desc,scratchBuffer:scratch,scratchBufferOffset:0)
        enc.endEncoding(); cmd.commit(); cmd.waitUntilCompleted()
        guard cmd.status == .completed else { throw RenderError.failure("AS build: \(cmd.error?.localizedDescription ?? "unknown")") }
        return structure
    }
    private func runSelfTest(_ pipeline: MTLComputePipelineState) throws {
        let vertices: [SIMD4<Float>] = [SIMD4(-1,-1,-2,1),SIMD4(1,-1,-2,1),SIMD4(0,1,-2,1)]
        guard let vb = vertices.withUnsafeBytes({ p in device.makeBuffer(bytes:p.baseAddress!,length:p.count,options:.storageModeShared) }),
              let out = device.makeBuffer(length:48,options:.storageModeShared) else { throw RenderError.failure("Self-test buffer failed") }
        let structure = try buildAS(vb,count:3,stride:16)
        memset(out.contents(),0,48)
        guard let cmd = queue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() else { throw RenderError.failure("Self-test encoder failed") }
        enc.setComputePipelineState(pipeline)
        enc.setAccelerationStructure(structure,bufferIndex:0); enc.setBuffer(out,offset:0,index:1)
        enc.dispatchThreads(MTLSize(width:3,height:1,depth:1),threadsPerThreadgroup:MTLSize(width:3,height:1,depth:1))
        enc.endEncoding(); cmd.commit(); cmd.waitUntilCompleted()
        guard cmd.status == .completed else { throw RenderError.failure("Self-test GPU: \(cmd.error?.localizedDescription ?? "unknown")") }
        let values = out.contents().bindMemory(to:SIMD4<Float>.self,capacity:3)
        report.hitDistance = values[0].y.isFinite ? values[0].y : nil
        report.missPassed = values[1].x == 0 && values[1].y == -1
        report.rangePassed = values[2].x == 0 && values[2].y == -1
        report.selfTestPassed = values[0].x == 1 && abs(values[0].y-2)<0.0001 && values[0].z == 0 && report.missPassed && report.rangePassed
        if !report.selfTestPassed { throw RenderError.failure("Ray hit/miss/range assertions failed.") }
    }
    func saveProbe() throws {
        let dir = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        try encoder.encode(report).write(to:dir.appendingPathComponent("m0_m1_report.json"),options:.atomic)
    }
    func export() throws -> [URL] {
        try saveProbe()
        let dir = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
        let csv = dir.appendingPathComponent("frames.csv")
        try (["elapsed_s,frame,mode,width,height,completed_interval_ms,gpu_ms,thermal,triangles,metal_bytes"]+rows).joined(separator:"\n").write(to:csv,atomically:true,encoding:.utf8)
        return [dir.appendingPathComponent("m0_m1_report.json"),csv]
    }
    func resetCamera() { angle=0.9; tilt=0.55; radius=34; target=SIMD3(0,3,0); sunTime=0 }
    func orbit(dx:Float,dy:Float) { angle -= dx*0.006; tilt=max(0.12,min(1.38,tilt+dy*0.004)) }
    func zoom(_ scale:Float) { radius=max(7,min(65,radius/max(0.2,scale))) }
    func pan(dx:Float,dy:Float) {
        let right=SIMD3<Float>(cos(angle),0,-sin(angle))
        let forward=SIMD3<Float>(sin(angle),0,cos(angle))
        target += (-dx*right+dy*forward)*radius*0.0015
        target.x=max(-15,min(15,target.x)); target.z=max(-15,min(15,target.z))
    }
    func resetStats() { durations.removeAll(); gpuTimes.removeAll(); lastCompletion=nil }
    private func allocate(_ w:Int,_ h:Int) -> Bool {
        if targets.first?.width == w && targets.first?.height == h { return true }
        var result:[MTLTexture] = []
        for (i,format) in [MTLPixelFormat.rgba32Float,.rgba16Float,.rgba16Float,.rgba16Float].enumerated() {
            let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:w,height:h,mipmapped:false)
            d.storageMode = .private
            d.usage = i==3 ? [.shaderWrite,.shaderRead] : [.renderTarget,.shaderRead]
            guard let t=device.makeTexture(descriptor:d) else { return false }; result.append(t)
        }
        let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.depth32Float,width:w,height:h,mipmapped:false)
        d.storageMode = .private; d.usage = .renderTarget
        guard let newDepth=device.makeTexture(descriptor:d) else { return false }
        targets=result; depth=newDepth; return true
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        let thermal=ProcessInfo.processInfo.thermalState
        if thermal == .serious || thermal == .critical {
            thermalPaused=true; view.isPaused=true
            onHUD?("Thermal pause • \(thermalName(thermal))\nLet device cool, then tap Resume.")
            return
        }
        guard !inFlight, view.drawableSize.width>0,view.drawableSize.height>0 else { return }
        let h=internalHeight
        let aspect=Float(view.drawableSize.width/view.drawableSize.height)
        let w=max(64,Int(Float(h)*aspect)/8*8)
        guard allocate(w,h),let depth=depth else { onError?("Render target allocation failed.");view.isPaused=true;return }
        let now=CACurrentMediaTime()
        let dt=Float(min(0.05,max(0,now-lastDraw))); lastDraw=now
        if animatedSun { sunTime += dt*0.32 }
        let sun=simd_normalize(SIMD3<Float>(cos(sunTime+0.6),0.60,sin(sunTime+0.6)))
        let eye=target+radius*SIMD3<Float>(sin(angle)*cos(tilt),sin(tilt),cos(angle)*cos(tilt))
        var uniforms=FrameUniforms(viewProjection:perspective(1.0,aspect,0.15,160)*lookAt(eye,target),
          lightProjection:orthographic(31,1,120)*lookAt(sun*65,SIMD3<Float>(0,3,0)),sun:SIMD4(sun.x,sun.y,sun.z,0))
        let rt=useRT && readyForRT
        guard let cmd=queue.makeCommandBuffer() else { return }
        cmd.label=rt ? "Hybrid hardware-capable Metal RT" : "Raster shadow-map baseline"
        if !rt {
            let pass=MTLRenderPassDescriptor()
            pass.depthAttachment.texture=shadow; pass.depthAttachment.loadAction = .clear
            pass.depthAttachment.storeAction = .store; pass.depthAttachment.clearDepth=1
            guard let e=cmd.makeRenderCommandEncoder(descriptor:pass) else { return }
            e.setRenderPipelineState(shadowPSO); e.setDepthStencilState(depthState)
            e.setVertexBuffer(mesh,offset:0,index:0); e.setVertexBytes(&uniforms,length:MemoryLayout<FrameUniforms>.stride,index:1)
            e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:vertexCount); e.endEncoding()
        }
        let g=MTLRenderPassDescriptor()
        for i in 0..<3 {
            g.colorAttachments[i].texture=targets[i];g.colorAttachments[i].loadAction = .clear
            g.colorAttachments[i].storeAction = .store;g.colorAttachments[i].clearColor=MTLClearColorMake(0,0,0,0)
        }
        g.depthAttachment.texture=depth;g.depthAttachment.loadAction = .clear
        g.depthAttachment.storeAction = .dontCare;g.depthAttachment.clearDepth=1
        guard let e=cmd.makeRenderCommandEncoder(descriptor:g) else { return }
        e.setRenderPipelineState(geometryPSO);e.setDepthStencilState(depthState)
        e.setVertexBuffer(mesh,offset:0,index:0);e.setVertexBytes(&uniforms,length:MemoryLayout<FrameUniforms>.stride,index:1)
        e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:vertexCount); e.endEncoding()
        guard let c=cmd.makeComputeCommandEncoder() else { return }
        let pso = rt ? rtPSO! : rasterPSO
        c.setComputePipelineState(pso)
        for i in 0..<4 { c.setTexture(targets[i],index:i) }
        c.setBytes(&uniforms,length:MemoryLayout<FrameUniforms>.stride,index:0)
        if rt { c.setAccelerationStructure(sceneAS!,bufferIndex:1) } else { c.setTexture(shadow,index:4) }
        let tw=pso.threadExecutionWidth, th=max(1,min(8,pso.maxTotalThreadsPerThreadgroup/tw))
        c.dispatchThreads(MTLSize(width:w,height:h,depth:1),threadsPerThreadgroup:MTLSize(width:tw,height:th,depth:1))
        c.endEncoding()
        guard let rp=view.currentRenderPassDescriptor,let drawable=view.currentDrawable,
              let screen=cmd.makeRenderCommandEncoder(descriptor:rp) else { return }
        screen.setRenderPipelineState(screenPSO);screen.setFragmentTexture(targets[3],index:0)
        screen.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3); screen.endEncoding()
        cmd.present(drawable)
        inFlight=true
        cmd.addCompletedHandler { [weak self] completed in
            let end=CACurrentMediaTime()
            let ms=completed.gpuStartTime>0 ? (completed.gpuEndTime-completed.gpuStartTime)*1000 : -1
            let error=completed.status == .completed ? nil : (completed.error?.localizedDescription ?? "GPU command failed")
            DispatchQueue.main.async { [weak self] in
                guard let self=self else {return};self.inFlight=false
                if let error=error {
                    if rt { self.useRT=false;self.sceneAS=nil;self.report.error="Render failure: "+error;try? self.saveProbe() }
                    else { view.isPaused=true }
                    self.onError?(error);return
                }
                self.record(end:end,gpu:ms,rt:rt,w:w,h:h)
            }
        }
        cmd.commit()
    }
    private func thermalName(_ t:ProcessInfo.ThermalState)->String {
        switch t {case .nominal:return "nominal";case .fair:return "fair";case .serious:return "serious";case .critical:return "critical";@unknown default:return "unknown"}
    }
    private func record(end:Double,gpu:Double,rt:Bool,w:Int,h:Int) {
        frame += 1
        let interval=lastCompletion.map{(end-$0)*1000} ?? 0
        lastCompletion=end
        if interval>0 && interval<1000 { durations.append(interval);if durations.count>120{durations.removeFirst()} }
        if gpu>=0 { gpuTimes.append(gpu);if gpuTimes.count>120{gpuTimes.removeFirst()} }
        let therm=thermalName(ProcessInfo.processInfo.thermalState)
        let mode=rt ? "RT" : "raster"
        rows.append(String(format:"%.3f,%d,%@,%d,%d,%.3f,%.3f,%@,%d,%llu",locale:Locale(identifier:"en_US_POSIX"),end-start,frame,mode,w,h,interval,gpu,therm,vertexCount/3,UInt64(device.currentAllocatedSize)))
        if rows.count>36000 {rows.removeFirst(600)}
        if end-lastHUD>0.4 {
            lastHUD=end
            let fps=durations.isEmpty ? 0 : 1000/(durations.reduce(0,+)/Double(durations.count))
            let sorted=durations.sorted()
            let low=sorted.isEmpty ? 0 : 1000/sorted[min(sorted.count-1,Int(Double(sorted.count)*0.99))]
            let gpuAvg=gpuTimes.isEmpty ? -1 : gpuTimes.reduce(0,+)/Double(gpuTimes.count)
            onHUD?(String(format:"%@  •  %d×%d  •  %.1f FPS  |  P99 interval %.1f FPS\nGPU %.2f ms  •  %@  •  %d tris  •  %.0f MB Metal",mode,w,h,fps,low,gpuAvg,therm,vertexCount/3,Double(device.currentAllocatedSize)/1048576))
        }
    }
}
