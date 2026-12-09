#import <Cocoa/Cocoa.h>
#import "ChatShelf.h"
#import <ApplicationServices/ApplicationServices.h>

@interface CommandChip : NSButton
@end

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
@property(strong) id agentForm;
@property(strong) NSPanel *agentSettings;
@property(strong) NSURLSessionDataTask *agentTask;
@property(strong) NSMutableSet<NSURLSessionDataTask *> *searchTasks;
@property(strong) ChatShelf *chatShelf;
@property(copy) NSString *pendingQuestion;
@property BOOL rememberAnswer,lastStepOK;
@property(strong) NSMutableArray<NSString *> *actionReceipts;
@property(strong) NSDictionary *recentSearch;
@property BOOL usedEvidenceLookup;
@property(strong) NSDictionary *turnConfig;
@property(strong) NSMutableSet<NSString *> *webSourceLinks;
@property(strong) NSPanel *bubble;
@property(strong) NSScrollView *bubbleScroll;
@property(strong) NSTimer *dotsTimer;
@property(strong) NSTimer *reminderTimer;
@property(strong) NSPanel *reminderNotice;
@property BOOL agentBusy;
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

@interface Pet (Agent)
- (NSString *)toolHelp;
- (NSDictionary *)explicitBrowserSearch:(NSString *)input;
- (NSDictionary *)repeatBrowser:(NSString *)input;
- (NSDictionary *)localOrganizer:(NSString *)input issue:(NSString **)issue;
- (NSDictionary *)clockReminder:(NSString *)input now:(NSDate *)now issue:(NSString **)issue;
- (NSString *)targetQuestion:(NSString *)text;
- (NSInteger)recallIndex:(NSString *)input;
- (void)runActions:(NSArray *)ids index:(NSUInteger)i lines:(NSMutableArray *)lines success:(BOOL)success generation:(NSUInteger)g;
- (void)openAgentSettings;
- (void)placeBubble;
- (void)showBubble:(NSString *)message;
- (void)showArchivedAnswer:(NSString *)message;
- (void)closeBubble;
- (void)askAgent:(NSString *)text generation:(NSUInteger)generation;
@end

FOUNDATION_EXPORT BOOL validSearchSummary(NSString *reply,NSUInteger count);
FOUNDATION_EXPORT BOOL searchHasAnswer(NSString *reply);
FOUNDATION_EXPORT NSString *searchEvidence(NSDictionary *source,NSString *query);
@interface Pet (WebResearch)
- (void)searchWeb:(NSString *)query news:(BOOL)news hosts:(NSArray *)hosts generation:(NSUInteger)g completion:(void (^)(NSArray *,NSString *))done;
@end

@interface Pet (Organizer)
- (void)cityWeather:(NSString *)city generation:(NSUInteger)generation completion:(void (^)(BOOL,NSString *))done;
- (NSString *)utility:(NSDictionary *)action success:(BOOL *)ok;
- (void)refreshReminders;
@end

@interface Pet (Commands)
- (void)confirmShutdown:(NSUInteger)generation;
- (void)performLocal:(NSString *)text generation:(NSUInteger)generation completion:(void (^)(BOOL,NSString *))done;
- (void)result:(BOOL)ok message:(NSString *)message;
- (void)submit:(id)sender;
- (void)openDialog;
- (void)placeDialog;
- (void)closeDialog;
@end
