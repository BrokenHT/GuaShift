#import <Cocoa/Cocoa.h>
@class Pet;
@interface ChatShelf : NSObject
- (instancetype)initWithPet:(Pet *)pet;
- (void)collapse;
- (void)close;
- (NSArray *)contextMessages;
- (BOOL)saveQuestion:(NSString *)question answer:(NSString *)answer context:(BOOL)context;
@end
