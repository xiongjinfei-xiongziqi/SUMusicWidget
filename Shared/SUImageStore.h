#pragma once
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

// Shared image library between the settings panel (Preferences process) and
// the widget (SpringBoard/CarPlay process). Images live in a sandbox-free
// rootless path that both processes can read/write as mobile.
//
//   /var/jb/var/mobile/Library/SUMusicWidget/Images/   (rootless)
//   /var/mobile/Library/SUMusicWidget/Images/          (rootful)
//
// An ordered array of filenames in order.plist defines the display order,
// so the panel can reorder/delete without renaming files.
@interface SUImageStore : NSObject
+ (NSString *)imagesDirectory;
+ (NSArray<NSString *> *)orderedImageNames;
+ (UIImage *)imageNamed:(NSString *)name;
+ (NSArray<UIImage *> *)orderedImages;
+ (void)addImage:(UIImage *)image;
+ (void)removeImageNamed:(NSString *)name;
+ (void)moveImageNamed:(NSString *)name toIndex:(NSInteger)index;
+ (void)notifyImagesChanged;
@end
