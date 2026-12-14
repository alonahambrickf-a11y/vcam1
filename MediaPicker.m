
#import "MediaPicker.h"
#import "MediaManager.h"
#import <PhotosUI/PhotosUI.h>
#import <objc/runtime.h>

@interface MediaPicker () <PHPickerViewControllerDelegate>
@end

@implementation MediaPicker

+ (void)presentFromViewController:(UIViewController *)viewController {
    if (!viewController) {
        return;
    }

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

    [viewController presentViewController:controller
                                 animated:YES
                               completion:nil];
}

- (void)picker:(PHPickerViewController *)picker
didFinishPicking:(NSArray<PHPickerResult *> *)results {

    [picker dismissViewControllerAnimated:YES completion:nil];

    PHPickerResult *result = results.firstObject;

    if (!result) {
        NSLog(@"[VCam] No video selected");
        return;
    }

    NSItemProvider *provider = result.itemProvider;

    if (![provider hasItemConformingToTypeIdentifier:@"public.movie"]) {
        NSLog(@"[VCam] Selected item is not a video");
        return;
    }

    [provider loadFileRepresentationForTypeIdentifier:@"public.movie"
                                    completionHandler:
     ^(NSURL * _Nullable url, NSError * _Nullable error) {

        if (error || !url) {
            NSLog(@"[VCam] Video loading failed: %@", error);
            return;
        }

        NSURL *cacheDirectory =
            [[NSFileManager defaultManager]
             URLsForDirectory:NSCachesDirectory
             inDomains:NSUserDomainMask].firstObject;

        NSURL *destinationURL =
            [cacheDirectory URLByAppendingPathComponent:
             @"VCamSelectedVideo.mov"];

        NSFileManager *fileManager =
            [NSFileManager defaultManager];

        NSError *copyError = nil;

        [fileManager removeItemAtURL:destinationURL
                               error:nil];

        BOOL copied =
            [fileManager copyItemAtURL:url
                                 toURL:destinationURL
                                 error:&copyError];

        if (!copied) {
            NSLog(@"[VCam] Video copy failed: %@", copyError);
            return;
        }

        MediaManager *manager = [MediaManager sharedManager];

        manager.loopPlayback = YES;

        [manager loadMediaFromURL:destinationURL
                       completion:^(BOOL success) {

            if (!success) {
                NSLog(@"[VCam] Video initialization failed");
                return;
            }

            [manager start];

            NSLog(@"[VCam] Video playback is ready: %@",
                  destinationURL.path);
        }];
    }];
}

@end



