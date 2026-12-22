#import "SUImageStore.h"
#import <rootless.h>

static NSString * const kOrderFile = @"order.plist";
static NSString * const kChangedNotification = @"com.sugiuta.sumusicwidget.images-changed";

@implementation SUImageStore

+ (NSString *)imagesDirectory {
    NSString *logical = @"/var/mobile/Library/SUMusicWidget/Images";
    NSString *rootless = ROOT_PATH_NS_VAR(logical);
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if ([fm fileExistsAtPath:rootless isDirectory:&isDir] && isDir) return rootless;
    if ([fm fileExistsAtPath:logical isDirectory:&isDir] && isDir) return logical;
    // Neither exists yet: create the rootless one (preferred on Dopamine/palera1n).
    [fm createDirectoryAtPath:rootless withIntermediateDirectories:YES attributes:nil error:nil];
    return rootless;
}

+ (NSString *)orderPath {
    return [[self imagesDirectory] stringByAppendingPathComponent:kOrderFile];
}

+ (NSArray<NSString *> *)orderedImageNames {
    NSString *dir = [self imagesDirectory];
    NSArray *stored = [NSArray arrayWithContentsOfFile:[self orderPath]];
    NSMutableArray<NSString *> *result = [NSMutableArray array];
    if ([stored isKindOfClass:[NSArray class]]) {
        for (NSString *name in stored) {
            if ([name isKindOfClass:[NSString class]] &&
                [[NSFileManager defaultManager] fileExistsAtPath:[dir stringByAppendingPathComponent:name]]) {
                [result addObject:name];
            }
        }
    }
    // Pick up any image files dropped in manually (Filza / Files app) that are not in order.plist.
    // v8.0: sort by filename using "natural" order so car1 < car2 < car10 — this makes
    // the tap-to-swap sequence exactly match the filenames the user dropped in.
    NSArray *all = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil];
    all = [all sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
    for (NSString *file in all) {
        NSString *lower = [file lowercaseString];
        if (!([lower hasSuffix:@".png"] || [lower hasSuffix:@".jpg"] ||
              [lower hasSuffix:@".jpeg"] || [lower hasSuffix:@".heic"])) continue;
        if ([file isEqualToString:kOrderFile]) continue;
        if (![result containsObject:file]) [result addObject:file];
    }
    return result;
}

+ (UIImage *)imageNamed:(NSString *)name {
    if (name.length == 0) return nil;
    return [UIImage imageWithContentsOfFile:[[self imagesDirectory] stringByAppendingPathComponent:name]];
}

+ (NSArray<UIImage *> *)orderedImages {
    NSMutableArray *images = [NSMutableArray array];
    for (NSString *name in [self orderedImageNames]) {
        UIImage *img = [self imageNamed:name];
        if (img) [images addObject:img];
    }
    return images;
}

+ (void)saveOrder:(NSArray<NSString *> *)names {
    [names writeToFile:[self orderPath] atomically:YES];
    [self notifyImagesChanged];
}

+ (void)addImage:(UIImage *)image {
    if (!image) return;
    NSString *dir = [self imagesDirectory];
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"yyyyMMddHHmmssSSS";
    NSString *name = [NSString stringWithFormat:@"img_%@.jpg", [fmt stringFromDate:[NSDate date]]];
    NSData *jpeg = UIImageJPEGRepresentation(image, 0.85);
    if ([jpeg writeToFile:[dir stringByAppendingPathComponent:name] atomically:YES]) {
        NSMutableArray *names = [[self orderedImageNames] mutableCopy];
        [names addObject:name];
        [self saveOrder:names];
    }
}

+ (void)removeImageNamed:(NSString *)name {
    if (name.length == 0) return;
    [[NSFileManager defaultManager] removeItemAtPath:[[self imagesDirectory] stringByAppendingPathComponent:name] error:nil];
    NSMutableArray *names = [[self orderedImageNames] mutableCopy];
    [names removeObject:name];
    [self saveOrder:names];
}

+ (void)moveImageNamed:(NSString *)name toIndex:(NSInteger)index {
    NSMutableArray *names = [[self orderedImageNames] mutableCopy];
    NSUInteger from = [names indexOfObject:name];
    if (from == NSNotFound) return;
    [names removeObjectAtIndex:from];
    index = MAX(0, MIN(index, (NSInteger)names.count));
    [names insertObject:name atIndex:(NSUInteger)index];
    [self saveOrder:names];
}

+ (void)notifyImagesChanged {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge CFStringRef)kChangedNotification, NULL, NULL, YES);
}

@end
