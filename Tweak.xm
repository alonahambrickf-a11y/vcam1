
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "MediaPicker.h"

static NSInteger const VCamButtonTag = 20261214;

#pragma mark - Diagnostics

static void VCamLogWindow(NSString *event, UIWindow *window) {
    if (!window) {
        NSLog(@"[VCam-DIAG] %@ window=nil", event);
        return;
    }

    NSLog(@"[VCam-DIAG] %@ window=%p class=%@ key=%d hidden=%d alpha=%.2f level=%.1f",
          event, window, NSStringFromClass([window class]),
          window.isKeyWindow, window.hidden, window.alpha,
          window.windowLevel);
}

static void VCamLogStack(NSString *event) {
    NSLog(@"[VCam-DIAG] %@ stack:\n%@",
          event,
          [NSThread.callStackSymbols componentsJoinedByString:@"\n"]);
}


static UIViewController *VCamTopViewController(UIViewController *root) {
    UIViewController *top = root;
    if (!top) return nil;

    while (YES) {
        if (top.presentedViewController && !top.presentedViewController.isBeingDismissed) {
            top = top.presentedViewController;
            continue;
        }

        if ([top isKindOfClass:[UINavigationController class]]) {
            UIViewController *visible = ((UINavigationController *)top).visibleViewController;
            if (visible && visible != top) { top = visible; continue; }
        }

        if ([top isKindOfClass:[UITabBarController class]]) {
            UIViewController *selected = ((UITabBarController *)top).selectedViewController;
            if (selected && selected != top) { top = selected; continue; }
        }

        if ([top isKindOfClass:[UISplitViewController class]]) {
            UIViewController *last = ((UISplitViewController *)top).viewControllers.lastObject;
            if (last && last != top) { top = last; continue; }
        }

        break;
    }

    return top;
}

static BOOL VCamHasPresentedController(UIViewController *root) {
    UIViewController *cursor = root;
    while (cursor) {
        UIViewController *presented = cursor.presentedViewController;
        if (!presented || presented.isBeingDismissed) return NO;
        return YES;
    }
    return NO;
}

#pragma mark - Entry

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
        UIApplication *app = [UIApplication sharedApplication];
        UIWindow *keyWindow = nil;

        for (UIScene *scene in app.connectedScenes) {
            if (scene.activationState != UISceneActivationStateForegroundActive) continue;
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;

            for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                if (window.isKeyWindow && !window.hidden && window.alpha > 0) {
                    keyWindow = window;
                    break;
                }
            }
            if (keyWindow) break;
        }

        UIViewController *root = keyWindow.rootViewController;
        if (!root) {
            NSLog(@"[VCam] No active root view controller");
            return;
        }

        UIView *floatingButton = [keyWindow viewWithTag:VCamButtonTag];
        floatingButton.hidden = YES;

        UIViewController *top = VCamTopViewController(root);
        if (!top || !top.view.window) {
            NSLog(@"[VCam] No visible presenter for video picker");
            floatingButton.hidden = NO;
            return;
        }

        if (top.isBeingPresented || top.isBeingDismissed || top.presentedViewController) {
            NSLog(@"[VCam] Presenter is busy: %@", NSStringFromClass([top class]));
            floatingButton.hidden = NO;
            return;
        }

        NSLog(@"[VCam] Presenting picker from %@", NSStringFromClass([top class]));
        [MediaPicker presentFromViewController:top];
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
        CGPoint current = [touch locationInView:self.superview];
        CGPoint previous = [touch previousLocationInView:self.superview];
        CGPoint center = self.center;

        center.x += current.x - previous.x;
        center.y += current.y - previous.y;

        CGFloat halfW = CGRectGetWidth(self.bounds) / 2.0;
        CGFloat halfH = CGRectGetHeight(self.bounds) / 2.0;
        CGFloat maxX = CGRectGetWidth(self.superview.bounds) - halfW;
        CGFloat maxY = CGRectGetHeight(self.superview.bounds) - halfH;

        center.x = MAX(halfW, MIN(center.x, maxX));
        center.y = MAX(halfH, MIN(center.y, maxY));

        self.center = center;
    }

    [super touchesMoved:touches withEvent:event];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    VCamLogWindow(@"BUTTON didMoveToWindow", self.window);

    if (!self.window) {
        VCamLogStack(@"BUTTON LOST WINDOW");
    }
}

- (void)didMoveToSuperview {
    [super didMoveToSuperview];

    NSLog(@"[VCam-DIAG] BUTTON superview=%@",
          self.superview ? NSStringFromClass([self.superview class]) : @"nil");

    if (!self.superview) {
        VCamLogStack(@"BUTTON LOST SUPERVIEW");
    }
}

- (void)removeFromSuperview {
    NSLog(@"[VCam-DIAG] BUTTON removeFromSuperview called");
    VCamLogStack(@"BUTTON REMOVE CALL");
    [super removeFromSuperview];
}

- (void)setHidden:(BOOL)hidden {
    if (hidden) {
        NSLog(@"[VCam-DIAG] BUTTON hidden=YES");
        VCamLogStack(@"BUTTON HIDDEN");
    }
    [super setHidden:hidden];
}

- (void)setAlpha:(CGFloat)alpha {
    if (alpha <= 0.01) {
        NSLog(@"[VCam-DIAG] BUTTON alpha=%.3f", alpha);
        VCamLogStack(@"BUTTON ALPHA ZERO");
    }
    [super setAlpha:alpha];
}

- (void)dealloc {
    NSLog(@"[VCam-DIAG] BUTTON DEALLOCATED");
}

@end

#pragma mark - Installer

