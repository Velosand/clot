#import "film.h"
#import <AVFoundation/AVFoundation.h>
#import <VideoToolbox/VideoToolbox.h>
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#import <unistd.h>

static void fail(NSString *reason) {
    fprintf(stderr, "film: %s\n", (reason ?: @"Unknown media error").UTF8String);
    exit(2);
}
static NSURL *URL(NSString *file) {
    return [NSURL fileURLWithPath:file];
}

@interface Take : NSObject
- (instancetype)initWithFile:(NSString *)path;
- (CGImageRef)imageAt:(int)index CF_RETURNS_RETAINED;
@end
@implementation Take {
    AVAssetReader *_reader;
    AVAssetReaderTrackOutput *_out;
    int _next;
}
- (instancetype)initWithFile:(NSString *)path {
    if (!(self = [super init])) return nil;
    AVURLAsset *a = [AVURLAsset URLAssetWithURL:URL(path)
                                        options:@{AVURLAssetPreferPreciseDurationAndTimingKey : @YES}];
    AVAssetTrack *video = [a tracksWithMediaType:AVMediaTypeVideo].firstObject;
    if (!video || video.nominalFrameRate != 60 || video.naturalSize.width != 1920 ||
        video.naturalSize.height != 1080 || fabs(CMTimeGetSeconds(a.duration) - 10) > .002)
        fail(@"Expected the 10-second 1080p60 clot demo.");
    _reader = [[AVAssetReader alloc] initWithAsset:a error:NULL];
    _out = [[AVAssetReaderTrackOutput alloc]
         initWithTrack:video
        outputSettings:@{(id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA)}];
    _out.alwaysCopiesSampleData = NO;
    [_reader addOutput:_out];
    if (![_reader startReading]) fail(_reader.error.localizedDescription);
    return self;
}
- (CGImageRef)imageAt:(int)index {
    if (index < _next) fail(@"Demo frames must be consumed in order.");
    for (;;) {
        CMSampleBufferRef s = [_out copyNextSampleBuffer];
        if (!s) fail(@"Unexpected end of raw demo.");
        double t = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(s));
        if (fabs(t - _next / 60.) > 1e-5) fail(@"Discontinuous raw demo.");
        if (_next++ < index) {
            CFRelease(s);
            continue;
        }
        CGImageRef image = NULL;
        if (VTCreateCGImageFromCVPixelBuffer(CMSampleBufferGetImageBuffer(s), NULL, &image))
            fail(@"Demo frame conversion failed.");
        CFRelease(s);
        return image;
    }
}
- (void)dealloc {
    [_reader cancelReading];
}
@end

static void Draw(void *base, size_t stride, int w, int h, int n, Stats numbers, Take *source) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(base, w, h, 8, stride, space,
                                             kCGBitmapByteOrder32Little | kCGImageAlphaNoneSkipFirst);
    CGColorSpaceRelease(space);
    if (!ctx) fail(@"No bitmap context.");
    CGContextTranslateCTM(ctx, 0, h);
    CGContextScaleCTM(ctx, w / (double)FilmW, -h / (double)FilmH);
    CGImageRef demo = NULL;
    if (source && n >= ShowcaseCuts[0] && n < ShowcaseCuts[1])
        demo = [source imageAt:n - ShowcaseCuts[0] + DemoOffset];
    Art(ctx, n, numbers, demo);
    if (demo) CGImageRelease(demo);
    CGContextRelease(ctx);
    Palette(base, w, h, stride);
}

static void Still(NSString *folder, int n, Stats numbers, Take *source) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(NULL, FilmW, FilmH, 8, FilmW * 4, space,
                                             kCGBitmapByteOrder32Little | kCGImageAlphaNoneSkipFirst);
    CGColorSpaceRelease(space);
    Draw(CGBitmapContextGetData(ctx), FilmW * 4, FilmW, FilmH, n, numbers, source);
    CGImageRef frame = CGBitmapContextCreateImage(ctx);
    NSString *file = [folder stringByAppendingPathComponent:[NSString stringWithFormat:@"frame-%04d.png", n]];
    CGImageDestinationRef out =
        CGImageDestinationCreateWithURL((__bridge CFURLRef)URL(file), CFSTR("public.png"), 1, NULL);
    if (!out) fail(@"Cannot create still.");
    CGImageDestinationAddImage(out, frame, NULL);
    if (!CGImageDestinationFinalize(out)) fail(@"Could not write still.");
    CFRelease(out);
    CGImageRelease(frame);
    CGContextRelease(ctx);
}

