#import "SUMusicWidget.h"
#import "SUImageStore.h"
#import "SUWeather.h"
#import "SUBMWBridge.h"
#import <math.h>
#import <dlfcn.h>

#define save_path ROOT_PATH_NS_VAR(@"/Library/Airaw/Preferences/com.sugiuta.sumusicwidget.plist")

// Lunar calendar helper (pure C function, no ivars). Uses the system Chinese
// calendar: its year is the 60-cycle index (43 => 丙午), month 1..12, day 1..30.
static NSString *axs_lunarDate(NSDate *date) {
    NSCalendar *cal = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierChinese];
    cal.timeZone = [NSTimeZone systemTimeZone];
    NSDateComponents *c = [cal components:NSCalendarUnitYear|NSCalendarUnitMonth|NSCalendarUnitDay fromDate:date];
    NSInteger y = c.year, m = c.month, d = c.day;
    NSArray *gan = @[@"甲",@"乙",@"丙",@"丁",@"戊",@"己",@"庚",@"辛",@"壬",@"癸"];
    NSArray *zhi = @[@"子",@"丑",@"寅",@"卯",@"辰",@"巳",@"午",@"未",@"申",@"酉",@"戌",@"亥"];
    NSArray *months = @[@"正月",@"二月",@"三月",@"四月",@"五月",@"六月",@"七月",@"八月",@"九月",@"十月",@"冬月",@"腊月"];
    NSArray *days = @[@"初一",@"初二",@"初三",@"初四",@"初五",@"初六",@"初七",@"初八",@"初九",@"初十",
                      @"十一",@"十二",@"十三",@"十四",@"十五",@"十六",@"十七",@"十八",@"十九",@"二十",
                      @"廿一",@"廿二",@"廿三",@"廿四",@"廿五",@"廿六",@"廿七",@"廿八",@"廿九",@"三十"];
    if (y < 1 || m < 1 || m > 12 || d < 1 || d > 30) return @"";
    return [NSString stringWithFormat:@"%@%@年%@%@", gan[(y-1)%10], zhi[(y-1)%12], months[m-1], days[d-1]];
}

// Lunar month+day only, e.g. "冬月初四" (for the vertical date block). Pure C, no ivars.
static NSString *axs_lunarMonthDay(NSDate *date) {
    NSCalendar *cal = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierChinese];
    cal.timeZone = [NSTimeZone systemTimeZone];
    NSDateComponents *c = [cal components:NSCalendarUnitMonth|NSCalendarUnitDay fromDate:date];
    NSInteger m = c.month, d = c.day;
    NSArray *months = @[@"正月",@"二月",@"三月",@"四月",@"五月",@"六月",@"七月",@"八月",@"九月",@"十月",@"冬月",@"腊月"];
    NSArray *days = @[@"初一",@"初二",@"初三",@"初四",@"初五",@"初六",@"初七",@"初八",@"初九",@"初十",
                      @"十一",@"十二",@"十三",@"十四",@"十五",@"十六",@"十七",@"十八",@"十九",@"二十",
                      @"廿一",@"廿二",@"廿三",@"廿四",@"廿五",@"廿六",@"廿七",@"廿八",@"廿九",@"三十"];
    if (m < 1 || m > 12 || d < 1 || d > 30) return @"";
    return [NSString stringWithFormat:@"%@%@", months[m-1], days[d-1]];
}

// Strip province/city prefix from a CN address (pure C helper, no ivars).
// "福建省福州市闽侯县高新大道9号..." -> "闽侯县高新大道9号...".
// Handles provinces, autonomous regions, municipalities and prefecture cities.
static NSString *axs_stripProvinceCity(NSString *s) {
    if (s.length == 0) return s;
    NSUInteger cut = 0;
    NSArray *prov = @[@"特别行政区", @"自治区", @"省"];
    for (NSString *p in prov) {
        NSRange r = [s rangeOfString:p];
        if (r.location != NSNotFound && NSMaxRange(r) > cut) cut = NSMaxRange(r);
    }
    NSArray *city = @[@"自治州", @"市", @"地区", @"盟"];
    for (NSString *c in city) {
        NSRange r = [s rangeOfString:c];
        if (r.location != NSNotFound && r.location >= cut && NSMaxRange(r) > cut) cut = NSMaxRange(r);
    }
    return (cut > 0 && cut < s.length) ? [s substringFromIndex:cut] : s;
}

// Format seconds as mm:ss (pure C helper, no ivars).
static NSString *axs_formatTime(NSTimeInterval sec) {
    if (!isfinite(sec) || sec < 0) sec = 0;
    NSInteger total = (NSInteger)sec;
    return [NSString stringWithFormat:@"%02ld:%02ld", (long)(total / 60), (long)(total % 60)];
}

// Play/pause button diameter is a pure function of cover size — no ivar.
static inline CGFloat playD(CGFloat coverD) { return coverD * 0.30; }

// ===== v6.5: native icon renderers (pure C functions, zero ivar) =====
// Render icons with Core Graphics so the on-device look matches the reference
// (green stroked line art), instead of the filled SF Symbols used before.
static UIColor *axs_green(void) {
    return [UIColor colorWithRed:0.49 green:0.94 blue:0.69 alpha:1.0];
}

static UIImage *axs_icon(CGFloat size, void (^draw)(CGContextRef c, CGFloat s)) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    if (c) {
        CGContextSetLineCap(c, kCGLineCapRound);
        CGContextSetLineJoin(c, kCGLineJoinRound);
        draw(c, size);
    }
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

// Odometer gauge: open-bottom arc + radial ticks + needle + hub (green outline).
static UIImage *axs_icon_gauge(CGFloat s) {
    return axs_icon(s, ^(CGContextRef c, CGFloat s) {
        UIColor *g = axs_green();
        CGContextSetStrokeColorWithColor(c, g.CGColor);
        CGContextSetFillColorWithColor(c, g.CGColor);
        CGFloat cx = s*0.5, cy = s*0.60, r = s*0.36;
        CGContextSetLineWidth(c, s*0.075);
        CGContextAddArc(c, cx, cy, r, 3*M_PI/4, 9*M_PI/4, 0);   // dome, open at bottom
        CGContextStrokePath(c);
        for (int i = 0; i < 5; i++) {                            // 5 radial ticks
            CGFloat a = (3*M_PI/4) + i*(M_PI*1.5/4);
            CGContextSetLineWidth(c, s*0.05);
            CGContextMoveToPoint(c, cx+cos(a)*r*0.70, cy+sin(a)*r*0.70);
            CGContextAddLineToPoint(c, cx+cos(a)*r*0.87, cy+sin(a)*r*0.87);
            CGContextStrokePath(c);
        }
        CGFloat na = -M_PI/4;                                   // needle to upper-right
        CGContextSetLineWidth(c, s*0.055);
        CGContextMoveToPoint(c, cx, cy);
        CGContextAddLineToPoint(c, cx+cos(na)*r*0.62, cy+sin(na)*r*0.62);
        CGContextStrokePath(c);
        CGContextFillEllipseInRect(c, CGRectMake(cx-s*0.055, cy-s*0.055, s*0.11, s*0.11));
    });
}

// Fuel pump: rounded body + display window + base + right-side hose/nozzle (green outline).
static UIImage *axs_icon_fuel(CGFloat s) {
    return axs_icon(s, ^(CGContextRef c, CGFloat s) {
        UIColor *g = axs_green();
        CGContextSetStrokeColorWithColor(c, g.CGColor);
        CGContextSetFillColorWithColor(c, g.CGColor);
        CGContextSetLineWidth(c, s*0.075);
        UIBezierPath *body = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(s*0.10,s*0.12,s*0.48,s*0.66) cornerRadius:s*0.07];
        CGContextAddPath(c, body.CGPath); CGContextStrokePath(c);
        CGContextStrokeRect(c, CGRectMake(s*0.18,s*0.24,s*0.32,s*0.15));   // display
        CGContextMoveToPoint(c, s*0.04, s*0.84); CGContextAddLineToPoint(c, s*0.64, s*0.84); CGContextStrokePath(c);
        CGContextMoveToPoint(c, s*0.76, s*0.16); CGContextAddLineToPoint(c, s*0.88, s*0.16);   // nozzle
        CGContextAddCurveToPoint(c, s*0.96,s*0.16, s*0.96,s*0.30, s*0.88,s*0.36);
        CGContextAddCurveToPoint(c, s*0.70,s*0.46, s*0.96,s*0.52, s*0.74,s*0.64);
        CGContextStrokePath(c);
        CGContextFillEllipseInRect(c, CGRectMake(s*0.72, s*0.11, s*0.10, s*0.08));
    });
}

// Car side silhouette with tire marker: front (top) or rear (bottom) green capsule.
// Car-body tire icon, redrawn v6.8 to match the two reference images exactly:
//   image#1 (rear) = green pills at the BOTTOM, image#2 (front) = at the TOP.
// Structure: vertical rounded body + upper windshield rect + lower window rect
// + two side-mirror stubs + two VERTICAL green pills straddling the left/right
// body edges. (v6.5 had only two horizontal belt lines and one centered pill.)
static UIImage *axs_icon_car(CGFloat s, BOOL front) {
    return axs_icon(s, ^(CGContextRef c, CGFloat s) {
        UIColor *w = [UIColor colorWithWhite:0.94 alpha:1.0];
        UIColor *g = axs_green();
        CGContextSetStrokeColorWithColor(c, w.CGColor);
        CGContextSetLineWidth(c, s*0.055);

        // Main body: vertical rounded rectangle with a wide roof arc.
        CGRect body = CGRectMake(s*0.31, s*0.07, s*0.38, s*0.86);
        UIBezierPath *bp = [UIBezierPath bezierPathWithRoundedRect:body cornerRadius:s*0.15];
        CGContextAddPath(c, bp.CGPath); CGContextStrokePath(c);

        // Upper windshield: rounded rect near the top.
        CGRect upper = CGRectMake(s*0.365, s*0.15, s*0.27, s*0.20);
        UIBezierPath *up = [UIBezierPath bezierPathWithRoundedRect:upper cornerRadius:s*0.045];
        CGContextAddPath(c, up.CGPath); CGContextStrokePath(c);

        // Lower window: rounded rect near the bottom.
        CGRect lower = CGRectMake(s*0.385, s*0.62, s*0.23, s*0.17);
        UIBezierPath *lp = [UIBezierPath bezierPathWithRoundedRect:lower cornerRadius:s*0.04];
        CGContextAddPath(c, lp.CGPath); CGContextStrokePath(c);

        // Side mirrors: short stubs at mid height on both sides.
        CGContextMoveToPoint(c, s*0.31, s*0.46); CGContextAddLineToPoint(c, s*0.255, s*0.46);
        CGContextMoveToPoint(c, s*0.69, s*0.46); CGContextAddLineToPoint(c, s*0.745, s*0.46);
        CGContextStrokePath(c);

        // Two vertical green pills straddling the body edges.
        // front -> top (image#2); rear -> bottom (image#1).
        CGContextSetFillColorWithColor(c, g.CGColor);
        CGFloat pillW = s*0.13, pillH = s*0.25;
        CGFloat py = front ? s*0.16 : s*0.60;
        CGRect lc = CGRectMake(s*0.245, py, pillW, pillH);
        CGRect rc = CGRectMake(s*0.625, py, pillW, pillH);
        UIBezierPath *lpill = [UIBezierPath bezierPathWithRoundedRect:lc cornerRadius:pillW*0.5];
        UIBezierPath *rpill = [UIBezierPath bezierPathWithRoundedRect:rc cornerRadius:pillW*0.5];
        CGContextAddPath(c, lpill.CGPath); CGContextFillPath(c);
        CGContextAddPath(c, rpill.CGPath); CGContextFillPath(c);
    });
}

// v8.5: car icon with independently tinted wheels (red when tire pressure < 2.2).
// Same body as axs_icon_car; only the two wheel pills get per-side colors.
static UIImage *axs_icon_car_tinted(CGFloat s, BOOL front, BOOL leftLow, BOOL rightLow) {
    return axs_icon(s, ^(CGContextRef c, CGFloat s) {
        UIColor *w = [UIColor colorWithWhite:0.94 alpha:1.0];
        UIColor *g = axs_green();
        UIColor *red = [UIColor colorWithRed:1.0 green:0.32 blue:0.32 alpha:1.0];
        CGContextSetStrokeColorWithColor(c, w.CGColor);
        CGContextSetLineWidth(c, s*0.055);

        CGRect body = CGRectMake(s*0.31, s*0.07, s*0.38, s*0.86);
        UIBezierPath *bp = [UIBezierPath bezierPathWithRoundedRect:body cornerRadius:s*0.15];
        CGContextAddPath(c, bp.CGPath); CGContextStrokePath(c);

        CGRect upper = CGRectMake(s*0.365, s*0.15, s*0.27, s*0.20);
        UIBezierPath *up = [UIBezierPath bezierPathWithRoundedRect:upper cornerRadius:s*0.045];
        CGContextAddPath(c, up.CGPath); CGContextStrokePath(c);

        CGRect lower = CGRectMake(s*0.385, s*0.62, s*0.23, s*0.17);
        UIBezierPath *lp = [UIBezierPath bezierPathWithRoundedRect:lower cornerRadius:s*0.04];
        CGContextAddPath(c, lp.CGPath); CGContextStrokePath(c);

        CGContextMoveToPoint(c, s*0.31, s*0.46); CGContextAddLineToPoint(c, s*0.255, s*0.46);
        CGContextMoveToPoint(c, s*0.69, s*0.46); CGContextAddLineToPoint(c, s*0.745, s*0.46);
        CGContextStrokePath(c);

        CGFloat pillW = s*0.13, pillH = s*0.25;
        CGFloat py = front ? s*0.16 : s*0.60;
        CGRect lc = CGRectMake(s*0.245, py, pillW, pillH);
        CGRect rc = CGRectMake(s*0.625, py, pillW, pillH);
        UIBezierPath *lpill = [UIBezierPath bezierPathWithRoundedRect:lc cornerRadius:pillW*0.5];
        UIBezierPath *rpill = [UIBezierPath bezierPathWithRoundedRect:rc cornerRadius:pillW*0.5];
        CGContextSetFillColorWithColor(c, (leftLow ? red : g).CGColor);
        CGContextAddPath(c, lpill.CGPath); CGContextFillPath(c);
        CGContextSetFillColorWithColor(c, (rightLow ? red : g).CGColor);
        CGContextAddPath(c, rpill.CGPath); CGContextFillPath(c);
    });
}

// v8.5: tire value string "L / R" with each number turned red when < 2.2 bar.
// No font attribute set -> the label's own font is inherited (safe with layout).
static NSAttributedString *axs_tireAttr(NSString *left, NSString *right) {
    UIColor *normal = [UIColor whiteColor];
    UIColor *red = [UIColor colorWithRed:1.0 green:0.32 blue:0.32 alpha:1.0];
    NSCharacterSet *arrows = [NSCharacterSet characterSetWithCharactersInString:@"↑↓↔ "];
    NSString *(^plain)(NSString *) = ^NSString *(NSString *str) {
        return [[str componentsSeparatedByCharactersInSet:arrows] componentsJoinedByString:@""];
    };
    NSString *ls = left.length ? plain(left) : @"--";
    NSString *rs = right.length ? plain(right) : @"--";
    NSString *text = [NSString stringWithFormat:@"%@ / %@", ls, rs];
    NSMutableAttributedString *as = [[NSMutableAttributedString alloc] initWithString:text];
    [as addAttribute:NSForegroundColorAttributeName value:normal range:NSMakeRange(0, as.length)];
    if (left.length && [plain(left) floatValue] < 2.2) {
        [as addAttribute:NSForegroundColorAttributeName value:red range:NSMakeRange(0, ls.length)];
    }
    if (right.length && [plain(right) floatValue] < 2.2) {
        NSRange slash = [text rangeOfString:@"/"];
        NSInteger start = (slash.location == NSNotFound) ? (NSInteger)text.length - (NSInteger)rs.length : (NSInteger)slash.location + 1;
        while (start < (NSInteger)text.length && [text characterAtIndex:(NSUInteger)start] == ' ') start++;
        if (start + (NSInteger)rs.length <= (NSInteger)text.length) {
            [as addAttribute:NSForegroundColorAttributeName value:red range:NSMakeRange((NSUInteger)start, (NSUInteger)rs.length)];
        }
    }
    return as;
}

// Location pin: filled teardrop with a transparent hollow center.
static UIImage *axs_icon_pin(CGFloat s) {
    return axs_icon(s, ^(CGContextRef c, CGFloat s) {
        UIColor *w = [UIColor colorWithWhite:0.96 alpha:1.0];
        CGContextSetFillColorWithColor(c, w.CGColor);
        CGFloat cx = s*0.5, cy = s*0.40, r = s*0.30;
        // Teardrop: circle + triangle.
        CGContextFillEllipseInRect(c, CGRectMake(cx-r, cy-r, r*2, r*2));
        CGMutablePathRef t = CGPathCreateMutable();
        CGPathMoveToPoint(t, NULL, cx-r*0.72, cy+r*0.55);
        CGPathAddLineToPoint(t, NULL, cx, s*0.94);
        CGPathAddLineToPoint(t, NULL, cx+r*0.72, cy+r*0.55);
        CGPathCloseSubpath(t);
        CGContextAddPath(c, t); CGContextFillPath(c); CGPathRelease(t);
        // hollow center (clear blend -> transparent on transparent widget)
        CGContextSetBlendMode(c, kCGBlendModeClear);
        CGContextFillEllipseInRect(c, CGRectMake(cx-r*0.36, cy-r*0.36, r*0.72, r*0.72));
        CGContextSetBlendMode(c, kCGBlendModeNormal);
    });
}

