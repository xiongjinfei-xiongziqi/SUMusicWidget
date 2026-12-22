#import "SUWeather.h"
#import <CoreLocation/CoreLocation.h>

static NSString * const kEndpoint = @"https://api.open-meteo.com/v1/forecast";
static NSString * const kChanged  = @"com.sugiuta.sumusicwidget.weather-changed";

@interface SUWeatherSource () <CLLocationManagerDelegate>
@property (nonatomic, assign) BOOL fetching;
@property (nonatomic, strong) CLLocationManager *locationManager;
@property (nonatomic, copy) void (^locCompletion)(CLLocation *loc, BOOL denied);
@end

@implementation SUWeatherSource

+ (instancetype)shared {
    static SUWeatherSource *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [[self alloc] init]; });
    return instance;
}

- (void)refreshIfNeeded {
    NSDictionary *p = SUReadPrefs();
    double fetchedAt = [p[SUWeatherKeyFetchedAt] doubleValue];
    if ([[NSDate date] timeIntervalSince1970] - fetchedAt <= SUWeatherStaleInterval) return;
    [self refreshNow];
}

- (void)refreshNow {
    if (self.fetching) return;
    self.fetching = YES;
    NSDictionary *p = SUReadPrefs();
    BOOL autoLoc = p[SUWeatherKeyAutoLoc] ? [p[SUWeatherKeyAutoLoc] boolValue] : YES;
    if (autoLoc) {
        __weak typeof(self) w = self;
        [self requestLocation:^(CLLocation *loc, BOOL denied) {
            if (loc) [w fetchLat:loc.coordinate.latitude lon:loc.coordinate.longitude];
            else [w fetchCity:p[SUWeatherKeyCityInput] ?: @"福州"];
        }];
    } else {
        [self fetchCity:p[SUWeatherKeyCityInput] ?: @"福州"];
    }
}

#pragma mark - Location
- (void)requestLocation:(void (^)(CLLocation *, BOOL))completion {
    self.locCompletion = [completion copy];
    if (!self.locationManager) {
        self.locationManager = [[CLLocationManager alloc] init];
        self.locationManager.delegate = self;
        self.locationManager.desiredAccuracy = kCLLocationAccuracyKilometer;
    }
    CLAuthorizationStatus status = self.locationManager.authorizationStatus;
    if (status == kCLAuthorizationStatusDenied || status == kCLAuthorizationStatusRestricted) {
        [self finishLoc:nil denied:YES]; return;
    }
    if (status == kCLAuthorizationStatusNotDetermined) {
        [self.locationManager requestWhenInUseAuthorization];
    }
    [self.locationManager requestLocation];
    __weak typeof(self) w = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [w finishLoc:nil denied:YES];
    });
}

- (void)finishLoc:(CLLocation *)loc denied:(BOOL)denied {
    void (^c)(CLLocation *, BOOL) = self.locCompletion;
    if (!c) return;
    self.locCompletion = nil;
    c(loc, denied);
}

- (void)locationManager:(CLLocationManager *)m didUpdateLocations:(NSArray<CLLocation *> *)locs {
    [self finishLoc:locs.lastObject denied:NO];
}
- (void)locationManager:(CLLocationManager *)m didFailWithError:(NSError *)error {
    [self finishLoc:nil denied:error.code == kCLErrorDenied];
}
- (void)locationManagerDidChangeAuthorization:(CLLocationManager *)m {
    if (m.authorizationStatus == kCLAuthorizationStatusAuthorizedWhenInUse ||
        m.authorizationStatus == kCLAuthorizationStatusAuthorizedAlways) {
        [m requestLocation];
    } else if (m.authorizationStatus == kCLAuthorizationStatusDenied ||
               m.authorizationStatus == kCLAuthorizationStatusRestricted) {
        [self finishLoc:nil denied:YES];
    }
}