static CMAudioFormatDescriptionRef pcmFormat(void) {
    AudioStreamBasicDescription asbd = {.mSampleRate = 48000,
                                        .mFormatID = kAudioFormatLinearPCM,
                                        .mFormatFlags =
                                            kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                                        .mBytesPerPacket = 4,
                                        .mFramesPerPacket = 1,
                                        .mBytesPerFrame = 4,
                                        .mChannelsPerFrame = 2,
                                        .mBitsPerChannel = 16};
    CMAudioFormatDescriptionRef fmt = NULL;
    if (CMAudioFormatDescriptionCreate(NULL, &asbd, 0, NULL, 0, NULL, NULL, &fmt)) fail(@"Bad PCM format.");
    return fmt;
}
static void audioChunk(AVAssetWriterInput *input, CMAudioFormatDescriptionRef fmt, NSData *pcm, int first,
                       int count) {
    CMBlockBufferRef block = NULL;
    const uint8_t *bytes = pcm.bytes;
    if (CMBlockBufferCreateWithMemoryBlock(NULL, NULL, count * 4, NULL, NULL, 0, count * 4, 0, &block) ||
        CMBlockBufferReplaceDataBytes(bytes + first * 4, block, 0, count * 4))
        fail(@"Bad audio buffer.");
    CMSampleBufferRef s = NULL;
    if (CMAudioSampleBufferCreateReadyWithPacketDescriptions(NULL, block, fmt, count,
                                                             CMTimeMake(first, 48000), NULL, &s))
        fail(@"Bad audio timestamp.");
    CFRelease(block);
    if (![input appendSampleBuffer:s]) fail(@"Could not append audio.");
    CFRelease(s);
}

