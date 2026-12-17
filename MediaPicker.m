#import "MediaPicker.h"
#import "MediaManager.h"
#import <PhotosUI/PhotosUI.h>
#import <objc/runtime.h>

@interface MediaPicker () <PHPickerViewControllerDelegate>
@end

@implementation MediaPicker

#pragma mark - Status Alert

+ (void)showStatus:(NSString *)message
    fromViewController:(UIViewController *)viewController {

    dispatch_async(dispatch_get_main_queue(), ^{

        if (!viewController) {
            NSLog(@"[VCam] %@", message);
            return;
        }

        UIViewController *top = viewController;

        while (top.presentedViewController) {
            top = top.presentedViewController;
        }

        UIAlertController *alert =
            [UIAlertController alertControllerWithTitle:@"VCam"
                                                message:message
                                         preferredStyle:UIAlertControllerStyleAlert];

        [alert addAction:
            [UIAlertAction actionWithTitle:@"确定"
                                     style:UIAlertActionStyleDefault
                                   handler:nil]];

        [top presentViewController:alert
                          animated:YES
                        completion:nil];
    });
}

#pragma mark - Open Video Picker

+ (void)presentFromViewController:(UIViewController *)viewController {

    if (!viewController) {
        NSLog(@"[VCam] Cannot present picker: view controller is nil");
        return;
    }

    dispatch_async(dispatch_get_main_queue(), ^{

        PHPickerConfiguration *configuration =
            [[PHPickerConfiguration alloc] init];

        configuration.filter = [PHPickerFilter videosFilter];
        configuration.selectionLimit = 1;

        MediaPicker *picker = [[MediaPicker alloc] init];

        PHPickerViewController *controller =
            [[PHPickerViewController alloc]
                initWithConfiguration:configuration];

        controller.delegate = picker;

        objc_setAssociatedObject(
            controller,
            "VCamMediaPicker",
            picker,
            OBJC_ASSOCIATION_RETAIN_NONATOMIC
        );

        UIViewController *top = viewController;

        while (top.presentedViewController) {
            top = top.presentedViewController;
        }

        NSLog(@"[VCam] Presenting video picker from %@",
              NSStringFromClass([top class]));

        [top presentViewController:controller
                           animated:YES
                         completion:nil];
    });
}

#pragma mark - Video Selection

- (void)picker:(PHPickerViewController *)picker
didFinishPicking:(NSArray<PHPickerResult *> *)results {

    UIViewController *presenter = picker.presentingViewController;

    [picker dismissViewControllerAnimated:YES completion:nil];

    PHPickerResult *result = results.firstObject;

    if (!result) {
        NSLog(@"[VCam] No video selected");
        return;
    }

    NSItemProvider *provider = result.itemProvider;

    if (![provider hasItemConformingToTypeIdentifier:@"public.movie"]) {
        [MediaPicker showStatus:@"选择的文件不是视频"
             fromViewController:presenter];
        return;
    }

    NSLog(@"[VCam] Video selected; requesting file representation");

    [provider loadFileRepresentationForTypeIdentifier:@"public.movie"
                                    completionHandler:
     ^(NSURL * _Nullable url, NSError * _Nullable error) {

        if (error || !url) {
            NSLog(@"[VCam] Video loading failed: %@", error);

            [MediaPicker showStatus:@"视频文件读取失败"
                 fromViewController:presenter];
            return;
        }

        NSURL *cacheDirectory =
            [[NSFileManager defaultManager]
             URLsForDirectory:NSCachesDirectory
             inDomains:NSUserDomainMask].firstObject;

        NSURL *destinationURL =
            [cacheDirectory URLByAppendingPathComponent:
             @"VCamSelectedVideo.mov"];

        NSFileManager *fileManager = [NSFileManager defaultManager];
        NSError *copyError = nil;

        [fileManager removeItemAtURL:destinationURL error:nil];

        BOOL copied =
            [fileManager copyItemAtURL:url
                                 toURL:destinationURL
                                 error:&copyError];

        if (!copied) {
            NSLog(@"[VCam] Video copy failed: %@", copyError);

            [MediaPicker showStatus:@"视频复制失败"
                 fromViewController:presenter];
            return;
        }

        NSLog(@"[VCam] Video copied: %@", destinationURL);

        MediaManager *manager = [MediaManager sharedManager];

        // 停止之前的播放，再加载新视频
        [manager stop];

        manager.loopPlayback = YES;

        [manager loadMediaFromURL:destinationURL
                       completion:^(BOOL success) {

            if (!success) {
                NSLog(@"[VCam] Video initialization failed");

                [MediaPicker showStatus:@"视频加载失败，请尝试其他视频"
                     fromViewController:presenter];
                return;
            }

            // 启动视频解码，供 CameraHook 获取 MP4 帧
            [manager start];

            NSLog(@"[VCam] Video loaded. Decoder started. size=%@",
                  NSStringFromCGSize(manager.videoSize));

            [MediaPicker showStatus:
                @"视频加载成功，已启动帧读取。\n\n请进入 TikTok 普通拍摄界面测试画面替换。"
                fromViewController:presenter];
        }];
    }];
}

@end
