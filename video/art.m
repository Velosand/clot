#import "film.h"
#import "brand.h"

// A 1920 × 1080 virtual stage. All geometry and visual events are indexed by
// the master frame, so stills, half-size drafts and finals share one timeline.
typedef enum { K, W, R } Ink;
static const uint8_t rgb[][3] = {{0, 0, 0}, {255, 255, 255}, {229, 26, 49}};
static CGContextRef g;
static int frame;
static Stats stats;
static const int bayer[8][8] = {{0, 48, 12, 60, 3, 51, 15, 63}, {32, 16, 44, 28, 35, 19, 47, 31},
                                {8, 56, 4, 52, 11, 59, 7, 55},  {40, 24, 36, 20, 43, 27, 39, 23},
                                {2, 50, 14, 62, 1, 49, 13, 61}, {34, 18, 46, 30, 33, 17, 45, 29},
                                {10, 58, 6, 54, 9, 57, 5, 53},  {42, 26, 38, 22, 41, 25, 37, 21}};
static inline double clamp(double t) {
    return fmin(1, fmax(0, t));
}
static inline double ease(double t) {
    t = clamp(t);
    return t * t * (3 - 2 * t);
}
static inline double out(double t) {
    return 1 - pow(1 - clamp(t), 3);
}
static inline double unit(uint32_t x) {
    x += Seed;
    x ^= x >> 16;
    x *= 0x7feb352d;
    x ^= x >> 15;
    x *= 0x846ca68b;
    x ^= x >> 16;
    return x / 4294967296.;
}
static inline int shot(const int *cuts, int count) {
    int i = 0;
    while (i + 1 < count && frame >= cuts[i + 1])
        i++;
    return i;
}
#define SHOT(c) shot((c), sizeof(c) / sizeof(c[0]))
#define rect(x, y, w, h) CGRectMake((x), (y), (w), (h))
static inline void color(Ink c) {
    CGContextSetRGBFillColor(g, rgb[c][0] / 255., rgb[c][1] / 255., rgb[c][2] / 255., 1);
}
static inline void box(CGFloat x, CGFloat y, CGFloat w, CGFloat h, Ink c) {
    color(c);
    CGContextFillRect(g, rect(x, y, w, h));
}
static void frameBox(CGFloat x, CGFloat y, CGFloat w, CGFloat h, double line, Ink c) {
    box(x, y, w, line, c);
    box(x, y + h - line, w, line, c);
    box(x, y, line, h, c);
    box(x + w - line, y, line, h, c);
}
static void polygon(CGPoint *points, int n, Ink c) {
    color(c);
    CGContextBeginPath(g);
    CGContextAddLines(g, points, n);
    CGContextClosePath(g);
    CGContextFillPath(g);
}
static void cross(double x, double y, double size, Ink c) {
    box(x - size, y - 1, size * 2, 2, c);
    box(x - 1, y - size, 2, size * 2, c);
}
static void screen(Ink c) {
    box(0, 0, FilmW, FilmH, c);
}
void ImageIn(CGContextRef ctx, CGImageRef image, CGRect r) {
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, r.origin.x, r.origin.y + r.size.height);
    CGContextScaleCTM(ctx, 1, -1);
    CGContextDrawImage(ctx, rect(0, 0, r.size.width, r.size.height), image);
    CGContextRestoreGState(ctx);
}

// Ordered halftone tiles. A gray impression always comes from dots of
// the three inks, including in the RAM and file-size graphs.
static void dots(CGRect area, Ink ink, int level, int pitch) {
    static CGImageRef tile[3][65];
    if (!tile[ink][level]) {
        uint8_t pixels[64 * 4] = {0};
        for (int i = 0; i < 64; i++)
            if (bayer[i / 8][i % 8] < level) {
                for (int j = 0; j < 3; j++)
                    pixels[i * 4 + j] = rgb[ink][j];
                pixels[i * 4 + 3] = 255;
            }
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        NSData *p = [NSData dataWithBytes:pixels length:sizeof(pixels)];
        CGDataProviderRef data = CGDataProviderCreateWithCFData((__bridge CFDataRef)p);
        tile[ink][level] =
            CGImageCreate(8, 8, 8, 32, 8 * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast, data, NULL,
                          false, kCGRenderingIntentDefault);
        CGDataProviderRelease(data);
        CGColorSpaceRelease(space);
    }
    CGContextSaveGState(g);
    CGContextClipToRect(g, area);
    CGContextSetInterpolationQuality(g, kCGInterpolationNone);
    CGContextDrawTiledImage(g, rect(0, 0, 8 * pitch, 8 * pitch), tile[ink][level]);
    CGContextRestoreGState(g);
}

