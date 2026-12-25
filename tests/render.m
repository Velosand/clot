#import "../src/clot.h"
#import "../src/motion.h"
#import <ImageIO/ImageIO.h>
#import <assert.h>

// This isolated test uses generated patches, never WindowServer. Its outputs
// live in .build and cannot serve as capture or throughput evidence.
static CVPixelBufferRef Surface(int w, int h) {
    CVPixelBufferRef pb = NULL;
    NSDictionary *attrs =
        @{(id)kCVPixelBufferIOSurfacePropertiesKey : @{},
          (id)kCVPixelBufferMetalCompatibilityKey : @YES};
    assert(!CVPixelBufferCreate(NULL, w, h, kCVPixelFormatType_32BGRA, (__bridge CFDictionaryRef)attrs, &pb));
    return pb;
}
static void Save(CVPixelBufferRef image, NSString *path) {
    CGImageRef frame = NULL;
    assert(!VTCreateCGImageFromCVPixelBuffer(image, NULL, &frame));
    NSURL *url = [NSURL fileURLWithPath:path];
    CGImageDestinationRef out =
        CGImageDestinationCreateWithURL((__bridge CFURLRef)url, CFSTR("public.png"), 1, NULL);
    CGImageDestinationAddImage(out, frame, NULL);
    assert(CGImageDestinationFinalize(out));
    CGImageRelease(frame);
    CFRelease(out);
}
static void Preview(NSString *folder, Renderer *r) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, DemoW, DemoH)
                                                   styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    Studio *v = [[Studio alloc] initWithFrame:NSMakeRect(0, 0, DemoW, DemoH)];
    window.contentView = v;
    CVPixelBufferRef src = Surface(DemoW * 2, DemoH * 2), dst = Surface(1920, 1080);
    CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    for (int i = 0; i < 4; i++) {
        @autoreleasepool {
            double t = (double[]){.3, 1.9, 4.7, 9.8}[i];
            if (i == 1) [v advance:1.31];
            if (i == 2) [v advance:4.09];
            if (i == 3) [v advance:7.05];
            [v advance:t];
            CVPixelBufferLockBaseAddress(src, 0);
            CGContextRef ctx = CGBitmapContextCreate(
                CVPixelBufferGetBaseAddress(src), DemoW * 2, DemoH * 2, 8, CVPixelBufferGetBytesPerRow(src),
                rgb, kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
            CGContextScaleCTM(ctx, 2, -2);
            CGContextTranslateCTM(ctx, 0, -DemoH);
            [NSGraphicsContext saveGraphicsState];
            NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx
                                                                                       flipped:YES];
            [v drawRect:v.bounds];
            [NSGraphicsContext restoreGraphicsState];
            CGContextRelease(ctx);
            CVPixelBufferUnlockBaseAddress(src, 0);
            double z = (i == 1 || i == 2) ? .46 : 0;
            Scene c = {.box = CGRectMake(188, 78, 1544, 924),
                       .cursor = v.pointer,
                       .focus = v.pointer,
                       .pan = CGPointMake(z * Framing(v.pointer.x), z * VerticalFraming(v.pointer.y)),
                       .zoom = 1 + z,
                       .clickAge = i == 1 ? .18 : 3,
                       .theme = Blood};
            assert([r paint:c from:src to:dst]);
            Save(dst,
                 [folder stringByAppendingPathComponent:[NSString stringWithFormat:@"design-%d.png", i]]);
        }
    }
    CGColorSpaceRelease(rgb);
    CVPixelBufferRelease(src);
    CVPixelBufferRelease(dst);
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        assert(argc == 2);
        PrepareApp();
        Renderer *r = [Renderer new];
        assert(r);
        NSString *dir = [@(argv[1]) stringByStandardizingPath];
        Preview(dir, r);
        CVPixelBufferRef src = Surface(800, 600);
        for (int i = 0; i < 3; i++) {
            @autoreleasepool {
                Settings *s = [Settings new];
                s.fps = (int[]){60, 30, 24}[i];
                s.width = i == 1 ? 3840 : 1920;
                s.height = s.width * 9 / 16;
                s.hevc = i == 2;
                s.path = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"patch-%d.mp4", i]];
                Movie *m = [[Movie alloc] initWithSettings:s];
                assert(!m.failure && m.hardware);
                for (int j = 0; j < 20; j++) {
                    @autoreleasepool {
                        CVPixelBufferLockBaseAddress(src, 0);
                        memset(CVPixelBufferGetBaseAddress(src), 60 + j * 8,
                               600 * CVPixelBufferGetBytesPerRow(src));
                        CVPixelBufferUnlockBaseAddress(src, 0);
                        Scene scene = {.box = CGRectMake(s.width * .20, 70, s.width * .60, s.height - 140),
                                       .theme = i,
                                       .cursor = {.5, .4},
                                       .focus = {.5, .4},
                                       .clickAge = j / 60.,
                                       .zoom = 1};
                        assert([m append:^BOOL(CVPixelBufferRef dst) {
                            return [r paint:scene from:src to:dst];
                        }]);
                    }
                }
                [m finish];
                if (m.failure) fprintf(stderr, "%s\n", m.failure.UTF8String);
                assert(!m.failure && m.written == 20);
                printf("ok • %d×%d %s at %d fps, 20 hardware samples\n", s.width, s.height,
                       s.hevc ? "HEVC" : "H.264", s.fps);
            }
        }
        CVPixelBufferRelease(src);
        return 0;
    }
}
