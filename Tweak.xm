
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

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

    CGFloat halfWidth = CGRectGetWidth(self.bounds) / 2.0;
    CGFloat halfHeight = CGRectGetHeight(self.bounds) / 2.0;

    CGFloat maxX = CGRectGetWidth(self.superview.bounds) - halfWidth;
    CGFloat maxY = CGRectGetHeight(self.superview.bounds) - halfHeight;

    center.x = MAX(halfWidth, MIN(center.x, maxX));
    center.y = MAX(halfHeight, MIN(center.y, maxY));

    self.center = center;
}

@end

@interface VCamInstaller : NSObject
+ (void)installButton;
@end

@implementation VCamInstaller

+ (void)installButton {

    dispatch_async(dispatch_get_main_queue(), ^{

        UIApplication *application = [UIApplication sharedApplication];
        UIWindow *targetWindow = nil;

        for (UIScene *scene in application.connectedScenes) {

            if (scene.activationState != UISceneActivationStateForegroundActive) {
                continue;
            }

            if (![scene isKindOfClass:[UIWindowScene class]]) {
                continue;
            }

            UIWindowScene *windowScene = (UIWindowScene *)scene;

            for (UIWindow *window in windowScene.windows) {
                if (window.isKeyWindow && !window.hidden && window.alpha > 0) {
                    targetWindow = window;
                    break;
                }
            }

            if (targetWindow) {
                break;
            }
        }

        if (!targetWindow) {
            NSLog(@"[VCam] No active window");
            return;
        }

        if ([targetWindow viewWithTag:20261214]) {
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

        // 当前仅做按钮显示测试，不绑定视频选择功能。
        [targetWindow addSubview:button];

        NSLog(@"[VCam] Minimal test button installed");
    });
}

@end

%ctor {
    @autoreleasepool {
        NSLog(@"[VCam] Minimal test loaded");

        dispatch_async(dispatch_get_main_queue(), ^{
            [VCamInstaller installButton];
        });
    }
}