// Interpolate source pixels into coverages of K, W and R. A fixed Bayer
// threshold prevents texture crawl. Exact swatches pass through untouched.
void Palette(unsigned char *base, size_t width, size_t height, size_t stride) {
    for (size_t y = 0; y < height; y++) {
        unsigned char *p = base + y * stride;
        for (size_t x = 0; x < width; x++, p += 4) {
            int b = p[0], green = p[1], r = p[2];
            if ((!b && !r && !green) || (r == 255 && green == 255 && b == 255) ||
                (r == 229 && green == 26 && b == 49))
                continue;
            // Studio whites and blacks usually decode a few codes off their
            // endpoints. Snap those before dithering so type and clean panels
            // don't acquire false dots from H.264 rounding.
            if (MIN(r, MIN(green, b)) >= 243 || MAX(r, MAX(green, b)) <= 12) {
                p[0] = p[1] = p[2] = r >= 243 ? 255 : 0;
                continue;
            }
            int k = bayer[y & 7][x & 7] * 4 + 2;
            int red = MAX(0, (r - green) * 255 / 203);
            int white = MAX(0, green - red * 26 / 255);
            int index = k < white ? W : (k < red + white ? R : K);
            p[0] = rgb[index][2];
            p[1] = rgb[index][1];
            p[2] = rgb[index][0];
        }
    }
}

static CTFontRef typeface(BOOL bold, BOOL mono) {
    static CTFontRef fonts[3];
    int i = mono ? (bold ? 1 : 2) : 0;
    if (!fonts[i]) {
        CFStringRef name = mono ? (bold ? CFSTR("Menlo-Bold") : CFSTR("Menlo-Regular")) : CFSTR("Impact");
        fonts[i] = CTFontCreateWithName(name, 100, NULL);
        NSString *ps = CFBridgingRelease(CTFontCopyPostScriptName(fonts[i]));
        if (![ps isEqualToString:(__bridge NSString *)name]) {
            fprintf(stderr, "Required macOS font missing: %s\n", [(__bridge NSString *)name UTF8String]);
            exit(3);
        }
    }
    return fonts[i];
}

// Core Text outlines are collected once per string. Captions keep their
// natural monospaced widths. Headlines can be art-directed to exact bounds.
static CGPathRef pathFor(NSString *text, BOOL bold, BOOL mono) {
    static NSCache *cache;
    if (!cache) {
        cache = [NSCache new];
        cache.countLimit = 350;
    }
    NSString *key = [NSString stringWithFormat:@"%d%d%@", bold, mono, text];
    id old = [cache objectForKey:key];
    if (old) return (__bridge CGPathRef)old;
    CTFontRef font = typeface(bold, mono);
    CGMutablePathRef path = CGPathCreateMutable();
    CGFloat x = 0;
    for (NSUInteger i = 0; i < text.length; i++) {
        UniChar c = [text characterAtIndex:i];
        CGGlyph glyph;
        if (!CTFontGetGlyphsForCharacters(font, &c, &glyph, 1)) {
            fprintf(stderr, "Missing U+%04x\n", c);
            exit(3);
        }
        CGAffineTransform matrix = CGAffineTransformMake(1, 0, 0, -1, x, 0);
        CGPathRef shape = CTFontCreatePathForGlyph(font, glyph, &matrix);
        if (shape) {
            CGPathAddPath(path, NULL, shape);
            CGPathRelease(shape);
        }
        x += CTFontGetAdvancesForGlyphs(font, kCTFontOrientationHorizontal, &glyph, NULL, 1) -
             (mono ? 0 : 1.55);
    }
    id result = CFBridgingRelease(path);
    [cache setObject:result forKey:key];
    return (__bridge CGPathRef)result;
}
static void mono(NSString *s, double x, double y, double px, Ink ink, int align, BOOL bold) {
    if (!s.length) return;
    CGPathRef path = pathFor(s, bold, YES);
    CGRect b = CGPathGetPathBoundingBox(path);
    double scale = px * .01;
    CGContextSaveGState(g);
    CGContextTranslateCTM(g, round(x - b.size.width * scale * align * .5), round(y + .76 * px));
    CGContextScaleCTM(g, scale, scale);
    color(ink);
    CGContextAddPath(g, path);
    CGContextFillPath(g);
    CGContextRestoreGState(g);
}
static void meta(NSString *s, double x, double y, double size, Ink ink) {
    mono(s, x, y, size, ink, 0, YES);
}
static void centered(NSString *s, double y, double size, Ink ink) {
    mono(s, 960, y, size, ink, 1, YES);
}

