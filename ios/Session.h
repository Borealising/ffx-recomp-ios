#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/CAMetalLayer.h>
#import "Disc.h"

@class UIImage;

typedef NS_ENUM(NSInteger, FFXUpscaler) {
    FFXUpscalerCrisp = 0,
    FFXUpscalerNearest,
    FFXUpscalerBilinear,
    FFXUpscalerBicubic,
    FFXUpscalerSharp,
    FFXUpscalerMetalFX,
};
NSString *FFXUpscalerName(FFXUpscaler upscaler);

@interface FFXSave : NSObject
@property (nonatomic, copy, readonly) NSString *file;
- (UIImage *)preview;
@end

@interface FFXSession : NSObject
@property (nonatomic, copy) void (^message)(NSString *text);
@property (nonatomic, copy) void (^started)(void);
@property (nonatomic, copy) void (^stopped)(NSString *reason);
@property (nonatomic, copy) void (^pictureChanged)(BOOL fallback);
@property (nonatomic, copy) void (^inputChanged)(BOOL active);
@property (nonatomic) NSInteger renderScale; // selected value, 0 means Auto
@property (nonatomic, readonly) NSInteger targetScale;
@property (nonatomic, readonly) NSInteger automaticLimit;
@property (nonatomic) FFXUpscaler upscaler;
@property (nonatomic, readonly) BOOL metalFXAvailable;
@property (nonatomic, readonly) NSString *upscalerName;
@property (nonatomic, readonly) NSString *upscalerStatus;
@property (nonatomic) NSInteger textStyle; // 0 original, 1 HD, 2 HD slim
@property (nonatomic, readonly) BOOL hdTextLoaded;
@property (nonatomic) BOOL smoothEdges;
@property (nonatomic) BOOL showStats;
@property (nonatomic, readonly) NSArray<NSNumber *> *renderScales;
@property (nonatomic, readonly) NSString *outputDescription;
@property (nonatomic, readonly) NSString *performance;
@property (nonatomic, readonly) NSString *cardWarning;
@property (nonatomic, readonly) BOOL recovered;
@property (nonatomic, readonly) NSString *pictureDescription;
@property (nonatomic) BOOL paused;
@property (nonatomic) BOOL inactive;
@property (nonatomic, readonly) BOOL ready;
@property (nonatomic, readonly) uint64_t tick;
- (void)resize:(CGSize)size;
- (void)prepareSaves:(FFXDisc *)disc;
- (void)play:(FFXDisc *)disc layer:(CAMetalLayer *)layer;
- (void)quickSave;
- (NSArray<FFXSave *> *)quickSaves;
- (void)loadQuickSave:(FFXSave *)save;
- (void)checkStatus;
@end
