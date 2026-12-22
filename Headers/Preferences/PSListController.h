#pragma once
#import <UIKit/UIKit.h>

@class PSSpecifier;

// Minimal runtime declaration of PreferenceLoader's root controller.
// The class is provided by the Preferences app at runtime; we only need the
// selector signatures at compile time. No Preferences.framework linkage needed.
@interface PSListController : UITableViewController
- (NSMutableArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target;
- (void)reloadSpecifiers;
- (PSSpecifier *)specifierForID:(NSString *)identifier;
@end

@interface PSSpecifier : NSObject
+ (PSSpecifier *)preferenceSpecifierNamed:(NSString *)name target:(id)target
    set:(SEL)setter get:(SEL)getter detail:(Class)detailClass cell:(NSInteger)cell edit:(SEL)editor;
+ (PSSpecifier *)groupSpecifierWithName:(NSString *)name;
- (void)setProperty:(id)value forKey:(NSString *)key;
- (id)propertyForKey:(NSString *)key;
- (void)setButtonAction:(SEL)action;
@property (nonatomic, assign) SEL buttonAction;
@end

enum {
    PSGroupCell = 1,
    PSButtonCell = 4,
    PSSliderCell = 5,
    PSTextFieldSpecifier = 3,
    PSSwitchCell = 2,
};
