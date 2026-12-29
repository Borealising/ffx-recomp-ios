#import <UIKit/UIKit.h>

@interface FFXControls : UIView
@property (nonatomic) BOOL touchEnabled;
@property (nonatomic) CGFloat controlOpacity; // 0.25–1.0, defaults to 1.0
@property (nonatomic) BOOL hapticsEnabled;
@property (nonatomic, readonly) BOOL hapticsAvailable;
@property (nonatomic, readonly) BOOL controllerConnected;
@property (nonatomic, readonly) BOOL keyboardConnected;
@property (nonatomic, copy) void (^devicesChanged)(void);
- (void)pollAtTick:(uint64_t)tick;
- (void)clear;
@end
