#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreText/CoreText.h>
#import "timing.h"

typedef struct {
    long bytes;
    double idleMiB, recordingMiB, latency, fps;
    BOOL measured;
} Stats;

void Art(CGContextRef target, int frame, Stats stats, CGImageRef demo);
void ImageIn(CGContextRef target, CGImageRef image, CGRect rect);
void Palette(unsigned char *base, size_t width, size_t height, size_t stride);
