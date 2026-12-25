#pragma once
#import "clot.h"
#import <AVFoundation/AVFoundation.h>

enum { AudioRate = 48000 };

// The main run loop owns PCM conversion, mixing and the audio writer input.
// The video callback only publishes the start of the shared writer session.
@interface AudioMix : NSObject
@property (nonatomic) CMTime origin;
@property (nonatomic) int64_t stop;
@property (nonatomic, readonly) BOOL complete;
@property (nonatomic, readonly) NSDictionary *capturedFrames;
@property (nonatomic, readonly) AVAssetWriterInput *input;
@property (nonatomic, readonly) int64_t written;
- (instancetype)initWithMode:(AudioMode)mode;
- (NSString *)capture:(CMSampleBufferRef)sample microphone:(BOOL)mic;
- (NSString *)drainTo:(int64_t)end;
@end
