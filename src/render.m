#import "clot.h"
#import <Metal/Metal.h>
#import <simd/simd.h>

// Embed source so the released binary needs no .metallib or bundle at runtime.
static const unsigned char shader[] = {
#embed "composite.metal"
    , 0};

static void Dispatch(id<MTLComputeCommandEncoder> enc, id<MTLComputePipelineState> pipeline,
                     id<MTLTexture> src, id<MTLTexture> dst) {
    [enc setComputePipelineState:pipeline];
    [enc setTexture:src atIndex:0];
    [enc setTexture:dst atIndex:1];
    NSUInteger x = pipeline.threadExecutionWidth;
    [enc dispatchThreads:MTLSizeMake(dst.width, dst.height, 1)
        threadsPerThreadgroup:MTLSizeMake(x, MIN(8, pipeline.maxTotalThreadsPerThreadgroup / x), 1)];
    [enc endEncoding];
}

@implementation Renderer {
    id<MTLDevice> _gpu;
    id<MTLCommandQueue> _queue;
    id<MTLComputePipelineState> _pipeline, _reduce, _gaussian;
    id<MTLTexture> _soft, _temp;
    vector_float4 _rects[8];
    NSUInteger _count;
    CVMetalTextureCacheRef _textures;
}

- (instancetype)init {
    return [self initWithBlur:nil];
}

- (instancetype)initWithBlur:(NSArray<NSDictionary *> *)regions {
    if (!(self = [super init])) return nil;
    // Blood checks the public grammar. Refuse unusable native masks too,
    // before allocating a movie or starting capture.
    if (regions && (![regions isKindOfClass:NSArray.class] || regions.count > 8)) return nil;
    for (NSDictionary *r in regions) {
        if (![r isKindOfClass:NSDictionary.class] || r.count != 4 || !Number(r[@"x"]) || !Number(r[@"y"]) ||
            !Number(r[@"w"]) || !Number(r[@"h"]))
            return nil;
        double x = [r[@"x"] doubleValue], y = [r[@"y"] doubleValue];
        double right = x + [r[@"w"] doubleValue], bottom = y + [r[@"h"] doubleValue];
        if (x < 0 || y < 0 || right > 1 || bottom > 1 || (float)right <= (float)x ||
            (float)bottom <= (float)y)
            return nil;
        _rects[_count++] = (vector_float4){x, y, right, bottom};
    }
    _gpu = MTLCreateSystemDefaultDevice();
    _queue = [_gpu newCommandQueue];
    NSError *issue = nil;
    NSString *code = [NSString stringWithUTF8String:(const char *)shader];
    id<MTLLibrary> lib = [_gpu newLibraryWithSource:code options:nil error:&issue];
    id<MTLFunction> fn = [lib newFunctionWithName:@"composite"];
    if (fn) _pipeline = [_gpu newComputePipelineStateWithFunction:fn error:&issue];
    if (_pipeline && _count) {
        _reduce = [_gpu newComputePipelineStateWithFunction:[lib newFunctionWithName:@"reduce4"]
                                                      error:&issue];
        _gaussian = [_gpu newComputePipelineStateWithFunction:[lib newFunctionWithName:@"gaussian"]
                                                        error:&issue];
    }
    if (!_pipeline || !_queue || (_count && (!_reduce || !_gaussian)) ||
        CVMetalTextureCacheCreate(NULL, NULL, _gpu, NULL, &_textures)) {
        if (issue) fprintf(stderr, "clot: %s\n", issue.localizedDescription.UTF8String);
        return nil;
    }
    return self;
}

// One source-space blur serves every region, including overlaps. Two small
// private surfaces survive across frames. No output-space or CPU image copy.
- (BOOL)blur:(id<MTLTexture>)src in:(id<MTLCommandBuffer>)cmd {
    NSUInteger w = (src.width + 3) / 4, h = (src.height + 3) / 4;
    if (_soft.width != w || _soft.height != h || !_temp) {
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:src.pixelFormat
                                                                                     width:w
                                                                                    height:h
                                                                                 mipmapped:NO];
        d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
        d.storageMode = MTLStorageModePrivate;
        _soft = [_gpu newTextureWithDescriptor:d];
        _temp = [_gpu newTextureWithDescriptor:d];
        if (!_soft || !_temp) return NO;
    }
    id<MTLComputeCommandEncoder> enc = [cmd computeCommandEncoder];
    if (!enc) return NO;
    Dispatch(enc, _reduce, src, _soft);
    for (int i = 0; i < 2; i++) {
        enc = [cmd computeCommandEncoder];
        if (!enc) return NO;
        vector_float2 step = i ? (vector_float2){0, 1.f / h} : (vector_float2){1.f / w, 0};
        [enc setBytes:&step length:sizeof(step) atIndex:0];
        Dispatch(enc, _gaussian, i ? _temp : _soft, i ? _soft : _temp);
    }
    return YES;
}

- (BOOL)paint:(Scene)c from:(CVPixelBufferRef)src to:(CVPixelBufferRef)out {
    CVMetalTextureRef input = NULL, output = NULL;
    size_t w = CVPixelBufferGetWidth(out), h = CVPixelBufferGetHeight(out);
    CVReturn err = CVMetalTextureCacheCreateTextureFromImage(
        NULL, _textures, src, NULL, MTLPixelFormatBGRA8Unorm, CVPixelBufferGetWidth(src),
        CVPixelBufferGetHeight(src), 0, &input);
    if (err) return NO;
    err = CVMetalTextureCacheCreateTextureFromImage(NULL, _textures, out, NULL, MTLPixelFormatBGRA8Unorm, w,
                                                    h, 0, &output);
    if (err) {
        CFRelease(input);
        return NO;
    }
    vector_float4 uniforms[] = {{c.box.origin.x, c.box.origin.y, c.box.size.width, c.box.size.height},
                                {c.zoom, c.pan.x, c.pan.y, c.theme},
                                {c.cursor.x, c.cursor.y, c.clickAge, h / 1080.0},
                                {c.focus.x, c.focus.y, _count, 0}};
    id<MTLTexture> source = CVMetalTextureGetTexture(input);
    id<MTLCommandBuffer> cmd = [_queue commandBuffer];
    id<MTLComputeCommandEncoder> enc = nil;
    if (!_count || [self blur:source in:cmd]) enc = [cmd computeCommandEncoder];
    if (enc) {
        [enc setBytes:uniforms length:sizeof(uniforms) atIndex:0];
        [enc setBytes:_rects length:sizeof(_rects) atIndex:1];
        [enc setTexture:_count ? _soft : source atIndex:2];
        Dispatch(enc, _pipeline, source, CVMetalTextureGetTexture(output));
        [cmd commit];
        [cmd waitUntilCompleted];
    }
    CFRelease(input);
    CFRelease(output);
    return enc && cmd.status == MTLCommandBufferStatusCompleted;
}

- (void)dealloc {
    if (_textures) CFRelease(_textures);
}
@end
