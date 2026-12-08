#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>

typedef NS_ENUM(NSInteger, MusicState) { MusicAbsent, MusicPaused, MusicPlaying };
MusicState readMusicState(NSMutableSet<NSNumber *> *heardPlayers);
static inline double nowSeconds(void) { return NSProcessInfo.processInfo.systemUptime; }

@interface Pet : NSObject <NSApplicationDelegate, NSWindowDelegate, NSTextFieldDelegate, NSMenuDelegate>
@property(strong) NSWindow *window;
@property(strong) NSPanel *panel;
@property(strong) NSTextField *input;
@property(strong) NSStackView *shortcuts;
@property(strong) NSMenuItem *startup;
@property(strong) NSStatusItem *status;
@property(strong) NSImage *icon;
@property(strong) NSUserDefaults *prefs;
@property BOOL editing, confirming, hidden;
@property(copy) NSString *gesture;
@property double gestureStart, originStep;
@property NSUInteger submission;
- (void)pose:(NSString *)name;
- (void)wake;
- (void)laugh;
- (void)persistPosition;
- (void)restore;
- (void)onKey:(NSString *)key;
@end

@interface Pet (Commands)
- (void)openDialog;
- (void)placeDialog;
- (void)closeDialog;
@end
