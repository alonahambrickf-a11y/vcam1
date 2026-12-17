
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "MediaPicker.h"
#import "MediaManager.h"

void VCamSetVideoOpacity(float opacity);
float VCamGetVideoOpacity(void);

static NSInteger const VCamButtonTag = 20261214;
static BOOL VCamEnabled = NO;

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
        if (top.presentedViewController &&
            !top.presentedViewController.isBeingDismissed) {
            top = top.presentedViewController;
            continue;
        }

        if ([top isKindOfClass:[UINavigationController class]]) {
            UIViewController *visible =
                ((UINavigationController *)top).visibleViewController;
            if (visible && visible != top) {
                top = visible;
                continue;
            }
        }

        if ([top isKindOfClass:[UITabBarController class]]) {
            UIViewController *selected =
                ((UITabBarController *)top).selectedViewController;
            if (selected && selected != top) {
                top = selected;
                continue;
            }
        }

        if ([top isKindOfClass:[UISplitViewController class]]) {
            UIViewController *last =
                ((UISplitViewController *)top).viewControllers.lastObject;
            if (last && last != top) {
                top = last;
                continue;
            }
        }

        break;
    }

    return top;
}

static BOOL VCamHasPresentedController(UIViewController *root) {
    UIViewController *top = VCamTopViewController(root);
    return top.presentedViewController != nil &&
           !top.presentedViewController.isBeingDismissed;
}

#pragma mark - Opacity Controller

@interface VCamOpacityViewController : UIViewController

@property (nonatomic, strong) UISlider *opacitySlider;
@property (nonatomic, strong) UILabel *percentageLabel;

@end

@implementation VCamOpacityViewController

- (void)viewDidLoad {
    [super viewDidLoad];

    self.view.backgroundColor =
        [UIColor colorWithWhite:0.0 alpha:0.48];

    UIView *card = [[UIView alloc] init];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = UIColor.secondarySystemBackgroundColor;
    card.layer.cornerRadius = 18.0;
    card.clipsToBounds = YES;

    [self.view addSubview:card];

    UILabel *titleLabel = [[UILabel alloc] init];
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    titleLabel.text = @"视频透明度";
    titleLabel.font = [UIFont boldSystemFontOfSize:20.0];
    titleLabel.textAlignment = NSTextAlignmentCenter;
    titleLabel.textColor = UIColor.labelColor;

    [card addSubview:titleLabel];

    self.percentageLabel = [[UILabel alloc] init];
    self.percentageLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.percentageLabel.font = [UIFont boldSystemFontOfSize:34.0];
    self.percentageLabel.textAlignment = NSTextAlignmentCenter;
    self.percentageLabel.textColor = UIColor.systemBlueColor;

    [card addSubview:self.percentageLabel];

    self.opacitySlider = [[UISlider alloc] init];
    self.opacitySlider.translatesAutoresizingMaskIntoConstraints = NO;
    self.opacitySlider.minimumValue = 0.0f;
    self.opacitySlider.maximumValue = 100.0f;
    self.opacitySlider.minimumTrackTintColor = UIColor.systemBlueColor;
    self.opacitySlider.maximumTrackTintColor = UIColor.systemGray3Color;
    self.opacitySlider.continuous = YES;

    [self.opacitySlider addTarget:self
                           action:@selector(opacitySliderChanged:)
                 forControlEvents:UIControlEventValueChanged];

    [card addSubview:self.opacitySlider];

    UILabel *cameraLabel = [[UILabel alloc] init];
    cameraLabel.translatesAutoresizingMaskIntoConstraints = NO;
    cameraLabel.text = @"0%  原摄像头";
    cameraLabel.font = [UIFont systemFontOfSize:13.0];
    cameraLabel.textColor = UIColor.secondaryLabelColor;

    [card addSubview:cameraLabel];

    UILabel *videoLabel = [[UILabel alloc] init];
    videoLabel.translatesAutoresizingMaskIntoConstraints = NO;
    videoLabel.text = @"100%  完全显示视频";
    videoLabel.font = [UIFont systemFontOfSize:13.0];
    videoLabel.textAlignment = NSTextAlignmentRight;
    videoLabel.textColor = UIColor.secondaryLabelColor;

    [card addSubview:videoLabel];

    UIButton *doneButton = [UIButton buttonWithType:UIButtonTypeSystem];
    doneButton.translatesAutoresizingMaskIntoConstraints = NO;
    doneButton.backgroundColor = UIColor.systemBlueColor;
    doneButton.layer.cornerRadius = 10.0;
    [doneButton setTitle:@"完成" forState:UIControlStateNormal];
    [doneButton setTitleColor:UIColor.whiteColor
                     forState:UIControlStateNormal];
    doneButton.titleLabel.font =
        [UIFont boldSystemFontOfSize:16.0];

    [doneButton addTarget:self
                   action:@selector(closeOpacityPanel)
         forControlEvents:UIControlEventTouchUpInside];

    [card addSubview:doneButton];

    NSLayoutConstraint *cardWidth =
        [card.widthAnchor constraintEqualToConstant:310.0];
    cardWidth.priority = UILayoutPriorityDefaultHigh;

    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [card.widthAnchor constraintLessThanOrEqualToAnchor:
            self.view.safeAreaLayoutGuide.widthAnchor constant:-32.0],
        cardWidth,

        [titleLabel.topAnchor constraintEqualToAnchor:card.topAnchor constant:24.0],
        [titleLabel.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16.0],
        [titleLabel.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16.0],

        [self.percentageLabel.topAnchor constraintEqualToAnchor:titleLabel.bottomAnchor constant:18.0],
        [self.percentageLabel.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16.0],
        [self.percentageLabel.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16.0],

        [self.opacitySlider.topAnchor constraintEqualToAnchor:self.percentageLabel.bottomAnchor constant:18.0],
        [self.opacitySlider.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:22.0],
        [self.opacitySlider.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-22.0],

        [cameraLabel.topAnchor constraintEqualToAnchor:self.opacitySlider.bottomAnchor constant:8.0],
        [cameraLabel.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20.0],

        [videoLabel.centerYAnchor constraintEqualToAnchor:cameraLabel.centerYAnchor],
        [videoLabel.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-20.0],

        [doneButton.topAnchor constraintEqualToAnchor:cameraLabel.bottomAnchor constant:22.0],
        [doneButton.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20.0],
        [doneButton.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-20.0],
        [doneButton.heightAnchor constraintEqualToConstant:44.0],
        [doneButton.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-20.0]
    ]];

    float currentOpacity = VCamGetVideoOpacity();
    self.opacitySlider.value = currentOpacity * 100.0f;

    [self updatePercentageLabel];
}