// Wind: three horizontal strokes with curve hooks (matches SF "wind" look).
static UIImage *axs_icon_wind(CGFloat s) {
    return axs_icon(s, ^(CGContextRef c, CGFloat s) {
        CGContextSetStrokeColorWithColor(c, [UIColor colorWithWhite:0.92 alpha:1.0].CGColor);
        CGContextSetLineWidth(c, s*0.065);
        CGContextMoveToPoint(c, s*0.06, s*0.30); CGContextAddLineToPoint(c, s*0.60, s*0.30);
        CGContextAddArc(c, s*0.60, s*0.22, s*0.08, M_PI_2, -M_PI_2, 1); CGContextStrokePath(c);
        CGContextMoveToPoint(c, s*0.06, s*0.52); CGContextAddLineToPoint(c, s*0.74, s*0.52);
        CGContextAddArc(c, s*0.74, s*0.44, s*0.08, M_PI_2, -M_PI_2, 1); CGContextStrokePath(c);
        CGContextMoveToPoint(c, s*0.06, s*0.74); CGContextAddLineToPoint(c, s*0.48, s*0.74);
        CGContextAddArc(c, s*0.48, s*0.74, s*0.08, -M_PI_2, M_PI_2, 0); CGContextStrokePath(c);
    });
}

// Prefix a label's text with a drawn icon via NSTextAttachment (zero extra views).
static NSAttributedString *axs_iconPrefix(NSString *text, UIImage *icon, CGFloat size, UIFont *font, UIColor *color) {
    if (text.length == 0) return [[NSAttributedString alloc] initWithString:@""];
    NSTextAttachment *att = [[NSTextAttachment alloc] init];
    att.image = icon;
    att.bounds = CGRectMake(0, -size*0.18, size, size);
    NSMutableAttributedString *as = [[NSMutableAttributedString alloc] initWithAttributedString:
                                     [NSAttributedString attributedStringWithAttachment:att]];
    NSDictionary *attrs = @{NSFontAttributeName: font ?: [UIFont systemFontOfSize:12],
                            NSForegroundColorAttributeName: color ?: [UIColor whiteColor]};
    [as appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@" %@", text] attributes:attrs]];
    return as;
}

// Moon + cloud night icon: yellow crescent (even-odd) over layered cloud circles.
static UIImage *axs_icon_mooncloud(CGFloat s) {
    return axs_icon(s, ^(CGContextRef c, CGFloat s) {
        CGContextSetFillColorWithColor(c, [UIColor colorWithRed:1.0 green:0.82 blue:0.36 alpha:1.0].CGColor);
        CGMutablePathRef moon = CGPathCreateMutable();
        CGPathAddEllipseInRect(moon, NULL, CGRectMake(s*0.36, s*0.06, s*0.52, s*0.52));
        CGPathAddEllipseInRect(moon, NULL, CGRectMake(s*0.26, s*0.02, s*0.46, s*0.46));
        CGContextAddPath(c, moon); CGContextEOFillPath(c); CGPathRelease(moon);   // crescent
        CGContextSetFillColorWithColor(c, [UIColor colorWithWhite:0.94 alpha:1.0].CGColor);
        CGContextAddEllipseInRect(c, CGRectMake(s*0.04, s*0.55, s*0.34, s*0.34));
        CGContextAddEllipseInRect(c, CGRectMake(s*0.26, s*0.46, s*0.32, s*0.32));
        CGContextAddEllipseInRect(c, CGRectMake(s*0.50, s*0.55, s*0.32, s*0.32));
        CGContextFillPath(c);
        CGContextFillRect(c, CGRectMake(s*0.10, s*0.72, s*0.62, s*0.14));
    });
}

struct pixel { unsigned char r, g, b, a; };
static NSString *titale_lbl;
static NSString *old_titale_lbl;

static NSUInteger axs_lineCount(NSString *s) {
    NSString *t = s ?: @"";
    NSArray *parts = [t componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    NSUInteger n = 0;
    for (NSString *p in parts) if ([p stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].length) n++;
    return n;
}

// v10.18: MANUAL TWO-STATE LAYOUT, DEFAULT LYRIC STATE.
// Automatic lyric/album detection (which used to mutate axsLyricMode as a side
// effect and caused the album state's lyric row to stay at the lyric-state top
// position, hidden behind the big round cover) is REMOVED for good.
// axsLyricMode starts YES and is ONLY toggled by a vertical swipe inside column
// 2. All layoutMusicWidget passes explicitly reset every column-2 subview's
// frame/hidden/text so the two states can never mix. Zero new ivar.
static BOOL axsLyricMode = YES;

static void axs_splitArtistSong(NSString *artist, NSString **singerOut, NSString **songOut) {
    NSString *a = artist ?: @"";
    NSRange r = [a rangeOfString:@"--"];
    if (r.location == NSNotFound) {
        *singerOut = a;
        *songOut = @"";
        return;
    }
    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    *singerOut = [[a substringToIndex:r.location] stringByTrimmingCharactersInSet:ws];
    *songOut = [[a substringFromIndex:NSMaxRange(r)] stringByTrimmingCharactersInSet:ws];
}

// v10.14: split a multi-line Title into REAL lyric lines only.
// MediaRemote exposes no "upcoming lyrics" field. Most apps push ONLY the
// current lyric line in Title; a few push the current line plus the following
// lines separated by newlines ("\n" / literal "\\n"). We return up to 5 cleaned
// lines from the CURRENT payload — we NEVER fabricate lines 2..5 from previously
// seen lyrics (those were already sung and appeared completely out of sync with
// playback). Pure C on NSString — zero ivar.
static NSArray *axs_splitLyricLines(NSString *title) {
    NSString *s = title ?: @"";
    s = [s stringByReplacingOccurrencesOfString:@"\\n" withString:@"\n"];
    NSArray *raw = [s componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:5];
    for (NSString *piece in raw) {
        NSString *line = [piece stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (line.length == 0) continue;
        [out addObject:line];
        if (out.count >= 5) break;
    }
    return out;
}

// tag703 is the playback time label; lyric lines 2..5 use 701,702,704,705.
static const NSInteger axsLyricTags[4] = {701, 702, 704, 705};

// ===== v10.15: online LRC lyric source (real 5-line upcoming queue) =====
// MediaRemote has no upcoming-lyrics field and most apps push only the current
// line. We fetch a time-coded LRC for the current (singer, song) from NetEase's
// public search + lyric APIs, cache it in file-level statics (ZERO ivar), and
// index it by MediaRemote's elapsed time so all 5 rows are REAL, in-sync lines.
static NSString *axsLrcSongKey;
static NSArray<NSNumber *> *axsLrcTimes;
static NSArray<NSString *> *axsLrcLines;
static NSString *axsLrcDesiredKey;
static NSString *axsLrcLoadingKey;
static NSString *axsLrcFailedKey;

static NSURLSession *axs_lrcSession(void) {
    static NSURLSession *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration defaultSessionConfiguration];
        cfg.HTTPAdditionalHeaders = @{ @"User-Agent": @"Mozilla/5.0 (iPhone; CPU iPhone OS 16_2 like Mac OS X)" };
        cfg.timeoutIntervalForRequest = 8.0;
        cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        s = [NSURLSession sessionWithConfiguration:cfg];
    });
    return s;
}

static NSString *axs_lrcNormalize(NSString *s) {
    s = [[s lowercaseString] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSCharacterSet *drop = [NSCharacterSet characterSetWithCharactersInString:@" （）()[]【】·-_—/\\.,，。:：'’\"`"];
    return [[s componentsSeparatedByCharactersInSet:drop] componentsJoinedByString:@""];
}

static BOOL axs_lrcIsMetaLine(NSString *s) {
    if (s.length == 0) return YES;
    NSString *low = [s lowercaseString];
    NSArray *prefixes = @[@"作词", @"作曲", @"编曲", @"制作人", @"监制", @"混音", @"录音",
                          @"母带", @"op:", @"sp:", @"isrc", @"lyrics by", @"lrc by",
                          @"producer", @"composer", @"lyricist", @"arranger"];
    for (NSString *p in prefixes) {
        if ([low hasPrefix:[p lowercaseString]]) return YES;
    }
    return NO;
}

static void axs_lrcParse(NSString *lrc, NSArray<NSNumber *> **timesOut,
                         NSArray<NSString *> **linesOut) {
    NSMutableArray<NSNumber *> *times = [NSMutableArray array];
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    NSError *err = nil;
    NSRegularExpression *tagRe = [NSRegularExpression regularExpressionWithPattern:
        @"\\[(\\d{1,2}):(\\d{2})(?:[.:](\\d{1,3}))?\\]" options:0 error:&err];
    if (!tagRe || lrc.length == 0) {
        *timesOut = times; *linesOut = lines;
        return;
    }
    for (NSString *row in [lrc componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSArray<NSTextCheckingResult *> *matches = [tagRe matchesInString:row
            options:0 range:NSMakeRange(0, row.length)];
        if (matches.count == 0) continue;
        NSString *text = [[row substringFromIndex:NSMaxRange(matches.lastObject.range)]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (axs_lrcIsMetaLine(text)) continue;
        for (NSTextCheckingResult *m in matches) {
            NSInteger mm = [[row substringWithRange:[m rangeAtIndex:1]] integerValue];
            NSInteger ss = [[row substringWithRange:[m rangeAtIndex:2]] integerValue];
            NSInteger frac = 0;
            if (m.numberOfRanges > 3 && [m rangeAtIndex:3].length > 0) {
                NSString *f = [row substringWithRange:[m rangeAtIndex:3]];
                if (f.length == 1) frac = [f integerValue] * 100;
                else if (f.length == 2) frac = [f integerValue] * 10;
                else frac = [f integerValue];
            }
            double t = mm * 60.0 + ss + frac / 1000.0;
            [times addObject:@(t)];
            [lines addObject:text];
        }
    }
    NSInteger cnt = times.count;
    for (NSInteger i = 0; i < cnt - 1; i++) {
        for (NSInteger j = i + 1; j < cnt; j++) {
            if ([times[j] doubleValue] < [times[i] doubleValue]) {
                [times exchangeObjectAtIndex:i withObjectAtIndex:j];
                [lines exchangeObjectAtIndex:i withObjectAtIndex:j];
            }
        }
    }
    *timesOut = times; *linesOut = lines;
}

static NSInteger axs_lrcScore(NSDictionary *item, NSString *singer,
                              NSString *song, double duration) {
    NSString *nSong = axs_lrcNormalize(song ?: @"");
    NSString *nName = axs_lrcNormalize(item[@"name"] ?: @"");
    NSInteger score = 0;
    if (nSong.length > 0 && [nName isEqualToString:nSong]) score += 100;
    else if (nSong.length > 0 && [nName rangeOfString:nSong].location != NSNotFound) score += 60;
    else if (nName.length > 0 && [nSong rangeOfString:nName].location != NSNotFound) score += 40;
    NSString *nSinger = axs_lrcNormalize(singer ?: @"");
    for (NSDictionary *a in (item[@"artists"] ?: @[])) {
        NSString *an = axs_lrcNormalize(a[@"name"] ?: @"");
        if (nSinger.length > 0 && an.length > 0 &&
            ([an isEqualToString:nSinger] || [an rangeOfString:nSinger].location != NSNotFound ||
             [nSinger rangeOfString:an].location != NSNotFound)) {
            score += 60;
            break;
        }
    }
    double d = [item[@"duration"] doubleValue] / 1000.0;
    if (duration > 0 && d > 0) {
        double diff = d > duration ? d - duration : duration - d;
        if (diff <= 2.0) score += 30;
        else if (diff <= 8.0) score += 10;
    }
    return score;
}

static void axs_lrcLoadAsync(NSString *key, NSString *singer, NSString *song, double duration) {
    if ([key isEqualToString:axsLrcLoadingKey] || [key isEqualToString:axsLrcFailedKey]) return;
    axsLrcLoadingKey = key;
    NSString *q = [NSString stringWithFormat:@"%@ %@", singer ?: @"", song ?: @""];
    q = [[q stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
        stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSURL *searchURL = [NSURL URLWithString:[NSString stringWithFormat:
        @"https://music.163.com/api/search/get?s=%@&type=1&offset=0&limit=8", q ?: @""]];
    if (!searchURL) {
        axsLrcLoadingKey = nil; axsLrcFailedKey = key;
        return;
    }
    [[axs_lrcSession() dataTaskWithURL:searchURL completionHandler:^(NSData *data, NSURLResponse *resp, NSError *error) {
        if (error || !data) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if ([key isEqualToString:axsLrcLoadingKey]) axsLrcLoadingKey = nil;
                if ([key isEqualToString:axsLrcDesiredKey]) axsLrcFailedKey = key;
            });
            return;
        }
        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        NSArray *songs = json[@"result"][@"songs"];
        NSDictionary *best = nil;
        NSInteger bestScore = 0;
        for (NSDictionary *item in (songs ?: @[])) {
            NSInteger sc = axs_lrcScore(item, singer, song, duration);
            if (sc > bestScore) { bestScore = sc; best = item; }
        }
        NSNumber *sid = best[@"id"];
        NSString *wantName = axs_lrcNormalize(song ?: @"");
        NSString *bestName = axs_lrcNormalize(best[@"name"] ?: @"");
        BOOL nameHit = wantName.length > 0 && bestName.length > 0 &&
            ([bestName rangeOfString:wantName].location != NSNotFound ||
             [wantName rangeOfString:bestName].location != NSNotFound);
        if (!sid || !nameHit || bestScore < 60) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if ([key isEqualToString:axsLrcLoadingKey]) axsLrcLoadingKey = nil;
                if ([key isEqualToString:axsLrcDesiredKey]) axsLrcFailedKey = key;
            });
            return;
        }
        NSURL *lyricURL = [NSURL URLWithString:[NSString stringWithFormat:
            @"https://music.163.com/api/song/lyric?id=%@&lv=1&kv=1&tv=-1", sid]];
        [[axs_lrcSession() dataTaskWithURL:lyricURL completionHandler:^(NSData *d2, NSURLResponse *r2, NSError *e2) {
            if (e2 || !d2) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if ([key isEqualToString:axsLrcLoadingKey]) axsLrcLoadingKey = nil;
                    if ([key isEqualToString:axsLrcDesiredKey]) axsLrcFailedKey = key;
                });
                return;
            }
            NSDictionary *j2 = [NSJSONSerialization JSONObjectWithData:d2 options:0 error:nil];
            NSArray *ts = nil, *ls = nil;
            axs_lrcParse(j2[@"lrc"][@"lyric"], &ts, &ls);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (![key isEqualToString:axsLrcDesiredKey]) return;
                if ([key isEqualToString:axsLrcLoadingKey]) axsLrcLoadingKey = nil;
                if (ls.count > 0) {
                    axsLrcSongKey = key;
                    axsLrcTimes = ts;
                    axsLrcLines = ls;
                    axsLrcFailedKey = nil;
                } else {
                    axsLrcFailedKey = key;
                }
            });
        }] resume];
    }] resume];
}

// Find the LRC row matching the app's currently-sung lyric line. The app's
// Title line is in sync with playback, while MediaRemote's ElapsedTime / 1s
// polling can lag ("half a beat late"), and a different audio version can
// shift the whole LRC timeline. Among repeated lines (choruses) pick the one
// nearest `elapsed`. Pure C on the static cache — zero ivar.
static NSInteger axs_lrcAnchorIndex(NSString *appLine, double elapsed) {
    if (appLine.length == 0) return NSNotFound;
    NSString *want = axs_lrcNormalize(appLine);
    if (want.length == 0) return NSNotFound;
    NSInteger best = NSNotFound;
    double bestDiff = 1e9;
    for (NSInteger i = 0; i < axsLrcLines.count; i++) {
        NSString *cand = axs_lrcNormalize(axsLrcLines[i]);
        BOOL hit = [cand isEqualToString:want];
        NSUInteger shorter = want.length < cand.length ? want.length : cand.length;
        if (!hit && shorter >= 4) {
            hit = ([cand rangeOfString:want].location != NSNotFound ||
                   [want rangeOfString:cand].location != NSNotFound);
        }
        if (!hit) continue;
        double diff = [axsLrcTimes[i] doubleValue] - elapsed;
        if (diff < 0) diff = -diff;
        if (diff < bestDiff) { bestDiff = diff; best = i; }
    }
    return best;
}

