#import <AVFoundation/AVFoundation.h>
#import <VideoToolbox/VideoToolbox.h>
#import <ImageIO/ImageIO.h>

static void Save(CVPixelBufferRef pb, NSString *folder, int n) {
    CGImageRef image = NULL;
    if (VTCreateCGImageFromCVPixelBuffer(pb, NULL, &image)) abort();
    NSString *file = [folder stringByAppendingPathComponent:[NSString stringWithFormat:@"frame-%04d.png", n]];
    CGImageDestinationRef out = CGImageDestinationCreateWithURL(
        (__bridge CFURLRef)[NSURL fileURLWithPath:file], CFSTR("public.png"), 1, NULL);
    CGImageDestinationAddImage(out, image, NULL);
    if (!CGImageDestinationFinalize(out)) abort();
    CFRelease(out);
    CGImageRelease(image);
}

static NSString *Codec(AVAssetTrack *track) {
    FourCharCode c = CMFormatDescriptionGetMediaSubType(
        (__bridge CMFormatDescriptionRef)track.formatDescriptions.firstObject);
    char codec[5] = {c >> 24, c >> 16, c >> 8, c, 0};
    return @(codec);
}

static NSDictionary *Sound(AVAsset *a, AVAssetTrack *track) {
    if (!track) return @{};
    AVAssetReader *r = [[AVAssetReader alloc] initWithAsset:a error:NULL];
    NSDictionary *pcm = @{
        AVFormatIDKey : @(kAudioFormatLinearPCM),
        AVLinearPCMBitDepthKey : @32,
        AVLinearPCMIsFloatKey : @YES,
        AVLinearPCMIsNonInterleaved : @NO
    };
    AVAssetReaderTrackOutput *out = [[AVAssetReaderTrackOutput alloc] initWithTrack:track outputSettings:pcm];
    [r addOutput:out];
    if (![r startReading]) abort();
    double energy = 0, peak = 0, start = 0, last = 0, rate = 0;
    int64_t n = 0, frames = 0;
    int channels = 0;
    CMSampleBufferRef s;
    while ((s = [out copyNextSampleBuffer])) {
        @autoreleasepool {
            CMBlockBufferRef b = CMSampleBufferGetDataBuffer(s);
            if (!b || !CMSampleBufferGetNumSamples(s)) {
                CFRelease(s);
                continue;
            }
            const AudioStreamBasicDescription *asbd =
                CMAudioFormatDescriptionGetStreamBasicDescription(CMSampleBufferGetFormatDescription(s));
            rate = asbd->mSampleRate;
            channels = asbd->mChannelsPerFrame;
            double t = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(s));
            if (!n) start = t;
            frames += CMSampleBufferGetNumSamples(s);
            last = t + CMSampleBufferGetNumSamples(s) / rate;
            size_t size = CMBlockBufferGetDataLength(b);
            float *samples = malloc(size);
            if (CMBlockBufferCopyDataBytes(b, 0, size, samples)) abort();
            for (size_t j = 0; j < size / sizeof(float); j++) {
                double v = samples[j];
                if (!isfinite(v)) abort();
                energy += v * v;
                peak = fmax(peak, fabs(v));
                n++;
            }
            free(samples);
            CFRelease(s);
        }
    }
    if (!n || r.status != AVAssetReaderStatusCompleted) abort();
    return @{
        @"codec" : Codec(track),
        @"rate_hz" : @(rate),
        @"frames" : @(frames),
        @"channels" : @(channels),
        @"start_s" : @(start),
        @"end_s" : @(last),
        @"sample_peak_dbfs" : peak ? @(20 * log10(peak)) : NSNull.null,
        @"rms_dbfs" : energy ? @(10 * log10(energy / n)) : NSNull.null,
        @"duration_s" : @(CMTimeGetSeconds(track.timeRange.duration))
    };
}

// The useful edge for the demo is the first broad white surface after the
// artwork. Check several scanlines so a thin contour or cursor can't qualify.
static int Panel(const uint8_t *base, size_t stride, int w, int h) {
    for (int x = w / 3; x < w * 9 / 10; x++) {
        int count = 0;
        for (int j = 0; j < 7; j++) {
            const uint8_t *p = base + (h * (35 + 5 * j) / 100) * stride + x * 4;
            if (p[0] > 225 && p[1] > 225 && p[2] > 225) count++;
        }
        if (count >= 6) return x;
    }
    return -1;
}

