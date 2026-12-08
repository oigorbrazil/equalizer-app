// Draws the System Sound app icon (the same three bars as the Windows icon, on the
// macOS icon shape) into an .iconset folder for iconutil. Run by build.sh:
//     MakeIcon <folder>.iconset
#import <AppKit/AppKit.h>

#include <cmath>
#include <cstdio>
#include <initializer_list>

namespace {
NSColor* gray(unsigned value, CGFloat alpha = 1)
{
    return [NSColor colorWithSRGBRed:((value >> 16) & 0xFF) / 255.0 green:((value >> 8) & 0xFF) / 255.0 blue:(value & 0xFF) / 255.0 alpha:alpha];
}

// The icon on a 1024 canvas, scaled to `pixels`.
NSBitmapImageRep* draw(int pixels)
{
    NSBitmapImageRep* bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nullptr pixelsWide:pixels pixelsHigh:pixels bitsPerSample:8
                                                                 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
                                                                     bytesPerRow:0 bitsPerPixel:0];
    bitmap.size = NSMakeSize(pixels, pixels);
    NSGraphicsContext* context = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = context;
    context.imageInterpolation = NSImageInterpolationHigh;
    NSAffineTransform* scale = [NSAffineTransform transform];
    [scale scaleBy:pixels / 1024.0];
    [scale concat];

    // the tile: 824 points with a 100 point margin, as in Apple's icon grid
    const NSRect tile = NSMakeRect(100, 100, 824, 824);
    const CGFloat radius = 185;
    NSBezierPath* shape = [NSBezierPath bezierPathWithRoundedRect:tile xRadius:radius yRadius:radius];
    [NSGraphicsContext saveGraphicsState];
    NSShadow* shadow = [NSShadow new];
    shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.35];
    shadow.shadowOffset = NSMakeSize(0, -10);
    shadow.shadowBlurRadius = 24;
    [shadow set];
    [gray(0x232323) setFill];
    [shape fill];
    [NSGraphicsContext restoreGraphicsState];
    // light from the top
    NSGradient* gradient = [[NSGradient alloc] initWithStartingColor:gray(0x303030) endingColor:gray(0x1C1C1C)];
    [gradient drawInBezierPath:shape angle:-90];
    [gray(0xFFFFFF, 0.06) setStroke];
    NSBezierPath* edge = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(tile, 1.5, 1.5) xRadius:radius - 1.5 yRadius:radius - 1.5];
    edge.lineWidth = 3;
    [edge stroke];

    // three rounded bars of an equalizer, the middle one tallest (the logo of the app)
    const CGFloat size = 460, bar = size * 0.2, gap = size * 0.2;
    const CGFloat left = NSMidX(tile) - size / 2, bottom = NSMidY(tile) - size / 2;
    const CGFloat heights[3] = {0.55, 1.0, 0.75};
    for (int i = 0; i < 3; ++i) {
        const NSRect r = NSMakeRect(left + i * (bar + gap), bottom, bar, size * heights[i]);
        NSBezierPath* path = [NSBezierPath bezierPathWithRoundedRect:r xRadius:bar / 2 yRadius:bar / 2];
        NSGradient* light = [[NSGradient alloc] initWithStartingColor:gray(0xE6E6E6) endingColor:gray(0xC4C4C4)];
        [light drawInBezierPath:path angle:-90];
    }
    [NSGraphicsContext restoreGraphicsState];
    return bitmap;
}
}

int main(int argc, char** argv)
{
    @autoreleasepool {
        if (argc != 2) {
            std::fprintf(stderr, "uso: MakeIcon <pasta>.iconset\n");
            return 1;
        }
        NSString* folder = [NSString stringWithUTF8String:argv[1]];
        [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nullptr];
        for (int points : {16, 32, 128, 256, 512}) {
            for (int scale : {1, 2}) {
                NSString* name = scale == 1 ? [NSString stringWithFormat:@"icon_%dx%d.png", points, points]
                                            : [NSString stringWithFormat:@"icon_%dx%d@2x.png", points, points];
                NSData* png = [draw(points * scale) representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
                if (![png writeToFile:[folder stringByAppendingPathComponent:name] atomically:YES]) {
                    std::fprintf(stderr, "não foi possível gravar %s\n", name.UTF8String);
                    return 1;
                }
            }
        }
    }
    return 0;
}
