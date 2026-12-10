/* The Metal renderer's Objective-C side. Each Metal object the OCaml
   side uses (context, library, pipeline state, texture) is boxed in a
   custom block holding a CFRetained pointer, so OCaml values stay small
   and release explicitly.

   Compiled as Objective-C (see the dune file) for ARC and the Metal
   frameworks. On non-Apple platforms every external fails fast, the
   same convention the other platform modules use, so the library still
   builds everywhere. */

#if defined(__APPLE__)

#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <SDL3/SDL_metal.h>
#import <SDL3/SDL_events.h>
#import <SDL3/SDL_video.h>
#import <AppKit/AppKit.h>
#import <QuartzCore/CADisplayLink.h>
#include <stdatomic.h>

#include <caml/mlvalues.h>
#include <caml/alloc.h>
#include <caml/bigarray.h>
#include <caml/custom.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/callback.h>
#include <caml/threads.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>

#define MTD(...) do { if (getenv("LUI_METAL_DEBUG")) { fprintf(stderr, __VA_ARGS__); fflush(stderr); } } while (0)
#define MTP(name, t0) do { if (getenv("LUI_METAL_PROF")) { fprintf(stderr, "[mtlp %.1fms] %s\n", (CFAbsoluteTimeGetCurrent()-(t0))*1000., name); fflush(stderr); } } while (0)

/* ------------------------------------------------------------------ */
/* context                                                             */

struct lui_mtl_draw {
    long sl, st, sr, sb;
    int first, count;
    __unsafe_unretained id<MTLRenderPipelineState> pipe;
    __unsafe_unretained id<MTLTexture> image;
    BOOL backdrop;
    int bx0, by0, bx1, by1, down, radius, bw, bh;
    float sigma;
};

/* A queued frame owns its copied instances, draw records and GPU refs.
   Background encoding never reads OCaml values or mutable staging arrays. */
@interface LuiMtlFrame : NSObject {
@public
    int w, h;
    MTLClearColor clear;
    id<MTLBuffer> instances;
    id<MTLTexture> mask, color, empty;
    id<MTLRenderPipelineState> down, blur;
    struct lui_mtl_draw *draws;
    NSUInteger count;
    NSArray *resources;
    BOOL has_backdrop;
}
@end
@implementation LuiMtlFrame
- (void)dealloc { free(draws); }
@end

/* One renderer: the device, its queue, the nearest sampler every draw
   shares, the target texture being drawn (owned for offscreen, or the
   size of the window's layer), and the two small textures backdrop
   passes ping-pong between. For a window, sdl_view/layer are the
   SDL-created Metal view and its CAMetalLayer. */
static bool lui_waiting_for_sdl;
static bool lui_in_live_resize;

@interface LuiMtlCadence : NSObject {
@public
    SDL_WindowID window_id;
    __weak NSView *view;
    bool requested, ready;
}
- (void)tick:(CADisplayLink *)sender;
@end
@implementation LuiMtlCadence
- (void)tick:(CADisplayLink *)sender {
    (void)sender;
    if (requested) {
        ready = true;
        requested = false;
        SDL_Event event = {0};
        event.window.type = SDL_EVENT_WINDOW_EXPOSED;
        event.window.windowID = window_id;
        SDL_PushEvent(&event);
    }
    if (lui_waiting_for_sdl && !lui_in_live_resize && view.inLiveResize) {
        /* The SDL wait binding releases the runtime lock. Never enter
           OCaml on a nested callback from the render itself. */
        lui_in_live_resize = true;
        caml_acquire_runtime_system();
        const value *live_frame = caml_named_value("lui_native_live_resize_frame");
        if (live_frame) (void)caml_callback_exn(*live_frame, Val_long(window_id));
        caml_release_runtime_system();
        lui_in_live_resize = false;
    }
}
@end

@interface LuiMtlCtx : NSObject {
@public
    id<MTLDevice> dev;
    id<MTLCommandQueue> queue;
    id<MTLSamplerState> smp;
    CAMetalLayer *layer;
    SDL_MetalView sdl_view;
    BOOL readback;
    id<MTLTexture> target;
    id<CAMetalDrawable> frame_drawable;
    id<MTLTexture> bd0;
    id<MTLTexture> bd1;
    int tw, th;   /* target pixel size */
    dispatch_queue_t present_queue;
    atomic_bool present_pending;
    atomic_bool render_pending;
    _Atomic double gpu_ms;
    atomic_ullong presented_frames;
    double last_presented_time;
    double presentation_intervals[240];
    unsigned long presentation_count;
    CADisplayLink *display_link;
    LuiMtlCadence *cadence;
    SDL_WindowID window_id;
    id rendering_activity;
    int bw, bh;   /* backdrop textures' current size */
}
@end

@implementation LuiMtlCtx
- (void)dealloc {
    CADisplayLink *link = display_link;
    id activity = rendering_activity;
    SDL_MetalView view = sdl_view;
    if (NSThread.isMainThread) {
        [link invalidate];
        if (activity) [NSProcessInfo.processInfo endActivity:activity];
        if (view) SDL_Metal_DestroyView(view);
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [link invalidate];
        if (activity) [NSProcessInfo.processInfo endActivity:activity];
            if (view) SDL_Metal_DestroyView(view);
        });
    }
}
@end

/* ------------------------------------------------------------------ */
/* boxing                                                              */

struct lui_ref { void *o; };
#define Lui_ref_val(v) (((struct lui_ref *)Data_custom_val(v))->o)

static void lui_ref_finalize(value v)
{
    void *p = Lui_ref_val(v);
    Lui_ref_val(v) = NULL;
    if (p) CFRelease(p);
}

static struct custom_operations lui_ref_ops = {
    "lui_metal.ref",
    lui_ref_finalize,
    custom_compare_default,
    custom_hash_default,
    custom_serialize_default,
    custom_deserialize_default,
    custom_compare_ext_default,
    custom_fixed_length_default
};