// Returns REAL 5 lines starting at the app's live lyric line (LRC anchor), or
// at the line matching `elapsed` + 0.8s lead if no anchor match is available.
static NSArray<NSString *> *axs_onlineLyricsAt(NSString *key, NSString *singer,
                                               NSString *song, double duration,
                                               double elapsed, NSString *appLine) {
    if (key.length == 0) return nil;
    axsLrcDesiredKey = key;
    if ([key isEqualToString:axsLrcSongKey] && axsLrcLines.count > 0) {
        NSInteger idx = axs_lrcAnchorIndex(appLine, elapsed);
        if (idx == NSNotFound) {
            idx = 0;
            for (NSInteger i = 0; i < axsLrcTimes.count; i++) {
                if ([axsLrcTimes[i] doubleValue] <= elapsed + 0.8) idx = i;
                else break;
            }
        }
        NSMutableArray<NSString *> *out = [NSMutableArray arrayWithCapacity:5];
        for (NSInteger k = 0; k < 5 && idx + k < axsLrcLines.count; k++) {
            [out addObject:axsLrcLines[idx + k]];
        }
        return out;
    }
    axs_lrcLoadAsync(key, singer, song, duration);
    return nil;
}

#pragma mark - Auto-launch audio app on idle column-2 tap (v10.21, pure C, zero ivar)

// Optional override: write a bundle ID (e.g. com.netease.cloudmusic) into
// /var/jb/var/mobile/Library/SUMusicWidget/auto_play_app.txt.
static NSString *axs_autoPlayAppPath(void) {
    return ROOT_PATH_NS_VAR(@"/var/mobile/Library/SUMusicWidget/auto_play_app.txt");
}
static NSString *axs_autoPlayBundleID(void) {
    NSString *saved = [[NSString stringWithContentsOfFile:axs_autoPlayAppPath()
                                                 encoding:NSUTF8StringEncoding error:nil]
                       stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (saved.length > 0) return saved;
    // v10.22: user-specified default audio app (kwplayersimple).
    return @"com.yeelion.kwplayersimple";
}
static BOOL axs_launchAudioAppByID(NSString *bid) {
    if (bid.length == 0) return NO;
    void *h = dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices", RTLD_LAZY);
    if (!h) return NO;
    int (*launchFn)(CFStringRef, Boolean) = (int (*)(CFStringRef, Boolean))dlsym(h, "SBSLaunchApplicationWithIdentifier");
    BOOL ok = NO;
    if (launchFn) ok = (launchFn((__bridge CFStringRef)bid, false) == 0);
    dlclose(h);
    return ok;
}
// Returns YES if a launch attempt actually started, NO if one is already in flight.
static BOOL axs_autoLaunchAndPlay(void) {
    static BOOL launching = NO;
    if (launching) return NO;
    launching = YES;
    NSString *bid = axs_autoPlayBundleID();
    BOOL launched = axs_launchAudioAppByID(bid);
    // Even if SBS launch is rejected by entitlement, try waking the last
    // now-playing app with a system Play command as a fallback.
    MRMediaRemoteSendCommand(MRMediaRemoteCommandPlay, nil);
    __block NSInteger ticks = 0;
    __block void (^playTick)(void);
    playTick = ^{
        ticks++;
        MRMediaRemoteGetNowPlayingApplicationIsPlaying(dispatch_get_main_queue(), ^(Boolean playing) {
            if (playing || ticks >= 12) {
                launching = NO;
                playTick = nil;
                return;
            }
            MRMediaRemoteSendCommand(MRMediaRemoteCommandPlay, nil);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), playTick);
        });
    };
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), playTick);
    return YES;
}

// v10.24: auto-start music on CarPlay connect / widget creation, no tap needed.
// Master switch: /var/jb/var/mobile/Library/SUMusicWidget/auto_play_on_connect.txt
//   (default ON; write "0" / "false" / "NO" to disable).
// Dedupe: once any track has appeared in this process, never auto-launch again —
//   so a user-paused session is never overridden. If launch keeps failing, cap
//   at 4 attempts per process to avoid a retry loop.
static void axs_autoTryPlayOnIdle(void) {
    NSString *swPath = ROOT_PATH_NS_VAR(@"/var/mobile/Library/SUMusicWidget/auto_play_on_connect.txt");
    NSString *sw = [[NSString stringWithContentsOfFile:swPath encoding:NSUTF8StringEncoding error:nil]
                    stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([sw isEqualToString:@"0"] || [sw isEqualToString:@"false"] || [sw isEqualToString:@"NO"]) return;

    static BOOL everHadTrack = NO;
    static NSInteger attempts = 0;
    if (everHadTrack || attempts >= 4) return;

    MRMediaRemoteGetNowPlayingInfo(dispatch_get_main_queue(), ^(CFDictionaryRef result) {
        NSDictionary *dict = result ? (__bridge NSDictionary *)result : nil;
        id t = [dict objectForKey:(__bridge NSString *)kMRMediaRemoteNowPlayingInfoTitle];
        id a = [dict objectForKey:(__bridge NSString *)kMRMediaRemoteNowPlayingInfoArtist];
        id d = [dict objectForKey:(__bridge NSString *)kMRMediaRemoteNowPlayingInfoDuration];
        BOOL hasTrack = (t != nil && [t respondsToSelector:@selector(length)] && [t length] > 0) ||
                        (a != nil && [a respondsToSelector:@selector(length)] && [a length] > 0) ||
                        (d != nil && [d respondsToSelector:@selector(doubleValue)] && [d doubleValue] > 0.0);
        if (hasTrack) {
            everHadTrack = YES;
            return;
        }
        if (axs_autoLaunchAndPlay()) attempts++;
    });
}

@implementation SUMusicWidget {
    int type;
    BOOL isPlaying;
}

#pragma mark - Preferences

-(void)Prefs {
    NSMutableDictionary *dict = [NSMutableDictionary dictionaryWithContentsOfFile:save_path];
    type = dict[@"kColorType"] ? [dict[@"kColorType"] intValue] : 2;

}

#pragma mark - Lifecycle

-(instancetype)initWithFrame:(CGRect)arg1 {
    self = [super initWithFrame:arg1];
    if (self) {
        [self Prefs];
        isPlaying = NO;
        self.backgroundColor = [UIColor clearColor];
        self.layer.masksToBounds = YES;

        [self axs_buildRoot];
        [self axs_buildPhotoColumn];
        [self axs_buildMusicColumn];
        [self axs_buildWeatherColumn];
        [self axs_buildGestures];
        [self layoutMusicWidget];

        // MediaRemote notifications (same as upstream v1.1)
        [[NSNotificationCenter defaultCenter] addObserver:self
            selector:@selector(getMusicInfo:)
            name:(__bridge NSString *)kMRMediaRemoteNowPlayingInfoDidChangeNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
            selector:@selector(playerStatus)
            name:@"kMRMediaRemoteNowPlayingApplicationPlaybackStateDidChangeNotification" object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
            selector:@selector(playerStatus)
            name:@"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification" object:nil];

        // Image + weather change notifications from the settings panel / fetcher.
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
            (__bridge const void *)self, axsImageChangedCallback,
            CFSTR("com.sugiuta.sumusicwidget.images-changed"), NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
            (__bridge const void *)self, axsWeatherChangedCallback,
            CFSTR("com.sugiuta.sumusicwidget.weather-changed"), NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
            (__bridge const void *)self, axsBMWChangedCallback,
            (__bridge CFStringRef)SUBMWBridgeChangedNotification, NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately);

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:
                (__bridge NSString *)kMRMediaRemoteNowPlayingInfoDidChangeNotification object:nil];
            [self playerStatus];
        });
        // v10.24: auto-start music ~2s after widget creation (CarPlay connect),
        // no manual tap required; guarded by switch + dedupe in axs_autoTryPlayOnIdle.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{ axs_autoTryPlayOnIdle(); });

        [self axs_reloadPhotos];
        [self axs_applyWeather];
        [self axs_refreshBMWBridge];
        [self axs_startClock];

        // Kick off weather fetch off the construction path.
        dispatch_async(dispatch_get_main_queue(), ^{
            [[SUWeatherSource shared] refreshIfNeeded];
        });
        // v10.9: 1s periodic refresh — also polls MediaRemote so the Airaw
        // settings-page live preview (which does not receive MediaRemote
        // notifications) keeps song title, lyrics and play/pause in real time.
        self.refreshTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self
            selector:@selector(axs_periodicRefresh) userInfo:nil repeats:YES];
        [[NSRunLoop mainRunLoop] addTimer:self.refreshTimer forMode:NSRunLoopCommonModes];
    }
    return self;
}

static void axsImageChangedCallback(CFNotificationCenterRef center, void *observer,
                                    CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    SUMusicWidget *w = (__bridge SUMusicWidget *)observer;
    dispatch_async(dispatch_get_main_queue(), ^{ [w axs_reloadPhotos]; });
}
static void axsWeatherChangedCallback(CFNotificationCenterRef center, void *observer,
                                      CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    SUMusicWidget *w = (__bridge SUMusicWidget *)observer;
    dispatch_async(dispatch_get_main_queue(), ^{ [w axs_applyWeather]; });
}
static void axsBMWChangedCallback(CFNotificationCenterRef center, void *observer,
                                  CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    SUMusicWidget *w = (__bridge SUMusicWidget *)observer;
    // Re-read the bridge first: the CarPlay process may only see the mirrored
    // shared cache, and its own snapshot could be stale/nil at this point.
    dispatch_async(dispatch_get_main_queue(), ^{ [w axs_refreshBMWBridge]; });
}

-(void)dealloc {
    [self.timer invalidate];
    [self.clockTimer invalidate];
    [self.refreshTimer invalidate];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                            (__bridge const void *)self);
}

#pragma mark - View construction

-(void)axs_buildRoot {
    self.musicView = [[UIView alloc] initWithFrame:self.bounds];
    self.musicView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.musicView.backgroundColor = [UIColor clearColor];
    [self addSubview:self.musicView];

    self.gradientLayer = [CAGradientLayer layer];
    self.gradientLayer.colors = @[(id)[UIColor clearColor].CGColor, (id)[UIColor clearColor].CGColor];

    // v6.0 bottom data strip — four cells: odometer / consumption / front tires / rear tires.
    // Tag-based subviews only (zero ivar). 800=strip, 801-804=keys, 805-808=values,
    // 809-812=SF Symbol icons, 813-815=vertical separators.
    UIView *strip = [[UIView alloc] initWithFrame:CGRectZero];
    strip.tag = 800;
    strip.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.24];
    strip.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.10].CGColor;
    strip.layer.borderWidth = 1.0;
    [self.musicView addSubview:strip];
    NSArray *keys = @[@"总里程", @"平均油耗", @"左前 / 右前", @"左后 / 右后"];
    // v6.5: native-drawn line icons matching the reference (green outline).
    // 0=gauge, 1=fuel pump, 2=car w/ front-wheel marker, 3=car w/ rear-wheel marker.
    NSArray *icons = @[axs_icon_gauge(64), axs_icon_fuel(64), axs_icon_car(64, YES), axs_icon_car(64, NO)];
    for (int i = 0; i < 4; i++) {
        UILabel *k = [self axs_label:10 weight:UIFontWeightRegular color:[UIColor colorWithWhite:1.0 alpha:0.52]];
        k.tag = 801 + i; k.text = keys[i]; k.textAlignment = NSTextAlignmentCenter;
        k.shadowColor = [UIColor clearColor];
        [strip addSubview:k];
        UILabel *v = [self axs_label:14 weight:UIFontWeightBold color:[UIColor whiteColor]];
        v.tag = 805 + i; v.text = @"--"; v.textAlignment = NSTextAlignmentCenter;
        [strip addSubview:v];
        UIImageView *ico = [[UIImageView alloc] initWithFrame:CGRectZero];
        ico.tag = 809 + i; ico.contentMode = UIViewContentModeScaleAspectFit;
        ico.image = icons[i];
        [strip addSubview:ico];
        if (i > 0) {
            UIView *sep = [[UIView alloc] initWithFrame:CGRectZero];
            sep.tag = 812 + i; sep.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
            [strip addSubview:sep];
        }
    }
    // v6.4: two vertical column dividers matching the reference (x=410, x=830 of 1080).
    for (int i = 0; i < 2; i++) {
        UIView *vsep = [[UIView alloc] initWithFrame:CGRectZero];
        vsep.tag = 850 + i;
        vsep.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.10];
        [self.musicView addSubview:vsep];
    }
}

