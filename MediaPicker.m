
#import "MediaPicker.h"
#import <PhotosUI/PhotosUI.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface MediaPicker () <PHPickerViewControllerDelegate>
@property (nonatomic, weak) UIViewController *presentingController;
@end

@implementation MediaPicker

+ (void)presentFromViewController:(UIViewController *)viewController {
    if (!viewController) return;

    PHPickerConfiguration *configuration =
        [[PHPickerConfiguration alloc] init];

    configuration.filter = [PHPickerFilter videosFilter];
    configuration.selectionLimit = 1;

    MediaPicker *picker = [[MediaPicker alloc] init];
    picker.presentingController = viewController;

    PHPickerViewController *controller =
        [[PHPickerViewController alloc] initWithConfiguration:configuration];

    controller.delegate = picker;
    objc_setAssociatedObject(controller,
                             "VCamMediaPicker",
                             picker,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    [viewController presentViewController:controller
                                  animated:YES
                                completion:nil];
}

- (void)picker:(PHPickerViewController *)picker
didFinishPicking:(NSArray<PHPickerResult *> *)results {

    [picker dismissViewControllerAnimated:YES completion:nil];

    PHPickerResult *result = results.firstObject;
    if (!result) return;

    NSItemProvider *provider = result.itemProvider;

    if (![provider hasItemConformingToTypeIdentifier:@"public.movie"]) {
        NSLog(@"[VCam] Selected item is not a video");
        return;
    }

    [provider loadFileRepresentationForTypeIdentifier:@"public.movie"
                                    completionHandler:^(NSURL * _Nullable url,
                                                        NSError * _Nullable error) {
        if (error || !url) {
            NSLog(@"[VCam] Video loading failed: %@", error);
            return;
        }

        NSURL *sourceURL = url;

        NSURL *cacheDirectory =
            [[NSFileManager defaultManager]
             URLsForDirectory:NSCachesDirectory
             inDomains:NSUserDomainMask].firstObject;

        NSURL *destinationURL =
            [cacheDirectory URLByAppendingPathComponent:@"VCamSelectedVideo.mov"];

        NSError *copyError = nil;

        [[NSFileManager defaultManager]
         removeItemAtURL:destinationURL error:nil];

        BOOL copied =
            [[NSFileManager defaultManager]
             copyItemAtURL:sourceURL
             toURL:destinationURL
             error:&copyError];

        if (!copied) {
            NSLog(@"[VCam] Video copy failed: %@", copyError);
            return;
        }

        NSLog(@"[VCam] Selected video saved: %@", destinationURL.path);
    }];
}

@end
