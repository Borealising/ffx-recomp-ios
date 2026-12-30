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

typedef NS_ENUM(NSInteger, FFXAspect) {
    FFXAspectOriginal = 0,
    FFXAspectWide10,
    FFXAspectWide9,
};
NSString *FFXAspectName(FFXAspect aspect);

@interface FFXSave : NSObject
@property (nonatomic, copy, readonly) NSString *file;
- (UIImage *)preview;
@end

// Last active play window, frozen while paused. Unavailable values are negative.
@interface FFXPerformanceSample : NSObject
@property (nonatomic, readonly) double seconds, speed, hz, pacingMS;
@property (nonatomic, readonly) double metalFXMS, metalFXWaitMS;
@property (nonatomic, readonly) double audioMS, audioGapMS, memoryMiB;
@property (nonatomic, readonly) NSProcessInfoThermalState thermal;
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
@property (nonatomic) FFXAspect aspect;
@property (nonatomic, readonly) BOOL wideAvailable;
@property (nonatomic) BOOL expandView;
@property (nonatomic, readonly) BOOL expansionAvailable;
@property (nonatomic, readonly) BOOL expanding;
@property (nonatomic, readonly) NSString *viewportDescription;
@property (nonatomic) FFXUpscaler upscaler;
@property (nonatomic, readonly) BOOL metalFXAvailable;
@property (nonatomic, readonly) NSString *upscalerName;
@property (nonatomic, readonly) NSString *upscalerStatus;
@property (nonatomic) NSInteger textStyle; // 0 original, 1 HD, 2 HD slim
@property (nonatomic) BOOL nativeText;
@property (nonatomic) BOOL hardwareRenderer; // opt in before Play, for one session only
@property (nonatomic, readonly) BOOL canTryHardware;
@property (nonatomic, readonly) BOOL hardwareActive;
@property (nonatomic, readonly) uint64_t nativeTextFrames;
@property (nonatomic, readonly) BOOL hdTextLoaded;
@property (nonatomic) BOOL smoothEdges;
@property (nonatomic) BOOL showStats;
@property (nonatomic, readonly) NSArray<NSNumber *> *renderScales;
@property (nonatomic, readonly) NSString *outputDescription;
@property (nonatomic, readonly) NSString *performance;
@property (nonatomic, readonly) FFXPerformanceSample *performanceSample;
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
