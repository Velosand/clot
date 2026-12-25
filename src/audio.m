#import "audio.h"

// Three seconds of stereo floats, allocated only for audio takes. Every slot
// is an absolute host-clock sample modulo Capacity, cleared once consumed.
enum { Capacity = 3 * AudioRate, Chunk = 1024 };
typedef struct {
    float left, right;
} Stereo;

@implementation AudioMix {
    AudioMode _mode;
    AVAudioConverter *_converter[2];
    AVAudioFormat *_pcm;
    int64_t _through[2], _captured[2];
    Stereo *_ring;
}

- (instancetype)initWithMode:(AudioMode)mode {
    if (!(self = [super init])) return nil;
    _mode = mode;
    _stop = INT64_MAX;
    _ring = calloc(Capacity, sizeof(Stereo));
    if (!_ring) return nil;
    _pcm = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32
                                            sampleRate:AudioRate
                                              channels:2
                                           interleaved:YES];
    _input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio
                                                outputSettings:@{
                                                    AVFormatIDKey : @(kAudioFormatMPEG4AAC),
                                                    AVSampleRateKey : @(AudioRate),
                                                    AVNumberOfChannelsKey : @2,
                                                    AVEncoderBitRateKey : @192000
                                                }
                                              sourceFormatHint:_pcm.formatDescription];
    _input.expectsMediaDataInRealTime = YES;
    return self;
}

- (BOOL)complete {
    return (!(_mode & AudioSystem) || _through[0] >= _stop) && (!(_mode & AudioMic) || _through[1] >= _stop);
}

- (NSDictionary *)capturedFrames {
    return @{@"system" : @(MIN(_captured[0], _stop)), @"mic" : @(MIN(_captured[1], _stop))};
}

// SCK uses the microphone's native layout and rate, independent of the
// requested system format. Keep each resampler's phase across packets.
- (AVAudioPCMBuffer *)convert:(CMSampleBufferRef)sample source:(int)source {
    AVAudioFormat *format =
        [[AVAudioFormat alloc] initWithCMAudioFormatDescription:CMSampleBufferGetFormatDescription(sample)];
    AVAudioFrameCount count = (AVAudioFrameCount)CMSampleBufferGetNumSamples(sample);
    AVAudioPCMBuffer *raw = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:count];
    raw.frameLength = count;
    if (!raw || CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, 0, count, raw.mutableAudioBufferList))
        return nil;
    if (format.sampleRate == AudioRate && format.commonFormat == AVAudioPCMFormatFloat32 &&
        format.channelCount <= 2)
        return raw;
    AVAudioConverter *converter = _converter[source];
    if (![converter.inputFormat isEqual:format]) {
        AVAudioFormat *dest =
            [[AVAudioFormat alloc] initStandardFormatWithSampleRate:AudioRate
                                                           channels:MIN(format.channelCount, 2)];
        _converter[source] = converter = [[AVAudioConverter alloc] initFromFormat:format toFormat:dest];
        converter.primeMethod = AVAudioConverterPrimeMethod_None;
    }
    if (!converter) return nil;
    AVAudioFrameCount capacity = ceil((double)count * AudioRate / format.sampleRate) + 128;
    AVAudioPCMBuffer *out = [[AVAudioPCMBuffer alloc] initWithPCMFormat:converter.outputFormat
                                                          frameCapacity:capacity];
    __block BOOL supplied = NO;
    AVAudioConverterOutputStatus status =
        [converter convertToBuffer:out
                             error:NULL
                withInputFromBlock:^AVAudioBuffer *(AVAudioPacketCount requested,
                                                    AVAudioConverterInputStatus *state) {
                    if (supplied) {
                        *state = AVAudioConverterInputStatus_NoDataNow;
                        return nil;
                    }
                    supplied = YES;
                    *state = AVAudioConverterInputStatus_HaveData;
                    return raw;
                }];
    return status == AVAudioConverterOutputStatus_Error ? nil : out;
}

- (NSString *)capture:(CMSampleBufferRef)sample microphone:(BOOL)mic {
    if (!CMSampleBufferDataIsReady(sample) || !CMSampleBufferGetNumSamples(sample)) return nil;
    CMTime delta = CMTimeSubtract(CMSampleBufferGetPresentationTimeStamp(sample), _origin);
    if (!CMTIME_IS_NUMERIC(delta)) return @"Missing audio timestamp.";
    int64_t first = CMTimeConvertScale(delta, AudioRate, kCMTimeRoundingMethod_Default).value;
    if (first >= _stop) return nil;
    AVAudioPCMBuffer *pcm = [self convert:sample source:mic];
    if (!pcm) return @"Cannot convert capture audio to 48 kHz PCM.";
    int64_t end = MIN(first + pcm.frameLength, _stop);
    if (end > _written + Capacity) return @"Audio writer fell behind or capture clock changed.";
    // Clip pre-roll and overlapping packets independently. Missing intervals
    // stay zero. A late microphone can never move the system track in time.
    int64_t start = MAX(MAX(first, _written), _through[mic]);
    if (end <= start) return nil;
    float *left = pcm.floatChannelData[0], *right = pcm.floatChannelData[pcm.format.channelCount - 1];
    float gain = _mode == AudioBoth ? .45f : .9f;
    for (int64_t n = start; n < end; n++) {
        size_t i = (n - first) * pcm.stride;
        Stereo *frame = &_ring[n % Capacity];
        frame->left += gain * fminf(1, fmaxf(-1, left[i]));
        frame->right += gain * fminf(1, fmaxf(-1, right[i]));
    }
    _captured[mic] += end - start;
    _through[mic] = end;
    return nil;
}

- (NSString *)drainTo:(int64_t)end {
    while (_written < end && _input.readyForMoreMediaData) {
        size_t offset = _written % Capacity;
        size_t count = MIN(MIN(end - _written, Chunk), (int64_t)(Capacity - offset));
        // A manual stop can fall inside the last video frame. Only silence
        // may fill the remainder, including any queued look-ahead samples.
        size_t valid = MIN((int64_t)count, MAX(0, _stop - _written));
        if (valid < count) memset(_ring + offset + valid, 0, (count - valid) * sizeof(Stereo));
        size_t size = count * sizeof(Stereo);
        CMBlockBufferRef block = NULL;
        CMSampleBufferRef sample = NULL;
        OSStatus rc = CMBlockBufferCreateWithMemoryBlock(NULL, NULL, size, NULL, NULL, 0, size, 0, &block);
        if (!rc) rc = CMBlockBufferReplaceDataBytes(_ring + offset, block, 0, size);
        if (!rc)
            rc = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                NULL, block, _pcm.formatDescription, count, CMTimeMake(_written, AudioRate), NULL, &sample);
        BOOL ok = !rc && [_input appendSampleBuffer:sample];
        if (sample) CFRelease(sample);
        if (block) CFRelease(block);
        if (!ok) return @"Could not append audio to the MP4.";
        memset(_ring + offset, 0, size);
        _written += count;
    }
    return nil;
}

- (void)dealloc {
    free(_ring);
}
@end
