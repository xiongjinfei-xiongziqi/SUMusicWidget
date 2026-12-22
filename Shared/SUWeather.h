#pragma once
#import <Foundation/Foundation.h>
#import <rootless.h>

// SUMusicWidget preferences (shared by widget + weather fetcher).
#define SU_PREFS_PATH ROOT_PATH_NS_VAR(@"/Library/Airaw/Preferences/com.sugiuta.sumusicwidget.plist")

static NSString * const SUWeatherKeyCity       = @"wxCity";
static NSString * const SUWeatherKeyTemp       = @"wxTemp";
static NSString * const SUWeatherKeyUnit       = @"wxUnit";      // "C" / "F"
static NSString * const SUWeatherKeyCode       = @"wxCode";      // Apple weather condition code
static NSString * const SUWeatherKeyHigh       = @"wxHigh";
static NSString * const SUWeatherKeyLow        = @"wxLow";
static NSString * const SUWeatherKeyWind       = @"wxWind";      // km/h
static NSString * const SUWeatherKeyFetchedAt  = @"wxFetchedAt";
static NSString * const SUWeatherKeyCityInput  = @"wxCityInput"; // manual city (optional)
static NSString * const SUWeatherKeyAutoLoc    = @"wxAutoLoc";   // bool, default YES

static const NSTimeInterval SUWeatherStaleInterval = 20 * 60;

static inline NSDictionary *SUReadPrefs(void) {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:SU_PREFS_PATH];
    return d ?: @{};
}

static inline void SUWritePrefs(NSDictionary *changes) {
    NSMutableDictionary *m = [SUReadPrefs() mutableCopy];
    [m addEntriesFromDictionary:changes];
    [m writeToFile:SU_PREFS_PATH atomically:YES];
}

static inline int SUWMOToAppleCode(int wmo) {
    switch (wmo) {
        case 0: return 32;
        case 1: return 34;
        case 2: return 30;
        case 3: return 28;
        case 45: case 48: return 20;
        case 51: case 53: case 55: case 56: case 57: return 9;
        case 61: case 63: case 66: case 67: return 12;
        case 65: return 40;
        case 71: case 73: return 14;
        case 75: case 77: return 16;
        case 80: case 81: case 82: return 39;
        case 85: case 86: return 16;
        case 95: return 4;
        case 96: case 99: return 6;
        default: return 30;
    }
}

// Returns an SF Symbol name for an Apple weather condition code.
static inline NSString *SUSymbolForCode(int code) {
    switch (code) {
        case 0: case 1: case 2: case 3: return @"tornado";
        case 4: case 5: case 6: case 7: case 8: case 9: case 10:
        case 11: case 12: case 37: case 38: case 39: return @"cloud.bolt.rain.fill";
        case 13: case 14: case 15: case 16: case 17: case 41: case 42: case 43: return @"cloud.snow.fill";
        case 18: case 19: case 20: case 21: case 22: case 23: return @"cloud.fog.fill";
        case 24: case 25: case 26: case 27: case 29: return @"wind";
        case 28: case 30: return @"cloud.moon.fill";
        case 31: case 33: return @"moon.stars.fill";
        case 32: case 34: return @"sun.max.fill";
        case 36: return @"thermometer.sun.fill";
        case 40: return @"cloud.heavyrain.fill";
        case 44: case 45: case 46: case 47: return @"cloud.fill";
        default: return @"cloud.fill";
    }
}

static inline NSString *SUConditionText(int code) {
    if (code <= 3) return @"龙卷风";
    if (code <= 12) return @"雷雨";
    if (code <= 17) return @"雪";
    if (code == 19 || code == 20 || code == 21) return @"雾";
    if (code == 22) return @"大风";
    if (code <= 30) return @"雪";
    if (code <= 34) return code == 31 || code == 33 ? @"晴" : @"晴";
    if (code == 36) return @"酷热";
    if (code <= 39) return @"阵雨";
    if (code <= 43) return @"大雪";
    return @"多云";
}

@interface SUWeatherSource : NSObject
+ (instancetype)shared;
- (void)refreshIfNeeded;
- (void)refreshNow;
@end
