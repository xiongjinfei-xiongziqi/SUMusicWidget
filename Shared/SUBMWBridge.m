#import "SUBMWBridge.h"
#import <rootless.h>

NSString * const SUBMWBridgeChangedNotification = @"com.sugiuta.sumusicwidget.bmw-bridge-changed";

// Relative location inside Scriptable's sandbox where the injected script
// writes the vehicle snapshot.
static NSString * const kBridgeRelPath = @"Documents/LSP/airaw_bridge.json";

// Shared, sandbox-free copy of the bridge snapshot. The phone-side widget
// process writes it after reading Scriptable's container; the CarPlay process,
// which cannot read Scriptable's app sandbox, picks it up from here.
static NSString *SUBridgeCachePath(void) {
    NSString *p = ROOT_PATH_NS_VAR(@"/var/mobile/Library/SUMusicWidget/airaw_bridge.json");
    return p.length ? p : @"/var/mobile/Library/SUMusicWidget/airaw_bridge.json";
}

@implementation SUBMWBridge {
    NSDictionary *_snapshot;
    NSString *_lastRaw;
    NSDate *_lastCheck;
}

+ (instancetype)shared {
    static SUBMWBridge *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ instance = [[self alloc] init]; });
    return instance;
}

#pragma mark - Container discovery

// Enumerate plausible app-container roots and find the one holding the bridge.
// Scriptable is a normal App Store app, so its container is under Data/Application/<UUID>.
- (NSArray<NSString *> *)containerRoots {
    NSMutableArray *roots = [NSMutableArray array];
    NSArray *logicalBases = @[
        @"/var/mobile/Containers/Data/Application",
        @"/var/mobile/Containers/Data/PluginKitPlugin",
        @"/var/mobile/Library/Mobile Documents"   // iCloud Scriptable folder
    ];
    for (NSString *logical in logicalBases) {
        NSString *p = ROOT_PATH_NS_VAR(logical);
        if (p) [roots addObject:p];
        if (![p isEqualToString:logical]) [roots addObject:logical];
    }
    return roots;
}

- (NSString *)findBridgeFile {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *base in [self containerRoots]) {
        // Fast path: base itself already contains the relative path.
        NSString *direct = [base stringByAppendingPathComponent:@"LSP/airaw_bridge.json"];
        if ([fm fileExistsAtPath:direct]) return direct;

        NSArray *entries = [fm contentsOfDirectoryAtPath:base error:nil];
        for (NSString *entry in entries) {
            // Only dig into containers / iCloud bundle dirs (bounded depth).
            NSString *cand = [base stringByAppendingPathComponent:entry];
            NSString *p1 = [cand stringByAppendingPathComponent:kBridgeRelPath];
            if ([fm fileExistsAtPath:p1]) return p1;
            // iCloud: iCloud~it~amdfinlay~Scriptable/Documents/LSP/...
            NSString *p2 = [cand stringByAppendingPathComponent:@"LSP/airaw_bridge.json"];
            if ([fm fileExistsAtPath:p2]) return p2;
            // One level deeper inside iCloud Documents bundles
            NSArray *sub = [fm contentsOfDirectoryAtPath:cand error:nil];
            for (NSString *s in sub) {
                NSString *p3 = [[cand stringByAppendingPathComponent:s]
                                stringByAppendingPathComponent:@"LSP/airaw_bridge.json"];
                if ([fm fileExistsAtPath:p3]) return p3;
            }
        }
    }
    // Fallback: shared cache written by the phone-side process. CarPlay cannot
    // read Scriptable's sandbox, but it can read this sandbox-free location.
    NSString *cache = SUBridgeCachePath();
    if ([[NSFileManager defaultManager] fileExistsAtPath:cache]) return cache;
    return nil;
}

#pragma mark - Refresh

- (void)refresh {
    // Throttle: no need to rescan more than once every 2s.
    if (_lastCheck && [[NSDate date] timeIntervalSinceDate:_lastCheck] < 2.0) return;
    _lastCheck = [NSDate date];

    NSString *path = [self findBridgeFile];
    NSString *raw = path ? [NSString stringWithContentsOfFile:path
                                              encoding:NSUTF8StringEncoding error:nil] : nil;
    // CarPlay can see Scriptable's container entries but cannot read their
    // contents (sandbox). findBridgeFile returns that path, raw comes back
    // empty -- fall through to the sandbox-free shared mirror instead of
    // giving up, so the CarPlay process still gets the snapshot.
    if (raw.length == 0) {
        NSString *cache = SUBridgeCachePath();
        raw = [NSString stringWithContentsOfFile:cache
                                        encoding:NSUTF8StringEncoding error:nil];
    }
    if (raw.length == 0) return;
    if (_lastRaw && [_lastRaw isEqualToString:raw]) return;   // unchanged

    NSData *data = [raw dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *dict = [NSJSONSerialization JSONObjectWithData:data
                                                         options:0 error:nil];
    if (![dict isKindOfClass:[NSDictionary class]]) return;

    _lastRaw = raw;
    _snapshot = dict;

    // Mirror to a sandbox-free shared cache so the CarPlay process (which
    // cannot read Scriptable's container) can pick up the same snapshot.
    NSString *cache = SUBridgeCachePath();
    NSString *dir = [cache stringByDeletingLastPathComponent];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:dir]) {
        [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    }
    [raw writeToFile:cache atomically:YES encoding:NSUTF8StringEncoding error:nil];

    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge CFStringRef)SUBMWBridgeChangedNotification, NULL, NULL, YES);
}

#pragma mark - Accessors

- (NSDictionary *)snapshot { return _snapshot; }
- (BOOL)hasData { return _snapshot != nil; }

static NSString *SUString(id v) {
    if ([v isKindOfClass:[NSString class]]) return v;
    if ([v isKindOfClass:[NSNumber class]]) return [v stringValue];
    return @"";
}

- (NSString *)levelPercent { return SUString(_snapshot[@"levelPercent"]); }
- (NSString *)range { return SUString(_snapshot[@"range"]); }
- (NSString *)mileage { return SUString(_snapshot[@"mileage"]); }
- (NSString *)fuelLiters { return SUString(_snapshot[@"fuelLiters"]); }
- (NSString *)vehicleName { return SUString(_snapshot[@"name"]); }
- (NSString *)chargingState { return SUString(_snapshot[@"charging"]); }

- (NSArray<NSString *> *)alerts {
    id a = _snapshot[@"alerts"];
    if (![a isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray *out = [NSMutableArray array];
    for (id x in a) {
        NSString *s = SUString(x);
        if (s.length) [out addObject:s];
    }
    return out;
}

#pragma mark - v2 all-fields accessors
- (NSString *)plate      { return SUString(_snapshot[@"plate"]); }
- (NSString *)oil        { return SUString(_snapshot[@"oil"]); }
- (NSString *)tireFL     { return SUString(_snapshot[@"tireFL"]); }
- (NSString *)tireFR     { return SUString(_snapshot[@"tireFR"]); }
- (NSString *)tireRL     { return SUString(_snapshot[@"tireRL"]); }
- (NSString *)tireRR     { return SUString(_snapshot[@"tireRR"]); }
- (NSString *)lock       { return SUString(_snapshot[@"lock"]); }
- (NSString *)doors      { return SUString(_snapshot[@"doors"]); }
- (NSString *)location   { return SUString(_snapshot[@"location"]); }
- (NSString *)updateTime { return SUString(_snapshot[@"updateTime"]); }
- (BOOL)allGood {
    id v = _snapshot[@"allGood"];
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v boolValue];
    return NO;
}

@end