static value lui_box(void *o)
{
    MTD("box: %p ops=%p\n", o, &lui_ref_ops);
    /* Boxed refs own GPU objects (contexts, libraries, pipelines and
       textures up to tens of MB each). used=0 left them invisible to
       the GC so dead textures waited for a collection the small heap
       never pressured; charge ~1MB per box against a 256MB budget —
       ~256 pending boxes per major cycle, paced without thrashing
       alloc bursts. */
    value v = caml_alloc_custom(&lui_ref_ops, sizeof(struct lui_ref),
                                1024 * 1024, 256 * 1024 * 1024);
    MTD("box: v=%lx\n", (unsigned long)v);
    Lui_ref_val(v) = o;
    MTD("box: done\n");
    return v;
}

/* Result constructors: Ok x = tag 0, Error e = tag 1 (OCaml result). */
static value ok_box(void *o)
{
    CAMLparam0();
    CAMLlocal1(r);
    r = caml_alloc(1, 0);
    Store_field(r, 0, lui_box(o));
    CAMLreturn(r);
}

static value err_str(const char *s)
{
    CAMLparam0();
    CAMLlocal1(r);
    r = caml_alloc(1, 1);
    Store_field(r, 0, caml_copy_string(s ? s : "unknown error"));
    CAMLreturn(r);
}

static value err_ns(NSError *e)
{
    return err_str(e ? [[e localizedDescription] UTF8String] : "Metal error");
}

#define UNBOX(v) ((__bridge id)Lui_ref_val(v))

static id<MTLSamplerState> make_sampler(id<MTLDevice> dev)
{
    MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new];
    /* Bilinear like every texture in the GL frontend. */
    sd.minFilter = MTLSamplerMinMagFilterLinear;
    sd.magFilter = MTLSamplerMinMagFilterLinear;
    sd.sAddressMode = MTLSamplerAddressModeClampToEdge;
    sd.tAddressMode = MTLSamplerAddressModeClampToEdge;
    return [dev newSamplerStateWithDescriptor:sd];
}

static id<MTLTexture> make_target(id<MTLDevice> dev, NSUInteger w, NSUInteger h)
{
    MTLTextureDescriptor *td =
        [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                         width:w height:h mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    td.storageMode = MTLStorageModePrivate;
    return [dev newTextureWithDescriptor:td];
}

static LuiMtlCtx *new_ctx(id<MTLDevice> dev, int w, int h, BOOL offscreen)
{
    LuiMtlCtx *m = [LuiMtlCtx new];
    m->dev = dev;
    m->queue = [dev newCommandQueue];
    m->present_queue = dispatch_queue_create("lui.metal.present", DISPATCH_QUEUE_SERIAL);
    atomic_init(&m->present_pending, false);
    atomic_init(&m->render_pending, false);
    atomic_init(&m->gpu_ms, 0.);
    atomic_init(&m->presented_frames, 0);
    m->last_presented_time = 0.;
    m->presentation_count = 0;
    m->smp = make_sampler(dev);
    if (offscreen) m->target = make_target(dev, w, h);
    m->tw = w;
    m->th = h;
    return m;
}

/* ------------------------------------------------------------------ */
/* externals                                                           */

CAMLprim value lui_metal_create_offscreen(value vw, value vh)
{
    CAMLparam2(vw, vh);
    int w = Int_val(vw), h = Int_val(vh);
    if (w <= 0 || h <= 0) CAMLreturn(err_str("invalid framebuffer size"));
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
    if (!dev) CAMLreturn(err_str("no Metal device"));
    MTD("offscreen: dev=%p\n", dev);
    LuiMtlCtx *m = new_ctx(dev, w, h, YES);
    MTD("offscreen: ctx=%p target=%p queue=%p\n", m, m->target, m->queue);
    if (!m->target || !m->queue) CAMLreturn(err_str("Metal target creation failed"));
    CAMLreturn(ok_box((void *)CFBridgingRetain(m)));
}

CAMLprim value lui_metal_create_layer(value vwin, value vreadback)
{
    CAMLparam2(vwin, vreadback);
    SDL_Window *win = (SDL_Window *)Nativeint_val(vwin);
    if (!win) CAMLreturn(err_str("null SDL window"));
    SDL_MetalView sv = SDL_Metal_CreateView(win);
    if (!sv) CAMLreturn(err_str("SDL_Metal_CreateView failed"));
    CAMetalLayer *layer = (__bridge CAMetalLayer *)SDL_Metal_GetLayer(sv);
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
    if (!dev || !layer) {
        if (sv) SDL_Metal_DestroyView(sv);
        CAMLreturn(err_str("no Metal device/layer"));
    }
    MTD("layer: sync=%d transaction=%d\n", layer.displaySyncEnabled, layer.presentsWithTransaction);
    layer.device = dev;
    layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
    layer.framebufferOnly = !Bool_val(vreadback);
    layer.maximumDrawableCount = 2;
    layer.displaySyncEnabled = YES;
    CGSize sz = layer.drawableSize;
    int w = sz.width > 1 ? (int)sz.width : 1;
    int h = sz.height > 1 ? (int)sz.height : 1;
    LuiMtlCtx *m = new_ctx(dev, w, h, NO);
    if (!m->queue) {
        SDL_Metal_DestroyView(sv);
        CAMLreturn(err_str("Metal command queue creation failed"));
    }
    m->layer = layer;
    m->sdl_view = sv;
    m->readback = Bool_val(vreadback);
    m->window_id = SDL_GetWindowID(win);
    /* Reserve window-sized surfaces only for a submitted frame.
       Rendering already acquires its drawable off the input thread;
       startup prefetching needlessly allocated the complete pool even
       when the window could not present. */
    layer.drawableSize = CGSizeMake(1, 1);
    CAMLreturn(ok_box((void *)CFBridgingRetain(m)));
}

CAMLprim value lui_metal_compile(value vctx, value vsrc)
{
    CAMLparam2(vctx, vsrc);
    LuiMtlCtx *m = (__bridge LuiMtlCtx *)Lui_ref_val(vctx);
    if (!m) caml_failwith("lui_metal: released context");
    @autoreleasepool {
        NSString *src = [[NSString alloc] initWithBytes:String_val(vsrc)
                                               length:caml_string_length(vsrc)
                                             encoding:NSUTF8StringEncoding];
        MTLCompileOptions *o = [MTLCompileOptions new];
        o.mathMode = MTLMathModeSafe;
        NSError *e = nil;
        MTD("compile: src %u bytes\n", (unsigned)[src length]);
        id<MTLLibrary> lib = [m->dev newLibraryWithSource:src options:o error:&e];
        MTD("compile: lib=%p err=%p\n", lib, e);
        if (!lib) CAMLreturn(err_ns(e));
        CAMLreturn(ok_box((void *)CFBridgingRetain(lib)));
    }
    CAMLreturn(err_str("unreachable"));
}

/* Blend modes, matching the GL evaluator's two pipeline variants:
   0: over with dual-source (src ONE, dst ONE_MINUS_SRC1_COLOR/ALPHA)
   1: over single-source (src ONE, dst ONE_MINUS_SRC_ALPHA)
   2: hole batch, dual-source (src ZERO)
   3: hole batch, single-source (src ZERO)
   4: pass shaders, no blending */
static void set_blend(MTLRenderPipelineColorAttachmentDescriptor *ca, int blend)
{
    switch (blend) {
    case 0:
        ca.blendingEnabled = YES;
        ca.rgbBlendOperation = MTLBlendOperationAdd;
        ca.alphaBlendOperation = MTLBlendOperationAdd;
        ca.sourceRGBBlendFactor = MTLBlendFactorOne;
        ca.destinationRGBBlendFactor = MTLBlendFactorOneMinusSource1Color;
        ca.sourceAlphaBlendFactor = MTLBlendFactorOne;
        ca.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSource1Alpha;
        break;
    case 1:
        ca.blendingEnabled = YES;
        ca.rgbBlendOperation = MTLBlendOperationAdd;
        ca.alphaBlendOperation = MTLBlendOperationAdd;
        ca.sourceRGBBlendFactor = MTLBlendFactorOne;
        ca.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        ca.sourceAlphaBlendFactor = MTLBlendFactorOne;
        ca.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        break;
    case 2:
        ca.blendingEnabled = YES;
        ca.rgbBlendOperation = MTLBlendOperationAdd;
        ca.alphaBlendOperation = MTLBlendOperationAdd;
        ca.sourceRGBBlendFactor = MTLBlendFactorZero;
        ca.destinationRGBBlendFactor = MTLBlendFactorOneMinusSource1Color;
        ca.sourceAlphaBlendFactor = MTLBlendFactorZero;
        ca.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSource1Alpha;
        break;
    case 3:
        ca.blendingEnabled = YES;
        ca.rgbBlendOperation = MTLBlendOperationAdd;
        ca.alphaBlendOperation = MTLBlendOperationAdd;
        ca.sourceRGBBlendFactor = MTLBlendFactorZero;
        ca.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        ca.sourceAlphaBlendFactor = MTLBlendFactorZero;
        ca.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        break;
    default:
        ca.blendingEnabled = NO;
    }
}

CAMLprim value lui_metal_pipeline(value vctx, value vlib, value vvert,
                                  value vfrag, value vblend)
{
    CAMLparam5(vctx, vlib, vvert, vfrag, vblend);
    LuiMtlCtx *m = (__bridge LuiMtlCtx *)Lui_ref_val(vctx);
    id<MTLLibrary> lib = UNBOX(vlib);
    if (!m || !lib) caml_failwith("lui_metal: released object");
    @autoreleasepool {
        NSString *vn = [[NSString alloc] initWithBytes:String_val(vvert)
                                              length:caml_string_length(vvert)
                                            encoding:NSUTF8StringEncoding];
        NSString *fn = [[NSString alloc] initWithBytes:String_val(vfrag)
                                              length:caml_string_length(vfrag)
                                            encoding:NSUTF8StringEncoding];
        id<MTLFunction> vf = [lib newFunctionWithName:vn];
        id<MTLFunction> ff = [lib newFunctionWithName:fn];
        if (!vf || !ff)
            CAMLreturn(err_str("shader entry point not found"));
        MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new];
        pd.vertexFunction = vf;
        pd.fragmentFunction = ff;
        MTLRenderPipelineColorAttachmentDescriptor *ca = pd.colorAttachments[0];
        ca.pixelFormat = MTLPixelFormatBGRA8Unorm;
        set_blend(ca, Int_val(vblend));
        NSError *e = nil;
        MTD("pipeline: vf=%p ff=%p blend=%d\n", vf, ff, Int_val(vblend));
        id<MTLRenderPipelineState> ps =
            [m->dev newRenderPipelineStateWithDescriptor:pd error:&e];
        MTD("pipeline: ps=%p err=%p\n", ps, e);
        if (!ps) CAMLreturn(err_ns(e));
        CAMLreturn(ok_box((void *)CFBridgingRetain(ps)));
    }
    CAMLreturn(err_str("unreachable"));
}

