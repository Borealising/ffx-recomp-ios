#import <UIKit/UIKit.h>

@class FFXSession, FFXControls, FFXSave;

@interface FFXPictureView : UIStackView
- (instancetype)initWithSession:(FFXSession *)session;
- (void)refresh;
@end

UIButtonConfiguration *FFXButtonStyle(BOOL prominent);
UIViewController *FFXQuickStartMenu(FFXSession *session, void (^start)(FFXSave *save));
UIViewController *FFXPauseMenu(FFXSession *session, FFXControls *controls);