static void textPath(NSString *s, CGRect r, double skew) {
    CGPathRef path = pathFor(s, YES, NO);
    CGRect b = CGPathGetPathBoundingBox(path);
    CGContextSaveGState(g);
    CGContextTranslateCTM(g, r.origin.x + skew * r.size.height * .5, r.origin.y);
    CGContextConcatCTM(g, CGAffineTransformMake(1, 0, -skew, 1, 0, 0));
    CGContextScaleCTM(g, r.size.width / b.size.width, r.size.height / b.size.height);
    CGContextTranslateCTM(g, -b.origin.x, -b.origin.y);
    CGContextAddPath(g, path);
    CGContextRestoreGState(g);
}

static void mass(NSString *s, CGRect r, Ink ink, Ink paper, int seed, double skew) {
    CGContextSaveGState(g);
    CGContextBeginPath(g);
    textPath(s, r, skew);
    CGContextClip(g);
    box(0, 0, FilmW, FilmH, ink);
    // Stencil seams, dry-ink scars and sharp dropout. Keep the texture tied to
    // the type instead of sliding noise over an otherwise static poster.
    double h = r.size.height, w = r.size.width, x = r.origin.x, y = r.origin.y;
    color(paper);
    for (int i = 0; i < 1050; i++) {
        int n = i * 17 + seed * 10007;
        double a = unit(n), b = unit(n + 1), length = 1 + pow(unit(n + 2), 7) * w * .024;
        double thickness = fmax(1, h * (.003 + .009 * pow(unit(n + 3), 5)));
        if (i % 9 == 0) b = floor(b * 12) * .0833 + .01 * unit(n + 4);
        CGContextFillRect(g, rect(x + a * w, y + b * h, length, thickness));
    }
    for (int i = 0; i < 4; i++) {
        int n = i * 11 + seed * 131;
        double yy = y + h * (.12 + i * .218 + unit(n) * .084);
        CGContextFillRect(g, rect(x - w * .1 + w * .32 * unit(n + 1), yy, w * (.43 + .58 * unit(n + 2)),
                                  fmax(1, h * .009)));
    }
    dots(rect(x - .1 * w, y + .92 * h, 1.2 * w, h * .08), paper, 11, 3);
    CGContextRestoreGState(g);
}

static void drop(double cx, double y, double height, BOOL negative) {
    double scale = height / DropHeight;
    CGContextSaveGState(g);
    CGContextTranslateCTM(g, cx - DropWidth * scale * .5, y);
    CGContextScaleCTM(g, scale, scale);
    for (NSUInteger i = 0; i < sizeof(DropRuns) / sizeof(*DropRuns); i++) {
        const unsigned char *v = DropRuns[i];
        box(v[0], v[1], v[2], 1, v[3] == 2 ? W : (negative ? K : R));
    }
    CGContextRestoreGState(g);
}
static void mark(double x, double y, double width, Ink ink) {
    double scale = width / MarkWidth;
    CGContextSaveGState(g);
    CGContextTranslateCTM(g, x + scale * 6, y);
    CGContextConcatCTM(g, CGAffineTransformMake(scale, 0, -.0875 * scale, scale, 0, 0));
    CGContextBeginPath(g);
    int offset = 0;
    for (int i = 0; i < (int)(sizeof(LetterCount) / sizeof(*LetterCount)); i++) {
        for (int j = 0; j < LetterCount[i]; j++) {
            const short *p = LetterPoints[offset++];
            if (!j)
                CGContextMoveToPoint(g, p[0], p[1]);
            else
                CGContextAddLineToPoint(g, p[0], p[1]);
        }
        CGContextClosePath(g);
    }
    color(ink);
    CGContextEOFillPath(g);
    CGContextRestoreGState(g);
}
static void codes(double x, double y, double width, double height, Ink ink, int seed) {
    for (int i = 0; i < 120 && x < width; i++) {
        double w = 1 + round(unit(i + seed) * 7);
        box(x, y, w, height, ink);
        x += w + 2 + round(unit(i + seed + 300) * 5);
    }
}

static void rail(NSString *section, int index, Ink ink) {
    cross(75, 73, 13, ink);
    box(111, 61, 23, 23, R);
    meta(section, 156, 58, 30, ink);
    mono([NSString stringWithFormat:@"%02d  /  07", index], 1804, 58, 30, ink, 2, YES);
    cross(1845, 73, 13, ink);
}
static void foot(NSString *s, Ink ink) {
    cross(75, 1006, 13, ink);
    meta(s, 111, 993, 26, ink);
    codes(1612, 986, 1802, 35, ink, 31);
    cross(1845, 1006, 13, ink);
}

