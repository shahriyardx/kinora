import SwiftUI
import AppKit
import OpenGL.GL3
import CMPV

private func glProc(_ ctx: UnsafeMutableRawPointer?, _ name: UnsafePointer<CChar>?) -> UnsafeMutableRawPointer? {
    let sym = CFStringCreateWithCString(kCFAllocatorDefault, name, CFStringBuiltInEncodings.ASCII.rawValue)
    return CFBundleGetFunctionPointerForName(CFBundleGetBundleWithIdentifier("com.apple.opengl" as CFString), sym)
}

/// Draws libmpv frames on Core Animation's render thread, so window resizes and fullscreen
/// transitions never stall video on the main thread.
final class MPVLayer: CAOpenGLLayer {
    private let player: MPVPlayer
    private let pixelFormat: CGLPixelFormatObj
    private let context: CGLContextObj
    private var render: OpaquePointer?
    private let lock = NSLock()   // guards `render` and `dirty` between the main, mpv and render threads
    private var dirty = true

    init(player: MPVPlayer) {
        self.player = player
        var attrs: [CGLPixelFormatAttribute] = [
            kCGLPFAOpenGLProfile, CGLPixelFormatAttribute(UInt32(kCGLOGLPVersion_3_2_Core.rawValue)),
            kCGLPFADoubleBuffer, kCGLPFAAccelerated, kCGLPFAAllowOfflineRenderers, CGLPixelFormatAttribute(0)]
        var pf: CGLPixelFormatObj?
        var n: GLint = 0
        CGLChoosePixelFormat(&attrs, &pf, &n)
        var ctx: CGLContextObj?
        CGLCreateContext(pf!, nil, &ctx)
        pixelFormat = pf!
        context = ctx!
        super.init()
        isOpaque = true
        backgroundColor = NSColor.black.cgColor
        isAsynchronous = true
        var vsync: GLint = 1
        CGLSetParameter(context, kCGLCPSwapInterval, &vsync)
        createRenderContext()
    }

    override init(layer: Any) {   // Core Animation copies layers for presentation
        let o = layer as! MPVLayer
        player = o.player; pixelFormat = o.pixelFormat; context = o.context
        super.init(layer: layer)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func createRenderContext() {
        if let old = player.glView, old !== self { old.shutdown() }
        player.glView = self
        CGLSetCurrentContext(context)
        var gl = mpv_opengl_init_params(get_proc_address: glProc, get_proc_address_ctx: nil)
        MPV_RENDER_API_TYPE_OPENGL.withCString { api in
            withUnsafeMutablePointer(to: &gl) { glp in
                var params = [
                    mpv_render_param(type: MPV_RENDER_PARAM_API_TYPE, data: UnsafeMutableRawPointer(mutating: api)),
                    mpv_render_param(type: MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, data: glp),
                    mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil)]
                let rc = mpv_render_context_create(&render, player.handle, &params)
                if rc < 0 { NSLog("Kinora: mpv_render_context_create failed: %s", mpv_error_string(rc)) }
            }
        }
        guard render != nil else { return }
        mpv_render_context_set_update_callback(render, { ctx in
            let l = Unmanaged<MPVLayer>.fromOpaque(ctx!).takeUnretainedValue()
            l.lock.lock(); l.dirty = true; l.lock.unlock()
        }, Unmanaged.passUnretained(self).toOpaque())
        DispatchQueue.main.async { self.player.renderReady = true }
    }

    func requestRedraw() { lock.lock(); dirty = true; lock.unlock() }

    override func copyCGLPixelFormat(forDisplayMask mask: UInt32) -> CGLPixelFormatObj { pixelFormat }
    override func copyCGLContext(forPixelFormat pf: CGLPixelFormatObj) -> CGLContextObj { context }

    override func canDraw(inCGLContext ctx: CGLContextObj, pixelFormat pf: CGLPixelFormatObj, forLayerTime t: CFTimeInterval, displayTime ts: UnsafePointer<CVTimeStamp>?) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return render != nil && dirty
    }

    override func draw(inCGLContext ctx: CGLContextObj, pixelFormat pf: CGLPixelFormatObj, forLayerTime t: CFTimeInterval, displayTime ts: UnsafePointer<CVTimeStamp>?) {
        lock.lock(); defer { lock.unlock() }
        guard let render else { return }
        dirty = false
        var fbo: GLint = 0
        glGetIntegerv(GLenum(GL_DRAW_FRAMEBUFFER_BINDING), &fbo)
        // Core Animation sets the viewport to the real drawable size. Computing it from bounds * contentsScale
        // went wrong after fullscreen/scale changes (video rendered zoomed and cropped).
        var vp = [GLint](repeating: 0, count: 4)
        glGetIntegerv(GLenum(GL_VIEWPORT), &vp)
        let w = vp[2] > 0 ? vp[2] : Int32((bounds.width * contentsScale).rounded())
        let h = vp[3] > 0 ? vp[3] : Int32((bounds.height * contentsScale).rounded())
        var f = mpv_opengl_fbo(fbo: Int32(fbo), w: w, h: h, internal_format: 0)
        var flip: Int32 = 1
        withUnsafeMutablePointer(to: &f) { fp in
            withUnsafeMutablePointer(to: &flip) { flp in
                var params = [
                    mpv_render_param(type: MPV_RENDER_PARAM_OPENGL_FBO, data: fp),
                    mpv_render_param(type: MPV_RENDER_PARAM_FLIP_Y, data: flp),
                    mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil)]
                mpv_render_context_render(render, &params)
            }
        }
        super.draw(inCGLContext: ctx, pixelFormat: pf, forLayerTime: t, displayTime: ts)
    }

    func shutdown() {
        lock.lock(); defer { lock.unlock() }
        guard let r = render else { return }
        isAsynchronous = false
        CGLSetCurrentContext(context)
        mpv_render_context_set_update_callback(r, nil, nil)
        mpv_render_context_free(r)
        render = nil
        if player.glView === self { player.glView = nil; player.renderReady = false }
    }
    deinit { shutdown() }
}

final class MPVHostView: NSView {
    private let player: MPVPlayer
    init(player: MPVPlayer) {
        self.player = player
        super.init(frame: .zero)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer { MPVLayer(player: player) }
    private var mpvLayer: MPVLayer? { layer as? MPVLayer }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        layer?.contentsScale = window?.backingScaleFactor ?? 2
        mpvLayer?.requestRedraw()
    }
    override func layout() { super.layout(); mpvLayer?.requestRedraw() }
    func shutdown() { mpvLayer?.shutdown() }
}

struct MPVSurface: NSViewRepresentable {
    let player: MPVPlayer
    func makeNSView(context: Context) -> MPVHostView { MPVHostView(player: player) }
    func updateNSView(_ v: MPVHostView, context: Context) {}
    static func dismantleNSView(_ v: MPVHostView, coordinator: ()) { v.shutdown() }
}
