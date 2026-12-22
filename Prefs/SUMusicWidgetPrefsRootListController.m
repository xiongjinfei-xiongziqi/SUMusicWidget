#import "SUMusicWidgetPrefsRootListController.h"
#import "SUImageStore.h"

// v7.3: car-image upload/slot code removed (caused a crash in Airaw).
// Kept the basic swipe-photo album management from v6.9.

@implementation SUMusicWidgetPrefsRootListController

- (NSMutableArray *)specifiers {
    if (!_specifiers) {
        NSMutableArray *items = [NSMutableArray array];

        PSSpecifier *header = [PSSpecifier groupSpecifierWithName:@"图片管理"];
        [items addObject:header];

        [items addObject:[self button:@"从相册添加图片" action:@selector(addPhotos)]];
        [items addObject:[self button:@"管理 / 删除图片" action:@selector(managePhotos)]];
        [items addObject:[self button:@"清除全部图片" action:@selector(clearPhotos)]];

        PSSpecifier *info = [PSSpecifier groupSpecifierWithName:@"说明"];
        [info setProperty:@"添加后图片保存在手机本地，CarPlay 组件第一列上下滑动即可切换。图片不会上传网络。"
                   forKey:@"footerText"];
        [items addObject:info];

        _specifiers = items;
    }
    return _specifiers;
}

- (PSSpecifier *)button:(NSString *)title action:(SEL)action {
    PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:title target:self
        set:nil get:nil detail:nil cell:PSButtonCell edit:nil];
    s.buttonAction = action;
    return s;
}

#pragma mark - Photo picking

- (void)addPhotos {
    [self openPicker];
}

- (void)openPicker {
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) {
        [self alert:@"此设备不支持相册"];
        return;
    }
    UIImagePickerController *picker = [[UIImagePickerController alloc] init];
    picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    picker.delegate = self;
    picker.allowsEditing = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)imagePickerController:(UIImagePickerController *)picker
didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey, id> *)info {
    UIImage *image = info[UIImagePickerControllerOriginalImage];
    [SUImageStore addImage:image];
    [picker dismissViewControllerAnimated:YES completion:^{
        [self alert:@"图片已添加"];
    }];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - Manage / clear

- (void)managePhotos {
    NSArray<NSString *> *names = [SUImageStore orderedImageNames];
    if (names.count == 0) { [self alert:@"还没有图片，请先添加"]; return; }

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择要删除的图片"
        message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSInteger i = 0; i < names.count; i++) {
        NSString *name = names[i];
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"图片 %ld（删除）", (long)(i+1)]
            style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
                [SUImageStore removeImageNamed:name];
            }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = self.view;
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)clearPhotos {
    UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"清除全部图片？"
        message:@"此操作不可恢复，组件将回退到默认宝马图。"
        preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [confirm addAction:[UIAlertAction actionWithTitle:@"确认清除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        for (NSString *name in [SUImageStore orderedImageNames]) {
            [SUImageStore removeImageNamed:name];
        }
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}

- (void)alert:(NSString *)message {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"SUMusicWidget"
        message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

@end
