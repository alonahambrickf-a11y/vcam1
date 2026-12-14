
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

@interface VCamFloatingButton : UIButton
@end

@implementation VCamFloatingButton

- (void)touchesMoved:(NSSet<UITouch *> *)touches
           withEvent:(UIEvent *)event {

    UITouch *touch = touches.anyObject;

    if (touch && self.superview) {
        CGPoint current = [touch locationInView:self.superview];
        CGPoint previous = [touch previousLocationInView:self.superview];

        CGPoint center = self.center;
        center.x += current.x - previous.x;
        center.y += current.y - previous.y;

        CGFloat halfW = self.bounds.size.width / 2.0;
        CGFloat halfH = self.bounds.size.height / 2.0;

        CGFloat maxX = self.superview.bounds.size.width - halfW;
        CGFloat maxY = self.superview.bounds.size.height - halfH;

        center.x = MAX(halfW, MIN(center.x, maxX));
        center.y = MAX(halfH, MIN(center.y, maxY));

        self.center = center;
    }

    [super touchesMoved:touches withEvent:event];
}

@end

@interface VCamInstaller : NSObject
+ (void)installButton;
@end

@implementation VCamInstaller

+ (void)installButton {

    dispatch_async(dispatch_get_main_queue(), ^{

        UIApplication *app = [UIApplication sharedApplication];
        UIWindow *targetWindow = nil;

        for (UIScene *scene in app.connectedScenes) {

            if (scene.activationState !=
                UISceneActivationStateForegroundActive) {
                continue;
            }

            if (![scene isKindOfClass:[UIWindowScene class]]) {
                continue;
            }

            UIWindowScene *ws = (UIWindowScene *)scene;

            for (UIWindow *window in ws.windows) {

                if ([window viewWithTag:20261214]) {
                    NSLog(@"[VCam] Button already exists");
                    return;
                }

                if (window.isKeyWindow &&
                    !window.hidden &&
                    window.alpha > 0) {
                    targetWindow = window;
                }
            }
        }

        if (!targetWindow) {
            NSLog(@"[VCam] No active key window");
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

        button.titleLabel.font =
            [UIFont boldSystemFontOfSize:15];

        [targetWindow addSubview:button];

        NSLog(@"[VCam] Button installed successfully");
    });
}

@end

%ctor {
    @autoreleasepool {

        NSLog(@"[VCam] Lifecycle test loaded");

        [[NSNotificationCenter defaultCenter]
         addObserverForName:UIApplicationDidBecomeActiveNotification
                     object:nil
                      queue:[NSOperationQueue mainQueue]
                 usingBlock:^(__unused NSNotification *notification) {

            dispatch_after(
                dispatch_time(DISPATCH_TIME_NOW,
                              (int64_t)(500 * NSEC_PER_MSEC)),
                dispatch_get_main_queue(), ^{
                    [VCamInstaller installButton];
                }
            );
        }];

        dispatch_after(
            dispatch_time(DISPATCH_TIME_NOW,
                          (int64_t)(1 * NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{
                [VCamInstaller installButton];
            }
        );
    }
}