#pragma mark - Fetch
- (void)fetchCity:(NSString *)city {
    CLGeocoder *geo = [[CLGeocoder alloc] init];
    __weak typeof(self) w = self;
    [geo geocodeAddressString:city completionHandler:^(NSArray<CLPlacemark *> *marks, NSError *error) {
        CLLocation *loc = marks.firstObject.location;
        if (!loc) { [w finishError:error]; return; }
        [w fetchLat:loc.coordinate.latitude lon:loc.coordinate.longitude];
    }];
}

- (void)fetchLat:(double)lat lon:(double)lon {
    NSURLComponents *c = [NSURLComponents componentsWithString:kEndpoint];
    c.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"latitude"  value:[NSString stringWithFormat:@"%.4f", lat]],
        [NSURLQueryItem queryItemWithName:@"longitude" value:[NSString stringWithFormat:@"%.4f", lon]],
        [NSURLQueryItem queryItemWithName:@"current" value:@"temperature_2m,weather_code,wind_speed_10m"],
        [NSURLQueryItem queryItemWithName:@"daily" value:@"temperature_2m_max,temperature_2m_min"],
        [NSURLQueryItem queryItemWithName:@"forecast_days" value:@"1"],
        [NSURLQueryItem queryItemWithName:@"timezone" value:@"auto"],
    ];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:c.URL
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:12.0];
    __weak typeof(self) w = self;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:[NSURLSessionConfiguration ephemeralSessionConfiguration]];
    [[session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *error) {
        NSInteger status = [resp isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)resp).statusCode : 0;
        id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        if (!error && status == 200 && [json isKindOfClass:[NSDictionary class]]) {
            [w apply:json lat:lat lon:lon];
        } else {
            [w finishError:error];
        }
    }] resume];
}

- (void)apply:(NSDictionary *)json lat:(double)lat lon:(double)lon {
    NSDictionary *cur = json[@"current"];
    if (![cur isKindOfClass:[NSDictionary class]]) { [self finishError:nil]; return; }
    int wmo = [cur[@"weather_code"] intValue];
    double temp = [cur[@"temperature_2m"] doubleValue];
    double wind = [cur[@"wind_speed_10m"] doubleValue];

    NSMutableDictionary *ch = [NSMutableDictionary dictionary];
    ch[SUWeatherKeyTemp] = @((double)lround(temp));
    ch[SUWeatherKeyCode] = @(SUWMOToAppleCode(wmo));
    ch[SUWeatherKeyWind] = @((double)lround(wind));
    NSString *units = json[@"current_units"][@"temperature_2m"];
    ch[SUWeatherKeyUnit] = ([units isKindOfClass:[NSString class]] && [units containsString:@"F"]) ? @"F" : @"C";
    ch[SUWeatherKeyFetchedAt] = @([[NSDate date] timeIntervalSince1970]);

    NSDictionary *daily = json[@"daily"];
    id high = [daily[@"temperature_2m_max"] firstObject];
    id low  = [daily[@"temperature_2m_min"] firstObject];
    if ([high isKindOfClass:[NSNumber class]]) ch[SUWeatherKeyHigh] = @((double)lround([high doubleValue]));
    if ([low isKindOfClass:[NSNumber class]])  ch[SUWeatherKeyLow]  = @((double)lround([low doubleValue]));

    __weak typeof(self) w = self;
    CLLocation *loc = [[CLLocation alloc] initWithLatitude:lat longitude:lon];
    [[[CLGeocoder alloc] init] reverseGeocodeLocation:loc preferredLocale:[NSLocale currentLocale]
        completionHandler:^(NSArray<CLPlacemark *> *marks, NSError *error) {
        NSString *name = marks.firstObject.locality ?: marks.firstObject.administrativeArea;
        if (name.length) ch[SUWeatherKeyCity] = name;
        [w finishChanges:ch];
    }];
}

- (void)finishChanges:(NSDictionary *)changes {
    self.fetching = NO;
    SUWritePrefs(changes);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge CFStringRef)kChanged, NULL, NULL, YES);
}

- (void)finishError:(NSError *)error {
    self.fetching = NO;
    if (error) NSLog(@"[SUMusicWidget] weather fetch failed: %@", error.localizedDescription);
}

@end
