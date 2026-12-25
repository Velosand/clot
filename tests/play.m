#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>

// Play at normal speed to a real offscreen AVPlayerItemVideoOutput. Keep the
// player's own volume muted and leave the Mac's audio settings untouched.
int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 2) return 2;
        AVPlayerItem *item = [AVPlayerItem playerItemWithURL:[NSURL fileURLWithPath:@(argv[1])]];
        AVPlayerItemVideoOutput *sink = [[AVPlayerItemVideoOutput alloc] initWithPixelBufferAttributes:@{
            (id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA)
        }];
        [item addOutput:sink];
        AVPlayer *player = [AVPlayer playerWithPlayerItem:item];
        player.muted = YES;
        __block BOOL ended = NO;
        __block int stalls = 0;
        NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
        id end = [nc addObserverForName:AVPlayerItemDidPlayToEndTimeNotification
                                 object:item
                                  queue:NSOperationQueue.mainQueue
                             usingBlock:^(NSNotification *n) {
                                 ended = YES;
                             }];
        id stall = [nc addObserverForName:AVPlayerItemPlaybackStalledNotification
                                   object:item
                                    queue:NSOperationQueue.mainQueue
                               usingBlock:^(NSNotification *n) {
                                   stalls++;
                               }];
        [player play];
        double start = CACurrentMediaTime(), last = -1, first = -1, gap = 0;
        int frames = 0;
        while (!ended && CACurrentMediaTime() - start < 85 && item.status != AVPlayerItemStatusFailed) {
            @autoreleasepool {
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.0015]];
                CMTime t = [sink itemTimeForHostTime:CACurrentMediaTime()];
                if ([sink hasNewPixelBufferForItemTime:t]) {
                    CMTime shown;
                    CVPixelBufferRef pb = [sink copyPixelBufferForItemTime:t itemTimeForDisplay:&shown];
                    if (pb) {
                        double pts = CMTimeGetSeconds(shown);
                        if (last >= 0) gap = MAX(gap, pts - last);
                        if (!frames) first = pts;
                        last = pts;
                        frames++;
                        CVPixelBufferRelease(pb);
                    }
                }
            }
        }
        [nc removeObserver:end];
        [nc removeObserver:stall];
        printf("{\"ended\":%s,\"stalls\":%d,\"frames_observed\":%d,\"first_pts\":%.6f,\"last_pts\":%.6f,"
               "\"largest_gap_s\":%.6f,\"elapsed_s\":%.6f}\n",
               ended ? "true" : "false", stalls, frames, first, last, gap, CACurrentMediaTime() - start);
        if (item.error) fprintf(stderr, "%s\n", item.error.localizedDescription.UTF8String);
        return !ended || stalls || !frames;
    }
}