-(void)axs_buildPhotoColumn {
    self.photoColumn = [[UIView alloc] initWithFrame:CGRectZero];
    self.photoColumn.backgroundColor = [UIColor clearColor];
    self.photoColumn.clipsToBounds = YES;
    [self.musicView addSubview:self.photoColumn];

    self.photoView = [[UIImageView alloc] initWithFrame:CGRectZero];
    self.photoView.contentMode = UIViewContentModeScaleAspectFit;
    self.photoView.clipsToBounds = YES;
    [self.photoColumn addSubview:self.photoView];

    self.photoPager = [[UIPageControl alloc] initWithFrame:CGRectZero];
    self.photoPager.numberOfPages = 1;
    self.photoPager.currentPage = 0;
    self.photoPager.hidesForSinglePage = YES;
    self.photoPager.pageIndicatorTintColor = [UIColor colorWithWhite:1.0 alpha:0.35];
    self.photoPager.currentPageIndicatorTintColor = [UIColor whiteColor];
    // v8.2: no page dots under the car image — keep the property (zero ivar)
    // but never show it. Tap-to-swap replaces the visual pager.
    self.photoPager.hidden = YES;
    [self.photoColumn addSubview:self.photoPager];

    // v8.1: invisible tap hit-area over the whole car image (tag 902). No visible
    // button — tapping the car image itself re-reads the directory and cycles.
    // Zero ivar — built with a plain tag, read back with viewWithTag.
    UIView *swapHit = [[UIView alloc] initWithFrame:CGRectZero];
    swapHit.tag = 902;
    swapHit.backgroundColor = [UIColor clearColor];
    swapHit.userInteractionEnabled = NO;
    [self.photoColumn addSubview:swapHit];

    // BMW vehicle-data overlay (populated from the Scriptable bridge).
    self.bmwOverlay = [[UIView alloc] initWithFrame:CGRectZero];
    self.bmwOverlay.backgroundColor = [UIColor clearColor];
    self.bmwOverlay.layer.cornerRadius = 8;
    self.bmwOverlay.hidden = YES;
    [self.photoColumn addSubview:self.bmwOverlay];

    // Row1 left: model name (bold, prominent)
    self.bmwLevelLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.bmwLevelLabel.text = @"";
    self.bmwLevelLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
    self.bmwLevelLabel.textColor = [UIColor whiteColor];
    self.bmwLevelLabel.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.6];
    self.bmwLevelLabel.shadowOffset = CGSizeMake(0, 1);
    self.bmwLevelLabel.adjustsFontSizeToFitWidth = YES;
    self.bmwLevelLabel.minimumScaleFactor = 0.6;
    [self.bmwOverlay addSubview:self.bmwLevelLabel];

    // Row1 right: license plate
    self.bmwRangeLabel = [self axs_label:11 weight:UIFontWeightSemibold color:[UIColor colorWithWhite:1.0 alpha:0.92]];
    self.bmwRangeLabel.textAlignment = NSTextAlignmentRight;
    [self.bmwOverlay addSubview:self.bmwRangeLabel];

    // Row2 left: fuel liters + percent
    self.bmwMileageLabel = [self axs_label:10 weight:UIFontWeightMedium color:[UIColor colorWithWhite:1.0 alpha:0.92]];
    [self.bmwOverlay addSubview:self.bmwMileageLabel];

    // Row2 right: range
    self.bmwAlertLabel = [self axs_label:10 weight:UIFontWeightMedium color:[UIColor colorWithWhite:1.0 alpha:0.82]];
    self.bmwAlertLabel.textAlignment = NSTextAlignmentRight;
    [self.bmwOverlay addSubview:self.bmwAlertLabel];

    // Row3 left: odometer + consumption
    self.bmwOilLabel = [self axs_label:10 weight:UIFontWeightRegular color:[UIColor colorWithWhite:1.0 alpha:0.78]];
    [self.bmwOverlay addSubview:self.bmwOilLabel];

    // BMW-style 2x2 tire-pressure matrix: FL / FR / RL / RR around a center car icon.
    UIColor *tireCol = [UIColor colorWithWhite:1.0 alpha:0.92];
    self.bmwTireFL = [self axs_label:12 weight:UIFontWeightBold color:tireCol];
    self.bmwTireFR = [self axs_label:12 weight:UIFontWeightBold color:tireCol];
    self.bmwTireRL = [self axs_label:12 weight:UIFontWeightBold color:tireCol];
    self.bmwTireRR = [self axs_label:12 weight:UIFontWeightBold color:tireCol];
    self.bmwTireFL.textAlignment = NSTextAlignmentCenter;
    self.bmwTireFR.textAlignment = NSTextAlignmentCenter;
    self.bmwTireRL.textAlignment = NSTextAlignmentCenter;
    self.bmwTireRR.textAlignment = NSTextAlignmentCenter;
    [self.bmwOverlay addSubview:self.bmwTireFL];
    [self.bmwOverlay addSubview:self.bmwTireFR];
    [self.bmwOverlay addSubview:self.bmwTireRL];
    [self.bmwOverlay addSubview:self.bmwTireRR];

    // Center car silhouette (top view): BMW-like long hood + sloped cabin + short trunk + 4 green wheels.
    self.bmwCarIcon = [[UIView alloc] initWithFrame:CGRectZero];
    self.bmwCarIcon.backgroundColor = [UIColor clearColor];
    UIView *body = [[UIView alloc] initWithFrame:CGRectZero];
    body.backgroundColor = [UIColor colorWithRed:0.72 green:0.75 blue:0.78 alpha:0.98];
    body.layer.cornerRadius = 3;
    body.tag = 100;
    [self.bmwCarIcon addSubview:body];
    UIView *hood = [[UIView alloc] initWithFrame:CGRectZero];
    hood.backgroundColor = [UIColor colorWithRed:0.82 green:0.84 blue:0.87 alpha:0.98];
    hood.layer.cornerRadius = 2;
    hood.tag = 400;
    [self.bmwCarIcon addSubview:hood];
    // BMW roundel on the hood: white circle + 2 blue quadrants + dark ring (tag 500-502).
    UIView *logo = [[UIView alloc] initWithFrame:CGRectZero];
    logo.backgroundColor = [UIColor whiteColor];
    logo.layer.masksToBounds = YES;
    logo.layer.borderColor = [UIColor colorWithWhite:0.10 alpha:1.0].CGColor;
    logo.layer.borderWidth = 1.0;
    logo.tag = 500;
    [self.bmwCarIcon addSubview:logo];
    for (int q = 0; q < 2; q++) {
        UIView *blue = [[UIView alloc] initWithFrame:CGRectZero];
        blue.backgroundColor = [UIColor colorWithRed:0.10 green:0.36 blue:0.72 alpha:1.0];
        blue.tag = 501 + q;
        [logo addSubview:blue];
    }
    UIView *cabin = [[UIView alloc] initWithFrame:CGRectZero];
    cabin.backgroundColor = [UIColor colorWithRed:0.18 green:0.22 blue:0.27 alpha:0.92];
    cabin.layer.cornerRadius = 2;
    cabin.tag = 300;
    [self.bmwCarIcon addSubview:cabin];
    UIView *trunk = [[UIView alloc] initWithFrame:CGRectZero];
    trunk.backgroundColor = [UIColor colorWithRed:0.60 green:0.64 blue:0.69 alpha:0.98];
    trunk.layer.cornerRadius = 2;
    trunk.tag = 401;
    [self.bmwCarIcon addSubview:trunk];
    for (int i = 0; i < 4; i++) {
        UIView *wheel = [[UIView alloc] initWithFrame:CGRectZero];
        wheel.backgroundColor = [UIColor colorWithRed:0.29 green:0.59 blue:0.38 alpha:0.98];
        wheel.layer.cornerRadius = 2;
        wheel.tag = 200 + i;
        [self.bmwCarIcon addSubview:wheel];
    }
    [self.bmwOverlay addSubview:self.bmwCarIcon];

    self.bmwTireUnit = [self axs_label:8 weight:UIFontWeightRegular color:[UIColor colorWithWhite:1.0 alpha:0.55]];
    self.bmwTireUnit.text = @"bar";
    [self.bmwOverlay addSubview:self.bmwTireUnit];

    // ALL GOOD big status — BEHIND the car image (reference look: car sits on top of the text).
    // Inserted below photoView so it never covers the car body.
    self.bmwStatusLabel = [self axs_label:20 weight:UIFontWeightBold color:[UIColor colorWithRed:0.62 green:0.97 blue:0.70 alpha:1.0]];
    self.bmwStatusLabel.numberOfLines = 2;
    self.bmwStatusLabel.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.7];
    self.bmwStatusLabel.shadowOffset = CGSizeMake(0, 1);
    self.bmwStatusLabel.adjustsFontSizeToFitWidth = YES;
    self.bmwStatusLabel.minimumScaleFactor = 0.6;
    self.bmwStatusLabel.textAlignment = NSTextAlignmentLeft;
    [self.photoColumn insertSubview:self.bmwStatusLabel belowSubview:self.photoView];

    // Row5: location (static single line, no marquee)
    self.bmwLocLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.bmwLocLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.62];
    self.bmwLocLabel.font = [UIFont systemFontOfSize:9];
    self.bmwLocLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.bmwOverlay addSubview:self.bmwLocLabel];

    // v6.0 reference-style labels (tag-based, zero ivar):
    // 820 = "剩余续航" caption, 821 = big range value, 822 = "km" unit,
    // 823 = "剩余油量" caption, 824 = big percent value, 825 = liters unit,
    // 826 = fuel bar background, 827 = fuel bar green fill,
    // 828 = "BMW roundel" container (top-left), 829 = update time.
    // v6.7 FIX: tag stride MUST be 3 per row (cap/big/unit). The old stride-1
    // formula (820+i, 821+i, 822+i) collided: tag 821 was both the 2nd caption
    // and the 1st big value, and tags 824/825 were never created at all — so
    // viewWithTag:824/825 returned nil and the fuel row never displayed.
    // Row 0 (range): cap 820 / big 821 / unit 822
    // Row 1 (fuel):  cap 823 / big 824 / unit 825
    NSArray *caps = @[@"剩余续航", @"剩余油量"];
    for (int i = 0; i < 2; i++) {
        UILabel *cap = [self axs_label:9 weight:UIFontWeightRegular color:[UIColor colorWithWhite:1.0 alpha:0.55]];
        cap.tag = 820 + i * 3; cap.text = caps[i]; cap.shadowColor = [UIColor clearColor];
        [self.bmwOverlay addSubview:cap];
    }
    for (int i = 0; i < 2; i++) {
        UILabel *big = [self axs_label:30 weight:UIFontWeightBold color:[UIColor whiteColor]];
        big.tag = 821 + i * 3; big.text = @"--"; big.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.55];
        big.shadowOffset = CGSizeMake(0, 1);
        [self.bmwOverlay addSubview:big];
    }
    for (int i = 0; i < 2; i++) {
        UILabel *unit = [self axs_label:11 weight:UIFontWeightMedium color:[UIColor colorWithWhite:1.0 alpha:0.62]];
        unit.tag = 822 + i * 3; unit.text = @""; unit.shadowColor = [UIColor clearColor];
        [self.bmwOverlay addSubview:unit];
    }
    UIView *fuelBg = [[UIView alloc] initWithFrame:CGRectZero];
    fuelBg.tag = 826; fuelBg.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.16];
    fuelBg.layer.cornerRadius = 2; fuelBg.clipsToBounds = YES;
    [self.bmwOverlay addSubview:fuelBg];
    // v6.5: green fuel-pump icon to the left of the fuel bar, and a location pin
    // before the address — both drawn natively, tag-based (zero ivar).
    UIImageView *fuelIco = [[UIImageView alloc] initWithFrame:CGRectZero];
    fuelIco.tag = 861; fuelIco.contentMode = UIViewContentModeScaleAspectFit;
    fuelIco.image = axs_icon_fuel(40);
    [self.bmwOverlay addSubview:fuelIco];
    UIImageView *locIco = [[UIImageView alloc] initWithFrame:CGRectZero];
    locIco.tag = 862; locIco.contentMode = UIViewContentModeScaleAspectFit;
    locIco.image = axs_icon_pin(32);
    [self.bmwOverlay addSubview:locIco];
    UIView *fuelFill = [[UIView alloc] initWithFrame:CGRectZero];
    fuelFill.tag = 827; fuelFill.backgroundColor = [UIColor colorWithRed:0.37 green:0.90 blue:0.64 alpha:1.0];
    fuelFill.layer.cornerRadius = 2;
    [fuelBg addSubview:fuelFill];
    // BMW roundel (top-left of card): white disc + dark ring + 2 blue quadrants.
    UIView *roundel = [[UIView alloc] initWithFrame:CGRectZero];
    roundel.tag = 828; roundel.backgroundColor = [UIColor whiteColor];
    roundel.layer.masksToBounds = YES;
    roundel.layer.borderColor = [UIColor colorWithWhite:0.10 alpha:1.0].CGColor;
    roundel.layer.borderWidth = 1.0;
    [self.bmwOverlay addSubview:roundel];
    for (int q = 0; q < 2; q++) {
        UIView *blue = [[UIView alloc] initWithFrame:CGRectZero];
        blue.tag = 830 + q; blue.backgroundColor = [UIColor colorWithRed:0.10 green:0.36 blue:0.72 alpha:1.0];
        [roundel addSubview:blue];
    }
    UILabel *upd = [self axs_label:9 weight:UIFontWeightRegular color:[UIColor colorWithWhite:1.0 alpha:0.42]];
    upd.tag = 829; upd.text = @""; upd.shadowColor = [UIColor clearColor];
    [self.bmwOverlay addSubview:upd];
}

-(void)axs_buildMusicColumn {
    self.musicColumn = [[UIView alloc] initWithFrame:CGRectZero];
    self.musicColumn.backgroundColor = [UIColor clearColor];
    [self.musicView addSubview:self.musicColumn];

    self.bigTitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.bigTitleLabel.text = @"轻点一下，音乐马上就来"; // v10.23: standby hint when no audio app is active
    self.bigTitleLabel.font = [UIFont systemFontOfSize:22 weight:UIFontWeightBold];
    self.bigTitleLabel.textColor = [UIColor whiteColor];
    self.bigTitleLabel.numberOfLines = 1;
    self.bigTitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    self.bigTitleLabel.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.5];
    self.bigTitleLabel.shadowOffset = CGSizeMake(0, 1);
    [self.musicColumn addSubview:self.bigTitleLabel];

    // v10.12: lines 2..5 of the lyric list — tag-based subviews, zero ivar.
    // titleLabel (ivar) = line 1 current lyric; tag 701..704 = lines 2..5.
    for (NSInteger li = 0; li < 4; li++) {
        UILabel *ly = [[UILabel alloc] initWithFrame:CGRectZero];
        ly.tag = axsLyricTags[li];
        ly.font = [UIFont systemFontOfSize:14 weight:UIFontWeightRegular];
        ly.textColor = [UIColor colorWithWhite:1.0 alpha:0.78];
        ly.numberOfLines = 1;
        ly.lineBreakMode = NSLineBreakByTruncatingTail;
        ly.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.5];
        ly.shadowOffset = CGSizeMake(0, 1);
        [self.musicColumn addSubview:ly];
    }

    self.titleLabel = [[CBAutoScrollLabel alloc] initWithFrame:CGRectZero];
    [self.titleLabel setText:@"尊贵的宝马车主"]; // v10.20: standby text when no audio app is active
    [self.titleLabel setFont:[UIFont systemFontOfSize:15 weight:UIFontWeightSemibold]];
    [self.titleLabel setTextColor:[UIColor colorWithWhite:1.0 alpha:0.85]];
    self.titleLabel.pauseInterval = 3.0;
    self.titleLabel.scrollSpeed = 30;
    self.titleLabel.fadeLength = 8.0;
    [self.musicColumn addSubview:self.titleLabel];

    self.artistLabel = [[CBAutoScrollLabel alloc] initWithFrame:CGRectZero];
    [self.artistLabel setText:@"SUMusicWidget"];
    [self.artistLabel setFont:[UIFont systemFontOfSize:13 weight:UIFontWeightRegular]];
    [self.artistLabel setTextColor:[UIColor colorWithWhite:1.0 alpha:0.65]];
    self.artistLabel.pauseInterval = 3.0;
    self.artistLabel.scrollSpeed = 30;
    self.artistLabel.fadeLength = 8.0;
    [self.musicColumn addSubview:self.artistLabel];

    self.circleView = [[CircleProgressView alloc] initWithFrame:CGRectZero];
    self.circleView.backgroundColor = [UIColor clearColor];
    self.circleView.progress = 0.0;
    self.circleView.clockwise = YES;
    self.circleView.trackWidth = 3.0;
    self.circleView.trackFillColor = [UIColor whiteColor];
    self.circleView.trackBackgroundColor = [UIColor colorWithWhite:1.0 alpha:0.18];
    [self.musicColumn addSubview:self.circleView];

    // Artwork is a standalone round thumbnail in the bottom row, not inside the progress ring.
    self.artworkView = [[UIImageView alloc] initWithFrame:CGRectZero];
    self.artworkView.contentMode = UIViewContentModeScaleAspectFill;
    self.artworkView.clipsToBounds = YES;
    self.artworkView.layer.cornerRadius = 999; // clipped to a perfect circle by bounds (half side)
    [self.musicColumn addSubview:self.artworkView];

    self.playPauseView = [[UIImageView alloc] initWithFrame:CGRectZero];
    self.playPauseView.contentMode = UIViewContentModeScaleAspectFit;
    self.playPauseView.tintColor = [UIColor whiteColor];
    [self axs_updatePlayPauseIcon];
    [self.musicColumn addSubview:self.playPauseView];

    // Time label "mm:ss / mm:ss" — tag-based, zero ivar.
    UILabel *timeLb = [[UILabel alloc] initWithFrame:CGRectZero];
    timeLb.tag = 703;
    timeLb.text = @"00:00 / 00:00";
    timeLb.font = [UIFont systemFontOfSize:11 weight:UIFontWeightRegular];
    timeLb.textColor = [UIColor colorWithWhite:1.0 alpha:0.62];
    timeLb.textAlignment = NSTextAlignmentCenter;
    timeLb.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.5];
    timeLb.shadowOffset = CGSizeMake(0, 1);
    [self.musicColumn addSubview:timeLb];
}

-(void)axs_buildWeatherColumn {
    self.weatherColumn = [[UIView alloc] initWithFrame:CGRectZero];
    self.weatherColumn.backgroundColor = [UIColor clearColor];
    self.weatherColumn.userInteractionEnabled = NO;
    [self.musicView addSubview:self.weatherColumn];

    self.weatherIcon = [[UIImageView alloc] initWithFrame:CGRectZero];
    self.weatherIcon.contentMode = UIViewContentModeScaleAspectFit;
    self.weatherIcon.tintColor = [UIColor whiteColor];
    [self.weatherColumn addSubview:self.weatherIcon];

    self.conditionLabel = [self axs_label:14 weight:UIFontWeightSemibold color:[UIColor whiteColor]];
    self.cityLabel = [self axs_label:12 weight:UIFontWeightRegular color:[UIColor colorWithWhite:1.0 alpha:0.7]];
    self.tempLabel = [self axs_label:34 weight:UIFontWeightBold color:[UIColor whiteColor]];
    self.rangeLabel = [self axs_label:12 weight:UIFontWeightMedium color:[UIColor colorWithWhite:1.0 alpha:0.7]];
    self.windLabel = [self axs_label:12 weight:UIFontWeightMedium color:[UIColor colorWithWhite:1.0 alpha:0.7]];
    // Weather column info is center-aligned.
    self.conditionLabel.textAlignment = NSTextAlignmentCenter;
    self.cityLabel.textAlignment = NSTextAlignmentCenter;
    self.tempLabel.textAlignment = NSTextAlignmentCenter;
    self.rangeLabel.textAlignment = NSTextAlignmentCenter;
    self.windLabel.textAlignment = NSTextAlignmentCenter;
    [self.weatherColumn addSubview:self.conditionLabel];
    [self.weatherColumn addSubview:self.cityLabel];
    [self.weatherColumn addSubview:self.tempLabel];
    [self.weatherColumn addSubview:self.rangeLabel];
    [self.weatherColumn addSubview:self.windLabel];

    self.timeLabel = [self axs_label:11 weight:UIFontWeightRegular color:[UIColor colorWithWhite:1.0 alpha:0.5]];
    self.timeLabel.textAlignment = NSTextAlignmentCenter;
    [self.weatherColumn addSubview:self.timeLabel];

    // Date block — 4 tag-based labels, zero ivar. Weekday red / month white,
    // huge day number, vertical lunar text on the right (per reference image).
    UILabel *weekLb = [self axs_label:13 weight:UIFontWeightBold color:[UIColor colorWithRed:1.0 green:0.28 blue:0.42 alpha:1.0]];
    weekLb.tag = 710; weekLb.textAlignment = NSTextAlignmentCenter;
    [self.weatherColumn addSubview:weekLb];
    UILabel *monthLb = [self axs_label:13 weight:UIFontWeightSemibold color:[UIColor colorWithWhite:1.0 alpha:0.92]];
    monthLb.tag = 711; monthLb.textAlignment = NSTextAlignmentCenter;
    [self.weatherColumn addSubview:monthLb];
    UILabel *dayLb = [self axs_label:60 weight:UIFontWeightBold color:[UIColor whiteColor]];
    dayLb.tag = 712; dayLb.textAlignment = NSTextAlignmentCenter;
    dayLb.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.5];
    dayLb.shadowOffset = CGSizeMake(0, 2);
    [self.weatherColumn addSubview:dayLb];
    UILabel *lunarLb = [self axs_label:12 weight:UIFontWeightSemibold color:[UIColor colorWithWhite:1.0 alpha:0.92]];
    lunarLb.tag = 713; lunarLb.textAlignment = NSTextAlignmentCenter;
    lunarLb.numberOfLines = 0;
    [self.weatherColumn addSubview:lunarLb];
}

-(UILabel *)axs_label:(CGFloat)size weight:(UIFontWeight)weight color:(UIColor *)color {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectZero];
    l.font = [UIFont systemFontOfSize:size weight:weight];
    l.textColor = color;
    l.adjustsFontSizeToFitWidth = YES;
    l.minimumScaleFactor = 0.7;
    l.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.55];
    l.shadowOffset = CGSizeMake(0, 1);
    return l;
}

