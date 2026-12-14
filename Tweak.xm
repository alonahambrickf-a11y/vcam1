
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#import "MediaPicker.h"
#import "MediaManager.h"

@interface VCamEntry : NSObject
+ (void)openPicker;
@end

@implementation VCamEntry

+ (void)openPicker {
    dispatch_async(dispatch_get_main_queue(), ^{

        UIApplication *application =
            [UIApplication sharedApplication];

        UIWindow *keyWindow = nil;

        for (UIScene *scene in application.connectedScenes) {
            if (scene.activationState ==
                UISceneActivationStateForegroundActive &&
                [scene isKindOfClass:[UIWindowScene class]]) {

                UIWindowScene *windowScene =
                    (UIWindowScene *)scene;

                for (UIWindow *window in windowScene.windows) {
                    if (window.isKeyWindow) {
                        keyWindow = window;
                        break;
                    }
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

        [MediaPicker presentFromViewController:top];

        NSLog(@"[VCam] Media picker requested");
    });
}

@end

%ctor {
    @autoreleasepool {
        NSLog(@"[VCam] Loaded into TikTok");
    }
}