- (void)opacitySliderChanged:(UISlider *)slider {
    float opacity = slider.value / 100.0f;

    VCamSetVideoOpacity(opacity);

    [self updatePercentageLabel];
}

- (void)updatePercentageLabel {
    NSInteger percentage =
        (NSInteger)roundf(self.opacitySlider.value);

    self.percentageLabel.text =
        [NSString stringWithFormat:@"%ld%%", (long)percentage];
}

- (void)closeOpacityPanel {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

@end

#pragma mark - Entry

@interface VCamEntry : NSObject

+ (void)openControlPanel;
+ (void)openPicker;
+ (void)openPickerFromButton:(UIButton *)sender;
+ (void)openOpacityControl;

+ (void)showMessage:(NSString *)message
              title:(NSString *)title
     fromController:(UIViewController *)controller;

@end

@implementation VCamEntry

+ (void)showMessage:(NSString *)message
              title:(NSString *)title
     fromController:(UIViewController *)controller {

    if (!controller) return;

    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:title
                                            message:message
                                     preferredStyle:UIAlertControllerStyleAlert];

    [alert addAction:
        [UIAlertAction actionWithTitle:@"知道了"
                                 style:UIAlertActionStyleDefault
                               handler:nil]];

    [controller presentViewController:alert animated:YES completion:nil];
}

+ (void)openPickerFromButton:(UIButton *)sender {
    [self openControlPanel];
}

+ (void)openOpacityControl {
    dispatch_after(
        dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
        dispatch_get_main_queue(),
        ^{
            UIApplication *app = [UIApplication sharedApplication];
            UIWindow *keyWindow = nil;

            for (UIScene *scene in app.connectedScenes) {
                if (scene.activationState !=
                    UISceneActivationStateForegroundActive) {
                    continue;
                }

                if (![scene isKindOfClass:[UIWindowScene class]]) {
                    continue;
                }

                for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                    if (window.isKeyWindow &&
                        !window.hidden &&
                        window.alpha > 0) {
                        keyWindow = window;
                        break;
                    }
                }

                if (keyWindow) break;
            }

            UIViewController *top =
                VCamTopViewController(keyWindow.rootViewController);

            if (!top || !top.view.window ||
                top.isBeingPresented ||
                top.isBeingDismissed ||
                top.presentedViewController) {
                NSLog(@"[VCam] Opacity panel presenter unavailable");
                return;
            }

            VCamOpacityViewController *controller =
                [[VCamOpacityViewController alloc] init];

            controller.modalPresentationStyle =
                UIModalPresentationOverFullScreen;

            controller.modalTransitionStyle =
                UIModalTransitionStyleCrossDissolve;

            [top presentViewController:controller
                              animated:YES
                            completion:nil];
        }
    );
}