-(void)axs_buildGestures {
    self.gestureView = [[UIView alloc] initWithFrame:self.bounds];
    self.gestureView.backgroundColor = [UIColor clearColor];
    [self.musicView addSubview:self.gestureView];

    self.tapGesture = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(playOrPauseGesture:)];
    [self.gestureView addGestureRecognizer:self.tapGesture];

    self.swipeUp = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(photoSwipe:)];
    self.swipeUp.direction = UISwipeGestureRecognizerDirectionUp;
    [self.gestureView addGestureRecognizer:self.swipeUp];

    self.swipeDown = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(photoSwipe:)];
    self.swipeDown.direction = UISwipeGestureRecognizerDirectionDown;
    [self.gestureView addGestureRecognizer:self.swipeDown];

    self.swipeLeft = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(skipOrRewindGesture:)];
    self.swipeLeft.direction = UISwipeGestureRecognizerDirectionLeft;
    [self.gestureView addGestureRecognizer:self.swipeLeft];

    self.swipeRight = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(skipOrRewindGesture:)];
    self.swipeRight.direction = UISwipeGestureRecognizerDirectionRight;
    [self.gestureView addGestureRecognizer:self.swipeRight];
}

#pragma mark - Photos

// v10.19: remember the user's chosen car image across widget restarts / re-boarding.
// Zero ivar: file-level static key array + a plain text file beside the BMW bridge.
// Stores the image FILE NAME (or "__default__" for bundled bmw.png), so reordering
// or adding files in Images/ never shifts the selection.
static NSArray<NSString *> *axsCarKeys;
static NSString *axsCarSelectionPath(void) {
    return ROOT_PATH_NS_VAR(@"/var/mobile/Library/SUMusicWidget/selected_car.txt");
}
static NSString *axs_readCarSelection(void) {
    NSString *s = [NSString stringWithContentsOfFile:axsCarSelectionPath()
                                            encoding:NSUTF8StringEncoding error:nil];
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}
static void axs_saveCarSelection(NSInteger index) {
    if (!axsCarKeys || index < 0 || index >= (NSInteger)axsCarKeys.count) return;
    NSString *key = axsCarKeys[(NSUInteger)index];
    [key writeToFile:axsCarSelectionPath() atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

// v10.8: split directory reload from display so the tap-driven drive animation
// can rebuild the image list without triggering the old crossfade first.
-(void)axs_reloadPhotosArray {
    // v8.3: the green BMW (bmw.png bundled in the widget) is ALWAYS the default
    // first image. Directory images are appended after it, so the widget always
    // opens on the green BMW and tapping the car cycles to the user's images.
    // Zero ivar — only rebuilds the existing photos array.
    UIImage *hero = [UIImage imageWithContentsOfFile:
        ROOT_PATH_NS_VAR(@"/Library/Airaw/Widgets/Controls/SUMusicWidget.bundle/bmw.png")];
    if (!hero) hero = [UIImage imageWithContentsOfFile:
        @"/Library/Airaw/Widgets/Controls/SUMusicWidget.bundle/bmw.png"];
    NSMutableArray<UIImage *> *imgs = [NSMutableArray array];
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    if (hero) { [imgs addObject:hero]; [keys addObject:@"__default__"]; }  // index 0 = green BMW
    for (NSString *name in [SUImageStore orderedImageNames]) {
        UIImage *img = [SUImageStore imageNamed:name];
        if (img) { [imgs addObject:img]; [keys addObject:name]; }          // then user images
    }
    axsCarKeys = [keys copy];
    self.photos = imgs;
    // v10.19: restore the last car image the user selected before re-boarding.
    self.photoIndex = 0;
    NSString *savedCar = axs_readCarSelection();
    if (savedCar.length) {
        NSUInteger found = [axsCarKeys indexOfObject:savedCar];
        if (found != NSNotFound) self.photoIndex = (NSInteger)found;
    }
    if (self.photoIndex >= (NSInteger)imgs.count) self.photoIndex = 0;
    self.photoPager.numberOfPages = imgs.count;
}

-(void)axs_reloadPhotos {
    [self axs_reloadPhotosArray];
    [self axs_showPhoto];
}

-(void)axs_showPhoto {
    if (self.photos.count == 0) { self.photoView.image = nil; return; }
    UIImage *next = self.photos[(NSUInteger)self.photoIndex];
    self.photoPager.currentPage = self.photoIndex;
    axs_saveCarSelection(self.photoIndex);  // v10.19: persist current car image
    self.photoPager.hidden = YES;   // v8.2: page dots permanently hidden
    // Crossfade only when the image really changes. Re-setting the same image
    // (e.g. swipe with a single photo) must not flash.
    if (self.photoView.image == next && self.photoView.alpha > 0.99) return;
    self.photoView.image = next;
    self.photoView.alpha = 0.0;
    [UIView animateWithDuration:0.2 animations:^{ self.photoView.alpha = 1.0; }];
}

// v10.8: tap the car image -> re-read the image directory (so freshly dropped-in
// files appear without reinstall), then drive the current car OFF to the left
// and drive the next car IN from the right.
// Zero ivar: the outgoing car is a transient UIImageView (tag 903) inserted
// below photoView and removed on completion. photoColumn already has
// clipsToBounds = YES, so the car never crosses into column 2/3.
-(void)axs_cycleCarImage {
    [self axs_reloadPhotosArray];
    if (self.photos.count == 0) return;

    UIView *sup = self.photoColumn;
    if (!sup) return;
    UIView *prevOut = [sup viewWithTag:903];
    if (prevOut) [prevOut removeFromSuperview];
    [self.photoView.layer removeAllAnimations];

    CGRect base = self.photoView.frame;
    if (CGRectIsEmpty(base)) {
        self.photoIndex = (self.photoIndex + 1) % (NSInteger)self.photos.count;
        [self axs_showPhoto];
        return;
    }

    self.photoIndex = (self.photoIndex + 1) % (NSInteger)self.photos.count;
    UIImage *next = self.photos[(NSUInteger)self.photoIndex];
    self.photoPager.currentPage = self.photoIndex;
    axs_saveCarSelection(self.photoIndex);  // v10.19: persist after tap-to-swap
    self.photoPager.hidden = YES;

    // Outgoing car: snapshot of the current image, accelerates off to the left.
    UIImageView *outgoing = [[UIImageView alloc] initWithFrame:base];
    outgoing.image = self.photoView.image;
    outgoing.contentMode = UIViewContentModeScaleAspectFit;
    outgoing.clipsToBounds = YES;
    outgoing.userInteractionEnabled = NO;
    outgoing.tag = 903;
    [sup insertSubview:outgoing belowSubview:self.photoView];

    // Incoming car: existing photoView enters from the right and decelerates in.
    self.photoView.image = next;
    self.photoView.alpha = 1.0;
    CGFloat dist = base.size.width * 1.1;
    self.photoView.frame = CGRectOffset(base, dist, 0);

    [UIView animateWithDuration:0.42 delay:0
                        options:UIViewAnimationOptionCurveEaseIn
                     animations:^{
        outgoing.frame = CGRectOffset(base, -dist, 0);
        outgoing.alpha = 0.0;
    } completion:^(BOOL finished) {
        [outgoing removeFromSuperview];
    }];
    [UIView animateWithDuration:0.46 delay:0.04
                        options:UIViewAnimationOptionCurveEaseOut
                     animations:^{
        self.photoView.frame = base;
    } completion:^(BOOL finished) {
        self.photoView.frame = base;
        self.photoView.alpha = 1.0;
    }];
}

#pragma mark - Weather

-(void)axs_applyWeather {
    NSDictionary *p = SUReadPrefs();
    id temp = p[SUWeatherKeyTemp];
    if (![temp isKindOfClass:[NSNumber class]]) {
        self.tempLabel.text = @"--°";
        self.conditionLabel.text = @"天气加载中";
        self.cityLabel.attributedText = [[NSAttributedString alloc] initWithString:@""];
        self.rangeLabel.text = @"";
        self.windLabel.attributedText = [[NSAttributedString alloc] initWithString:@""];
        self.weatherIcon.image = nil;
        return;
    }
    NSString *unit = [p[SUWeatherKeyUnit] isEqualToString:@"F"] ? @"°F" : @"°C";
    self.tempLabel.text = [NSString stringWithFormat:@"%ld%@", (long)[temp integerValue], unit];
    int code = [p[SUWeatherKeyCode] intValue];
    self.conditionLabel.text = SUConditionText(code);
    NSString *cityName = p[SUWeatherKeyCity] ?: @"";
    // v6.9: pin icon size follows the AF-scaled label font so it matches city text height.
    CGFloat cfs = self.cityLabel.font.pointSize;
    self.cityLabel.attributedText = axs_iconPrefix(cityName, axs_icon_pin(cfs*3), cfs,
                                                   self.cityLabel.font, self.cityLabel.textColor);
    id hi = p[SUWeatherKeyHigh], lo = p[SUWeatherKeyLow];
    if ([hi isKindOfClass:[NSNumber class]] && [lo isKindOfClass:[NSNumber class]]) {
        self.rangeLabel.text = [NSString stringWithFormat:@"%ld° / %ld°", [lo integerValue], [hi integerValue]];
    } else {
        self.rangeLabel.text = @"";
    }
    id wind = p[SUWeatherKeyWind];
    NSString *windTxt = [wind isKindOfClass:[NSNumber class]]
        ? [NSString stringWithFormat:@"%ld km/h", [wind integerValue]] : @"";
    // v6.9: wind icon size follows the AF-scaled label font so it aligns with the speed text.
    CGFloat wfs = self.windLabel.font.pointSize;
    self.windLabel.attributedText = axs_iconPrefix(windTxt, axs_icon_wind(wfs*3), wfs,
                                                   self.windLabel.font, self.windLabel.textColor);
    // v6.5: native-drawn moon+cloud icon (matches reference night weather).
    self.weatherIcon.image = axs_icon_mooncloud(96);
}

#pragma mark - BMW vehicle data (from Scriptable bridge)

-(void)axs_refreshBMWBridge {
    [[SUBMWBridge shared] refresh];
    [self axs_applyBMWData];
}

-(void)axs_applyBMWData {
    SUBMWBridge *bridge = [SUBMWBridge shared];
    self.bmwHasData = [bridge hasData];
    if (!self.bmwHasData) {
        self.bmwOverlay.hidden = YES;
        [self layoutMusicWidget];   // give the image back its full height
        return;
    }
    self.bmwOverlay.hidden = NO;

    // Row1 left: model, right: plate
    NSString *name = [bridge vehicleName];
    if (name.length == 0) name = @"BMW";
    self.bmwLevelLabel.text = name;
    NSString *plate = [bridge plate];
    self.bmwRangeLabel.text = plate;

    // Row2 left: fuel liters + percent, right: range
    NSString *pct = [bridge levelPercent];
    NSString *liters = [bridge fuelLiters];
    NSString *fuelTxt = @"";
    if (liters.length && pct.length) fuelTxt = [NSString stringWithFormat:@"油 %@L / %@%%", liters, pct];
    else if (pct.length) fuelTxt = [NSString stringWithFormat:@"油 %@%%", pct];
    else if (liters.length) fuelTxt = [NSString stringWithFormat:@"油 %@L", liters];
    self.bmwMileageLabel.text = fuelTxt;
    NSString *range = [bridge range];
    self.bmwAlertLabel.text = range.length ? [NSString stringWithFormat:@"续航 %@km", range] : @"";

    // Row3 left: odometer + consumption, right: tire pressures
    NSString *mileage = [bridge mileage];
    NSString *oil = [bridge oil];
    NSString *odoTxt = @"";
    if (mileage.length && oil.length) odoTxt = [NSString stringWithFormat:@"%@km · 油耗 %@", mileage, oil];
    else if (mileage.length) odoTxt = [NSString stringWithFormat:@"%@km", mileage];
    else if (oil.length) odoTxt = [NSString stringWithFormat:@"油耗 %@", oil];
    self.bmwOilLabel.text = odoTxt;

    // 2x2 tire matrix: strip the trailing arrow from each value for a clean "2.5" look;
    // low-pressure arrows are reflected by tinting the corresponding wheel red.
    NSString *fl = [bridge tireFL], *fr = [bridge tireFR], *rl = [bridge tireRL], *rr = [bridge tireRR];
    NSCharacterSet *arrows = [NSCharacterSet characterSetWithCharactersInString:@"↑↓↔ "];
    NSString * (^plain)(NSString *) = ^NSString *(NSString *s) {
        return [[s componentsSeparatedByCharactersInSet:arrows] componentsJoinedByString:@""];
    };
    self.bmwTireFL.text = fl.length ? [NSString stringWithFormat:@"%@ bar", plain(fl)] : @"--";
    self.bmwTireFR.text = fr.length ? [NSString stringWithFormat:@"%@ bar", plain(fr)] : @"--";
    self.bmwTireRL.text = rl.length ? [NSString stringWithFormat:@"%@ bar", plain(rl)] : @"--";
    self.bmwTireRR.text = rr.length ? [NSString stringWithFormat:@"%@ bar", plain(rr)] : @"--";
    // Red wheel if value carries a down-arrow (below target).
    UIColor *normal = [UIColor colorWithWhite:1.0 alpha:0.92];
    UIColor *low = [UIColor colorWithRed:1.0 green:0.72 blue:0.30 alpha:1.0];
    self.bmwTireFL.textColor = [fl rangeOfString:@"↓"].location != NSNotFound ? low : normal;
    self.bmwTireFR.textColor = [fr rangeOfString:@"↓"].location != NSNotFound ? low : normal;
    self.bmwTireRL.textColor = [rl rangeOfString:@"↓"].location != NSNotFound ? low : normal;
    self.bmwTireRR.textColor = [rr rangeOfString:@"↓"].location != NSNotFound ? low : normal;

    // ALL GOOD big status overlay on image — never a data-strip row. Time moves to location.
    NSString *lock = [bridge lock];
    NSString *doors = [bridge doors];
    NSString *upd = [bridge updateTime];
    NSArray *alerts = [bridge alerts];
    if ([bridge allGood] && alerts.count == 0) {
        self.bmwStatusLabel.text = @"ALL\nGOOD";
        self.bmwStatusLabel.textColor = [UIColor colorWithRed:0.62 green:0.97 blue:0.70 alpha:1.0];
    } else {
        NSMutableArray *parts = [NSMutableArray array];
        if (lock.length) [parts addObject:lock];
        if (doors.length) [parts addObject:doors];
        if (alerts.count) [parts addObjectsFromArray:alerts];
        self.bmwStatusLabel.text = [parts componentsJoinedByString:@"\n"];
        self.bmwStatusLabel.textColor = [UIColor colorWithRed:1.0 green:0.78 blue:0.35 alpha:1.0];
    }

    // Location row — strip province/city to keep it short; static label, no marquee.
    NSString *loc = axs_stripProvinceCity([bridge location]);
    // v6.5: location pin is a separate drawn icon (tag 862); text has no emoji.
    self.bmwLocLabel.text = loc ?: @"";

    // v6.0 reference-style left block (tag-based), reusing range/pct/liters above.
    UILabel *rangeV = [self.bmwOverlay viewWithTag:821];
    UILabel *rangeU = [self.bmwOverlay viewWithTag:822];
    UILabel *fuelV  = [self.bmwOverlay viewWithTag:824];
    UILabel *fuelU  = [self.bmwOverlay viewWithTag:825];
    UILabel *updLb  = [self.bmwOverlay viewWithTag:829];
    rangeV.text = range.length ? range : @"--";
    // v8.4: remaining range < 100 km -> red number; otherwise white.
    rangeV.textColor = (range.length && [range floatValue] < 100.0)
        ? [UIColor colorWithRed:1.0 green:0.32 blue:0.32 alpha:1.0]
        : [UIColor whiteColor];
    rangeU.text = range.length ? @"km" : @"";
    fuelV.text = pct.length ? [NSString stringWithFormat:@"%@%%", pct] : @"--";
    fuelU.text = (liters.length && pct.length) ? [NSString stringWithFormat:@"%@ L", liters] : @"";
    updLb.text = upd.length ? [NSString stringWithFormat:@"%@ 更新", upd] : @"";

    // Fuel bar fill is applied in layoutMusicWidget (reads bridge percent directly, zero ivar).

    // Bottom strip values: odometer / consumption / front (FL,FR) / rear (RL,RR),
    // reusing mileage/oil/fl/fr/rl/rr above.
    NSString * (^plainNum)(NSString *) = ^NSString *(NSString *s) {
        NSCharacterSet *arrows = [NSCharacterSet characterSetWithCharactersInString:@"↑↓↔ "];
        return [[s componentsSeparatedByCharactersInSet:arrows] componentsJoinedByString:@""];
    };
    NSString *front = [NSString stringWithFormat:@"%@ / %@", plainNum(fl), plainNum(fr)];
    NSString *rear  = [NSString stringWithFormat:@"%@ / %@", plainNum(rl), plainNum(rr)];
    NSArray *vals = @[
        mileage.length ? [NSString stringWithFormat:@"%@ km", mileage] : @"--",
        oil.length ? oil : @"--",
        front, rear
    ];
    UIView *strip = [self.musicView viewWithTag:800];
    for (int i = 0; i < 4; i++) {
        UILabel *v = [strip viewWithTag:805 + i];
        v.text = vals[i];
    }
    // v8.6: average fuel consumption > 10 L/100km -> red (tag806).
    // oil from bridge is like "11.1↑"; plainNum strips arrows before parsing.
    UIColor *oilRed = [UIColor colorWithRed:1.0 green:0.32 blue:0.32 alpha:1.0];
    UILabel *oilV = [strip viewWithTag:806];
    if (oil.length && [plainNum(oil) floatValue] > 10.0) {
        NSMutableAttributedString *oilAttr = [[NSMutableAttributedString alloc] initWithString:(oil.length ? oil : @"--")];
        [oilAttr addAttribute:NSForegroundColorAttributeName value:oilRed range:NSMakeRange(0, oilAttr.length)];
        oilV.attributedText = oilAttr;
    } else {
        oilV.text = oil.length ? oil : @"--";
        oilV.textColor = [UIColor whiteColor];
    }
    // v8.5: any tire < 2.2 bar -> that number red + its wheel pill red (left/right independent).
    BOOL flLow = fl.length && [plainNum(fl) floatValue] < 2.2;
    BOOL frLow = fr.length && [plainNum(fr) floatValue] < 2.2;
    BOOL rlLow = rl.length && [plainNum(rl) floatValue] < 2.2;
    BOOL rrLow = rr.length && [plainNum(rr) floatValue] < 2.2;
    UILabel *frontV = [strip viewWithTag:807];
    UILabel *rearV  = [strip viewWithTag:808];
    frontV.attributedText = axs_tireAttr(fl, fr);
    rearV.attributedText  = axs_tireAttr(rl, rr);
    UIImageView *frontIco = [strip viewWithTag:811];
    UIImageView *rearIco  = [strip viewWithTag:812];
    frontIco.image = axs_icon_car_tinted(64, YES, flLow, frLow);
    rearIco.image  = axs_icon_car_tinted(64, NO,  rlLow, rrLow);
    [self layoutMusicWidget];
}

#pragma mark - Layout (frame based, adapts to any Airaw size)

-(void)layoutSubviews { [super layoutSubviews]; [self layoutMusicWidget]; }
-(void)setFrame:(CGRect)frame { [super setFrame:frame]; [self layoutMusicWidget]; }

-(void)layoutMusicWidget {
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w <= 1.0 || h <= 1.0) return;

    // Effect-image coordinate system: 1080 x 512 (display space).
    // Map every element by normalized position; font size scales by height.
    #define AX(px) ((px) / 1080.0 * w)
    #define AY(py) ((py) / 512.0 * h)
    #define AF(pt) ((pt) / 512.0 * h)

    self.musicView.frame = self.bounds;
    self.gestureView.frame = self.musicView.bounds;
    self.gradientLayer.frame = self.musicView.bounds;
    self.musicView.layer.cornerRadius = 0;
    self.layer.cornerRadius = 0;

    BOOL hasBMW = self.bmwHasData && !self.bmwOverlay.hidden;
    CGFloat stripTop = AY(434);           // bottom data strip top edge
    CGFloat contentH = stripTop;          // three-column area height
    CGFloat col1W = AX(410);              // divider 1
    CGFloat col2W = AX(830) - AX(410);    // divider 2

    // ===== Column dividers (tag 850/851) =====
    for (int i = 0; i < 2; i++) {
        UIView *vsep = [self.musicView viewWithTag:850 + i];
        CGFloat vx = (i == 0) ? AX(410) : AX(830);
        vsep.frame = CGRectMake(vx, AY(8), 1.0 / [UIScreen mainScreen].scale, contentH - AY(16));
        vsep.hidden = NO;
    }

    // ===== Column 1: vehicle (0 ~ 410) =====
    self.photoColumn.frame = CGRectMake(0, 0, col1W, contentH);
    self.bmwOverlay.frame = self.photoColumn.bounds;
    self.bmwOverlay.hidden = !hasBMW;

    // Hide every legacy overlay row — reference layout uses dedicated tag labels only.
    self.bmwLevelLabel.hidden = YES; self.bmwLevelLabel.frame = CGRectZero;
    self.bmwRangeLabel.hidden = YES; self.bmwRangeLabel.frame = CGRectZero;
    self.bmwMileageLabel.hidden = YES; self.bmwMileageLabel.frame = CGRectZero;
    self.bmwAlertLabel.hidden = YES; self.bmwAlertLabel.frame = CGRectZero;
    self.bmwOilLabel.hidden = YES; self.bmwOilLabel.frame = CGRectZero;
    self.bmwTireFL.hidden = YES; self.bmwTireFL.frame = CGRectZero;
    self.bmwTireFR.hidden = YES; self.bmwTireFR.frame = CGRectZero;
    self.bmwTireRL.hidden = YES; self.bmwTireRL.frame = CGRectZero;
    self.bmwTireRR.hidden = YES; self.bmwTireRR.frame = CGRectZero;
    self.bmwCarIcon.hidden = YES; self.bmwCarIcon.frame = CGRectZero;
    self.bmwTireUnit.hidden = YES; self.bmwTireUnit.frame = CGRectZero;
    self.bmwStatusLabel.hidden = YES; self.bmwStatusLabel.frame = CGRectZero;

    // Car image: reference x≈55~385, y≈100~260.
    self.photoView.frame = CGRectMake(AX(50), AY(100), AX(340), AY(165));
    self.photoView.contentMode = UIViewContentModeScaleAspectFit;
    self.photoPager.frame = CGRectMake(0, AY(255), col1W, AY(14));

    // v8.1: invisible hit-area covers the whole car image — tap anywhere on the
    // car to cycle. No visible button is drawn.
    UIView *swapHit = [self.photoColumn viewWithTag:902];
    swapHit.frame = self.photoView.frame;

    if (hasBMW) {
        // BMW roundel: center (76,68), diameter 42.
        UIView *roundel = [self.bmwOverlay viewWithTag:828];
        CGFloat rD = AX(42);
        roundel.hidden = YES;   // v8.4: no BMW roundel before the model name.
        roundel.frame = CGRectMake(AX(55), AY(47), rD, rD);
        roundel.layer.cornerRadius = rD * 0.5;
        roundel.layer.borderWidth = MAX(0.5, AF(0.8));
        UIView *b1 = [roundel viewWithTag:830], *b2 = [roundel viewWithTag:831];
        b1.frame = CGRectMake(0, 0, rD * 0.5, rD * 0.5);
        b2.frame = CGRectMake(rD * 0.5, rD * 0.5, rD * 0.5, rD * 0.5);

        // Model "BMW 325Li": left 112, top 52.
        self.bmwLevelLabel.hidden = NO;
        self.bmwLevelLabel.frame = CGRectMake(AX(112), AY(50), AX(165), AY(30));
        [self.bmwLevelLabel setFont:[UIFont systemFontOfSize:AF(21) weight:UIFontWeightBold]];
        self.bmwLevelLabel.textColor = [UIColor whiteColor];
        self.bmwLevelLabel.textAlignment = NSTextAlignmentLeft;
        self.bmwLevelLabel.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.55];
        self.bmwLevelLabel.shadowOffset = CGSizeMake(0, 1);

        // License plate: left 283, top 50, w≈100,h≈26, rounded border.
        self.bmwRangeLabel.hidden = NO;
        self.bmwRangeLabel.frame = CGRectMake(AX(283), AY(50), AX(99), AY(26));
        [self.bmwRangeLabel setFont:[UIFont systemFontOfSize:AF(12) weight:UIFontWeightSemibold]];
        self.bmwRangeLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.88];
        self.bmwRangeLabel.textAlignment = NSTextAlignmentCenter;
        self.bmwRangeLabel.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.30].CGColor;
        self.bmwRangeLabel.layer.borderWidth = MAX(0.5, AF(0.8));
        self.bmwRangeLabel.layer.cornerRadius = AF(5);
        self.bmwRangeLabel.shadowColor = [UIColor clearColor];

        // Captions: 剩余续航 / 剩余油量 at y≈270.
        UILabel *cap0 = [self.bmwOverlay viewWithTag:820];
        UILabel *cap1 = [self.bmwOverlay viewWithTag:823];
        cap0.hidden = NO; cap1.hidden = NO;
        cap0.frame = CGRectMake(AX(73), AY(268), AX(160), AY(20));
        cap1.frame = CGRectMake(AX(255), AY(268), AX(150), AY(20));
        [cap0 setFont:[UIFont systemFontOfSize:AF(12) weight:UIFontWeightRegular]];
        [cap1 setFont:[UIFont systemFontOfSize:AF(12) weight:UIFontWeightRegular]];
        cap0.textColor = [UIColor colorWithWhite:1.0 alpha:0.62];
        cap1.textColor = [UIColor colorWithWhite:1.0 alpha:0.62];
        cap0.textAlignment = cap1.textAlignment = NSTextAlignmentLeft;

        // Big values: "313" / "52%" at y≈288.
        UILabel *v0 = [self.bmwOverlay viewWithTag:821];
        UILabel *v1 = [self.bmwOverlay viewWithTag:824];
        v0.hidden = NO; v1.hidden = NO;
        v0.frame = CGRectMake(AX(73), AY(286), AX(90), AY(46));
        v1.frame = CGRectMake(AX(255), AY(286), AX(95), AY(46));
        [v0 setFont:[UIFont systemFontOfSize:AF(33) weight:UIFontWeightBold]];
        [v1 setFont:[UIFont systemFontOfSize:AF(33) weight:UIFontWeightBold]];
        v0.textAlignment = v1.textAlignment = NSTextAlignmentLeft;
        v0.minimumScaleFactor = v1.minimumScaleFactor = 0.55;
        v0.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.5];
        v1.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.5];
        v0.shadowOffset = v1.shadowOffset = CGSizeMake(0, 1);

        // Units: "km" / "27 L" at y≈304.
        UILabel *u0 = [self.bmwOverlay viewWithTag:822];
        UILabel *u1 = [self.bmwOverlay viewWithTag:825];
        u0.hidden = NO; u1.hidden = NO;
        u0.frame = CGRectMake(AX(163), AY(303), AX(60), AY(24));
        u1.frame = CGRectMake(AX(350), AY(303), AX(58), AY(24));
        [u0 setFont:[UIFont systemFontOfSize:AF(15) weight:UIFontWeightMedium]];
        [u1 setFont:[UIFont systemFontOfSize:AF(13) weight:UIFontWeightMedium]];
        u0.textColor = [UIColor colorWithWhite:1.0 alpha:0.62];
        u1.textColor = [UIColor colorWithWhite:1.0 alpha:0.60];
        u0.textAlignment = u1.textAlignment = NSTextAlignmentLeft;

        // Fuel bar: bar starts at x≈88 to leave room for the pump icon at x≈62.
        UIView *fuelBg = [self.bmwOverlay viewWithTag:826];
        UIView *fuelFill = [fuelBg viewWithTag:827];
        fuelBg.hidden = NO;
        fuelBg.frame = CGRectMake(AX(88), AY(340), AX(287), AY(11));
        fuelBg.layer.cornerRadius = AF(5.5);
        NSString *pct = [[SUBMWBridge shared] levelPercent];
        CGFloat ratio = pct.length ? ([pct floatValue] / 100.0) : 0.0;
        if (ratio < 0) ratio = 0; if (ratio > 1) ratio = 1;
        CGRect fb = fuelBg.bounds;
        fuelFill.frame = CGRectMake(0, 0, fb.size.width * ratio, fb.size.height);
        fuelFill.layer.cornerRadius = AF(5.5);
        // v8.4: fuel level < 30% -> red bar; otherwise green.
        fuelFill.backgroundColor = (pct.length && [pct floatValue] < 30.0)
            ? [UIColor colorWithRed:1.0 green:0.32 blue:0.32 alpha:1.0]
            : [UIColor colorWithRed:0.37 green:0.90 blue:0.64 alpha:1.0];
        // v6.7 FIX: the no-data branch hides tag 827 recursively (fuelFill is a
        // subview of fuelBg), but this branch only restored frame — not hidden.
        // Without this the green fill stays invisible forever after any layout
        // pass that ran before the bridge data arrived.
        fuelFill.hidden = NO;
        // v6.5: green fuel-pump icon left of the bar.
        UIImageView *fuelIco = [self.bmwOverlay viewWithTag:861];
        fuelIco.hidden = NO;
        fuelIco.frame = CGRectMake(AX(62), AY(336), AX(24), AY(20));

        // Location: drawn pin icon at x≈62, text starts at x≈80.
        UIImageView *locIco = [self.bmwOverlay viewWithTag:862];
        locIco.hidden = NO;
        locIco.frame = CGRectMake(AX(62), AY(370), AX(15), AY(18));
        self.bmwLocLabel.hidden = NO;
        self.bmwLocLabel.frame = CGRectMake(AX(80), AY(370), AX(325), AY(18));
        [self.bmwLocLabel setFont:[UIFont systemFontOfSize:AF(11) weight:UIFontWeightRegular]];
        self.bmwLocLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.72];
        self.bmwLocLabel.textAlignment = NSTextAlignmentLeft;
        self.bmwLocLabel.shadowColor = [UIColor clearColor];
        UILabel *updLb = [self.bmwOverlay viewWithTag:829];
        updLb.hidden = NO;
        updLb.frame = CGRectMake(AX(85), AY(394), AX(240), AY(16));
        [updLb setFont:[UIFont systemFontOfSize:AF(10) weight:UIFontWeightRegular]];
        updLb.textColor = [UIColor colorWithWhite:1.0 alpha:0.45];
        updLb.textAlignment = NSTextAlignmentLeft;
    } else {
        for (int t = 820; t <= 829; t++) {
            UIView *v = [self.bmwOverlay viewWithTag:t];
            if (v) { v.hidden = YES; v.frame = CGRectZero; }
        }
        for (int t = 861; t <= 862; t++) {
            UIView *v = [self.bmwOverlay viewWithTag:t];
            if (v) { v.hidden = YES; v.frame = CGRectZero; }
        }
        self.bmwLocLabel.hidden = YES; self.bmwLocLabel.frame = CGRectZero;
    }

    // ===== Column 2: music (410 ~ 830) =====
    self.musicColumn.frame = CGRectMake(AX(410), 0, col2W, contentH);
    // v10.18: FULL RESET of every column-2 child on EVERY layout pass.
    // This is the structural fix for the album-state bug: a lyric line can no
    // longer survive in the top lyric rows and overlap the big round cover.
    self.titleLabel.hidden = YES; self.titleLabel.frame = CGRectZero;
    self.bigTitleLabel.hidden = YES; self.bigTitleLabel.frame = CGRectZero;
    self.artistLabel.hidden = YES; self.artistLabel.frame = CGRectZero;
    self.circleView.hidden = YES; self.circleView.frame = CGRectZero;
    self.artworkView.hidden = YES; self.artworkView.frame = CGRectZero;
    self.playPauseView.hidden = YES; self.playPauseView.frame = CGRectZero;
    for (NSInteger li = 0; li < 4; li++) {
        UILabel *ly = [self.musicColumn viewWithTag:axsLyricTags[li]];
        ly.hidden = YES; ly.frame = CGRectZero;
    }
    UILabel *timeLb = [self.musicColumn viewWithTag:703];
    timeLb.hidden = YES; timeLb.frame = CGRectZero;

    // IMPORTANT: all musicColumn children use COLUMN-RELATIVE coords because
    // musicColumn.frame.origin.x = AX(410). Subtract that origin from the
    // effect-image absolute x, otherwise the whole column shifts right.

    if (axsLyricMode) {
        // ===== LYRIC STATE (default): 5-line lyric LIST + ONE bottom meta row =====
        // Bottom row bottom edge aligns with the right column's date/time block
        // bottom (subLb: AY(338) + AF(24) = AY(362)).
        CGFloat bottomBaseline = AY(362);
        CGFloat smallD = MIN(AX(44), AY(44));
        CGFloat rowCY = bottomBaseline - smallD * 0.5;

        // 1) Current lyric line — big, bold, pure white.
        self.titleLabel.hidden = NO;
        self.titleLabel.frame = CGRectMake(0, AY(26), col2W, AF(48));
        [self.titleLabel setFont:[UIFont systemFontOfSize:AF(32) weight:UIFontWeightBold]];
        [self.titleLabel setTextColor:[UIColor whiteColor]];
        self.titleLabel.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.65];
        self.titleLabel.shadowOffset = CGSizeMake(0, 1);
        [self.titleLabel setTextAlignment:NSTextAlignmentCenter];
        self.titleLabel.pauseInterval = 2.0;
        self.titleLabel.scrollSpeed = 40;
        self.titleLabel.fadeLength = 12.0;
        [self.titleLabel refreshLabels];
        // 2) Upcoming lyric lines 2..5 — progressively smaller + dimmer.
        CGFloat lyY[4]     = { AY(82), AY(122), AY(160), AY(196) };
        CGFloat lyH[4]     = { AF(30), AF(28),  AF(26),  AF(24) };
        CGFloat lySize[4]  = { AF(22), AF(20),  AF(18),  AF(16) };
        CGFloat lyAlpha[4] = { 0.70,   0.56,    0.44,    0.32 };
        for (NSInteger i = 0; i < 4; i++) {
            UILabel *ly = [self.musicColumn viewWithTag:axsLyricTags[i]];
            ly.hidden = NO;
            ly.frame = CGRectMake(AX(22), lyY[i], col2W - AX(44), lyH[i]);
            ly.font = [UIFont systemFontOfSize:lySize[i] weight:UIFontWeightRegular];
            ly.textColor = [UIColor colorWithWhite:1.0 alpha:lyAlpha[i]];
            ly.textAlignment = NSTextAlignmentCenter;
            ly.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.5];
            ly.shadowOffset = CGSizeMake(0, 1);
        }

        // 3) Bottom ONE-LINE row (left -> right):
        //    play/pause button (transparent, no background) | "歌曲名 - 作者"
        //    | 44px circular album cover, last and bottom-aligned to AY(362).
        CGFloat btnD = AF(28);
        CGFloat btnCX = AX(46);
        self.playPauseView.hidden = NO;
        self.playPauseView.frame = CGRectMake(btnCX - btnD * 0.5, rowCY - btnD * 0.5, btnD, btnD);
        self.playPauseView.layer.cornerRadius = 0.0;
        self.playPauseView.backgroundColor = [UIColor clearColor];
        self.playPauseView.clipsToBounds = NO;

        CGFloat coverCX = col2W - AX(32);
        self.circleView.hidden = NO;
        self.circleView.frame = CGRectMake(coverCX - smallD * 0.5, rowCY - smallD * 0.5, smallD, smallD);
        self.circleView.trackWidth = MAX(1.5, smallD * 0.045);
        self.circleView.trackFillColor = [UIColor colorWithRed:0.49 green:0.94 blue:0.69 alpha:1.0];
        self.circleView.trackBackgroundColor = [UIColor colorWithWhite:1.0 alpha:0.20];
        self.circleView.centerFillColor = [UIColor clearColor];
        CGFloat sInset = self.circleView.trackWidth + smallD * 0.010;
        self.artworkView.hidden = NO;
        self.artworkView.frame = CGRectMake(coverCX - smallD * 0.5 + sInset, rowCY - smallD * 0.5 + sInset,
                                            smallD - sInset * 2, smallD - sInset * 2);
        self.artworkView.layer.cornerRadius = (smallD - sInset * 2) * 0.5;

        CGFloat txtX = btnCX + btnD * 0.5 + AX(12);
        CGFloat txtW = (coverCX - smallD * 0.5 - AX(10)) - txtX;
        self.bigTitleLabel.hidden = NO;
        self.bigTitleLabel.frame = CGRectMake(txtX, rowCY - AF(22), txtW, AF(44));
        self.bigTitleLabel.font = [UIFont systemFontOfSize:AF(22) weight:UIFontWeightBold];
        self.bigTitleLabel.textColor = [UIColor whiteColor];
        self.bigTitleLabel.textAlignment = NSTextAlignmentLeft;
        self.bigTitleLabel.numberOfLines = 1;
        self.bigTitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        self.bigTitleLabel.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.65];
        self.bigTitleLabel.shadowOffset = CGSizeMake(0, 1);
        // Singer is merged into bigTitleLabel's attributedText on the same line.
    } else {
        // ===== ALBUM-EMPHASIS STATE (manual vertical swipe): big round cover =====
        // Cover ring: center (620,170) in effect-image space, diameter 250.
        // Lyric row lives at AY(318) (below the time) — NEVER at the top.
        CGFloat coverD = MIN(AX(250), AY(250));
        CGFloat ccx = AX(620) - AX(410), ccy = AY(170);
        self.circleView.hidden = NO;
        self.circleView.frame = CGRectMake(ccx - coverD * 0.5, ccy - coverD * 0.5, coverD, coverD);
        self.circleView.trackWidth = MAX(2.0, coverD * 0.022);
        self.circleView.trackFillColor = [UIColor colorWithRed:0.49 green:0.94 blue:0.69 alpha:1.0];
        self.circleView.trackBackgroundColor = [UIColor colorWithWhite:1.0 alpha:0.20];
        self.circleView.centerFillColor = [UIColor clearColor];
        CGFloat artInset = self.circleView.trackWidth + coverD * 0.010;
        self.artworkView.hidden = NO;
        self.artworkView.frame = CGRectMake(ccx - coverD * 0.5 + artInset, ccy - coverD * 0.5 + artInset,
                                            coverD - artInset * 2, coverD - artInset * 2);
        self.artworkView.layer.cornerRadius = (coverD - artInset * 2) * 0.5;
        CGFloat pd = playD(coverD);
        self.playPauseView.hidden = NO;
        self.playPauseView.frame = CGRectMake(ccx - pd * 0.5, ccy - pd * 0.5, pd, pd);
        self.playPauseView.layer.cornerRadius = pd * 0.5;
        self.playPauseView.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.28];
        self.playPauseView.clipsToBounds = YES;

        timeLb.hidden = NO;
        [timeLb setFont:[UIFont systemFontOfSize:AF(13) weight:UIFontWeightRegular]];
        timeLb.textColor = [UIColor colorWithWhite:1.0 alpha:0.60];
        timeLb.frame = CGRectMake(0, AY(298), col2W, AY(20));
        timeLb.textAlignment = NSTextAlignmentCenter;

        self.titleLabel.hidden = NO;
        self.titleLabel.frame = CGRectMake(0, AY(318), col2W, AF(52));
        [self.titleLabel setFont:[UIFont systemFontOfSize:AF(36) weight:UIFontWeightBold]];
        [self.titleLabel setTextColor:[UIColor whiteColor]];
        self.titleLabel.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.65];
        self.titleLabel.shadowOffset = CGSizeMake(0, 1);
        [self.titleLabel setTextAlignment:NSTextAlignmentCenter];
        self.titleLabel.pauseInterval = 2.0;
        self.titleLabel.scrollSpeed = 40;
        self.titleLabel.fadeLength = 12.0;
        [self.titleLabel refreshLabels];

        self.artistLabel.hidden = NO;
        self.artistLabel.frame = CGRectMake(0, AY(378), col2W, AF(26));
        [self.artistLabel setFont:[UIFont systemFontOfSize:AF(18) weight:UIFontWeightRegular]];
        [self.artistLabel setTextColor:[UIColor colorWithWhite:1.0 alpha:0.66]];
        [self.artistLabel setTextAlignment:NSTextAlignmentCenter];
        [self.artistLabel refreshLabels];
        [self.bigTitleLabel setText:@""];
        for (NSInteger li = 0; li < 4; li++) {
            UILabel *ly = [self.musicColumn viewWithTag:axsLyricTags[li]];
            [ly setText:@""];
        }
    }
    [self axs_updatePlayPauseIcon];

    // ===== Column 3: weather / date (830 ~ 1080) =====
    // IMPORTANT: weatherColumn.frame.origin.x = wx = AX(830), so every child
    // MUST be positioned in column-relative coords (effect-image x MINUS wx).
    // Using the raw effect-image x here double-applies the 830 offset and
    // pushes everything off-screen to the right — that is why weather/date
    // appeared blank on device while the HTML preview looked correct.
    self.weatherColumn.frame = CGRectMake(AX(830), 0, AX(1080) - AX(830), contentH);
    CGFloat wx = AX(830), ww = AX(1080) - AX(830);
    // City "📍 福州" at center x=955, top=48.
    self.cityLabel.hidden = NO;
    self.cityLabel.frame = CGRectMake(0, AY(42), ww, AY(24));
    [self.cityLabel setFont:[UIFont systemFontOfSize:AF(15) weight:UIFontWeightSemibold]];
    self.cityLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.82];
    self.cityLabel.textAlignment = NSTextAlignmentCenter;
    // Weather icon: center (952,112), size 55.
    CGFloat iconSide = MIN(AX(60), AY(60));
    self.weatherIcon.frame = CGRectMake(AX(952) - wx - iconSide * 0.5, AY(108) - iconSide * 0.5, iconSide, iconSide);
    // Temperature "22°C" at center x=950, top=150. v6.9: enlarged AF(40)->AF(48) bold.
    self.tempLabel.frame = CGRectMake(0, AY(140), ww, AF(66));
    [self.tempLabel setFont:[UIFont systemFontOfSize:AF(54) weight:UIFontWeightBold]];
    self.tempLabel.textAlignment = NSTextAlignmentCenter;
    // Condition "阴" + range "11°/22°" on one line at y≈210.
    // v6.9: condition right-aligned, range left-aligned with only 6px gap ->
    // the two strings stay tight regardless of condition text length.
    self.conditionLabel.frame = CGRectMake(AX(872) - wx, AY(210), AX(60), AY(22));
    [self.conditionLabel setFont:[UIFont systemFontOfSize:AF(15) weight:UIFontWeightSemibold]];
    self.conditionLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.82];
    self.conditionLabel.textAlignment = NSTextAlignmentRight;
    self.rangeLabel.frame = CGRectMake(AX(938) - wx, AY(210), AX(80), AY(22));
    [self.rangeLabel setFont:[UIFont systemFontOfSize:AF(14) weight:UIFontWeightMedium]];
    self.rangeLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.60];
    self.rangeLabel.textAlignment = NSTextAlignmentLeft;
    // Wind "9 km/h" at center x=955, top=240. v6.9: taller frame so icon+text
    // (now same height) are never clipped/overlapped.
    self.windLabel.frame = CGRectMake(0, AY(234), ww, AY(28));
    [self.windLabel setFont:[UIFont systemFontOfSize:AF(14) weight:UIFontWeightMedium]];
    self.windLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.62];
    self.windLabel.textAlignment = NSTextAlignmentCenter;
    // Horizontal divider x=885~1020, y=278.
    UIView *div = [self.weatherColumn viewWithTag:840];
    if (!div) {
        div = [[UIView alloc] initWithFrame:CGRectZero];
        div.tag = 840; div.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
        [self.weatherColumn addSubview:div];
    }
    div.frame = CGRectMake(AX(885) - wx, AY(278), AX(1020) - AX(885), MAX(0.5, AF(0.8)));
    // Date main "12月23日" + sub "周二 · 冬月初四".
    UILabel *mainLb = [self.weatherColumn viewWithTag:710];
    UILabel *subLb  = [self.weatherColumn viewWithTag:711];
    mainLb.hidden = NO; subLb.hidden = NO;
    mainLb.frame = CGRectMake(0, AY(294), ww, AF(40));
    [mainLb setFont:[UIFont systemFontOfSize:AF(30) weight:UIFontWeightBold]];
    mainLb.textColor = [UIColor whiteColor];
    mainLb.textAlignment = NSTextAlignmentCenter;
    subLb.frame = CGRectMake(0, AY(338), ww, AF(24));
    [subLb setFont:[UIFont systemFontOfSize:AF(16) weight:UIFontWeightRegular]];
    subLb.textColor = [UIColor colorWithWhite:1.0 alpha:0.68];
    subLb.textAlignment = NSTextAlignmentCenter;
    self.timeLabel.hidden = YES; self.timeLabel.frame = CGRectZero;

    // ===== Bottom data strip (y=434~512), four cells =====
    UIView *strip = [self.musicView viewWithTag:800];
    strip.hidden = NO;
    strip.frame = CGRectMake(0, stripTop, w, h - stripTop);
    strip.layer.cornerRadius = 0;
    CGFloat cellW = w / 4.0;
    for (int i = 0; i < 4; i++) {
        UIView *ico = [strip viewWithTag:809 + i];
        UILabel *k = [strip viewWithTag:801 + i];
        UILabel *v = [strip viewWithTag:805 + i];
        CGFloat cx = cellW * i;
        CGFloat icoS = MIN(AX(24), AF(24));
        // Icon lives INSIDE the bottom strip (strip.frame.origin.y = stripTop),
        // so its y must be relative to the strip. The old AY(20)-stripTop was a
        // large negative number, flinging all four icons to the top of screen.
        // Vertically center the icon within the strip, aligned with the text rows.
        ico.frame = CGRectMake(cx + AX(18), (h - stripTop - icoS) * 0.5, icoS, icoS);
        k.frame = CGRectMake(cx + AX(52), AY(450) - stripTop, cellW - AX(58), AF(18));
        [k setFont:[UIFont systemFontOfSize:AF(11) weight:UIFontWeightRegular]];
        k.textColor = [UIColor colorWithWhite:1.0 alpha:0.52];
        k.textAlignment = NSTextAlignmentLeft;
        v.frame = CGRectMake(cx + AX(52), AY(474) - stripTop, cellW - AX(58), AF(24));
        [v setFont:[UIFont systemFontOfSize:AF(17) weight:UIFontWeightBold]];
        v.textAlignment = NSTextAlignmentLeft;
        if (i > 0) {
            UIView *sep = [strip viewWithTag:812 + i];
            sep.frame = CGRectMake(cx, AY(452) - stripTop, 1.0 / [UIScreen mainScreen].scale, AF(38));
        }
    }

    #undef AX
    #undef AY
    #undef AF
}

