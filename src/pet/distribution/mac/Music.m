#import "Pet.h"
#import <CoreAudio/CoreAudio.h>

// Query output activity and process identity only. No audio samples are captured.
static BOOL musicApp(NSRunningApplication *app) {
    NSString *name=[NSString stringWithFormat:@"%@ %@",app.bundleIdentifier?:@"",app.localizedName?:@""].lowercaseString;
    for (NSString *token in @[@"com.apple.music",@"spotify",@"kugou",@"酷狗",@"qqmusic",@"qq音乐",@"netease.163music",@"cloudmusic",@"网易云音乐",@"foobar2000",@"audirvana",@"vox player"])
        if ([name containsString:token]) return YES;
    return NO;
}

MusicState readMusicState(NSMutableSet<NSNumber *> *heard) {
    NSMutableDictionary<NSNumber *,NSRunningApplication *> *players=[NSMutableDictionary dictionary];
    for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications)
        if (musicApp(app) && app.activationPolicy==NSApplicationActivationPolicyRegular) players[@(app.processIdentifier)]=app;
    [heard intersectSet:[NSSet setWithArray:players.allKeys]];
    if (!players.count) return MusicAbsent;
    if (@available(macOS 14.2,*)) {
        AudioObjectPropertyAddress list={kAudioHardwarePropertyProcessObjectList,kAudioObjectPropertyScopeGlobal,kAudioObjectPropertyElementMain};
        UInt32 bytes=0;
        if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject,&list,0,NULL,&bytes)==noErr && bytes>0) {
            NSMutableData *buffer=[NSMutableData dataWithLength:bytes];
            if (AudioObjectGetPropertyData(kAudioObjectSystemObject,&list,0,NULL,&bytes,buffer.mutableBytes)==noErr) {
                AudioObjectID *objects=buffer.mutableBytes;
                for (NSUInteger i=0;i<bytes/sizeof(*objects);i++) {
                    AudioObjectPropertyAddress key={kAudioProcessPropertyPID,kAudioObjectPropertyScopeGlobal,kAudioObjectPropertyElementMain};
                    pid_t pid=0; UInt32 size=sizeof(pid);
                    if (AudioObjectGetPropertyData(objects[i],&key,0,NULL,&size,&pid)!=noErr) continue;
                    key.mSelector=kAudioProcessPropertyIsRunningOutput; UInt32 active=0; size=sizeof(active);
                    if (AudioObjectGetPropertyData(objects[i],&key,0,NULL,&size,&active)==noErr && active) {
                        NSNumber *owner=@(pid);
                        if(!players[owner]){
                            // Electron-based players can open the audio device from an embedded helper.
                            NSString *child=[NSRunningApplication runningApplicationWithProcessIdentifier:pid].bundleURL.path;
                            owner=nil;
                            for(NSNumber *candidate in players){
                                NSString *prefix=[players[candidate].bundleURL.path stringByAppendingString:@"/Contents/"];
                                if(prefix && [child hasPrefix:prefix]){owner=candidate;break;}
                            }
                        }
                        if(owner){[heard addObject:owner];return MusicPlaying;}
                    }
                }
            }
        }
    }
    return heard.count ? MusicPaused : MusicAbsent;
}