/* fmt: 0 = R8 (mask atlas), 1 = RGBA8 premultiplied (color atlas,
   images), 2 = BGRA8 (renderable). */
CAMLprim value lui_metal_texture(value vctx, value vw, value vh, value vfmt)
{
    CAMLparam4(vctx, vw, vh, vfmt);
    LuiMtlCtx *m = (__bridge LuiMtlCtx *)Lui_ref_val(vctx);
    if (!m) caml_failwith("lui_metal: released context");
    NSUInteger w = Int_val(vw), h = Int_val(vh);
    if (!w || !h || w > 16384 || h > 16384)
        caml_failwith("lui_metal: invalid texture size");
    @autoreleasepool {
        MTLPixelFormat pf;
        MTLTextureUsage usage;
        switch (Int_val(vfmt)) {
        case 0: pf = MTLPixelFormatR8Unorm; usage = MTLTextureUsageShaderRead; break;
        case 1: pf = MTLPixelFormatRGBA8Unorm; usage = MTLTextureUsageShaderRead; break;
        default: pf = MTLPixelFormatBGRA8Unorm;
                 usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget; break;
        }
        MTLTextureDescriptor *td =
            [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:pf
                                                             width:w height:h mipmapped:NO];
        td.usage = usage;
        td.storageMode = MTLStorageModeShared;
        MTD("texture: fmt %d %lux%lu\n", (int)Int_val(vfmt), (unsigned long)w, (unsigned long)h);
        id<MTLTexture> t = [m->dev newTextureWithDescriptor:td];
        MTD("texture: %p\n", t);
        if (!t) caml_failwith("lui_metal: texture creation failed");
        CAMLreturn(lui_box((void *)CFBridgingRetain(t)));
    }
    CAMLreturn(Val_unit);
}