-(void)axs_startClock {
    [self axs_refreshClock];
    self.clockTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self
        selector:@selector(axs_refreshClock) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.clockTimer forMode:NSRunLoopCommonModes];
}
-(void)axs_refreshClock {
    NSDate *now = [NSDate date];
    NSDateFormatter *f = [[NSDateFormatter alloc] init];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
    f.dateFormat = @"EEE";
    NSString *week = [f stringFromDate:now];
    f.dateFormat = @"M'月'd'日'";
    NSString *monthDay = [f stringFromDate:now];
    NSString *lunarMD = axs_lunarMonthDay(now);

    // v6.0 horizontal date: tag710 = "12月23日" main line,
    // tag711 = "周二 · 冬月初四" sub line. tag712/713 hidden (kept for compat).
    UILabel *mainLb = [self.weatherColumn viewWithTag:710];
    UILabel *subLb  = [self.weatherColumn viewWithTag:711];
    UILabel *dayLb  = [self.weatherColumn viewWithTag:712];
    UILabel *lunarLb = [self.weatherColumn viewWithTag:713];
    mainLb.text = monthDay;
    subLb.text = [NSString stringWithFormat:@"%@ · %@", week, lunarMD];
    dayLb.text = @"";
    dayLb.hidden = YES;
    lunarLb.text = @"";
    lunarLb.hidden = YES;
    // Legacy label kept (hidden) for compatibility; no longer displayed.
    self.timeLabel.text = @"";
}
-(void)axs_periodicRefresh {
    // v10.9 ROOT-CAUSE FIX: the Airaw settings-page "widget placement preview"
    // instantiates the real widget view, so tapping the car image works, but
    // that host process does NOT receive MediaRemote now-playing notifications
    // (only our initial 0.5s fetch runs) -> column 2 froze on the first song.
    // Poll MediaRemote every 1s (title / lyric line / play-pause state) on the
    // existing refreshTimer — zero new ivar, zero new timer, zero new gesture.
    // Notification-driven updates remain unchanged on CarPlay.
    [self playerStatus];
    [self axs_pollNowPlayingInfo];

    // Do NOT reload photos here: the old 30s tick re-ran axs_showPhoto's
    // crossfade on an unchanged image, making the car image flash. Image
    // changes are already delivered via the Darwin notify callback.
    // Weather fetch + BMW bridge file read only every 30 ticks (30s).
    static NSInteger axsPeriodicTick = 0;
    axsPeriodicTick++;
    if (axsPeriodicTick % 30 == 0 || axsPeriodicTick == 1) {
        [[SUWeatherSource shared] refreshIfNeeded];
        [self axs_refreshBMWBridge];
    }
    // v10.24: retry auto-start every 5s until a track appears or 4 attempts fail.
    if (axsPeriodicTick % 5 == 0) axs_autoTryPlayOnIdle();
}

