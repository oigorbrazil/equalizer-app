// Draws the background of the installer window (the .dmg opened in Finder): a title, the
// arrow from the app to Aplicativos and a hint. Run by package.sh:
//     MakeBackground <folder>
// writes background.png (600x422) and background@2x.png into the folder. The icon centers
// in dmg-settings.py (150,200) and (450,200) must match the arrow drawn here.
// Finder draws the icon labels in black over any picture background, even in dark mode, so
// the picture stays light.
#import <AppKit/AppKit.h>

#include <cstdio>
#include <initializer_list>

namespace {
const CGFloat width = 600, height = 422;

NSColor* gray(unsigned value, CGFloat alpha = 1)
{
    return [NSColor colorWithSRGBRed:((value >> 16) & 0xFF) / 255.0 green:((value >> 8) & 0xFF) / 255.0 blue:(value & 0xFF) / 255.0 alpha:alpha];
}

// Text centered on x, with its top `top` points below the top of the window.
void text(NSString* string, NSFont* font, NSColor* color, CGFloat x, CGFloat top)
{
    NSDictionary* attributes = @{NSFontAttributeName : font, NSForegroundColorAttributeName : color};
    const NSSize size = [string sizeWithAttributes:attributes];
    [string drawAtPoint:NSMakePoint(x - size.width / 2, height - top - size.height) withAttributes:attributes];
}

NSBitmapImageRep* draw(CGFloat scale)
{
    const int pixelsWide = static_cast<int>(width * scale), pixelsHigh = static_cast<int>(height * scale);
    NSBitmapImageRep* bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nullptr pixelsWide:pixelsWide pixelsHigh:pixelsHigh bitsPerSample:8
                                                                 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
                                                                     bytesPerRow:0 bitsPerPixel:0];
    bitmap.size = NSMakeSize(pixelsWide, pixelsHigh);
    NSGraphicsContext* context = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = context;
    context.imageInterpolation = NSImageInterpolationHigh;
    NSAffineTransform* transform = [NSAffineTransform transform];
    [transform scaleBy:scale];
    [transform concat];

    NSGradient* background = [[NSGradient alloc] initWithStartingColor:gray(0xFBFBFB) endingColor:gray(0xECECEC)];
    [background drawInRect:NSMakeRect(0, 0, width, height) angle:-90];

    text(@"Instalar o System Sound", [NSFont systemFontOfSize:22 weight:NSFontWeightSemibold], gray(0x1E1E1E), width / 2, 34);
    text(@"Arraste o ícone para a pasta Aplicativos", [NSFont systemFontOfSize:13], gray(0x6E6E6E), width / 2, 68);

    // the arrow between the two icons (112 points wide, centered at x 150 and 450, y 200)
    const CGFloat y = height - 200, from = 150 + 78, to = 450 - 78, head = 11;
    NSBezierPath* arrow = [NSBezierPath bezierPath];
    [arrow moveToPoint:NSMakePoint(from, y)];
    [arrow lineToPoint:NSMakePoint(to - 2, y)];
    [arrow moveToPoint:NSMakePoint(to - head, y + head)];
    [arrow lineToPoint:NSMakePoint(to, y)];
    [arrow lineToPoint:NSMakePoint(to - head, y - head)];
    arrow.lineWidth = 4;
    arrow.lineCapStyle = NSLineCapStyleRound;
    arrow.lineJoinStyle = NSLineJoinStyleRound;
    [gray(0xA6A6A6) setStroke];
    [arrow stroke];

    [gray(0x000000, 0.08) setFill];
    NSRectFill(NSMakeRect(40, height - 318, width - 80, 1));
    text(@"Depois, abra o System Sound pela pasta Aplicativos ou pelo Launchpad.", [NSFont systemFontOfSize:11], gray(0x8A8A8A), width / 2, 332);

    [NSGraphicsContext restoreGraphicsState];
    return bitmap;
}
}

int main(int argc, char** argv)
{
    @autoreleasepool {
        if (argc != 2) {
            std::fprintf(stderr, "uso: MakeBackground <pasta>\n");
            return 1;
        }
        NSString* folder = [NSString stringWithUTF8String:argv[1]];
        [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nullptr];
        for (int scale : {1, 2}) {
            NSString* name = scale == 1 ? @"background.png" : @"background@2x.png";
            NSData* png = [draw(scale) representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
            if (![png writeToFile:[folder stringByAppendingPathComponent:name] atomically:YES]) {
                std::fprintf(stderr, "não foi possível gravar %s\n", name.UTF8String);
                return 1;
            }
        }
    }
    return 0;
}