/* upload(t, (x, y, w, h), src, off, bpr): the rect as one tuple keeps
   the external at five arguments. */
CAMLprim value lui_metal_upload(value vtex, value vrect, value vsrc,
                                value voff, value vbpr)
{
    CAMLparam5(vtex, vrect, vsrc, voff, vbpr);
    id<MTLTexture> t = UNBOX(vtex);
    if (!t) caml_failwith("lui_metal: released texture");
    NSUInteger x = Int_val(Field(vrect, 0)), y = Int_val(Field(vrect, 1));
    NSUInteger w = Int_val(Field(vrect, 2)), h = Int_val(Field(vrect, 3));
    const char *src = (const char *)Bytes_val(vsrc) + Int_val(voff);
    NSUInteger bpr = Int_val(vbpr);
    /* Metal reads bpr*(h-1) + w*bpp bytes: the last row stops at its
       own pixels, so a region reaching the atlas's bottom edge still
       fits. */
    NSUInteger bpp = t.pixelFormat == MTLPixelFormatR8Unorm ? 1 : 4;
    if ((intnat)(Int_val(voff) + bpr * (h ? h - 1 : 0) + w * bpp)
        > caml_string_length(vsrc))
        caml_failwith("lui_metal: upload exceeds source");
    MTD("upload: tex=%p %lux%lu at %lu,%lu bpr %lu\n", t, (unsigned long)w, (unsigned long)h, (unsigned long)x, (unsigned long)y, (unsigned long)bpr);
    [t replaceRegion:MTLRegionMake2D(x, y, w, h) mipmapLevel:0
           withBytes:src bytesPerRow:bpr];
    MTD("upload: done\n");
    CAMLreturn(Val_unit);
}

/* The req record's field order is fixed with the OCaml side:
   0 width, 1 height, 2 clear (4 floats), 3 insts (float32 bigarray),
   4 draws, 5 mask, 6 color, 7 empty, 8 pipe_down, 9 pipe_blur.
   Each draw: 0 scissor (l,t,r,b ints), 1 first, 2 count, 3 pipe,
   4 image option, 5 backdrop option. A backdrop option carries:
   0 bx0, 1 by0, 2 bx1, 3 by1, 4 down, 5 radius, 6 sigma, 7 bw, 8 bh. */

