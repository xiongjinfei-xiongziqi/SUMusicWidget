#import <rootless.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <Foundation/Foundation.h>
#import <MediaRemote/MediaRemote.h>
#import "Classes/SUWindow.h"
#import "Classes/SUBackgroundView.h"
#import "Classes/CircleProgressView.h"
#import "Classes/CBAutoScrollLabel.h"

#define W [UIScreen mainScreen].bounds.size.width
#define H [UIScreen mainScreen].bounds.size.height

/**
 *  identifier is required by Airaw Control. Do not delete.
 */
@protocol AirawControlProtocol
@required
    @property (nonatomic, retain) NSString *identifier;
    @property (assign, nonatomic) int pageIndex;
    @property (assign, nonatomic) int pageType;
@end

@interface SUMusicWidget : UIView <AirawControlProtocol>
    @property (nonatomic, retain) NSString *identifier;
    @property (assign, nonatomic) int pageIndex;
    @property (assign, nonatomic) int pageType;

    // Playback timing
    @property (assign, nonatomic) CGFloat elapsedTime;
    @property (assign, nonatomic) NSString *musicDurationString;
    @property (assign, nonatomic) CGFloat musicDuration;
    @property (assign, nonatomic) NSString *currentElapsedTimeString;
    @property (assign, nonatomic) CGFloat currentElapsedTime;

    // Root
    @property (nonatomic, retain) UIView *musicView;
    @property (nonatomic, retain) CAGradientLayer *gradientLayer;

    // ---- Column 1: switchable image + BMW vehicle data overlay ----
    @property (nonatomic, retain) UIView *photoColumn;
    @property (nonatomic, retain) UIImageView *photoView;
    @property (nonatomic, retain) NSArray<UIImage *> *photos;
    @property (assign, nonatomic) NSInteger photoIndex;
    @property (nonatomic, retain) UIPageControl *photoPager;
    @property (nonatomic, retain) UIView *bmwOverlay;         // translucent panel with vehicle data
    @property (nonatomic, retain) UILabel *bmwLevelLabel;     // row1 left: model
    @property (nonatomic, retain) UILabel *bmwRangeLabel;     // row1 right: plate
    @property (nonatomic, retain) UILabel *bmwMileageLabel;   // row2 left: fuel liters + percent
    @property (nonatomic, retain) UILabel *bmwAlertLabel;     // row2 right: range
    @property (nonatomic, retain) UILabel *bmwOilLabel;       // row3: mileage + consumption
    // 2x2 tire-pressure matrix (BMW style): FL/FR top row, RL/RR bottom row
    @property (nonatomic, retain) UILabel *bmwTireFL;
    @property (nonatomic, retain) UILabel *bmwTireFR;
    @property (nonatomic, retain) UILabel *bmwTireRL;
    @property (nonatomic, retain) UILabel *bmwTireRR;
    @property (nonatomic, retain) UIView *bmwCarIcon;         // center car silhouette
    @property (nonatomic, retain) UILabel *bmwTireUnit;       // "bar" unit label
    @property (nonatomic, retain) UILabel *bmwTireLabel;      // legacy, unused (kept for binary compat)
    @property (nonatomic, retain) UILabel *bmwStatusLabel;    // big ALL GOOD / alert overlay on car image
    @property (nonatomic, retain) UILabel *bmwLocLabel;  // location (static, no marquee)
    @property (assign, nonatomic) BOOL bmwHasData;

    // ---- Column 2: music info ----
    @property (nonatomic, retain) UIView *musicColumn;
    @property (nonatomic, retain) UILabel *bigTitleLabel;
    @property (nonatomic, retain) CBAutoScrollLabel *titleLabel;
    @property (nonatomic, retain) CBAutoScrollLabel *artistLabel;
    @property (nonatomic, retain) CircleProgressView *circleView;
    @property (nonatomic, retain) UIImageView *artworkView;
    @property (nonatomic, retain) UIImageView *playPauseView;

    // ---- Column 3: weather ----
    @property (nonatomic, retain) UIView *weatherColumn;
    @property (nonatomic, retain) UIImageView *weatherIcon;
    @property (nonatomic, retain) UILabel *conditionLabel;
    @property (nonatomic, retain) UILabel *cityLabel;
    @property (nonatomic, retain) UILabel *tempLabel;
    @property (nonatomic, retain) UILabel *rangeLabel;
    @property (nonatomic, retain) UILabel *windLabel;

    // Clock
    @property (nonatomic, retain) UILabel *timeLabel;

    // Gestures
    @property (nonatomic, retain) UIView *gestureView;
    @property (nonatomic, retain) UITapGestureRecognizer *tapGesture;
    @property (nonatomic, retain) UISwipeGestureRecognizer *swipeUp;
    @property (nonatomic, retain) UISwipeGestureRecognizer *swipeDown;
    @property (nonatomic, retain) UISwipeGestureRecognizer *swipeLeft;
    @property (nonatomic, retain) UISwipeGestureRecognizer *swipeRight;
    @property (nonatomic, retain) NSTimer *timer;
    @property (nonatomic, retain) NSTimer *clockTimer;
    @property (nonatomic, retain) NSTimer *refreshTimer;

    -(instancetype)initWithFrame:(CGRect)arg1;
    -(void)layoutMusicWidget;
@end

@interface SBMediaController : NSObject
    + (id)sharedInstance;
    - (BOOL)changeTrack:(int)arg1 eventSource:(long long)arg2;
    - (BOOL)togglePlayPauseForEventSource:(long long)arg1;
@end
