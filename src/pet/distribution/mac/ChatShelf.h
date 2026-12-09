#import <Cocoa/Cocoa.h>
@class Pet;
@interface ChatShelf : NSObject
- (instancetype)initWithPet:(Pet *)pet;
- (void)collapse;
- (void)close;
- (NSString *)recall:(NSInteger)index;
- (NSString *)recallTurn:(NSInteger)index reply:(BOOL)reply;
- (NSDictionary *)lastSearch:(NSString *)browser;
- (NSString *)lastReceipt;
- (NSString *)lastReply;
- (NSArray *)contextMessages;
- (BOOL)saveQuestion:(NSString *)question answer:(NSString *)answer context:(BOOL)context;
@end