+ (void)openControlPanel {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIApplication *app = [UIApplication sharedApplication];
        UIWindow *keyWindow = nil;

        for (UIScene *scene in app.connectedScenes) {
            if (scene.activationState !=
                UISceneActivationStateForegroundActive) {
                continue;
            }

            if (![scene isKindOfClass:[UIWindowScene class]]) {
                continue;
            }

            for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                if (window.isKeyWindow &&
                    !window.hidden &&
                    window.alpha > 0) {
                    keyWindow = window;
                    break;
                }
            }

            if (keyWindow) break;
        }

        if (!keyWindow) {
            NSLog(@"[VCam] Control panel: no active key window");
            return;
        }

        UIViewController *root = keyWindow.rootViewController;
        UIViewController *top = VCamTopViewController(root);

        if (!top || !top.view.window ||
            top.isBeingPresented ||
            top.isBeingDismissed ||
            top.presentedViewController) {
            NSLog(@"[VCam] Control panel presenter unavailable");
            return;
        }

        MediaManager *manager = [MediaManager sharedManager];

        NSString *status =
            VCamEnabled ? @"VCam 已启用" : @"VCam 已禁用";

        NSString *modeText = @"黑屏";

        if (manager.mode == VCamModeVideo) {
            modeText = @"视频";
        } else if (manager.mode == VCamModePhoto) {
            modeText = @"图片";
        }

        NSString *message =
            [NSString stringWithFormat:
                @"当前状态：%@\n当前画面模式：%@\n\n请选择画面来源。",
                status, modeText];

        UIAlertController *panel =
            [UIAlertController alertControllerWithTitle:@"VCam 画面控制中心"
                                                message:message
                                         preferredStyle:UIAlertControllerStyleActionSheet];

        // 1. 选择视频
        [panel addAction:
            [UIAlertAction actionWithTitle:@"选择视频（MP4）"
                                     style:UIAlertActionStyleDefault
                                   handler:^(__unused UIAlertAction *action) {

            VCamEnabled = YES;
            NSLog(@"[VCam] Video source selected");

            [self openPicker];
        }]];

        // 2. 视频透明度
        [panel addAction:
            [UIAlertAction actionWithTitle:
                [NSString stringWithFormat:@"视频透明度（%.0f%%）",
                    VCamGetVideoOpacity() * 100.0f]
                                     style:UIAlertActionStyleDefault
                                   handler:^(__unused UIAlertAction *action) {

            [self openOpacityControl];
        }]];

        // 3. 原摄像头
        [panel addAction:
            [UIAlertAction actionWithTitle:@"原摄像头（禁用 VCam）"
                                     style:UIAlertActionStyleDefault
                                   handler:^(__unused UIAlertAction *action) {

            VCamEnabled = NO;

            [manager stop];

            NSLog(@"[VCam] Virtual camera disabled");

            [self showMessage:
                @"VCam 已禁用。\n\n当前代码已关闭 VCam 帧输出和本机视频播放。\n原摄像头恢复到 TikTok 的实际画面，还需要后续接入摄像头采集接口。"
                       title:@"原摄像头模式"
              fromController:top];
        }]];

        // 4. 黑屏
        [panel addAction:
            [UIAlertAction actionWithTitle:@"黑屏画面"
                                     style:UIAlertActionStyleDefault
                                   handler:^(__unused UIAlertAction *action) {

            VCamEnabled = YES;

            [manager stop];
            manager.mode = VCamModeBlack;

            NSLog(@"[VCam] Black screen mode selected");

            [self showMessage:
                @"已选择黑屏模式。\n\n当前已设置 VCam 画面状态；真正输出黑屏到 TikTok，还需要接入摄像头采集接口。"
                       title:@"黑屏模式"
              fromController:top];
        }]];

        // 5. 图片入口
        [panel addAction:
            [UIAlertAction actionWithTitle:@"静态图片（开发中）"
                                     style:UIAlertActionStyleDefault
                                   handler:^(__unused UIAlertAction *action) {

            VCamEnabled = YES;

            [self showMessage:
                @"静态图片入口已预留。\n\n下一阶段将增加图片选择、图片解码和视频帧格式转换。"
                       title:@"图片模式"
              fromController:top];
        }]];

        // 6. 启用 VCam
        [panel addAction:
            [UIAlertAction actionWithTitle:@"启用 VCam"
                                     style:UIAlertActionStyleDefault
                                   handler:^(__unused UIAlertAction *action) {

            VCamEnabled = YES;

            NSLog(@"[VCam] Virtual camera enabled");

            [self showMessage:
                @"VCam 已启用。\n\n当前会保留已经选择的画面模式。实际替换 TikTok 摄像头输出需要后续完成采集接口接入。"
                       title:@"VCam 已启用"
              fromController:top];
        }]];

        [panel addAction:
            [UIAlertAction actionWithTitle:@"关闭菜单"
                                     style:UIAlertActionStyleCancel
                                   handler:nil]];

        // iPad 弹出菜单兼容
        UIPopoverPresentationController *popover =
            panel.popoverPresentationController;

        if (popover) {
            popover.sourceView = keyWindow;
            popover.sourceRect =
                CGRectMake(CGRectGetMidX(keyWindow.bounds),
                           CGRectGetMidY(keyWindow.bounds),
                           1, 1);
        }

        NSLog(@"[VCam] Presenting control panel");

        [top presentViewController:panel
                          animated:YES
                        completion:nil];
    });
}