#pragma mark - Gestures

// Music controls (play/pause, prev/next) only respond inside the music column (column 2).
// The photo swipe (up/down) stays global on purpose. Zero ivar — coordinate check only.
-(BOOL)axs_touchInMusicColumn:(UIGestureRecognizer *)g {
    CGPoint p = [g locationInView:self.gestureView];
    return CGRectContainsPoint(self.musicColumn.frame, p);
}
-(void)playOrPauseGesture:(UITapGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    // v8.1: tap on the car image (first column, tag 902 hit area) cycles images.
    CGPoint p = [g locationInView:self.gestureView];
    UIView *swapHit = [self.photoColumn viewWithTag:902];
    if (swapHit && !swapHit.hidden) {
        CGRect hitInGesture = [self.photoColumn convertRect:swapHit.frame toView:self.gestureView];
        if (CGRectContainsPoint(hitInGesture, p)) {
            [self axs_cycleCarImage];
            return;
        }
    }
    if (![self axs_touchInMusicColumn:g]) return;
    // v10.21: when NO audio app is active, tapping column 2 launches the
    // configured/auto-detected audio app and sends Play instead of an inert
    // TogglePlayPause command. When NowPlayingInfo exists, keep normal toggle.
    MRMediaRemoteGetNowPlayingInfo(dispatch_get_main_queue(), ^(CFDictionaryRef result) {
        NSDictionary *dict = result ? (__bridge NSDictionary *)result : nil;
        id t = [dict objectForKey:(__bridge NSString *)kMRMediaRemoteNowPlayingInfoTitle];
        id a = [dict objectForKey:(__bridge NSString *)kMRMediaRemoteNowPlayingInfoArtist];
        id d = [dict objectForKey:(__bridge NSString *)kMRMediaRemoteNowPlayingInfoDuration];
        BOOL hasTrack = (t != nil && [t respondsToSelector:@selector(length)] && [t length] > 0) ||
                        (a != nil && [a respondsToSelector:@selector(length)] && [a length] > 0) ||
                        (d != nil && [d respondsToSelector:@selector(doubleValue)] && [d doubleValue] > 0.0);
        if (hasTrack) {
            MRMediaRemoteSendCommand(MRMediaRemoteCommandTogglePlayPause, nil);
        } else {
            axs_autoLaunchAndPlay();
        }
    });
}
-(void)skipOrRewindGesture:(UISwipeGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    if (![self axs_touchInMusicColumn:g]) return;
    if (g.direction == UISwipeGestureRecognizerDirectionLeft)
        MRMediaRemoteSendCommand(MRMediaRemoteCommandPreviousTrack, nil);
    if (g.direction == UISwipeGestureRecognizerDirectionRight)
        MRMediaRemoteSendCommand(MRMediaRemoteCommandNextTrack, nil);
}
-(void)photoSwipe:(UISwipeGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    // v10.18: vertical swipe in column 2 toggles LYRIC / ALBUM state (default lyric).
    // layoutMusicWidget resets ALL column-2 children so no lyric row can remain
    // at the top position overlapping the big round cover in album state.
    if ([self axs_touchInMusicColumn:g]) {
        axsLyricMode = !axsLyricMode;
        [self layoutMusicWidget];
        [self getMusicInfo:nil];
        return;
    }
    if (self.photos.count == 0) return;
    if (g.direction == UISwipeGestureRecognizerDirectionUp) {
        self.photoIndex = (self.photoIndex + 1) % (NSInteger)self.photos.count;
    } else if (g.direction == UISwipeGestureRecognizerDirectionDown) {
        self.photoIndex = (self.photoIndex - 1 + (NSInteger)self.photos.count) % (NSInteger)self.photos.count;
    }
    axs_saveCarSelection(self.photoIndex);  // v10.19: persist after column 1/3 swipe
    [self axs_showPhoto];
}