static void movie(NSString *file, NSString *sound, Stats numbers, Take *source, BOOL draft, BOOL smoke) {
    int seconds = smoke ? 5 : FilmSeconds;
    int w = draft ? 960 : FilmW, h = draft ? 540 : FilmH, fps = draft ? 30 : Rate;
    NSData *pcm = [NSData dataWithContentsOfFile:sound];
    if (pcm.length != FilmSeconds * 48000 * 4)
        fail(@"The soundtrack must be 32 seconds of stereo 48 kHz PCM.");
    NSError *issue = nil;
    AVAssetWriter *writer = [[AVAssetWriter alloc] initWithURL:URL(file)
                                                      fileType:AVFileTypeMPEG4
                                                         error:&issue];
    if (!writer) fail(issue.localizedDescription);
    writer.shouldOptimizeForNetworkUse = YES;
    NSDictionary *settings = @{
        AVVideoCodecKey : AVVideoCodecTypeH264,
        AVVideoWidthKey : @(w),
        AVVideoHeightKey : @(h),
        AVVideoEncoderSpecificationKey :
            @{(id)kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder : @YES},
        AVVideoCompressionPropertiesKey : @{
            AVVideoAverageBitRateKey : @(draft ? 8500000 : 42000000),
            AVVideoExpectedSourceFrameRateKey : @(fps),
            AVVideoAllowFrameReorderingKey : @NO,
            AVVideoMaxKeyFrameIntervalKey : @(fps),
            AVVideoProfileLevelKey : AVVideoProfileLevelH264HighAutoLevel
        },
        AVVideoColorPropertiesKey : @{
            AVVideoColorPrimariesKey : AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey : AVVideoTransferFunction_IEC_sRGB,
            AVVideoYCbCrMatrixKey : AVVideoYCbCrMatrix_ITU_R_709_2
        }
    };
    AVAssetWriterInput *video = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo
                                                                   outputSettings:settings];
    video.mediaTimeScale = 60000;
    NSDictionary *attributes = @{
        (id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA),
        (id)kCVPixelBufferWidthKey : @(w),
        (id)kCVPixelBufferHeightKey : @(h),
        (id)kCVPixelBufferIOSurfacePropertiesKey : @{}
    };
    AVAssetWriterInputPixelBufferAdaptor *pool = [AVAssetWriterInputPixelBufferAdaptor
        assetWriterInputPixelBufferAdaptorWithAssetWriterInput:video
                                   sourcePixelBufferAttributes:attributes];
    CMAudioFormatDescriptionRef fmt = pcmFormat();
    AVAssetWriterInput *audio =
        [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio
                                           outputSettings:@{
                                               AVFormatIDKey : @(kAudioFormatMPEG4AAC),
                                               AVSampleRateKey : @48000,
                                               AVNumberOfChannelsKey : @2,
                                               AVEncoderBitRateKey : @256000
                                           }
                                         sourceFormatHint:fmt];
    if (![writer canAddInput:video]) fail(@"H.264 output unavailable.");
    [writer addInput:video];
    if (![writer canAddInput:audio]) fail(@"AAC output unavailable.");
    [writer addInput:audio];
    if (![writer startWriting]) fail(writer.error.localizedDescription);
    [writer startSessionAtSourceTime:kCMTimeZero];
    // H.264 and AAC have different priming depths. Waiting on one track
    // while holding the other at the same PTS can deadlock the interleaver.
    int i = 0, j = 0, total = seconds * fps, audioPerFrame = 48000 / fps;
    double lastProgress = CACurrentMediaTime();
    while (i < total || j < total) {
        @autoreleasepool {
            BOOL v = i < total && video.readyForMoreMediaData;
            BOOL a = j < total && audio.readyForMoreMediaData;
            if (!v && !a) {
                if (writer.status == AVAssetWriterStatusFailed || CACurrentMediaTime() - lastProgress > 15)
                    fail(writer.error.localizedDescription
                             ?: [NSString
                                    stringWithFormat:@"Writer stalled at frame %d, audio chunk %d.", i, j]);
                usleep(1000);
                continue;
            }
            if (a && (!v || j < i)) {
                audioChunk(audio, fmt, pcm, j * audioPerFrame, audioPerFrame);
                if (++j == total) [audio markAsFinished];
            } else {
                if (!(i % (fps * 4))) fprintf(stderr, "  %2ds / %ds\n", i / fps, seconds);
                CVPixelBufferRef pb = NULL;
                if (CVPixelBufferPoolCreatePixelBuffer(NULL, pool.pixelBufferPool, &pb))
                    fail(@"No film surface.");
                if (CVPixelBufferLockBaseAddress(pb, 0)) fail(@"Cannot lock film surface.");
                Draw(CVPixelBufferGetBaseAddress(pb), CVPixelBufferGetBytesPerRow(pb), w, h, i * (Rate / fps),
                     numbers, source);
                CVPixelBufferUnlockBaseAddress(pb, 0);
                if (![pool appendPixelBuffer:pb withPresentationTime:CMTimeMake(i, fps)])
                    fail(writer.error.localizedDescription);
                CVPixelBufferRelease(pb);
                if (++i == total) [video markAsFinished];
            }
            lastProgress = CACurrentMediaTime();
        }
    }
    [writer endSessionAtSourceTime:CMTimeMake(seconds, 1)];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [writer finishWritingWithCompletionHandler:^{
        dispatch_semaphore_signal(done);
    }];
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC)) ||
        writer.status != AVAssetWriterStatusCompleted)
        fail(writer.error.localizedDescription ?: @"Mux timeout.");
    CFRelease(fmt);
}
int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 6) fail(@"Invoke video/render.sh.");
        NSString *mode = @(argv[1]), *folder = @(argv[2]);
        NSDictionary *s = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[3])]
                                                          options:0
                                                            error:NULL];
        Stats stats = {.bytes = [s[@"bytes"] longValue],
                       .idleMiB = [s[@"idle_mib"] doubleValue],
                       .recordingMiB = [s[@"recording_mib"] doubleValue],
                       .fps = [s[@"encode_fps"] doubleValue],
                       .latency = [s[@"latency_ms"] doubleValue],
                       .measured = [s[@"measured"] boolValue]};
        if (stats.bytes <= 0 || stats.bytes >= 500000) fail(@"No release binary size.");
        Take *source = strcmp(argv[4], "-") ? [[Take alloc] initWithFile:@(argv[4])] : nil;
        if ([mode isEqual:@"stills"] || [mode isEqual:@"layout"]) {
            for (size_t i = 0; i < sizeof(StillFrames) / sizeof(*StillFrames); i++) {
                @autoreleasepool {
                    Still(folder, StillFrames[i], stats, source);
                }
            }
        } else {
            BOOL smoke = [mode isEqual:@"smoke"];
            if (!smoke && ![mode isEqual:@"timing"] && (!stats.measured || !source))
                fail(@"Finals and drafts require a verified demo and live measurements.");
            movie(folder, @(argv[5]), stats, source, [mode isEqual:@"draft"], smoke);
        }
    }
    return 0;
}
