#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/CAMetalLayer.h>
#import "Disc.h"

@interface FFXSession : NSObject
@property (nonatomic, copy) void (^message)(NSString *text);
@property (nonatomic, copy) void (^started)(void);
@property (nonatomic, copy) void (^stopped)(NSString *reason);
@property (nonatomic) BOOL paused;
@property (nonatomic) BOOL inactive;
@property (nonatomic, readonly) BOOL ready;
@property (nonatomic, readonly) uint64_t tick;
- (void)resize:(CGSize)size;
- (void)play:(FFXDisc *)disc layer:(CAMetalLayer *)layer;
- (void)quickSave;
- (void)quickLoad;
- (void)checkStatus;
@end