#pragma mark - Colour helpers

-(UIColor *)darkerColorForColor:(UIColor *)color {
    CGFloat r,g,b,a;
    if ([color getRed:&r green:&g blue:&b alpha:&a])
        return [UIColor colorWithRed:MAX(r-0.2,0) green:MAX(g-0.2,0) blue:MAX(b-0.2,0) alpha:a];
    return nil;
}
-(UIColor *)lighterColorForColor:(UIColor *)color {
    CGFloat r,g,b,a;
    if ([color getRed:&r green:&g blue:&b alpha:&a])
        return [UIColor colorWithRed:MIN(r+0.2,1) green:MIN(g+0.2,1) blue:MIN(b+0.2,1) alpha:a];
    return nil;
}
-(UIColor *)ImageColorAverage:(UIImage *)image alpha:(CGFloat)alpha style:(bool)style {
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    unsigned char rgba[4];
    CGContextRef ctx = CGBitmapContextCreate(rgba,1,1,8,4,cs,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
    CGContextDrawImage(ctx, CGRectMake(0,0,1,1), image.CGImage);
    CGColorSpaceRelease(cs); CGContextRelease(ctx);
    UIColor *c = [UIColor colorWithRed:rgba[0]/255.0 green:rgba[1]/255.0 blue:rgba[2]/255.0 alpha:alpha];
    return style ? [self darkerColorForColor:c] : [self lighterColorForColor:c];
}
-(UIColor *)averageColor:(UIImage *)image alpha:(CGFloat)alpha {
    NSUInteger red=0,green=0,blue=0;
    struct pixel *pixels = calloc(1, image.size.width*image.size.height*sizeof(struct pixel));
    if (pixels) {
        CGContextRef ctx = CGBitmapContextCreate(pixels, image.size.width, image.size.height, 8,
            image.size.width*4, CGImageGetColorSpace(image.CGImage), kCGImageAlphaPremultipliedLast);
        if (ctx) {
            CGContextDrawImage(ctx, CGRectMake(0,0,image.size.width,image.size.height), image.CGImage);
            NSUInteger n = (NSUInteger)(image.size.width*image.size.height);
            for (NSUInteger i=0;i<n;i++){ red+=pixels[i].r; green+=pixels[i].g; blue+=pixels[i].b; }
            red/=n; green/=n; blue/=n; CGContextRelease(ctx);
        }
        free(pixels);
    }
    UIColor *c = [UIColor colorWithRed:red/255.0 green:green/255.0 blue:blue/255.0 alpha:alpha];
    CGFloat h,s,b,a; [c getHue:&h saturation:&s brightness:&b alpha:&a];
    return [UIColor colorWithHue:h saturation:s*1.5 brightness:b alpha:a];
}
-(void)axs_applyThemeColor:(UIColor *)col {
    // v9.7: bigTitleLabel now carries the SONG NAME in lyric state — keep it
    // pure white for readability; only the progress ring follows cover colour.
    self.bigTitleLabel.textColor = [UIColor whiteColor];
    self.circleView.trackFillColor = col;
}
-(void)axs_updatePlayPauseIcon {
    if (@available(iOS 13.0, *)) {
        // Plain glyphs (no filled circle background) — keep the button transparent.
        NSString *name = isPlaying ? @"pause.fill" : @"play.fill";
        UIImage *img = [UIImage systemImageNamed:name];
        self.playPauseView.image = [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    }
}

#pragma mark - Music info

-(void)getMusicInfo:(NSNotification *)notification {
    MRMediaRemoteGetNowPlayingInfo(dispatch_get_main_queue(), ^(CFDictionaryRef result) {
        if (!result) return;
        NSDictionary *dict = (__bridge NSDictionary *)result;
        if (!dict) return;
        [self axs_applyNowPlayingInfo:dict allowAnimation:YES];
    });
}
// v10.9: passive 1s poll for host processes that never receive MediaRemote
// notifications (Airaw settings preview). Uses the same application path but
// does NOT drive updateAnimation, so the progress ring never advances at 2x.
-(void)axs_pollNowPlayingInfo {
    MRMediaRemoteGetNowPlayingInfo(dispatch_get_main_queue(), ^(CFDictionaryRef result) {
        if (!result) return;
        NSDictionary *dict = (__bridge NSDictionary *)result;
        if (!dict) return;
        [self axs_applyNowPlayingInfo:dict allowAnimation:NO];
    });
}
-(void)axs_applyNowPlayingInfo:(NSDictionary *)dict allowAnimation:(BOOL)allowAnimation {

        // v9.6 FLASH ROOT-CAUSE FIX:
        // On a lyric-line change the music app fires NowPlayingInfoDidChange with
        // ONLY the Title field updated — the artwork field is ABSENT (artData=nil).
        // The old v9.1 logic treated artData==nil as "artwork changed" and ran
        // `self.artworkView.image = nil`, clearing the cover; the next tick that
        // carried artwork restored it. Result: the cover flashed on EVERY lyric
        // line — exactly the reported symptom, and why removing the progress ring
        // / time label / lyric styling never helped.
        // Fix: gate ALL cover changes on a SONG FINGERPRINT (artist+duration), which
        // does NOT change when only the lyric advances. A nil artwork is ignored
        // entirely (never clear the last good cover). All state is static C vars —
        // zero new ivar, crash-free baseline preserved.
        id artistForCover = [dict objectForKey:(__bridge NSString *)kMRMediaRemoteNowPlayingInfoArtist];
        id durForCover = [dict objectForKey:(__bridge NSString *)kMRMediaRemoteNowPlayingInfoDuration];
        NSString *coverSongFP = [NSString stringWithFormat:@"%@|%@",
                                  artistForCover ? artistForCover : @"",
                                  durForCover ? durForCover : @"0.0"];
        static NSString *axsCoverSongFP;
        BOOL coverSongChanged = ![coverSongFP isEqualToString:axsCoverSongFP];

        id art = [dict objectForKey:(__bridge NSString *)kMRMediaRemoteNowPlayingInfoArtworkData];
        NSData *artData = [art isKindOfClass:[NSData class]] ? (NSData *)art : nil;
        // Decode/replace the cover ONLY on a real song switch (or the very first
        // load). Lyric ticks keep the same fingerprint and never touch the image
        // view -> no redraw, no flash. artData==nil is ignored -> cover never
        // blanked. The fingerprint is committed ONLY after a successful update, so
        // a song whose artwork arrives one tick late still gets applied.
        if (artData && (coverSongChanged || !self.artworkView.image)) {
            UIImage *freshArt = [UIImage imageWithData:artData];
            if (freshArt) {
                self.artworkView.image = freshArt;
                UIColor *col;
                if (type == 2) col = [self averageColor:freshArt alpha:1.0];
                else if (type == 0) col = [self ImageColorAverage:freshArt alpha:1.0 style:NO];
                else col = [self ImageColorAverage:freshArt alpha:1.0 style:YES];
                [self axs_applyThemeColor:col];
                axsCoverSongFP = coverSongFP;
            }
        }

        // v9.8: multi-signal two-state music layout.
        // Read the identity fields first (duration is part of the song fingerprint).
        id title = [dict objectForKey:(__bridge NSString *)kMRMediaRemoteNowPlayingInfoTitle];
        NSString *titleStr = title ? [NSString stringWithFormat:@"%@", title] : @"";
        id artist = [dict objectForKey:(__bridge NSString *)kMRMediaRemoteNowPlayingInfoArtist];
        NSString *artistStr = artist ? [NSString stringWithFormat:@"%@", artist] : @"";
        id dur = [dict objectForKey:(__bridge NSString *)kMRMediaRemoteNowPlayingInfoDuration];
        NSString *durStr = dur ? [NSString stringWithFormat:@"%@", dur] : @"0.0";

        // v10.18: pure manual two-state (default lyric), no auto detection.
        NSString *singer = @"", *song = @"";
        axs_splitArtistSong(artistStr, &singer, &song);

        // v10.15/10.16: REAL 5-line upcoming queue from online LRC, anchored to
        // the app's current lyric line. Lyric state shows all 5 lines; album
        // state shows ONLY line 1 at AY(318) (below the time), never at top.
        id elNow = [dict objectForKey:(__bridge NSString *)kMRMediaRemoteNowPlayingInfoElapsedTime];
        double elapsedSec = elNow ? [elNow doubleValue] : 0.0;
        if (elapsedSec <= 0.0) elapsedSec = self.elapsedTime * self.musicDuration;
        NSString *lrcKey = [NSString stringWithFormat:@"%@|%@", singer, song];
        NSArray *appLines = axs_splitLyricLines(titleStr);
        NSArray *lyricLines = axs_onlineLyricsAt(lrcKey, singer, song,
                                                 [durStr doubleValue], elapsedSec,
                                                 appLines.count > 0 ? appLines[0] : @"");
        if (lyricLines.count == 0) lyricLines = appLines;
        NSInteger n = lyricLines.count;
        CGFloat col2WNow = CGRectGetWidth(self.musicColumn.frame);
        CGFloat hNow = CGRectGetHeight(self.bounds);

        if (axsLyricMode) {
            [self.titleLabel setText:(n > 0 ? lyricLines[0] : @"")];
            self.titleLabel.frame = CGRectMake(0,
                (n >= 2) ? (26.0 / 512.0 * hNow) : (100.0 / 512.0 * hNow),
                col2WNow, 48.0 / 512.0 * hNow);
            [self.titleLabel refreshLabels];
            for (NSInteger i = 0; i < 4; i++) {
                UILabel *ly = [self.musicColumn viewWithTag:axsLyricTags[i]];
                BOOL show = (i + 1 < n);
                ly.hidden = !show;
                [ly setText:(show ? lyricLines[i + 1] : @"")];
            }
            // Bottom one-line meta: "歌曲名 - 作者" (song white bold, dash + artist dimmed).
            CGFloat fontScale = hNow / 512.0;
            UIFont *songFont = [UIFont systemFontOfSize:22 * fontScale weight:UIFontWeightBold];
            UIFont *singerFont = [UIFont systemFontOfSize:16 * fontScale weight:UIFontWeightRegular];
            UIColor *dimColor = [UIColor colorWithWhite:1.0 alpha:0.66];
            NSMutableAttributedString *meta = [[NSMutableAttributedString alloc] init];
            if (song.length) {
                [meta appendAttributedString:[[NSAttributedString alloc] initWithString:song
                    attributes:@{ NSFontAttributeName: songFont,
                                  NSForegroundColorAttributeName: [UIColor whiteColor] }]];
            }
            if (singer.length) {
                if (meta.length) {
                    [meta appendAttributedString:[[NSAttributedString alloc] initWithString:@" - "
                        attributes:@{ NSFontAttributeName: singerFont,
                                      NSForegroundColorAttributeName: dimColor }]];
                }
                [meta appendAttributedString:[[NSAttributedString alloc] initWithString:singer
                    attributes:@{ NSFontAttributeName: singerFont,
                                  NSForegroundColorAttributeName: dimColor }]];
            }
            [self.bigTitleLabel setAttributedText:meta];
        } else {
            // Album-emphasis state: current lyric line ONLY at AY(318), below
            // the round cover & time; the 4 upper lyric rows stay hidden/empty.
            // Falls back to song name when the track has no lyric line.
            NSString *albumLine = (n > 0) ? lyricLines[0] : song;
            [self.titleLabel setText:(albumLine.length ? albumLine : titleStr)];
            self.titleLabel.frame = CGRectMake(0, 318.0 / 512.0 * hNow,
                                               col2WNow, 52.0 / 512.0 * hNow);
            [self.titleLabel refreshLabels];
            for (NSInteger i = 0; i < 4; i++) {
                UILabel *ly = [self.musicColumn viewWithTag:axsLyricTags[i]];
                ly.hidden = YES;
                [ly setText:@""];
            }
            [self.bigTitleLabel setText:@""];
            [self.artistLabel setText:artistStr];
        }
        titale_lbl = titleStr;   // kept for updateAnimation compatibility

        // Duration / elapsed
        self.musicDurationString = durStr;
        self.musicDuration = [self.musicDurationString floatValue];

        id el = [dict objectForKey:(__bridge NSString *)kMRMediaRemoteNowPlayingInfoElapsedTime];
        self.currentElapsedTimeString = el ? [NSString stringWithFormat:@"%@", el] : @"0.0";

        // v9.5: reset the progress ring only on a REAL song switch (artist+duration
        // fingerprint), NOT on a lyric-line change. Previously each new lyric line
        // reset the ring to 0 because Title was (ab)used as the song identity.
        static NSString *axsSongKey;
        NSString *songKey = [NSString stringWithFormat:@"%@|%@", artistStr, self.musicDurationString];
        BOOL songChanged = ![songKey isEqualToString:axsSongKey];
        if (songChanged) {
            axsSongKey = songKey;
        }

        if (self.elapsedTime < 0.95)
            self.elapsedTime = [self.currentElapsedTimeString floatValue] / self.musicDuration;
        if (self.elapsedTime >= 1.0 || songChanged) {
            [self.circleView setProgress:0.0];
            self.elapsedTime = 0.0;
        }
        // Update "mm:ss / mm:ss" label.
        UILabel *timeLb = [self.musicColumn viewWithTag:703];
        NSTimeInterval elapsed = [self.currentElapsedTimeString doubleValue];
        timeLb.text = [NSString stringWithFormat:@"%@ / %@",
                       axs_formatTime(elapsed), axs_formatTime(self.musicDuration)];
        if (isPlaying) [self getElapsedTimeInfo];
        if (allowAnimation && [self.timer isValid]) [self updateAnimation];
}
-(void)getElapsedTimeInfo {
    if (![self.timer isValid] || !self.timer)
        self.timer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self
            selector:@selector(updateAnimation) userInfo:nil repeats:YES];
}
-(void)updateAnimation {
    dispatch_async(dispatch_get_main_queue(), ^{
        old_titale_lbl = titale_lbl;
        if (self.elapsedTime >= 1.0) {
            [self.timer invalidate];
            [self.circleView setProgress:1.0];
        } else {
            self.elapsedTime += 1.0 / self.musicDuration;
            [self.circleView setProgress:self.elapsedTime];
        }
        // Keep "mm:ss / mm:ss" in sync with the ticking progress.
        UILabel *timeLb = [self.musicColumn viewWithTag:703];
        NSTimeInterval elapsed = self.elapsedTime * self.musicDuration;
        timeLb.text = [NSString stringWithFormat:@"%@ / %@",
                       axs_formatTime(elapsed), axs_formatTime(self.musicDuration)];
    });
}
-(void)playerStatus {
    MRMediaRemoteGetNowPlayingApplicationIsPlaying(dispatch_get_main_queue(), ^(Boolean playing) {
        isPlaying = (BOOL)playing;
        if (!isPlaying && [self.timer isValid]) { [self.timer invalidate]; self.timer = nil; }
        [self axs_updatePlayPauseIcon];
    });
}
@end
