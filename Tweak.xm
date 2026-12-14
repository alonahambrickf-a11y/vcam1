
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "MediaPicker.h"
#import "MediaManager.h"

@interface VCamFloatingButton : UIButton
@end

@implementation VCamFloatingButton

- (void)touchesMoved:(NSSet<UITouch *> *)touches
           withEvent:(UIEvent *)event {

    UITouch *touch = touches.anyObject;
    if (!touch || !self.superview) {
        return;
    }

    CGPoint current = [touch locationInView:self.superview];
    CGPoint previous = [touch previousLocationInView:self.superview];

    CGPoint center = self.center;
    center.x += current.x - previous.x;
    center.y += current.y - previous.y;

    CGFloat halfWidth = self.bounds.size.width / 2.0;
    CGFloat halfHeight = self.bounds.size.height / 2.0;

    CGFloat maxX = self.superview.bounds.size.width - halfWidth;
    CGFloat maxY = self.superview.bounds.size.height - halfHeight;

    center.x = MAX(halfWidth, MIN(center.x, maxX));
    center.y = MAX(halfHeight, MIN(center.y, maxY));

    self.center = center;
}

@end

@interface VCamInstaller : NSObject
+ (void)installButton;
+ (void)scheduleRetry;
+ (void)buttonTapped:(UIButton *)sender;
@end

@implementation VCamInstaller

+ (UIWindow *)activeWindow {

    UIApplication *application = [UIApplication sharedApplication];

    for (UIScene *scene in application.connectedScenes) {

        if (scene.activationState != UISceneActivationStateForegroundActive) {
            continue;
        }

        if (![scene isKindOfClass:[UIWindowScene class]]) {
            continue;
        }

        UIWindowScene *windowScene = (UIWindowScene *)scene;

        for (UIWindow *window in windowScene.windows) {
            if (window.isKeyWindow && !window.hidden &&
                window.alpha > 0.0) {
                return window;
            }
        }

        for (UIWindow *window in windowScene.windows) {
            if (!window.hidden && window.alpha > 0.0 &&
                window.windowLevel == UIWindowLevelNormal) {
                return window;
            }
        }
    }

    return nil;
}

+ (void)scheduleRetry {

    dispatch_after(
        dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)),
        dispatch_get_main_queue(), ^{
            [self installButton];
        }
    );
}

+ (void)installButton {

    dispatch_async(dispatch_get_main_queue(), ^{

        UIWindow *targetWindow = [self activeWindow];

        if (!targetWindow) {
            NSLog(@"[VCam] Window not ready, retrying");
            [self scheduleRetry];
            return;
        }

        UIView *existing = [targetWindow viewWithTag:20261214];

        if (existing) {
            return;
        }

        VCamFloatingButton *button =
            [VCamFloatingButton buttonWithType:UIButtonTypeSystem];

        button.tag = 20261214;

        button.frame = CGRectMake(
            MAX(10, targetWindow.bounds.size.width - 85),
            targetWindow.bounds.size.height * 0.55,
            65,
            42
        );

        button.backgroundColor =
            [UIColor colorWithRed:0.10
                            green:0.45
                             blue:0.95
                            alpha:0.95];

        button.layer.cornerRadius = 12;
        button.clipsToBounds = YES;

        [button setTitle:@"VCam" forState:UIControlStateNormal];
        [button setTitleColor:UIColor.whiteColor
                     forState:UIControlStateNormal];

        button.titleLabel.font = [UIFont boldSystemFontOfSize:15];

        [button addTarget:self
                   action:@selector(buttonTapped:)
         forControlEvents:UIControlEventTouchUpInside];

        [targetWindow addSubview:button];

        NSLog(@"[VCam] Floating button installed");
    });
}

+ (void)buttonTapped:(UIButton *)sender {

    UIViewController *top = sender.window.rootViewController;

    while (top.presentedViewController) {
        top = top.presentedViewController;
    }

    if (!top) {
        NSLog(@"[VCam] No view controller");
        return;
    }

    [MediaPicker presentFromViewController:top];
}

@end

%ctor {
    @autoreleasepool {

        NSLog(@"[VCam] Tweak loaded");

        dispatch_async(dispatch_get_main_queue(), ^{
            [VCamInstaller installButton];
        });

        [[NSNotificationCenter defaultCenter]
         addObserverForName:UIApplicationDidBecomeActiveNotification
                     object:nil
                      queue:[NSOperationQueue mainQueue]
                 usingBlock:^(__unused NSNotification *notification) {

            [VCamInstaller installButton];
        }];
    }
}

