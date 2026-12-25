#import "clot.h"
#import <Metal/Metal.h>
#import <simd/simd.h>

// Embed source so the released binary needs no .metallib or bundle at runtime.
static const unsigned char shader[] = {
#embed "composite.metal"
    , 0};

@implementation Renderer {
    id<MTLDevice> _gpu;
    id<MTLCommandQueue> _queue;
    id<MTLComputePipelineState> _pipeline;
    CVMetalTextureCacheRef _textures;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _gpu = MTLCreateSystemDefaultDevice();
    _queue = [_gpu newCommandQueue];
    NSError *issue = nil;
    NSString *code = [NSString stringWithUTF8String:(const char *)shader];
    id<MTLLibrary> lib = [_gpu newLibraryWithSource:code options:nil error:&issue];
    id<MTLFunction> fn = [lib newFunctionWithName:@"composite"];
    if (fn) _pipeline = [_gpu newComputePipelineStateWithFunction:fn error:&issue];
    if (!_pipeline || !_queue || CVMetalTextureCacheCreate(NULL, NULL, _gpu, NULL, &_textures)) {
        if (issue) fprintf(stderr, "clot: %s\n", issue.localizedDescription.UTF8String);
        return nil;
    }
    return self;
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
                                {c.focus.x, c.focus.y, 0, 0}};
    id<MTLCommandBuffer> cmd = [_queue commandBuffer];
    id<MTLComputeCommandEncoder> enc = [cmd computeCommandEncoder];
    [enc setComputePipelineState:_pipeline];
    [enc setTexture:CVMetalTextureGetTexture(input) atIndex:0];
    [enc setTexture:CVMetalTextureGetTexture(output) atIndex:1];
    [enc setBytes:uniforms length:sizeof(uniforms) atIndex:0];
    NSUInteger x = _pipeline.threadExecutionWidth;
    [enc dispatchThreads:MTLSizeMake(w, h, 1)
        threadsPerThreadgroup:MTLSizeMake(x, MIN(8, _pipeline.maxTotalThreadsPerThreadgroup / x), 1)];
    [enc endEncoding];
    [cmd commit];
    [cmd waitUntilCompleted];
    CFRelease(input);
    CFRelease(output);
    return cmd.status == MTLCommandBufferStatusCompleted;
}

- (void)dealloc {
    if (_textures) CFRelease(_textures);
}
@end
