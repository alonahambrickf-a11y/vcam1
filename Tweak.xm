
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "MediaPicker.h"

static NSInteger const VCamButtonTag = 20261214;

#pragma mark - VCam Entry

@interface VCamEntry : NSObject
+ (void)openPicker;
+ (void)openPickerFromButton:(UIButton *)sender;
@end

@implementation VCamEntry

+ (void)openPickerFromButton:(UIButton *)sender {
    [self openPicker];
}

+ (void)openPicker {

    dispatch_async(dispatch_get_main_queue(), ^{

        UIApplication *application =
            [UIApplication sharedApplication];

        UIWindow *keyWindow = nil;

        for (UIScene *scene in application.connectedScenes) {

            if (scene.activationState !=
                UISceneActivationStateForegroundActive) {
                continue;
            }

            if (![scene isKindOfClass:[UIWindowScene class]]) {
                continue;
            }

            UIWindowScene *windowScene =
                (UIWindowScene *)scene;

            for (UIWindow *window in windowScene.windows) {

                if (window.isKeyWindow &&
                    !window.hidden &&
                    window.alpha > 0.0) {

                    keyWindow = window;
                    break;
                }
            }

            if (keyWindow) {
                break;
            }
        }

        UIViewController *root =
            keyWindow.rootViewController;

        if (!root) {
            NSLog(@"[VCam] No active root view controller");
            return;
        }

        UIViewController *top = root;

        while (top.presentedViewController) {
            top = top.presentedViewController;
        }

        if (top.isBeingPresented ||
            top.isBeingDismissed) {
            NSLog(@"[VCam] View controller is transitioning");
            return;
        }

        [MediaPicker presentFromViewController:top];

        NSLog(@"[VCam] Media picker requested");
    });
}

@end

#pragma mark - Floating Button

@interface VCamFloatingButton : UIButton
@end

@implementation VCamFloatingButton

- (void)touchesMoved:(NSSet<UITouch *> *)touches
           withEvent:(UIEvent *)event {

    UITouch *touch = touches.anyObject;

    if (touch && self.superview) {

        CGPoint current =
            [touch locationInView:self.superview];

        CGPoint previous =
            [touch previousLocationInView:self.superview];

        CGPoint center = self.center;

        center.x += current.x - previous.x;
        center.y += current.y - previous.y;

        CGFloat halfW = CGRectGetWidth(self.bounds) / 2.0;
        CGFloat halfH = CGRectGetHeight(self.bounds) / 2.0;

        CGFloat maxX =
            CGRectGetWidth(self.superview.bounds) - halfW;

        CGFloat maxY =
            CGRectGetHeight(self.superview.bounds) - halfH;

        center.x = MAX(halfW, MIN(center.x, maxX));
        center.y = MAX(halfH, MIN(center.y, maxY));

        self.center = center;
    }

    [super touchesMoved:touches withEvent:event];
}

@end

#pragma mark - Installer

@interface VCamInstaller : NSObject

@property (nonatomic, strong) VCamFloatingButton *button;
@property (nonatomic, weak) UIWindow *installedWindow;

+ (instancetype)shared;
- (void)installButton;

@end

@implementation VCamInstaller

+ (instancetype)shared {

    static VCamInstaller *instance = nil;
    static dispatch_once_t onceToken;

    dispatch_once(&onceToken, ^{
        instance = [[VCamInstaller alloc] init];
    });

    return instance;
}

- (UIWindow *)activeKeyWindow {

    UIApplication *app =
        [UIApplication sharedApplication];

    for (UIScene *scene in app.connectedScenes) {

        if (![scene isKindOfClass:[UIWindowScene class]]) {
            continue;
        }

        if (scene.activationState !=
            UISceneActivationStateForegroundActive) {
            continue;
        }

        UIWindowScene *windowScene =
            (UIWindowScene *)scene;

        for (UIWindow *window in windowScene.windows) {

            if (window.isKeyWindow &&
                !window.hidden &&
                window.alpha > 0.0) {

                return window;
            }
        }
    }

    return nil;
}

- (void)installButton {

    if (![NSThread isMainThread]) {

        dispatch_async(dispatch_get_main_queue(), ^{
            [[VCamInstaller shared] installButton];
        });

        return;
    }

    UIWindow *targetWindow = [self activeKeyWindow];

    if (!targetWindow) {
        NSLog(@"[VCam] No active window");
        return;
    }

    UIView *existing =
        [targetWindow viewWithTag:VCamButtonTag];

    if (existing &&
        [existing isKindOfClass:[VCamFloatingButton class]]) {

        self.button = (VCamFloatingButton *)existing;
        self.installedWindow = targetWindow;

        NSLog(@"[VCam] Existing button retained");
        return;
    }

    if (self.button.superview) {
        [self.button removeFromSuperview];
    }

    VCamFloatingButton *button =
        [VCamFloatingButton buttonWithType:UIButtonTypeCustom];

    button.tag = VCamButtonTag;

    button.frame = CGRectMake(
        MAX(10.0, CGRectGetWidth(targetWindow.bounds) - 85.0),
        CGRectGetHeight(targetWindow.bounds) * 0.55,
        65.0,
        42.0
    );

    button.backgroundColor =
        [UIColor colorWithRed:0.10
                        green:0.45
                         blue:0.95
                        alpha:0.95];

    button.layer.cornerRadius = 12.0;
    button.clipsToBounds = YES;

    [button setTitle:@"VCam"
            forState:UIControlStateNormal];

    [button setTitleColor:UIColor.whiteColor
                 forState:UIControlStateNormal];

    button.titleLabel.font =
        [UIFont boldSystemFontOfSize:15.0];

    // 点击按钮：打开原有视频选择器
    [button addTarget:[VCamEntry class]
               action:@selector(openPickerFromButton:)
     forControlEvents:UIControlEventTouchUpInside];

    [targetWindow addSubview:button];

    self.button = button;
    self.installedWindow = targetWindow;

    NSLog(@"[VCam] Button installed with picker action");
}

@end

#pragma mark - Constructor

%ctor {
    @autoreleasepool {

        NSLog(@"[VCam] VCam loaded");

        dispatch_async(dispatch_get_main_queue(), ^{

            [[NSNotificationCenter defaultCenter]
             addObserverForName:UIApplicationDidBecomeActiveNotification
                         object:nil
                          queue:[NSOperationQueue mainQueue]
                     usingBlock:^(__unused NSNotification *notification) {

                [[VCamInstaller shared] installButton];
            }];

            [[VCamInstaller shared] installButton];
        });
    }
}
