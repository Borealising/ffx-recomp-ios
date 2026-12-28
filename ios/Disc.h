#import <Foundation/Foundation.h>

@interface FFXDisc : NSObject
@property (nonatomic, readonly) NSString *serial;
@property (nonatomic, readonly) NSString *edition;
@property (nonatomic, readonly) BOOL international;
@property (nonatomic, readonly) NSURL *documents;
@property (nonatomic, readonly) NSURL *game;
@property (nonatomic, readonly) NSURL *saves;
@property (nonatomic, readonly) NSString *sizeLabel;
- (void)prepare:(NSURL *)source progress:(void (^)(double))progress
      completed:(void (^)(NSString *problem))done;
@end
