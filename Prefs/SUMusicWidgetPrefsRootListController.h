#pragma once
#import "Preferences/PSListController.h"

@interface SUMusicWidgetPrefsRootListController : PSListController <UIImagePickerControllerDelegate, UINavigationControllerDelegate> {
    NSMutableArray *_specifiers;
}
@end