// Strongest two-pixel horizontal transition in a monochrome demo label.
static int Edge(const uint8_t *base, size_t stride, int x0, int y0, int x1, int y1) {
    int peak = 0;
    for (int y = y0; y < y1; y++)
        for (int x = x0; x + 2 < x1; x++) {
            const uint8_t *p = base + y * stride + x * 4;
            peak = MAX(peak, abs(p[1] - p[9]));
        }
    return peak;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc < 2) return 2;
        NSString *file = @(argv[1]), *folder = argc > 2 ? @(argv[2]) : nil;
        NSMutableIndexSet *save = [NSMutableIndexSet indexSet];
        if (argc > 3 && *argv[3])
            for (NSString *s in [@(argv[3]) componentsSeparatedByString:@","])
                [save addIndex:s.integerValue];
        AVURLAsset *a = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:file]
                                            options:@{
                                                AVURLAssetPreferPreciseDurationAndTimingKey : @YES
                                            }];
        AVAssetTrack *track = [a tracksWithMediaType:AVMediaTypeVideo].firstObject;
        if (!track) return 3;
        AVAssetReader *r = [[AVAssetReader alloc] initWithAsset:a error:NULL];
        AVAssetReaderTrackOutput *out = [[AVAssetReaderTrackOutput alloc]
             initWithTrack:track
            outputSettings:@{
                (id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA)
            }];
        out.alwaysCopiesSampleData = NO;
        [r addOutput:out];
        if (![r startReading]) return 4;
        int n = 0, broken = 0, black = 0;
        double maxDelta = 0, minDelta = 100, last = -1, first = 0;
        double fps = round(track.nominalFrameRate);
        NSMutableArray *details = [NSMutableArray array];
        NSDictionary *edges = nil;
        CMSampleBufferRef s;
        while ((s = [out copyNextSampleBuffer])) {
            @autoreleasepool {
                double t = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(s));
                if (!isfinite(t) || fabs(t - n / fps) > .00004) broken++;
                if (n) {
                    maxDelta = MAX(maxDelta, t - last);
                    minDelta = MIN(minDelta, t - last);
                } else
                    first = t;
                last = t;
                CVPixelBufferRef pb = CMSampleBufferGetImageBuffer(s);
                if (!pb) abort();
                if ([save containsIndex:n]) Save(pb, folder, n);
                CVPixelBufferLockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
                const uint8_t *base = CVPixelBufferGetBaseAddress(pb);
                size_t stride = CVPixelBufferGetBytesPerRow(pb), w = CVPixelBufferGetWidth(pb),
                       h = CVPixelBufferGetHeight(pb);
                if (!n && argc > 4 && !strcmp(argv[4], "--label-edges") && w == 1920 && h == 1080)
                    edges = @{
                        @"Forma" : @(Edge(base, stride, 350, 93, 515, 149)),
                        @"Geometry" : @(Edge(base, stride, 1292, 200, 1486, 260)),
                        @"Kinetic study" : @(Edge(base, stride, 855, 100, 1010, 145))
                    };
                int brightest = 0, reds = 0, whites = 0, lit = 0;
                uint64_t hash = 14695981039346656037ull, insetHash = hash;
                for (size_t y = 0; y < h; y += 8)
                    for (size_t x = 0; x < w; x += 8) {
                        const uint8_t *p = base + y * stride + x * 4;
                        int v = MAX(MAX(p[0], p[1]), p[2]);
                        brightest = MAX(brightest, v);
                        if (v > 32) lit++;
                        if (folder) {
                            unsigned value = (p[0] >> 4) | ((p[1] >> 4) << 4) | ((p[2] >> 4) << 8);
                            // Isolate the film's embedded canvas. The terminal clock,
                            // outer border, HUD and elapsed-time bar are all outside.
                            if (x > .425 * w && x < .70 * w && y > .32 * h && y < .69 * h)
                                insetHash = (insetHash ^ value) * 1099511628211ull;
                            if (x > .16 * w && x < .53 * w && y > .19 * h && y < .80 * h) {
                                hash = (hash ^ value) * 1099511628211ull;
                                if (p[2] > 100 && p[2] > p[1] * 1.8 && p[2] > p[0] * 1.6) reds++;
                                if (p[1] > 135 && abs(p[2] - p[1]) < 35 && abs(p[0] - p[1]) < 35) whites++;
                            }
                        }
                    }
                if (brightest < 32 || !lit) black++;
                if (folder)
                    [details addObject:@[
                        @(n), @(t), @(Panel(base, stride, (int)w, (int)h)), @(reds), @(whites), @(lit),
                        [NSString stringWithFormat:@"%016llx", hash],
                        [NSString stringWithFormat:@"%016llx", insetHash]
                    ]];
                CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
                n++;
                CFRelease(s);
            }
        }
        if (folder && ![[NSJSONSerialization dataWithJSONObject:details options:0 error:NULL]
                           writeToFile:[folder stringByAppendingPathComponent:@"decode.json"]
                            atomically:YES])
            return 5;
        NSDictionary *audio = Sound(a, [a tracksWithMediaType:AVMediaTypeAudio].firstObject);
        NSMutableDictionary *report = [@{
            @"codec" : Codec(track),
            @"width" : @(track.naturalSize.width),
            @"height" : @(track.naturalSize.height),
            @"duration_s" : @(CMTimeGetSeconds(a.duration)),
            @"video_duration_s" : @(CMTimeGetSeconds(track.timeRange.duration)),
            @"fps" : @(track.nominalFrameRate),
            @"decoded" : @(n),
            @"bytes" : [NSFileManager.defaultManager attributesOfItemAtPath:file error:NULL][NSFileSize],
            @"min_step_s" : @(minDelta),
            @"max_step_s" : @(maxDelta),
            @"bad_pts" : @(broken),
            @"black" : @(black),
            @"first_pts" : @(first),
            @"last_pts" : @(last),
            @"audio" : audio,
            @"reader_complete" : @(r.status == AVAssetReaderStatusCompleted),
            @"playable" : @(a.playable),
            @"tracks" : @(a.tracks.count)
        } mutableCopy];
        if (edges) report[@"label_edges"] = edges;
        puts([[[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:report
                                                                             options:0
                                                                               error:NULL]
                                    encoding:NSUTF8StringEncoding] UTF8String]);
        return broken || black || !n || r.status != AVAssetReaderStatusCompleted;
    }
}
