#import "../src/audio.h"
#import <assert.h>
#import <unistd.h>

// Known full-scale sources with different clocks and layouts. This test never
// opens a device. The result is decoded independently in media.py.
static void Send(AudioMix *mix, int tick, BOOL mic) {
    int rate = mic ? 44100 : AudioRate, channels = mic ? 1 : 2;
    int count = rate / 100;
    AVAudioFormat *format = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32
                                                             sampleRate:rate
                                                               channels:channels
                                                            interleaved:YES];
    float samples[960] = {};
    for (int i = 0; i < count; i++) {
        double seconds = tick * .01 + (double)i / rate;
        samples[channels * i] = sin(2 * M_PI * (mic ? 500 : 1000) * seconds);
    }
    size_t size = count * channels * sizeof(float);
    CMBlockBufferRef block = NULL;
    CMSampleBufferRef sample = NULL;
    assert(!CMBlockBufferCreateWithMemoryBlock(NULL, NULL, size, NULL, NULL, 0, size, 0, &block));
    assert(!CMBlockBufferReplaceDataBytes(samples, block, 0, size));
    assert(!CMAudioSampleBufferCreateReadyWithPacketDescriptions(NULL, block, format.formatDescription, count,
                                                                 CMTimeAdd(mix.origin, CMTimeMake(tick, 100)),
                                                                 NULL, &sample));
    assert(![mix capture:sample microphone:mic]);
    CFRelease(sample);
    CFRelease(block);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        assert(argc == 2);
        AudioMix *mix = [[AudioMix alloc] initWithMode:AudioBoth];
        mix.origin = CMTimeMake(12345, 1);
        mix.stop = AudioRate;
        AVAssetWriter *writer = [[AVAssetWriter alloc] initWithURL:[NSURL fileURLWithPath:@(argv[1])]
                                                          fileType:AVFileTypeAppleM4A
                                                             error:NULL];
        [writer addInput:mix.input];
        assert([writer startWriting]);
        [writer startSessionAtSourceTime:kCMTimeZero];
        for (int i = -10; i < 110; i++) {
            @autoreleasepool {
                if (i < 0 || (i >= 10 && i < 70)) Send(mix, i, NO);
                if (i == 40) Send(mix, i, NO); // Duplicate must not double the gain.
                if (i >= 30 && i < 90) Send(mix, i, YES);
                if (i >= 100) Send(mix, i, NO);
            }
        }
        assert([mix.capturedFrames[@"system"] intValue] == 28800);
        assert(abs([mix.capturedFrames[@"mic"] intValue] - 28800) < 100);
        double deadline = Now() + 3;
        while (mix.written < AudioRate && Now() < deadline) {
            assert(![mix drainTo:AudioRate]);
            usleep(1000);
        }
        assert(mix.written == AudioRate);
        [mix.input markAsFinished];
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        [writer finishWritingWithCompletionHandler:^{
            dispatch_semaphore_signal(done);
        }];
        assert(!dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)));
        assert(writer.status == AVAssetWriterStatusCompleted);
    }
}