@interface VCamInstaller : NSObject

@property (nonatomic, strong) VCamFloatingButton *button;
@property (nonatomic, weak) UIWindow *installedWindow;
@property (nonatomic, strong) NSTimer *watchdogTimer;

+ (instancetype)shared;
- (void)installButton;
- (void)startWatchdog;

@end

@implementation VCamInstaller

+ (instancetype)shared {
    static VCamInstaller *instance;
    static dispatch_once_t onceToken;

    dispatch_once(&onceToken, ^{
        instance = [[VCamInstaller alloc] init];
    });

    return instance;
}

- (UIWindow *)activeKeyWindow {
    UIApplication *app = [UIApplication sharedApplication];

    for (UIScene *scene in app.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        if (scene.activationState != UISceneActivationStateForegroundActive) continue;

        UIWindowScene *windowScene = (UIWindowScene *)scene;

        for (UIWindow *window in windowScene.windows) {
            if (window.isKeyWindow && !window.hidden && window.alpha > 0) {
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
        NSLog(@"[VCam-DIAG] No active key window");
        return;
    }

    VCamLogWindow(@"INSTALL TARGET", targetWindow);

    // Do not force the floating button above a presented controller such as PHPicker.
    if (VCamHasPresentedController(targetWindow.rootViewController)) {
        UIView *activeButton = [targetWindow viewWithTag:VCamButtonTag];
        activeButton.hidden = YES;
        return;
    }

    UIView *existing = [targetWindow viewWithTag:VCamButtonTag];

    if ([existing isKindOfClass:[VCamFloatingButton class]]) {
        self.button = (VCamFloatingButton *)existing;
        self.installedWindow = targetWindow;
    }

    if (self.button && self.button.superview == targetWindow) {
        self.button.hidden = NO;
        self.button.alpha = 1.0;
        self.button.layer.zPosition = 0.0;
        [targetWindow bringSubviewToFront:self.button];
        self.installedWindow = targetWindow;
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
        [UIColor colorWithRed:0.10 green:0.45 blue:0.95 alpha:0.95];

    button.layer.cornerRadius = 12.0;
    button.clipsToBounds = YES;
    button.layer.zPosition = 0.0;

    [button setTitle:@"VCam" forState:UIControlStateNormal];
    [button setTitleColor:UIColor.whiteColor
                 forState:UIControlStateNormal];

    button.titleLabel.font = [UIFont boldSystemFontOfSize:15.0];

    [button addTarget:[VCamEntry class]
               action:@selector(openPickerFromButton:)
     forControlEvents:UIControlEventTouchUpInside];

    [targetWindow addSubview:button];
    [targetWindow bringSubviewToFront:button];

    self.button = button;
    self.installedWindow = targetWindow;

    NSLog(@"[VCam-DIAG] Button installed/recovered");
    VCamLogWindow(@"BUTTON INSTALLED IN", button.window);
}

- (void)startWatchdog {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[VCamInstaller shared] startWatchdog];
        });
        return;
    }

    if (self.watchdogTimer) {
        return;
    }

    __weak typeof(self) weakSelf = self;

    self.watchdogTimer =
        [NSTimer scheduledTimerWithTimeInterval:1.0
                                        repeats:YES
                                          block:^(__unused NSTimer *timer) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;

        UIApplicationState state =
            [UIApplication sharedApplication].applicationState;

        if (state != UIApplicationStateActive) return;

        UIWindow *target = [strongSelf activeKeyWindow];

        if (!target) return;

        // A modal picker must stay above the floating button. Hide the button
        // while any controller is presented; it will be restored after dismissal.
        if (VCamHasPresentedController(target.rootViewController)) {
            strongSelf.button.hidden = YES;
            return;
        }

        if (!strongSelf.button ||
            strongSelf.button.superview != target ||
            strongSelf.button.hidden ||
            strongSelf.button.alpha <= 0.01) {

            NSLog(@"[VCam-DIAG] Watchdog detected missing button");
            [strongSelf installButton];
        } else {
            // TikTok may add new views above the button after launch.
            // Reassert the button's front position within the active key window.
            strongSelf.button.layer.zPosition = 0.0;
            [target bringSubviewToFront:strongSelf.button];
        }
    }];

    NSLog(@"[VCam-DIAG] Button watchdog started");
}

@end

#pragma mark - Constructor

%ctor {
    @autoreleasepool {
        NSLog(@"[VCam-DIAG] Watchdog build loaded");

        dispatch_async(dispatch_get_main_queue(), ^{
            NSNotificationCenter *center =
                [NSNotificationCenter defaultCenter];

            NSArray *names = @[
                UIWindowDidBecomeKeyNotification,
                UIWindowDidResignKeyNotification,
                UIWindowDidBecomeHiddenNotification,
                UIWindowDidBecomeVisibleNotification
            ];

            for (NSNotificationName name in names) {
                [center addObserverForName:name
                                    object:nil
                                     queue:[NSOperationQueue mainQueue]
                                usingBlock:^(NSNotification *notification) {
                    VCamLogWindow(notification.name,
                                  (UIWindow *)notification.object);

                    [[VCamInstaller shared] installButton];
                }];
            }

            [center addObserverForName:UIApplicationDidBecomeActiveNotification
                                object:nil
                                 queue:[NSOperationQueue mainQueue]
                            usingBlock:^(__unused NSNotification *notification) {
                NSLog(@"[VCam-DIAG] Application became active");
                [[VCamInstaller shared] installButton];
            }];

            [[VCamInstaller shared] installButton];
            [[VCamInstaller shared] startWatchdog];
        });
    }
}