+ (void)openPicker {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIApplication *app = [UIApplication sharedApplication];
        UIWindow *keyWindow = nil;

        for (UIScene *scene in app.connectedScenes) {
            if (scene.activationState !=
                UISceneActivationStateForegroundActive) {
                continue;
            }

            if (![scene isKindOfClass:[UIWindowScene class]]) {
                continue;
            }

            for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                if (window.isKeyWindow &&
                    !window.hidden &&
                    window.alpha > 0) {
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

        UIView *floatingButton =
            [keyWindow viewWithTag:VCamButtonTag];

        floatingButton.hidden = YES;

        UIViewController *top = VCamTopViewController(root);

        if (!top || !top.view.window) {
            NSLog(@"[VCam] No visible presenter for video picker");
            floatingButton.hidden = NO;
            return;
        }

        if (top.isBeingPresented ||
            top.isBeingDismissed ||
            top.presentedViewController) {

            NSLog(@"[VCam] Picker presenter is busy");
            floatingButton.hidden = NO;
            return;
        }

        NSLog(@"[VCam] Presenting video picker");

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
          self.superview ?
          NSStringFromClass([self.superview class]) : @"nil");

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

        if (scene.activationState !=
            UISceneActivationStateForegroundActive) {
            continue;
        }

        UIWindowScene *windowScene = (UIWindowScene *)scene;

        for (UIWindow *window in windowScene.windows) {
            if (window.isKeyWindow &&
                !window.hidden &&
                window.alpha > 0) {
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

    if (VCamHasPresentedController(targetWindow.rootViewController)) {
        UIView *activeButton =
            [targetWindow viewWithTag:VCamButtonTag];

        activeButton.hidden = YES;
        return;
    }

    UIView *existing =
        [targetWindow viewWithTag:VCamButtonTag];

    if ([existing isKindOfClass:[VCamFloatingButton class]]) {
        self.button = (VCamFloatingButton *)existing;
        self.installedWindow = targetWindow;
    }

    if (self.button &&
        self.button.superview == targetWindow) {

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
        [UIColor colorWithRed:0.10
                        green:0.45
                         blue:0.95
                        alpha:0.95];

    button.layer.cornerRadius = 12.0;
    button.clipsToBounds = YES;
    button.layer.zPosition = 0.0;

    [button setTitle:@"VCam" forState:UIControlStateNormal];

    [button setTitleColor:UIColor.whiteColor
                 forState:UIControlStateNormal];

    button.titleLabel.font =
        [UIFont boldSystemFontOfSize:15.0];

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

    if (self.watchdogTimer) return;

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
        NSLog(@"[VCam] Control panel with opacity slider loaded");

        // 默认 100%：完全显示 MP4。
        VCamSetVideoOpacity(1.0f);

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

            [center addObserverForName:
                UIApplicationDidBecomeActiveNotification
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
