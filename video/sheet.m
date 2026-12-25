#import <AppKit/AppKit.h>

// A technical contact sheet from decoded or rendered stills. Never part of
// the movie. Keep frame numbers visible when reviewing cuts at phone size.
int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 3) return 2;
        NSString *dir = @(argv[1]);
        NSArray *files = [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:NULL];
        files = [[files filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(
                                                                     NSString *file, NSDictionary *vars) {
                            return [file hasPrefix:@"frame-"] && [file.pathExtension isEqual:@"png"];
                        }]] sortedArrayUsingSelector:@selector(compare:)];
        if (!files.count) return 3;
        const int cols = 4, w = 400, h = 225, pad = 14;
        int rows = ((int)files.count + cols - 1) / cols;
        int width = cols * (w + pad) + pad, height = rows * (h + pad + 25) + pad;
        NSBitmapImageRep *canvas =
            [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                    pixelsWide:width
                                                    pixelsHigh:height
                                                 bitsPerSample:8
                                               samplesPerPixel:4
                                                      hasAlpha:YES
                                                      isPlanar:NO
                                                colorSpaceName:NSCalibratedRGBColorSpace
                                                   bytesPerRow:0
                                                  bitsPerPixel:0];
        NSGraphicsContext *g = [NSGraphicsContext graphicsContextWithBitmapImageRep:canvas];
        NSGraphicsContext.currentContext = g;
        g.imageInterpolation = NSImageInterpolationHigh;
        [[NSColor colorWithWhite:.125 alpha:1] setFill];
        NSRectFill(NSMakeRect(0, 0, width, height));
        for (int i = 0; i < (int)files.count; i++) {
            @autoreleasepool {
                NSString *file = files[i];
                NSImage *img =
                    [[NSImage alloc] initWithContentsOfFile:[dir stringByAppendingPathComponent:file]];
                if (!img) return 4;
                int x = pad + i % cols * (w + pad), y = height - pad - (i / cols) * (h + pad + 25) - h;
                [img drawInRect:NSMakeRect(x, y, w, h)];
                NSString *label = [file.stringByDeletingPathExtension substringFromIndex:6];
                [label drawAtPoint:NSMakePoint(x, y - 21)
                    withAttributes:@{
                        NSFontAttributeName : [NSFont fontWithName:@"Menlo" size:13],
                        NSForegroundColorAttributeName : NSColor.whiteColor
                    }];
            }
        }
        NSData *png = [canvas representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        return [png writeToFile:@(argv[2]) atomically:YES] ? 0 : 5;
    }
}