static CGImageRef Camera(void) {
    static CGImageRef cached;
    if (cached) return cached;
    CGContextRef parent = g;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    g = CGBitmapContextCreate(NULL, 1248, 622, 8, 0, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    CGContextTranslateCTM(g, 0, 622);
    CGContextScaleCTM(g, 1, -1);
    CGContextSetShouldAntialias(g, false);
    // Stepped silhouette and a perforated, dithered metal jacket.
    box(48, 76, 860, 519, W);
    box(22, 99, 912, 470, W);
    box(0, 126, 958, 413, W);
    box(99, 26, 180, 51, W);
    box(119, 7, 140, 21, W);
    box(120, 48, 136, 18, K);
    for (int i = 0; i < 17; i++)
        box(949 + 16 * i, 233 - 7 * i, 17, 210 + 14 * i, W);
    box(1208, 115, 40, 447, W);
    dots(rect(0, 428, 950, 177), K, 24, 5);
    dots(rect(0, 130, 950, 276), K, 12, 5);
    dots(rect(983, 115, 264, 447), K, 29, 6);
    box(39, 143, 881, 393, K);
    box(66, 117, 826, 443, K);
    box(49, 130, 860, 416, K);
    box(962, 180, 25, 333, K);
    box(1184, 125, 11, 436, K);
    box(133, 76, 763, 13, K);
    box(78, 587, 812, 22, K);
    box(120, 173, 698, 2, W);
    // The price stays legible even as the letterfaces break into ordered dots.
    CGContextSaveGState(g);
    textPath(@"$229", rect(120, 189, 696, 271), .034);
    CGContextClip(g);
    box(0, 0, 950, 560, W);
    dots(rect(60, 153, 829, 240), K, 9, 4);
    dots(rect(60, 340, 829, 80), K, 18, 4);
    dots(rect(60, 416, 829, 79), K, 29, 4);
    CGContextRestoreGState(g);
    mono(@"SCREEN RECORDER", 469, 485, 36, W, 1, YES);
    cached = CGBitmapContextCreateImage(g);
    CGContextRelease(g);
    g = parent;
    return cached;
}

static void debris(double t) {
    // Every shard contains a triangle from the original camera plate.
    enum { cols = 16, rows = 9 };
    static CGImageRef parts[rows * cols];
    const double w = 1248. / cols, h = 622. / rows;
    for (int i = 0; i < rows * cols; i++) {
        double a = i % cols * w, b = i / cols * h;
        if (!parts[i]) parts[i] = CGImageCreateWithImageInRect(Camera(), rect(a, b, w + 1, h + 1));
        for (int j = 0; j < 2; j++) {
            int s = 7 * i + 317 * j;
            double vx = (a - 581) * 1.5 + 880 * (unit(s) - .5);
            double vy = -820 + 1650 * unit(s + 1) + .72 * (b - 350);
            double spin = (unit(s + 2) - .5) * 12;
            double u = t * (.84 + unit(s + 3) * .65);
            double x = 336 + a + w * .5 + vx * u, y = 285 + b + h * .5 + vy * u + 860 * u * u;
            if (x < -120 || x > 2040 || y > 1190 || y < -130) continue;
            CGContextSaveGState(g);
            CGContextTranslateCTM(g, x, y);
            CGContextRotateCTM(g, spin * u);
            double scale = 1 + u * (unit(s + 4) - .36);
            CGContextScaleCTM(g, scale, scale);
            CGContextTranslateCTM(g, -w * .5, -h * .5);
            CGContextMoveToPoint(g, 0, 0);
            CGContextAddLineToPoint(g, w, h);
            CGContextAddLineToPoint(g, j ? 0 : w, j ? h : 0);
            CGContextClosePath(g);
            CGContextClip(g);
            ImageIn(g, parts[i], rect(0, 0, w, h));
            if (j && i % 5 == 0) dots(rect(0, 0, w, h), R, 39, 4);
            CGContextRestoreGState(g);
        }
    }
}
static void hook(void) {
    int impact = HookCuts[1];
    double t = (frame - impact) / 60.;
    screen(K);
    if (frame < impact) {
        double p = frame / (double)impact;
        double scale = 1 + .025 * p;
        ImageIn(g, Camera(), rect(960 - 624 * scale, 291 - 311 * (scale - 1), 1248 * scale, 622 * scale));
        double y = 22 + 124 * pow(p, 3);
        double h = 187 + 35 * p * p;
        for (int i = 0; i < 20; i++) {
            double x = 960 + 96 * (unit(i + 68) - .5), dy = y - 260 * unit(i + 130);
            box(x, dy, 2 + round(unit(i + 206) * 3), 10 + 45 * p * unit(i), R);
        }
        drop(960, y, h, NO);
        for (int i = 0; i < 2; i++) {
            double x = i ? 1822 : 98;
            cross(x, 92, 17, W);
            cross(x, 986, 17, W);
            for (int j = 0; j < 23; j++)
                box(x + (i ? -1 : 0) * (j % 5 ? 7 : 22), 203 + j * 30, j % 5 ? 7 : 22, 2,
                    j == frame % 23 ? R : W);
        }
        meta(@"REC", 138, 74, 36, W);
        box(224, 74, 26, 26, R);
        mono([NSString stringWithFormat:@"00:00:00:%02d", frame], 1783, 75, 31, W, 2, YES);
    } else {
        if (frame == impact) {
            screen(R);
            ImageIn(g, Camera(), rect(322, 263, 1273, 635));
            return;
        }
        double expansion = out(t / .31);
        for (int i = 0; i < 128; i++) {
            double a = unit(i + 182) * M_PI * 2;
            double r = (160 + 856 * unit(i + 461)) * expansion * (1 + .72 * t);
            double len = (28 + 444 * unit(i + 68)) * (1 - .82 * clamp(t));
            CGContextSaveGState(g);
            CGContextTranslateCTM(g, 960, 388);
            CGContextRotateCTM(g, a);
            CGPoint pts[] = {{r - len, 0}, {r, unit(i + 732) * 19 + 3}, {r + len * .28, 0}};
            polygon(pts, 3, (i % 7 == 0) ? W : R);
            CGContextRestoreGState(g);
        }
        debris(t);
        for (int i = 0; i < 230; i++) {
            double a = unit(i * 13 + 1) * M_PI * 2, r = unit(i * 13 + 2) * 1230 * (1 - exp(-t * 3));
            double d = 3 + unit(i * 13) * 23;
            box(960 + cos(a) * r, 380 + sin(a) * r + 420 * t * t, d, d, i % 5 ? R : W);
        }
        if (t > .52) {
            double q = out((t - .52) / .36), size = 490 * q;
            drop(960, 505 - size * .5, size, NO);
        }
    }
}

static void manifesto(void) {
    int i = SHOT(ManifestoCuts), age = frame - ManifestoCuts[i];
    screen(R);
    NSString *s =
        (@[ @"WE KILLED", @"$229 RECORDERS", @"WE KILLED", @"ELECTRON", @"WE KILLED", @"FFMPEG" ])[i];
    double shake = exp(-age * .39), tilt = (i % 2 ? .052 : .015);
    double height = (double[]){443, 321, 464, 448, 473, 496}[i];
    double w = (i % 2 ? 1755 : 1660) * (1 + .072 * shake + .00055 * age);
    double x = (1920 - w) * .5 + (unit(frame + 200) - .5) * 75 * shake;
    double y = (1080 - height) * .5 + (unit(frame * 9) - .5) * 70 * shake;
    for (int j = 0; j < 14; j++) {
        double a = unit(i * 188 + j), len = 9 + unit(i * 63 + j) * 159;
        double yy = 109 + 852 * a;
        box((j % 2 ? 0 : 1920 - len), yy, len, 2 + unit(j + 666) * 4, K);
    }
    mass(s, rect(x, y, w, height * (1 + .04 * shake)), K, R, 5 + i, tilt);
    // A different strike count in each pair makes the six cuts read as a set.
    for (int j = 0; j < 3; j++) {
        if (j <= i / 2)
            box(90 + j * 57, 86, 44, 12, K);
        else
            frameBox(90 + j * 57, 86, 44, 12, 2, K);
    }
    cross(1821, 91, 16, K);
    codes(89, 953, 303, 46, K, i / 2);
    mono([NSString stringWithFormat:@"0%d / 03", 1 + i / 2], 1822, 960, 34, K, 2, YES);
}
static void sizeScene(void) {
    int i = SHOT(SizeCuts), age = frame - SizeCuts[i];
    double ratio = ReferenceBytes / (double)stats.bytes;
    NSString *size = [NSString stringWithFormat:@"%.3f KB", stats.bytes * .001];
    if (i == 2) {
        screen(R);
        double k = exp(-age * .31);
        NSString *times = [NSString stringWithFormat:@"%.2f×", ratio];
        mass(times, rect(201 - 67 * k, 113 - 11 * k, 1518 + 134 * k, 368 + 18 * k), K, R, 16, .041);
        mass(@"SMALLER", rect(99 - 51 * k, 521, 1722 + 102 * k, 351), K, R, 33, .041);
        centered([NSString stringWithFormat:@"200 MB REFERENCE  /  %@ EXECUTABLE", size], 953, 32, K);
        return;
    }
    screen(K);
    rail(@"ON DISK", 3, W);
    int cols = ceil(sqrt(ratio * 1.72));
    int rows = ceil(ratio / cols);
    double step = floor(fmin(1118. / cols, 688. / rows));
    double cell = step - 5;
    double gridX = 94, gridY = 200;
    if (!i) {
        double u = out(age / 8.);
        double L = 205 + 58 * u + 4 * sin(age * .25);
        box(960 - L * .5, 162, L, L, R);
        mass(size, rect(172, 506, 1576, 299), W, K, 23, .02);
        centered(@"CLOT   /   ONE NATIVE BINARY", 881, 36, W);
    } else {
        double u = ease(age / 22.);
        double L = 263 + (cell - 263) * u;
        double x = 960 + (gridX + cell * .5 - 960) * u - L * .5;
        double y = 293 + (gridY + cell * .5 - 293) * u - L * .5;
        if (age < 22) {
            double q = 1 - u;
            CGContextSaveGState(g);
            CGContextClipToRect(g, rect(0, 0, 1920 * q, 1080));
            mass(size, rect(172, 506, 1576, 299), W, K, 23, .02);
            CGContextRestoreGState(g);
        }
        // Exactly ratio units: one clot square, full reference blocks, then
        // a fractional last cell. The fill has a seeded, diagonal wave front.
        double phase = clamp((age - 14) / 105.);
        if (age >= 14) {
            int shown = 0;
            CGContextSaveGState(g);
            CGContextBeginPath(g);
            for (int n = 1; n < ceil(ratio); n++) {
                int col = n % cols, row = n / cols;
                double arrival = (.52 * col / (cols - 1.) + .38 * row / (rows - 1.) + .10 * unit(n)) * 1.01;
                double q = out((phase - arrival + .035) / .05);
                if (q <= 0) continue;
                double scale = cell * q;
                double xx = gridX + step * col + (cell - scale) * .5,
                       yy = gridY + step * row + (cell - scale) * .5;
                CGContextAddRect(g, rect(xx, yy, scale * fmin(1, ratio - n), scale));
                shown++;
            }
            CGContextClip(g);
            dots(rect(gridX, gridY, step * cols, step * rows), W, 32, 2);
            CGContextRestoreGState(g);
            if (age > 24) {
                double mb = fmin(200., (shown + 1) * stats.bytes / 1e6);
                if (phase >= 1) mb = 200;
                mass([NSString stringWithFormat:@"%03.0f", mb], rect(1260, 225, 554, 276), W, K, 5, .02);
                mass(@"MB", rect(1264, 537, 378, 185), R, K, 11, .03);
                meta(@"ELECTRON", 1260, 780, 35, W);
                meta(@"REFERENCE SIZE", 1260, 828, 35, W);
            }
        }
        box(x, y, L, L, R);
        if (age >= 22) {
            meta([NSString stringWithFormat:@"1 UNIT  =  %@", size], 94, 145, 27, R);
            double c = 12 + 8 * pow(sin(frame * .11), 2);
            frameBox(gridX - c, gridY - c, cell + 2 * c, cell + 2 * c, 2, R);
        }
    }
    foot(@"APPLE SILICON  /  ARM64", W);
}
static void bar(double x, double y, double w, double h, double value, Ink c, double progress) {
    frameBox(x, y, w, h, 3, c);
    double fill = (w - 20) * clamp(value * progress);
    if (fill > 0) {
        dots(rect(x + 10, y + 10, fill, h - 20), c, 42, 4);
        box(x + 10 + fmax(0, fill - 8), y + 9, fmin(8, fill), h - 18, c);
    }
    for (int j = 1; j < 10; j++)
        box(x + w * j / 10., y + h, 2, 10, c);
}
static void performance(void) {
    int i = SHOT(PerformanceCuts), age = frame - PerformanceCuts[i];
    screen(K);
    rail(i ? @"HARDWARE ENCODE" : @"RESIDENT MEMORY", 4, W);
    double u = out((age - 6) / 58.), v = out((age - 17) / 58.);
    if (!i) {
        mass(@"RAM", rect(91, 171, 664, 264), W, K, 99, .04);
        mono(@"CLOT  /  PROCESS RSS", 1819, 257, 35, W, 2, YES);
        mono(@"1080P  /  60 FPS", 1819, 316, 35, W, 2, YES);
        if (stats.measured) {
            double limit = ceil(stats.recordingMiB / 25) * 25;
            meta(@"IDLE", 100, 523, 40, W);
            mono([NSString stringWithFormat:@"%.1f MiB", stats.idleMiB * u], 1817, 523, 42, W, 2, YES);
            bar(101, 593, 1717, 84, stats.idleMiB / limit, W, u);
            meta(@"RECORDING", 100, 736, 40, R);
            mono([NSString stringWithFormat:@"%.1f MiB", stats.recordingMiB * v], 1817, 736, 42, R, 2, YES);
            bar(101, 806, 1717, 84, stats.recordingMiB / limit, R, v);
        } else
            centered(@"AWAITING LIVE MEASUREMENTS", 660, 37, R);
        foot(@"MEDIAN RSS  /  SAME PROCESS", W);
    } else {
        mass(@"60 FPS", rect(103, 173, 1045, 274), W, K, 55, .044);
        meta(@"H.264", 1270, 238, 58, R);
        meta(@"VIDEOTOOLBOX", 1271, 317, 48, W);
        double budget = 1000. / 60;
        if (stats.measured) {
            meta(@"FRAME BUDGET", 100, 516, 37, W);
            mono(@"16.67 ms", 1817, 516, 40, W, 2, YES);
            double run = clamp((age - 9) / 94.), limit = fmax(budget, stats.latency);
            bar(101, 580, 1717, 83, budget / limit, W, clamp(run * limit / budget));
            meta(@"SUBMIT TO MUX", 100, 726, 37, R);
            mono([NSString stringWithFormat:@"%.2f ms  AVG", stats.latency], 1817, 726, 40, R, 2, YES);
            bar(101, 790, 1717, 83, stats.latency / limit, R, clamp(run * limit / stats.latency));
            if (age >= 110) {
                double p = clamp((age - 110) / 62.);
                for (int j = 0; j < 60; j++) {
                    if (j / 60. > p) break;
                    box(104 + j * 28.5, 912, 21, 13, R);
                }
            }
        } else
            centered(@"AWAITING LIVE MEASUREMENTS", 660, 37, R);
        foot(stats.measured ? [NSString stringWithFormat:@"HARDWARE H.264  /  %.2f FPS MEASURED", stats.fps]
                            : @"ONE FRAME  /  HARDWARE H.264",
             W);
    }
}
static void showcase(CGImageRef demo) {
    int i = SHOT(ShowcaseCuts), age = frame - ShowcaseCuts[i];
    if (i) {
        screen(R);
        double s = exp(-age * .35) * 65;
        mass(@"YOUR AGENT", rect(112 - s, 104, 1696 + 2 * s, 222), K, R, 72, .032);
        mass(@"RECORDS ITS", rect(113 - s, 371, 1694 + 2 * s, 224), K, R, 73, .032);
        mass(@"OWN DEMOS", rect(114 - s, 644, 1692 + 2 * s, 280), K, R, 74, .032);
        return;
    }
    screen(K);
    rail(@"AGENT SESSION", 5, W);
    double x = 610, w = 1278, h = w * 9. / 16, y = (1080 - h) / 2;
    box(567, 187, 2, 707, W);
    meta(@">_", 79, 237, 80, R);
    meta(@"CODEX", 213, 257, 55, W);
    meta(@"UI shipped.", 82, 394, 40, W);
    NSString *prompt = @"Record a demo.";
    NSUInteger count = MIN(prompt.length, (NSUInteger)fmax(0, floor((age - 9) / 2.75)));
    meta(@">", 81, 476, 39, R);
    meta([prompt substringToIndex:count], 129, 476, 39, W);
    if (count < prompt.length) box(132 + count * 23.4, 473, 15, 37, W);
    if (age >= 48) {
        meta(@"clot.record_demo", 81, 592, 42, R);
        meta(@"1080p  /  60 fps", 83, 661, 31, W);
        double t = (age + DemoOffset) / 60.;
        box(84, 776, 21, 21, R);
        meta([NSString stringWithFormat:@"REC   00:%02d:%02d", (int)t, (int)((age + DemoOffset) % 60)], 127,
             770, 30, W);
        box(84, 830, 423, 3, W);
        box(84, 824, 423 * t / 10, 15, R);
    }
    if (demo) {
        CGContextSaveGState(g);
        CGContextSetInterpolationQuality(g, kCGInterpolationHigh);
        ImageIn(g, demo, rect(x, y, w, h));
        CGContextRestoreGState(g);
    } else {
        frameBox(x + 22, y + 22, w - 44, h - 44, 2, R);
        mono(@"LIVE TAKE REQUIRED", x + w * .5, 522, 35, W, 1, YES);
    }
    foot(@"CLOT  /  STDIO MCP", W);
}
static void specs(void) {
    int i = SHOT(SpecsCuts), age = frame - SpecsCuts[i];
    Ink paper = i % 2 ? R : K, ink = i % 2 ? K : W, accent = i % 2 ? K : R;
    screen(paper);
    double p = exp(-age * .38);
    NSString *s = (@[ @"BLOOD + OBJC", @"60 FPS", @"CLI + MCP", @"$0" ])[i];
    double w = (double[]){1718, 1580, 1660, 976}[i] * (1 + .081 * p), h = (double[]){340, 512, 412, 671}[i];
    double x = (1920 - w) * .5, y = (1080 - h) * .5;
    for (int j = 0; j < 4; j++) {
        double xx = 80 + j * 443;
        if (j == i)
            box(xx, 78, 420, 13, accent);
        else
            dots(rect(xx, 78, 420, 13), ink, 22, 3);
    }
    if (i == 0) drop(960, 143, 156, NO);
    if (i == 2) {
        for (int j = 0; j < 3; j++) {
            double a = 839 + 90 * j;
            CGPoint pts[] = {{a, 164}, {a + 29, 164}, {a + 78, 216}, {a + 29, 268}, {a, 268}, {a + 49, 216}};
            polygon(pts, 6, R);
        }
    }
    mass(s, rect(x, y, w, h), ink, paper, 30 + i, .034);
    NSString *labels[] = {@"NATIVE CODE", @"HARDWARE H.264", @"HUMANS + AGENTS", @"MIT LICENSE"};
    centered(labels[i], 932, 38, ink);
    if (i == 1)
        for (int j = 0; j < 60; j++) {
            double u = j / 60.;
            if (u > out(age / 25.)) break;
            box(151 + 27 * j, 848, 18, j % 5 ? 15 : 31, K);
        }
    if (i == 3) {
        for (int j = 0; j < 12; j++)
            for (int k = 0; k < 2; k++) {
                double len = 55 + 196 * unit(j + 146 * k);
                dots(rect(k ? 1920 - len : 0, 234 + j * 52, len, 23), K, (j % 4 + 1) * 12, 3);
            }
    }
}
static void outro(void) {
    int age = frame - OutroCuts[0];
    screen(K);
    if (frame < OutroCuts[1]) {
        double t = age / (double)(OutroCuts[1] - OutroCuts[0]), y = 19 + 552 * t * t, h = 269 + 62 * t;
        for (int j = 0; j < 66; j++) {
            double x = 960 + 202 * (unit(j + 87) - .5), yy = y - 689 * unit(j + 500);
            box(x, yy, 2 + 4 * unit(j + 93), 11 + 74 * unit(j + 7), R);
        }
        drop(960, y, h, NO);
        for (int i = 0; i < 2; i++) {
            cross(87, 87 + 906 * i, 15, W);
            cross(1833, 87 + 906 * i, 15, W);
        }
        return;
    }
    int k = frame - OutroCuts[1];
    double hit = exp(-k * .35);
    double w = 927 + 113 * hit;
    double y = 263 - 32 * hit;
    for (int j = 0; j < 65; j++) {
        double theta = unit(11 * j) * M_PI * 2;
        double a = (117 + unit(71 * j) * 850) * out(k / 19.);
        double d = (6 + 14 * unit(17 * j)) * clamp(1 - k / 21.);
        if (d >= 1) box(960 + a * cos(theta), 457 + a * sin(theta), d, d, R);
    }
    drop(459 - 68 * hit, y - 23, 337 + 29 * hit, NO);
    mark(651 - 8 * hit, y, w, R);
    if (frame >= OutroCuts[2]) centered(@"native screen studio for humans & coding agents", 642, 42, W);
    if (frame >= OutroCuts[3]) {
        centered(@"github.com/isthisben/clot", 771, 63, W);
        box(492, 861, 936, 7, R);
    }
}

void Art(CGContextRef target, int n, Stats numbers, CGImageRef demo) {
    g = target;
    frame = n;
    stats = numbers;
    CGContextSetShouldAntialias(g, false);
    CGContextSetInterpolationQuality(g, kCGInterpolationNone);
    if (frame < ManifestoCuts[0])
        hook();
    else if (frame < SizeCuts[0])
        manifesto();
    else if (frame < PerformanceCuts[0])
        sizeScene();
    else if (frame < ShowcaseCuts[0])
        performance();
    else if (frame < SpecsCuts[0])
        showcase(demo);
    else if (frame < OutroCuts[0])
        specs();
    else
        outro();
}