static void ensure_bd(LuiMtlCtx *m, int w, int h)
{
    if (w <= 0 || h <= 0) return;
    if (m->bd0 && m->bw >= w && m->bh >= h) return;
    int nw = w > m->bw ? w : m->bw;
    int nh = h > m->bh ? h : m->bh;
    MTLTextureDescriptor *td =
        [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                         width:nw height:nh mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
    td.storageMode = MTLStorageModePrivate;
    m->bd0 = [m->dev newTextureWithDescriptor:td];
    m->bd1 = [m->dev newTextureWithDescriptor:td];
    m->bw = nw;
    m->bh = nh;
}

struct down_args { int ox, oy, lx, ly, down, pad; };
struct blur_args { int lx, ly, dx, dy, radius; float sigma; int pad0, pad1; };

static void encode_pass(id<MTLRenderCommandEncoder> enc,
                        id<MTLRenderPipelineState> pipe,
                        id<MTLTexture> src,
                        const void *args, NSUInteger argslen,
                        NSUInteger sw, NSUInteger sh)
{
    [enc setRenderPipelineState:pipe];
    [enc setFragmentTexture:src atIndex:0];
    [enc setFragmentBytes:args length:argslen atIndex:0];
    MTLViewport vp = { 0, 0, (double)sw, (double)sh, 0, 1 };
    [enc setViewport:vp];
    MTLScissorRect sc = { 0, 0, sw, sh };
    [enc setScissorRect:sc];
    [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip
            vertexStart:0 vertexCount:4 instanceCount:1 baseInstance:0];
}

static LuiMtlFrame *copy_frame(LuiMtlCtx *m, value request)
{
    LuiMtlFrame *frame = [LuiMtlFrame new];
    frame->w = Int_val(Field(request, 0));
    frame->h = Int_val(Field(request, 1));
    value clear = Field(request, 2);
    frame->clear = MTLClearColorMake(Double_val(Field(clear, 0)), Double_val(Field(clear, 1)),
                                    Double_val(Field(clear, 2)), Double_val(Field(clear, 3)));
    value instances = Field(request, 3);
    NSUInteger bytes = (NSUInteger)Caml_ba_array_val(instances)->dim[0] * sizeof(float);
    if (bytes) frame->instances = [m->dev newBufferWithBytes:Caml_ba_data_val(instances)
                                        length:bytes options:MTLResourceStorageModeShared];
    value draws = Field(request, 4);
    frame->count = Wosize_val(draws);
    frame->draws = calloc(frame->count, sizeof(struct lui_mtl_draw));
    if (frame->count && !frame->draws) caml_failwith("lui_metal: frame allocation failed");
    frame->mask = UNBOX(Field(request, 5));
    frame->color = UNBOX(Field(request, 6));
    frame->empty = UNBOX(Field(request, 7));
    frame->down = UNBOX(Field(request, 8));
    frame->blur = UNBOX(Field(request, 9));
    NSMutableArray *resources = [NSMutableArray arrayWithCapacity:frame->count * 2];
    for (NSUInteger i = 0; i < frame->count; i++) {
        struct lui_mtl_draw *draw = &frame->draws[i];
        value d = Field(draws, i), scissor = Field(d, 0);
        draw->sl = Int_val(Field(scissor, 0)); draw->st = Int_val(Field(scissor, 1));
        draw->sr = Int_val(Field(scissor, 2)); draw->sb = Int_val(Field(scissor, 3));
        draw->first = Int_val(Field(d, 1)); draw->count = Int_val(Field(d, 2));
        draw->pipe = UNBOX(Field(d, 3));
        value image = Field(d, 4), backdrop = Field(d, 5);
        draw->image = Is_block(image) ? UNBOX(Field(image, 0)) : frame->empty;
        if (draw->pipe) [resources addObject:draw->pipe];
        if (draw->image) [resources addObject:draw->image];
        draw->backdrop = Is_block(backdrop);
        if (draw->backdrop) {
            frame->has_backdrop = YES;
            value b = Field(backdrop, 0);
            draw->bx0 = Int_val(Field(b, 0)); draw->by0 = Int_val(Field(b, 1));
            draw->bx1 = Int_val(Field(b, 2)); draw->by1 = Int_val(Field(b, 3));
            draw->down = Int_val(Field(b, 4)); draw->radius = Int_val(Field(b, 5));
            draw->sigma = Double_val(Field(b, 6));
            draw->bw = Int_val(Field(b, 7)); draw->bh = Int_val(Field(b, 8));
        }
    }
    frame->resources = resources;
    return frame;
}

static void enqueue_presentation(LuiMtlCtx *m, id<MTLCommandBuffer> command,
                                 id<CAMetalDrawable> drawable)
{
    [drawable addPresentedHandler:^(id<MTLDrawable> completed) {
        double now = completed.presentedTime;
        if (now <= 0.) return;
        @synchronized (m) {
            if (m->last_presented_time > 0. && now >= m->last_presented_time) {
                m->presentation_intervals[m->presentation_count % 240] =
                    (now - m->last_presented_time) * 1000.;
                m->presentation_count++;
            }
            m->last_presented_time = now;
            atomic_fetch_add(&m->presented_frames, 1);
        }
    }];
    [command presentDrawable:drawable];
}

static void render_frame(LuiMtlCtx *m, LuiMtlFrame *frame, id<MTLTexture> target,
                         id<CAMetalDrawable> drawable)
{
    int w = frame->w, h = frame->h;
    float cr = frame->clear.red, cg = frame->clear.green;
    float cb_ = frame->clear.blue, ca = frame->clear.alpha;
    id<MTLBuffer> ibuf = frame->instances;
    NSUInteger ilen = ibuf.length, n = frame->count;
    id<MTLTexture> mask = frame->mask, color = frame->color, empty = frame->empty;
    id<MTLRenderPipelineState> pdown = frame->down, pblur = frame->blur;
    int nbw = 0, nbh = 0;
    for (NSUInteger i = 0; i < n; i++) {
        if (frame->draws[i].backdrop) {
            nbw = MAX(nbw, frame->draws[i].bw);
            nbh = MAX(nbh, frame->draws[i].bh);
        }
    }
    ensure_bd(m, nbw, nbh);
        float us[2] = { (float)w, (float)h };
        MTD("render: draws %ld insts %lu\n", (long)n, (unsigned long)ilen);
        id<MTLCommandBuffer> cmd = [m->queue commandBuffer];
        id<MTLRenderCommandEncoder> enc = nil;
        BOOL cleared = NO;

        for (mlsize_t i = 0; i < n; i++) {
            struct lui_mtl_draw *d = &frame->draws[i];
            long sl = d->sl, st = d->st;
            long sr = MIN(d->sr, (long)target.width);
            long sb = MIN(d->sb, (long)target.height);
            int first = d->first, count = d->count;
            id<MTLRenderPipelineState> pipe = d->pipe;
            id<MTLTexture> img = d->image;
            if (count <= 0 || !pipe || sr <= sl || sb <= st) continue;

            if (d->backdrop && m->bd0 && pdown && pblur) {
                /* An effect's backdrop: finish the frame pass so the
                   target can be sampled, then down + blur into bd0. */
                if (enc) { [enc endEncoding]; enc = nil; }
                int bx0 = d->bx0, by0 = d->by0;
                int bx1 = d->bx1, by1 = d->by1;
                int bdown = d->down, brad = d->radius;
                float bsigma = d->sigma;
                int btw = d->bw, bth = d->bh;
                if (btw > 0 && bth > 0) {
                    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
                    rp.colorAttachments[0].loadAction = MTLLoadActionDontCare;
                    rp.colorAttachments[0].storeAction = MTLStoreActionStore;
                    rp.colorAttachments[0].texture = m->bd0;
                    id<MTLRenderCommandEncoder> pe =
                        [cmd renderCommandEncoderWithDescriptor:rp];
                    struct down_args da = { bx0, by0, bx1 - 1, by1 - 1, bdown, 0 };
                    encode_pass(pe, pdown, target,
                                &da, sizeof(da), btw, bth);
                    [pe endEncoding];
                    if (brad > 0) {
                        struct blur_args ra = { btw - 1, bth - 1, 1, 0, brad, bsigma, 0, 0 };
                        rp.colorAttachments[0].texture = m->bd1;
                        pe = [cmd renderCommandEncoderWithDescriptor:rp];
                        encode_pass(pe, pblur, m->bd0,
                                    &ra, sizeof(ra), btw, bth);
                        [pe endEncoding];
                        ra.dx = 0; ra.dy = 1;
                        rp.colorAttachments[0].texture = m->bd0;
                        pe = [cmd renderCommandEncoderWithDescriptor:rp];
                        encode_pass(pe, pblur, m->bd1,
                                    &ra, sizeof(ra), btw, bth);
                        [pe endEncoding];
                    }
                }
            }
            if (!enc) {
                MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
                rp.colorAttachments[0].texture = target;
                rp.colorAttachments[0].loadAction =
                    cleared ? MTLLoadActionLoad : MTLLoadActionClear;
                rp.colorAttachments[0].clearColor =
                    MTLClearColorMake(cr, cg, cb_, ca);
                rp.colorAttachments[0].storeAction = MTLStoreActionStore;
                enc = [cmd renderCommandEncoderWithDescriptor:rp];
                cleared = YES;
                MTLViewport vp = { 0, 0, (double)w, (double)h, 0, 1 };
                [enc setViewport:vp];
                if (ibuf) [enc setVertexBuffer:ibuf offset:0 atIndex:0];
                [enc setVertexBytes:us length:sizeof(us) atIndex:1];
                [enc setFragmentTexture:(mask ? mask : empty) atIndex:0];
                [enc setFragmentTexture:(color ? color : empty) atIndex:1];
                [enc setFragmentSamplerState:m->smp atIndex:0];
            }
            [enc setFragmentTexture:(img ? img : empty) atIndex:2];
            [enc setFragmentTexture:(d->backdrop ? m->bd0 : empty) atIndex:3];
            [enc setRenderPipelineState:pipe];
            MTLScissorRect sct = { (NSUInteger)sl, (NSUInteger)st,
                                   (NSUInteger)(sr - sl), (NSUInteger)(sb - st) };
            [enc setScissorRect:sct];
            [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip
                    vertexStart:0 vertexCount:4
                 instanceCount:count baseInstance:first];
        }
        if (!cleared) {
            /* An empty frame still gets the clear color. */
            MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
            rp.colorAttachments[0].texture = target;
            rp.colorAttachments[0].loadAction = MTLLoadActionClear;
            rp.colorAttachments[0].clearColor = MTLClearColorMake(cr, cg, cb_, ca);
            rp.colorAttachments[0].storeAction = MTLStoreActionStore;
            enc = [cmd renderCommandEncoderWithDescriptor:rp];
            [enc endEncoding];
        } else if (enc) {
            [enc endEncoding];
        }
        if (m->layer) atomic_store(&m->render_pending, true);
        MTD("render: committing\n");
        CFAbsoluteTime _pt = CFAbsoluteTimeGetCurrent();
        /* Commit, don't wait: the first frame's GPU pipeline JIT costs
           ~200ms — waiting here serializes it onto the boot-critical
           main thread. Errors still surface via the completed handler
           (and the readback path keeps its own waitUntilCompleted). */
        [cmd addCompletedHandler:^(id<MTLCommandBuffer> c) {
            atomic_store(&m->gpu_ms, (c.GPUEndTime - c.GPUStartTime) * 1000.);
            atomic_store(&m->render_pending, false);
            MTD("gpu: %.2fms completion: %.2fms\n",
                (c.GPUEndTime - c.GPUStartTime) * 1000.,
                (CFAbsoluteTimeGetCurrent() - _pt) * 1000.);
            if (c.status == MTLCommandBufferStatusError)
                fprintf(stderr, "lui_metal render: %s\n",
                        [[c.error localizedDescription] UTF8String]);
        }];
        if (drawable) enqueue_presentation(m, cmd, drawable);
        [cmd commit];
        MTP("render commit", _pt);
        MTD("render: committed\n");
}

CAMLprim value lui_metal_render(value vctx, value vreq, value vpresent)
{
    CAMLparam3(vctx, vreq, vpresent);
    LuiMtlCtx *m = (__bridge LuiMtlCtx *)Lui_ref_val(vctx);
    if (!m) caml_failwith("lui_metal: released context");
    BOOL present = Bool_val(vpresent);
    if (present && !m->layer) caml_invalid_argument("lui_metal: presentation requires a window");
    if (m->layer && atomic_load(&m->render_pending))
        caml_invalid_argument("lui_metal: wait for readiness before rendering");
    @autoreleasepool {
        LuiMtlFrame *frame = copy_frame(m, vreq);
        if (m->layer) {
            BOOL framebuffer_only = !m->readback && !frame->has_backdrop;
            if (m->layer.framebufferOnly != framebuffer_only)
                m->layer.framebufferOnly = framebuffer_only;
            CGSize wanted = CGSizeMake(frame->w, frame->h);
            if (!CGSizeEqualToSize(m->layer.drawableSize, wanted)) m->layer.drawableSize = wanted;
            atomic_store(&m->render_pending, true);
            dispatch_async(m->present_queue, ^{
                @autoreleasepool {
                    @synchronized (m) { m->frame_drawable = nil; }
                    id<CAMetalDrawable> drawable = [m->layer nextDrawable];
                    if (!drawable) {
                        atomic_store(&m->render_pending, false);
                        return;
                    }
                    @synchronized (m) {
                        if (!present) m->frame_drawable = drawable;
                        if (m->readback) m->target = drawable.texture;
                        m->tw = (int)drawable.texture.width;
                        m->th = (int)drawable.texture.height;
                    }
                    render_frame(m, frame, drawable.texture, present ? drawable : nil);
                }
            });
        } else {
            if (frame->w != m->tw || frame->h != m->th) {
                m->target = make_target(m->dev, frame->w, frame->h);
                if (!m->target) caml_failwith("lui_metal: target resize failed");
                m->tw = frame->w; m->th = frame->h;
            }
            render_frame(m, frame, m->target, nil);
        }
    }
    CAMLreturn(Val_unit);
}

CAMLprim value lui_metal_read(value vctx, value vw, value vh)
{
    CAMLparam3(vctx, vw, vh);
    CAMLlocal1(out);
    LuiMtlCtx *m = (__bridge LuiMtlCtx *)Lui_ref_val(vctx);
    if (!m) caml_failwith("lui_metal: released context");
    if (m->layer && !m->readback) caml_invalid_argument("lui_metal: window readback is disabled");
    if (m->layer) dispatch_sync(m->present_queue, ^{});
    id<MTLTexture> target;
    @synchronized (m) { target = m->target; }
    if (!target) caml_failwith("lui_metal: no rendered frame is available");
    NSUInteger w = Int_val(vw), h = Int_val(vh);
    if (!w || !h || w > target.width || h > target.height)
        caml_failwith("lui_metal: read size exceeds target");
    @autoreleasepool {
        NSUInteger bpr = w * 4;
        MTD("read: %lux%lu\n", (unsigned long)w, (unsigned long)h);
        id<MTLBuffer> buf = [m->dev newBufferWithLength:bpr * h
                                              options:MTLResourceStorageModeShared];
        id<MTLCommandBuffer> cmd = [m->queue commandBuffer];
        id<MTLBlitCommandEncoder> blit = [cmd blitCommandEncoder];
        [blit copyFromTexture:target sourceSlice:0 sourceLevel:0
                  sourceOrigin:MTLOriginMake(0, 0, 0)
                    sourceSize:MTLSizeMake(w, h, 1)
                      toBuffer:buf destinationOffset:0
             destinationBytesPerRow:bpr destinationBytesPerImage:bpr * h];
        [blit endEncoding];
        [cmd commit];
        [cmd waitUntilCompleted];
        out = caml_alloc_string(bpr * h);
        memcpy(Bytes_val(out), buf.contents, bpr * h);
    }
    CAMLreturn(out);
}

/* Drawable acquisition can block for a refresh interval. Keep it off
   the input thread, with at most one pending submission per surface. */
CAMLprim value lui_metal_gpu_ms(value vctx)
{
    CAMLparam1(vctx);
    LuiMtlCtx *m = (__bridge LuiMtlCtx *)Lui_ref_val(vctx);
    if (!m) caml_failwith("lui_metal: released context");
    CAMLreturn(caml_copy_double(atomic_load(&m->gpu_ms)));
}

CAMLprim value lui_metal_ready(value vctx)
{
    CAMLparam1(vctx);
    LuiMtlCtx *m = (__bridge LuiMtlCtx *)Lui_ref_val(vctx);
    if (!m) caml_failwith("lui_metal: released context");
    CAMLreturn(Val_bool(!atomic_load(&m->render_pending)
                       && !atomic_load(&m->present_pending)));
}

CAMLprim value lui_metal_trim(value vctx)
{
    CAMLparam1(vctx);
    LuiMtlCtx *m = (__bridge LuiMtlCtx *)Lui_ref_val(vctx);
    if (!m) caml_failwith("lui_metal: released context");
    if (m->layer && !atomic_load(&m->render_pending)
                 && !atomic_load(&m->present_pending)) {
        @synchronized (m) { m->frame_drawable = nil; }
        CGSize idle = CGSizeMake(1, 1);
        if (!CGSizeEqualToSize(m->layer.drawableSize, idle))
            m->layer.drawableSize = idle;
    }
    CAMLreturn(Val_unit);
}

CAMLprim value lui_metal_drawable_count(value vctx)
{
    CAMLparam1(vctx);
    LuiMtlCtx *m = (__bridge LuiMtlCtx *)Lui_ref_val(vctx);
    if (!m) caml_failwith("lui_metal: released context");
    CAMLreturn(Val_long(m->layer ? m->layer.maximumDrawableCount : 0));
}

CAMLprim value lui_metal_drawable_size(value vctx)
{
    CAMLparam1(vctx);
    CAMLlocal2(size, option);
    LuiMtlCtx *m = (__bridge LuiMtlCtx *)Lui_ref_val(vctx);
    if (!m) caml_failwith("lui_metal: released context");
    if (!m->layer) CAMLreturn(Val_int(0));
    CGSize current = m->layer.drawableSize;
    size = caml_alloc_tuple(2);
    Store_field(size, 0, Val_long((long)current.width));
    Store_field(size, 1, Val_long((long)current.height));
    option = caml_alloc(1, 0);
    Store_field(option, 0, size);
    CAMLreturn(option);
}

CAMLprim value lui_metal_owned_target_bytes(value vctx)
{
    CAMLparam1(vctx);
    LuiMtlCtx *m = (__bridge LuiMtlCtx *)Lui_ref_val(vctx);
    if (!m) caml_failwith("lui_metal: released context");
    id<MTLTexture> target;
    @synchronized (m) { target = m->target; }
    CAMLreturn(Val_long(target && !target.iosurface ? target.allocatedSize : 0));
}

static void present_frame(LuiMtlCtx *m, BOOL wait)
{
    @autoreleasepool {
        id<CAMetalDrawable> drawable;
        @synchronized (m) {
            drawable = m->frame_drawable;
            m->frame_drawable = nil;
        }
        if (drawable) {
            id<MTLCommandBuffer> command = [m->queue commandBuffer];
            enqueue_presentation(m, command, drawable);
            [command commit];
            if (wait) [command waitUntilCompleted];
        }
        atomic_store(&m->present_pending, false);
    }
}

CAMLprim value lui_metal_present_async(value vctx)
{
    CAMLparam1(vctx);
    LuiMtlCtx *m = (__bridge LuiMtlCtx *)Lui_ref_val(vctx);
    if (!m) caml_failwith("lui_metal: released context");
    if (m->layer && !atomic_exchange(&m->present_pending, true)) {
        dispatch_async(m->present_queue, ^{ present_frame(m, NO); });
    }
    CAMLreturn(Val_unit);
}

CAMLprim value lui_metal_presented_frames(value vctx)
{
    CAMLparam1(vctx);
    LuiMtlCtx *m = (__bridge LuiMtlCtx *)Lui_ref_val(vctx);
    if (!m) caml_failwith("lui_metal: released context");
    CAMLreturn(Val_long(atomic_load(&m->presented_frames)));
}

CAMLprim value lui_metal_presentation_samples(value vctx)
{
    CAMLparam1(vctx);
    CAMLlocal2(out, samples);
    LuiMtlCtx *m = (__bridge LuiMtlCtx *)Lui_ref_val(vctx);
    if (!m) caml_failwith("lui_metal: released context");
    double values[240];
    unsigned long total, count;
    @synchronized (m) {
        total = m->presentation_count;
        count = MIN(total, 240UL);
        for (unsigned long i = 0; i < count; i++)
            values[i] = m->presentation_intervals[(total - count + i) % 240];
    }
    samples = caml_alloc_float_array(count);
    for (unsigned long i = 0; i < count; i++) Store_double_field(samples, i, values[i]);
    out = caml_alloc_tuple(2);
    Store_field(out, 0, Val_long(total));
    Store_field(out, 1, samples);
    CAMLreturn(out);
}

CAMLprim value lui_metal_set_frame_rate(value vctx, value vfps)
{
    CAMLparam2(vctx, vfps);
    LuiMtlCtx *m = (__bridge LuiMtlCtx *)Lui_ref_val(vctx);
    if (!m || !m->sdl_view) caml_invalid_argument("frame rate requires a window surface");
    if (@available(macOS 14.0, *)) {
        [m->display_link invalidate];
        if (m->rendering_activity) [NSProcessInfo.processInfo endActivity:m->rendering_activity];
        m->rendering_activity = [NSProcessInfo.processInfo
            beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep | NSActivityLatencyCritical
                              reason:@"Interactive native rendering"];
        NSView *view = (__bridge NSView *)m->sdl_view;
        LuiMtlCadence *cadence = [LuiMtlCadence new];
        cadence->window_id = m->window_id;
        cadence->view = view;
        m->cadence = cadence;
        m->display_link = [view displayLinkWithTarget:cadence selector:@selector(tick:)];
        if (!m->display_link) caml_failwith("could not create display link");
        float fps = (float)Int_val(vfps);
        m->display_link.preferredFrameRateRange = CAFrameRateRangeMake(1., fps, fps);
        [m->display_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    } else {
        caml_failwith("display frame-rate requests require macOS 14 or later");
    }
    CAMLreturn(Val_unit);
}

CAMLprim value lui_metal_request_frame_tick(value vctx)
{
    LuiMtlCtx *m = (__bridge LuiMtlCtx *)Lui_ref_val(vctx);
    LuiMtlCadence *cadence = m ? m->cadence : nil;
    if (!cadence) return Val_false;
    if (cadence->ready) {
        cadence->ready = false;
        return Val_true;
    }
    cadence->requested = true;
    return Val_false;
}

CAMLprim value lui_metal_set_sdl_waiting(value waiting)
{
    lui_waiting_for_sdl = Bool_val(waiting);
    return Val_unit;
}

CAMLprim value lui_metal_present(value vctx)
{
    CAMLparam1(vctx);
    LuiMtlCtx *m = (__bridge LuiMtlCtx *)Lui_ref_val(vctx);
    if (!m) caml_failwith("lui_metal: released context");
    if (m->layer) {
        atomic_store(&m->present_pending, true);
        dispatch_sync(m->present_queue, ^{ present_frame(m, YES); });
    }
    CAMLreturn(Val_unit);
}

/* Release any boxed object from this module: drop the slot, let the
   finalizer release the pointer. A context's dealloc also removes its
   SDL view. */
CAMLprim value lui_metal_warm(value vctx, value vpipe)
{
    CAMLparam2(vctx, vpipe);
    LuiMtlCtx *m = (__bridge LuiMtlCtx *)Lui_ref_val(vctx);
    id<MTLRenderPipelineState> pipe = UNBOX(vpipe);
    if (!m || !pipe) CAMLreturn(Val_unit);
    if (m->sdl_view) {
        NSWindow *window = ((__bridge NSView *)m->sdl_view).window;
        if (!(window.occlusionState & NSWindowOcclusionStateVisible))
            CAMLreturn(Val_unit);
    }
    @autoreleasepool {
        /* Pipeline state compiles lazily at first draw (~200ms the
           first time). One degenerate draw on the frame queue JITs
           it while the rest of init runs. Zeros make the triangle
           collapse to nothing, so nothing visible lands. */
        static char zeros[240];
        id<MTLBuffer> ibuf =
            [m->dev newBufferWithBytes:zeros length:sizeof(zeros)
                               options:MTLResourceStorageModeShared];
        id<MTLTexture> e = make_target(m->dev, 1, 1);
        id<MTLCommandBuffer> cmd = [m->queue commandBuffer];
        MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
        rp.colorAttachments[0].texture = e;
        rp.colorAttachments[0].loadAction = MTLLoadActionClear;
        rp.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0);
        rp.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLRenderCommandEncoder> enc =
            [cmd renderCommandEncoderWithDescriptor:rp];
        MTLViewport vp = { 0, 0, 1, 1, 0, 1 };
        [enc setViewport:vp];
        [enc setVertexBuffer:ibuf offset:0 atIndex:0];
        float us[2] = { 1, 1 };
        [enc setVertexBytes:us length:sizeof(us) atIndex:1];
        [enc setFragmentTexture:e atIndex:0];
        [enc setFragmentTexture:e atIndex:1];
        [enc setFragmentTexture:e atIndex:2];
        [enc setFragmentTexture:e atIndex:3];
        [enc setFragmentSamplerState:m->smp atIndex:0];
        [enc setRenderPipelineState:pipe];
        MTLScissorRect sct = { 0, 0, 1, 1 };
        [enc setScissorRect:sct];
        [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip
              vertexStart:0 vertexCount:4 instanceCount:1 baseInstance:0];
        [enc endEncoding];
        [cmd commit];
    }
    CAMLreturn(Val_unit);
}

CAMLprim value lui_metal_release(value v)
{
    CAMLparam1(v);
    void *p = Lui_ref_val(v);
    Lui_ref_val(v) = NULL;
    if (p) CFRelease(p);
    CAMLreturn(Val_unit);
}

#else /* !__APPLE__ */

#include <caml/mlvalues.h>
#include <caml/fail.h>
#include <caml/alloc.h>
#include <caml/custom.h>
#include <caml/bigarray.h>
#include <caml/memory.h>

#define NO_METAL() caml_failwith("lui_metal is only available on macOS")

CAMLprim value lui_metal_create_offscreen(value a, value b) { NO_METAL(); }
CAMLprim value lui_metal_create_layer(value a, value b) { NO_METAL(); }
CAMLprim value lui_metal_compile(value a, value b) { NO_METAL(); }
CAMLprim value lui_metal_pipeline(value a, value b, value c, value d, value e) { NO_METAL(); }
CAMLprim value lui_metal_texture(value a, value b, value c, value d) { NO_METAL(); }
CAMLprim value lui_metal_upload(value a, value b, value c, value d, value e) { NO_METAL(); }
CAMLprim value lui_metal_render(value a, value b, value c) { NO_METAL(); }
CAMLprim value lui_metal_read(value a, value b, value c) { NO_METAL(); }
CAMLprim value lui_metal_present(value a) { NO_METAL(); }
CAMLprim value lui_metal_ready(value a) { NO_METAL(); }
CAMLprim value lui_metal_trim(value a) { NO_METAL(); }
CAMLprim value lui_metal_drawable_count(value a) { NO_METAL(); }
CAMLprim value lui_metal_drawable_size(value a) { NO_METAL(); }
CAMLprim value lui_metal_owned_target_bytes(value a) { NO_METAL(); }
CAMLprim value lui_metal_gpu_ms(value a) { NO_METAL(); }
CAMLprim value lui_metal_present_async(value a) { NO_METAL(); }
CAMLprim value lui_metal_presented_frames(value a) { NO_METAL(); }
CAMLprim value lui_metal_presentation_samples(value a) { NO_METAL(); }
CAMLprim value lui_metal_set_frame_rate(value a, value b) { NO_METAL(); }
CAMLprim value lui_metal_request_frame_tick(value a) { NO_METAL(); }
CAMLprim value lui_metal_set_sdl_waiting(value a) { NO_METAL(); }
CAMLprim value lui_metal_warm(value a, value b) { NO_METAL(); }
CAMLprim value lui_metal_release(value a) { NO_METAL(); }

#endif
