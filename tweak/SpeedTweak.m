// SpeedTweak.m — LiveContainer tweak: playback speed (0.5×–3×) for Coda.
//
// Swizzles two Objective-C methods of AVFoundation (no Swift symbol lookup):
//   -[AVAudioEngine attachNode:]            records every AVAudioUnitTimePitch
//   -[AVAudioUnitTimePitch setRate:]        multiplies the requested rate by the speed
// and adds a small draggable speed button to the key window.
//
// Build: xcrun --sdk iphoneos clang -arch arm64 -miphoneos-version-min=16.0 \
//   -dynamiclib -fobjc-arc -O2 -framework Foundation -framework UIKit -framework AVFoundation \
//   -undefined dynamic_lookup -o SpeedTweak.dylib SpeedTweak.m

#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>

static float gSpeed = 1.0f;
static NSHashTable<AVAudioUnitTimePitch *> *gPitches;
static NSMapTable<AVAudioUnitTimePitch *, NSNumber *> *gBaseRates;
static IMP gOrigSetRate;
static IMP gOrigAttachNode;

static NSArray<NSNumber *> *speedOptions(void) {
    return @[@0.5, @0.75, @1, @1.25, @1.5, @1.75, @2, @2.5, @3];
}

static NSString *speedTitle(float speed) {
    NSString *text = [NSString stringWithFormat:@"%.2f", speed];
    while ([text hasSuffix:@"0"]) text = [text substringToIndex:text.length - 1];
    if ([text hasSuffix:@"."]) text = [text substringToIndex:text.length - 1];
    return [text stringByAppendingString:@"×"];
}

static void applyBase(AVAudioUnitTimePitch *pitch, float base) {
    if (!pitch) return;
    ((void (*)(id, SEL, float))gOrigSetRate)(pitch, @selector(setRate:), base * gSpeed);
}

static void swizzledSetRate(AVAudioUnitTimePitch *self, SEL _cmd, float rate) {
    @synchronized (gPitches) {
        [gPitches addObject:self];
        [gBaseRates setObject:@(rate) forKey:self];
    }
    ((void (*)(id, SEL, float))gOrigSetRate)(self, _cmd, rate * gSpeed);
}

static void swizzledAttachNode(AVAudioEngine *self, SEL _cmd, AVAudioNode *node) {
    ((void (*)(id, SEL, id))gOrigAttachNode)(self, _cmd, node);
    if (![node isKindOfClass:[AVAudioUnitTimePitch class]]) return;
    AVAudioUnitTimePitch *pitch = (AVAudioUnitTimePitch *)node;
    @synchronized (gPitches) {
        [gPitches addObject:pitch];
        NSNumber *existing = [gBaseRates objectForKey:pitch];
        float base = existing ? existing.floatValue : pitch.rate;
        if (!(base > 0.0f)) base = 1.0f;
        [gBaseRates setObject:@(base) forKey:pitch];
        if (fabsf(gSpeed - 1.0f) > 0.001f) applyBase(pitch, base);
    }
}

static void setSpeed(float speed) {
    speed = fminf(fmaxf(speed, 0.5f), 3.0f);
    gSpeed = speed;
    [[NSUserDefaults standardUserDefaults] setFloat:speed forKey:@"coda.speed.tweak"];
    @synchronized (gPitches) {
        for (AVAudioUnitTimePitch *pitch in gPitches.allObjects) {
            NSNumber *base = [gBaseRates objectForKey:pitch];
            applyBase(pitch, base ? base.floatValue : 1.0f);
        }
    }
}

static UIButton *gButton;

static void refreshButtonTitle(void) {
    [gButton setTitle:speedTitle(gSpeed) forState:UIControlStateNormal];
}

@interface CodaSpeedButton : UIButton
@end

@implementation CodaSpeedButton

- (void)codaSpeedTapped {
    UIViewController *host = self.window.rootViewController;
    while (host.presentedViewController) host = host.presentedViewController;
    if (!host) return;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"播放速度"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSNumber *value in speedOptions()) {
        float v = value.floatValue;
        NSString *title = speedTitle(v);
        if (fabsf(v - gSpeed) < 0.005f) title = [@"✓ " stringByAppendingString:title];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            setSpeed(v);
            refreshButtonTitle();
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self;
    sheet.popoverPresentationController.sourceRect = self.bounds;
    [host presentViewController:sheet animated:YES completion:nil];
}

- (void)codaSpeedPanned:(UIPanGestureRecognizer *)recognizer {
    CGPoint translation = [recognizer translationInView:self.superview];
    self.center = CGPointMake(self.center.x + translation.x, self.center.y + translation.y);
    [recognizer setTranslation:CGPointZero inView:self.superview];
}

@end

static UIWindow *topWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *windowScene = (UIWindowScene *)scene;
        for (UIWindow *window in windowScene.windows) if (window.isKeyWindow) return window;
        if (windowScene.windows.firstObject) return windowScene.windows.firstObject;
    }
    return nil;
}

static void installButton(void) {
    if (gButton) return;
    UIWindow *window = topWindow();
    if (!window) return;
    CodaSpeedButton *button = [CodaSpeedButton buttonWithType:UIButtonTypeSystem];
    button.frame = CGRectMake(window.bounds.size.width - 62, 120, 52, 30);
    button.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleBottomMargin;
    button.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.45];
    button.layer.cornerRadius = 15;
    button.clipsToBounds = YES;
    button.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [button addTarget:button action:@selector(codaSpeedTapped) forControlEvents:UIControlEventTouchUpInside];
    [button addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:button action:@selector(codaSpeedPanned:)]];
    gButton = button;
    refreshButtonTitle();
    [window addSubview:button];
}

__attribute__((constructor)) static void codaSpeedInit(void) {
    float saved = [[NSUserDefaults standardUserDefaults] floatForKey:@"coda.speed.tweak"];
    if (saved >= 0.5f && saved <= 3.0f) gSpeed = saved;

    gPitches = [NSHashTable weakObjectsHashTable];
    gBaseRates = [NSMapTable weakToStrongObjectsMapTable];

    Method setRate = class_getInstanceMethod(objc_getClass("AVAudioUnitTimePitch"), @selector(setRate:));
    if (setRate) gOrigSetRate = method_setImplementation(setRate, (IMP)swizzledSetRate);
    Method attachNode = class_getInstanceMethod([AVAudioEngine class], sel_registerName("attachNode:"));
    if (attachNode) gOrigAttachNode = method_setImplementation(attachNode, (IMP)swizzledAttachNode);

    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
            if (!gButton) installButton();
        }];
    });
}
