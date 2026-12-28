#import <UIKit/UIKit.h>

@interface FFXControls : UIView
@property (nonatomic) BOOL touchEnabled;
@property (nonatomic, readonly) BOOL controllerConnected;
- (void)pollAtTick:(uint64_t)tick;
- (void)clear;
@end
