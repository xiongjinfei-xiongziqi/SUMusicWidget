#pragma once
#import <Foundation/Foundation.h>

// Reads the vehicle-state bridge JSON exported by the modified Scriptable
// script (bmw-linker-airaw.scriptable). Scriptable cannot expose its Keychain
// to native tweaks, so the script writes a plain JSON snapshot on every widget
// refresh to:
//   <Scriptable container>/Documents/LSP/airaw_bridge.json
// The container UUID is dynamic, so we discover it by scanning app containers
// for that relative path. Works on rootless (/var/jb) and rootful.
@interface SUBMWBridge : NSObject

+ (instancetype)shared;

// Re-reads the bridge file if present. Safe to call every few seconds.
- (void)refresh;

// Latest snapshot (nil when the bridge file has never been found).
- (NSDictionary *)snapshot;

// Convenience accessors (return @"" / nil when unavailable).
- (NSString *)levelPercent;   // battery or fuel percent, e.g. "78"
- (NSString *)range;          // remaining range string, e.g. "313"
- (NSString *)mileage;        // odometer
- (NSString *)fuelLiters;     // remaining liters
- (NSString *)vehicleName;
- (NSString *)chargingState;
- (NSArray<NSString *> *)alerts;
- (BOOL)hasData;

// v2 all-fields accessors
- (NSString *)plate;          // license plate, e.g. "闽A4820D"
- (NSString *)oil;            // consumption, e.g. "11.1↑"
- (NSString *)tireFL;
- (NSString *)tireFR;
- (NSString *)tireRL;
- (NSString *)tireRR;
- (NSString *)lock;           // "已上锁" / "已解锁"
- (NSString *)doors;          // "门窗已关闭" or warnings
- (NSString *)location;       // formatted address
- (NSString *)updateTime;     // "08:51"
- (BOOL)allGood;

// Emitted when new bridge data is loaded (Darwin notification name).
extern NSString * const SUBMWBridgeChangedNotification;
@end
