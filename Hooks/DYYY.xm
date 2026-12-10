//
//  DYYY
//
//  Copyright (c) 2024 huami. All rights reserved.
//  Channel: @huamidev
//  Created on: 2024/10/04
//
#import <QuartzCore/QuartzCore.h>
#import "DYYYTargets.h"
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <float.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <syslog.h>

#import "AwemeHeaders.h"
#import "DYYYShared.h"
#import "DYYYCommentPlaybackCoordinator.h"
#import "DYYYHideMessageAndMinePageHooks.h"
#import "DYYYExactInteractionCountHooks.h"

#import "CityManager.h"
#import "DYYYBottomAlertView.h"
#import "DYYYManager.h"

#import "AWMSafeDispatchTimer.h"
#import "DYYYConstants.h"
#import "DYYYFloatClearButton.h"
#import "DYYYFloatSpeedButton.h"
#import "DYYYSettingViewController.h"
#import "DYYYToast.h"
#import "DYYYUtils.h"
#import "DYYYSettingsHelper.h"
#import "DYYYFullscreenCoordinator.h"
#import "DYYYCommentBlurCoordinator.h"
#import "DYYYFloatingButtonCoordinator.h"
#import "DYYYClassRegistry.h"
#import "DYYYDiagnosticsOverlay.h"

static CGFloat gStartY = 0.0;
static CGFloat gStartVal = 0.0;
static DYEdgeMode gMode = DYEdgeModeNone;
static __weak UICollectionView *gFeedCV = nil;

static const CGFloat kInvalidAlpha = -1.0;
static const CGFloat kInvalidHeight = -1.0;
static const NSUInteger kDYYYPOIAnchorType = 2;
static CGFloat gGlobalTransparency = kInvalidAlpha;
static CGFloat gCurrentTabBarHeight = kInvalidHeight;
static CGFloat originalTabBarHeight = kInvalidHeight;
static NSString *const kDYYYGlobalTransparencyKey = @"DYYYGlobalTransparency";
static NSString *const kDYYYGlobalTransparencyDidChangeNotification = @"DYYYGlobalTransparencyDidChangeNotification";
static char kDYYYGlobalTransparencyBaseAlphaKey;
static NSInteger dyyyGlobalTransparencyMutationDepth = 0;

static void updateGlobalTransparencyCache() {
    NSString *transparentValue = DYYYGetString(kDYYYGlobalTransparencyKey);
    if (transparentValue.length > 0) {
        float alphaValue;
        NSScanner *scanner = [NSScanner scannerWithString:transparentValue];
        if ([scanner scanFloat:&alphaValue] && scanner.isAtEnd) {
            gGlobalTransparency = MIN(MAX(alphaValue, 0.0), 1.0);
            return;
        }
    }
    gGlobalTransparency = kInvalidAlpha;
}

static NSDictionary<NSString *, NSString *> *DYYYTopTabTitleMapping(void) {
    static NSString *cachedRawValue = nil;
    static NSDictionary<NSString *, NSString *> *cachedMapping = nil;

    NSString *currentValue = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYModifyTopTabText"];
    BOOL rawValueChanged = (cachedRawValue != currentValue) && ![cachedRawValue isEqualToString:currentValue];

    if (!rawValueChanged) {
        return cachedMapping;
    }

    cachedRawValue = [currentValue copy];

    if (currentValue.length == 0) {
        cachedMapping = nil;
        return nil;
    }

    NSMutableDictionary<NSString *, NSString *> *mapping = [NSMutableDictionary dictionary];
    NSArray<NSString *> *titlePairs = [currentValue componentsSeparatedByString:@"#"];
    NSCharacterSet *whitespace = [NSCharacterSet whitespaceAndNewlineCharacterSet];

    for (NSString *pair in titlePairs) {
        NSArray<NSString *> *components = [pair componentsSeparatedByString:@"="];
        if (components.count != 2) {
            continue;
        }

        NSString *originalTitle = [components[0] stringByTrimmingCharactersInSet:whitespace];
        NSString *newTitle = [components[1] stringByTrimmingCharactersInSet:whitespace];

        if (originalTitle.length == 0 || newTitle.length == 0) {
            continue;
        }

        mapping[originalTitle] = newTitle;
    }

    cachedMapping = mapping.count > 0 ? [mapping copy] : nil;
    return cachedMapping;
}

static NSString *DYYYCustomAssetsDirectory(void) {
    static NSString *customDirectory = nil;
    static dispatch_once_t onceToken;

    dispatch_once(&onceToken, ^{
      NSString *documentsPath = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
      customDirectory = [documentsPath stringByAppendingPathComponent:@"DYYY"];
      [[NSFileManager defaultManager] createDirectoryAtPath:customDirectory withIntermediateDirectories:YES attributes:nil error:nil];
    });

    return customDirectory;
}

static NSString *DYYYCustomIconFileNameForButtonName(NSString *nameString) {
    if (nameString.length == 0) {
        return nil;
    }

    static NSDictionary<NSString *, NSString *> *prefixMapping = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
      prefixMapping = @{
          @"icon_home_like_after" : @"like_after.png",
          @"icon_home_like_before" : @"like_before.png",
          @"icon_home_comment" : @"comment.png",
          @"icon_home_unfavorite" : @"unfavorite.png",
          @"icon_home_favorite" : @"favorite.png",
          @"iconHomeShareRight" : @"share.png"
      };
    });

    for (NSString *prefix in prefixMapping) {
        if ([nameString hasPrefix:prefix]) {
            return prefixMapping[prefix];
        }
    }

    if ([nameString containsString:@"_comment"]) {
        return @"comment.png";
    }
    if ([nameString containsString:@"_like"]) {
        BOOL isLikedState = [nameString containsString:@"_after"] || [nameString containsString:@"_liked"];
        return isLikedState ? @"like_after.png" : @"like_before.png";
    }
    if ([nameString containsString:@"_collect"]) {
        return @"unfavorite.png";
    }
    if ([nameString containsString:@"_share"]) {
        return @"share.png";
    }

    return nil;
}

UIImage *DYYYLoadCustomImage(NSString *fileName, CGSize targetSize) {
    if (fileName.length == 0) {
        return nil;
    }

    static NSCache<NSString *, UIImage *> *imageCache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
      imageCache = [[NSCache alloc] init];
      imageCache.name = @"com.dyyy.customIcons.cache";
    });

    NSString *cacheKey = (targetSize.width > 0.0 && targetSize.height > 0.0) ? [NSString stringWithFormat:@"%@_%0.1f_%0.1f", fileName, targetSize.width, targetSize.height] : fileName;

    UIImage *cachedImage = [imageCache objectForKey:cacheKey];
    if (cachedImage) {
        return cachedImage;
    }

    NSString *fullPath = [DYYYCustomAssetsDirectory() stringByAppendingPathComponent:fileName];
    UIImage *sourceImage = [UIImage imageWithContentsOfFile:fullPath];
    if (!sourceImage) {
        return nil;
    }

    if (targetSize.width <= 0.0 || targetSize.height <= 0.0) {
        [imageCache setObject:sourceImage forKey:cacheKey];
        return sourceImage;
    }

    CGSize originalSize = sourceImage.size;
    if (originalSize.width <= 0.0 || originalSize.height <= 0.0) {
        return sourceImage;
    }

    CGFloat widthScale = targetSize.width / originalSize.width;
    CGFloat heightScale = targetSize.height / originalSize.height;
    CGFloat scale = fmin(widthScale, heightScale);

    if (fabs(1.0 - scale) <= FLT_EPSILON) {
        [imageCache setObject:sourceImage forKey:cacheKey];
        return sourceImage;
    }

    CGSize newSize = CGSizeMake(originalSize.width * scale, originalSize.height * scale);
    UIGraphicsBeginImageContextWithOptions(newSize, NO, 0.0);
    [sourceImage drawInRect:CGRectMake(0, 0, newSize.width, newSize.height)];
    UIImage *resizedImage = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    UIImage *resultImage = resizedImage ?: sourceImage;
    [imageCache setObject:resultImage forKey:cacheKey];
    return resultImage;
}

static BOOL DYYYShouldHandleSpeedFeatures(void) {
    if ([[NSUserDefaults standardUserDefaults] boolForKey:@"DYYYEnableFloatSpeedButton"]) {
        return YES;
    }

    float defaultSpeed = [[NSUserDefaults standardUserDefaults] floatForKey:@"DYYYDefaultSpeed"];
    if (defaultSpeed <= 0.0f) {
        return NO;
    }

    return fabsf(defaultSpeed - 1.0f) > FLT_EPSILON;
}

static __weak AWEAwemeModel *dyyyCurrentSpeedAweme = nil;
static NSString *dyyyLastAutoRestoredSpeedAwemeIdentifier = nil;
static BOOL dyyyLongPressFastSpeedActive = NO;
static BOOL dyyyLongPressLockedSpeedActive = NO;

static void DYYYClearLongPressSpeedState(void) {
    dyyyLongPressFastSpeedActive = NO;
    dyyyLongPressLockedSpeedActive = NO;
}

static CGFloat DYYYViewControllerVisibilityScore(UIViewController *viewController) {
    if (!viewController || !viewController.isViewLoaded) {
        return -1.0;
    }

    if (![DYYYFloatingButtonCoordinator isControllerVisible:viewController]) return -1.0;
    UIView *view = viewController.view;
    UIWindow *window = view.window;
    if (!window || view.hidden || view.alpha <= 0.01 || CGRectIsEmpty(view.bounds)) {
        return -1.0;
    }

    CGRect frameInWindow = [view convertRect:view.bounds toView:window];
    CGRect visibleFrame = CGRectIntersection(frameInWindow, window.bounds);
    if (CGRectIsNull(visibleFrame) || CGRectIsEmpty(visibleFrame)) {
        return -1.0;
    }

    CGFloat visibleArea = CGRectGetWidth(visibleFrame) * CGRectGetHeight(visibleFrame);
    CGFloat totalArea = CGRectGetWidth(frameInWindow) * CGRectGetHeight(frameInWindow);
    CGFloat visibleRatio = totalArea > 0.0 ? visibleArea / totalArea : 0.0;
    CGPoint windowCenter = CGPointMake(CGRectGetMidX(window.bounds), CGRectGetMidY(window.bounds));
    CGFloat centerBonus = CGRectContainsPoint(visibleFrame, windowCenter) ? 1000000000.0 : 0.0;
    return centerBonus + visibleRatio * 1000000.0 + visibleArea;
}

static BOOL DYYYAwemeModelsMatch(AWEAwemeModel *lhs, AWEAwemeModel *rhs) {
    if (!lhs || !rhs) {
        return NO;
    }
    if (lhs == rhs) {
        return YES;
    }

    NSString *lhsItemID = lhs.itemID;
    NSString *rhsItemID = rhs.itemID;
    return lhsItemID.length > 0 && rhsItemID.length > 0 && [lhsItemID isEqualToString:rhsItemID];
}

static NSString *DYYYSpeedAwemeIdentifier(AWEAwemeModel *aweme) {
    if (!aweme) {
        return nil;
    }
    if (aweme.itemID.length > 0) {
        return aweme.itemID;
    }
    return [NSString stringWithFormat:@"%p", aweme];
}

static AWEAwemeModel *DYYYSpeedAwemeFromObject(id object) {
    Class awemeClass = NSClassFromString(@"AWEAwemeModel");
    if (!object || !awemeClass) {
        return nil;
    }
    if ([object isKindOfClass:awemeClass]) {
        return (AWEAwemeModel *)object;
    }

    for (NSString *key in @[ @"model", @"awemeModel", @"currentAweme" ]) {
        @try {
            id value = [object valueForKey:key];
            if ([value isKindOfClass:awemeClass]) {
                return (AWEAwemeModel *)value;
            }
        } @catch (NSException *exception) {
        }
    }
    return nil;
}

static double DYYYDefaultPlaybackSpeed(void) {
    double defaultSpeed = [[NSUserDefaults standardUserDefaults] doubleForKey:@"DYYYDefaultSpeed"];
    if (isfinite(defaultSpeed) && defaultSpeed > 0.0) {
        return defaultSpeed;
    }
    return 1.0;
}

static void DYYYRestoreFloatSpeedButtonForAwemeIfNeeded(AWEAwemeModel *aweme) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    BOOL shouldAutoRestore = [defaults boolForKey:@"DYYYEnableFloatSpeedButton"] && [defaults boolForKey:@"DYYYAutoRestoreSpeed"];
    if (!shouldAutoRestore) {
        dyyyLastAutoRestoredSpeedAwemeIdentifier = nil;
        return;
    }

    NSString *awemeIdentifier = DYYYSpeedAwemeIdentifier(aweme);
    if (awemeIdentifier.length == 0 || [awemeIdentifier isEqualToString:dyyyLastAutoRestoredSpeedAwemeIdentifier]) {
        return;
    }

    dyyyLastAutoRestoredSpeedAwemeIdentifier = [awemeIdentifier copy];
    if (!setCurrentSpeedValue((float)DYYYDefaultPlaybackSpeed())) {
        setCurrentSpeedIndex(0);
    }
    updateSpeedButtonUI();
}

static NSArray<AWEPlayInteractionViewController *> *DYYYSpeedInteractionControllers(AWEPlayInteractionViewController *preferredController) {
    NSMutableArray<AWEPlayInteractionViewController *> *controllers = [NSMutableArray array];
    Class interactionControllerClass = NSClassFromString(@"AWEPlayInteractionViewController");
    UIWindow *window = [DYYYUtils getActiveWindow];
    UIViewController *rootViewController = window.rootViewController;
    while (rootViewController.presentedViewController) {
        rootViewController = rootViewController.presentedViewController;
    }

    for (UIViewController *viewController in rootViewController ? findViewControllersInHierarchy(rootViewController) : @[]) {
        if (interactionControllerClass && [viewController isKindOfClass:interactionControllerClass]) {
            [controllers addObject:(AWEPlayInteractionViewController *)viewController];
        }
    }

    if (preferredController && ![controllers containsObject:preferredController]) {
        [controllers addObject:preferredController];
    }
    return controllers;
}

static AWEPlayInteractionViewController *DYYYResolveSpeedInteractionController(AWEPlayInteractionViewController *preferredController, AWEAwemeModel *targetAweme, BOOL allowVisibleFallback) {
    AWEPlayInteractionViewController *bestModelMatch = nil;
    AWEPlayInteractionViewController *bestVisibleController = nil;
    CGFloat bestModelMatchScore = -1.0;
    CGFloat bestVisibleScore = -1.0;

    for (AWEPlayInteractionViewController *controller in DYYYSpeedInteractionControllers(preferredController)) {
        CGFloat visibilityScore = DYYYViewControllerVisibilityScore(controller);
        if (visibilityScore < 0.0) {
            continue;
        }

        if (visibilityScore > bestVisibleScore) {
            bestVisibleScore = visibilityScore;
            bestVisibleController = controller;
        }
        if (targetAweme && DYYYAwemeModelsMatch(controller.model, targetAweme) && visibilityScore > bestModelMatchScore) {
            bestModelMatchScore = visibilityScore;
            bestModelMatch = controller;
        }
    }

    return bestModelMatch ?: (allowVisibleFallback ? bestVisibleController : nil);
}

static AWEPlayInteractionViewController *DYYYResolveCurrentSpeedInteractionController(AWEPlayInteractionViewController *preferredController) {
    return DYYYResolveSpeedInteractionController(preferredController, dyyyCurrentSpeedAweme, YES);
}

id DYYYCurrentSpeedInteractionController(void) {
    return [DYYYFloatingButtonCoordinator currentInteractionController];
}

static void DYYYEnsureFloatSpeedButton(AWEPlayInteractionViewController *interactionController) {
    [DYYYFloatingButtonCoordinator registerInteractionController:interactionController];
    AWEPlayInteractionViewController *currentController = (AWEPlayInteractionViewController *)DYYYCurrentSpeedInteractionController();
    if (currentController) {
        if ((dyyyLongPressFastSpeedActive || dyyyLongPressLockedSpeedActive) &&
            currentController.model && !DYYYAwemeModelsMatch(dyyyCurrentSpeedAweme, currentController.model)) {
            DYYYClearLongPressSpeedState();
        }
        dyyyCurrentSpeedAweme = currentController.model;
        DYYYRestoreFloatSpeedButtonForAwemeIfNeeded(currentController.model);
    }
    [DYYYFloatingButtonCoordinator refresh];
}

static BOOL DYYYSetPlaybackRateOnTarget(id target, double speed) {
    if (!target || ![target respondsToSelector:@selector(setVideoControllerPlaybackRate:)]) {
        return NO;
    }

    @try {
        [(AWEAwemePlayVideoViewController *)target setVideoControllerPlaybackRate:speed];
        return YES;
    } @catch (NSException *exception) {
        return NO;
    }
}

static BOOL DYYYApplyPlaybackSpeed(AWEPlayInteractionViewController *interactionController, double speed) {
    interactionController = DYYYResolveCurrentSpeedInteractionController(interactionController);
    if (!interactionController) {
        return NO;
    }

    Protocol *speedControllerProtocol = NSProtocolFromString(@"AWEFastSpeedControllerProtocol");
    if (speedControllerProtocol && [interactionController respondsToSelector:@selector(controllerByProtocol:)]) {
        @try {
            id speedController = [interactionController controllerByProtocol:speedControllerProtocol];
            if ([speedController respondsToSelector:@selector(playVideoViewController)]) {
                id playVideoViewController = [(AWEPlayInteractionSpeedController *)speedController playVideoViewController];
                if (DYYYSetPlaybackRateOnTarget(playVideoViewController, speed)) {
                    return YES;
                }
            }
        } @catch (NSException *exception) {
        }
    }

    if ([interactionController respondsToSelector:@selector(videoDelegate)] && DYYYSetPlaybackRateOnTarget([interactionController videoDelegate], speed)) {
        return YES;
    }

    UIWindow *window = [DYYYUtils getActiveWindow];
    UIViewController *rootViewController = window.rootViewController;
    while (rootViewController.presentedViewController) {
        rootViewController = rootViewController.presentedViewController;
    }

    UIViewController *bestPlayerViewController = nil;
    CGFloat bestPlayerVisibilityScore = -1.0;
    for (UIViewController *viewController in rootViewController ? findViewControllersInHierarchy(rootViewController) : @[]) {
        if ([viewController isKindOfClass:NSClassFromString(@"AWEAwemePlayVideoViewController")] ||
            [viewController isKindOfClass:NSClassFromString(@"AWEDPlayerFeedPlayerViewController")] ||
            [viewController isKindOfClass:NSClassFromString(@"AWEDPlayerViewController_Merge")]) {
            CGFloat visibilityScore = DYYYViewControllerVisibilityScore(viewController);
            if (visibilityScore > bestPlayerVisibilityScore) {
                bestPlayerVisibilityScore = visibilityScore;
                bestPlayerViewController = viewController;
            }
        }
    }

    return DYYYSetPlaybackRateOnTarget(bestPlayerViewController, speed);
}

static double DYYYConfiguredPlaybackSpeed(void) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if ([defaults boolForKey:@"DYYYEnableFloatSpeedButton"]) {
        return getCurrentSpeed();
    }

    if ([defaults boolForKey:@"DYYYUserAgreementAccepted"]) {
        return DYYYDefaultPlaybackSpeed();
    }
    return 1.0;
}

static BOOL DYYYShouldPrepareDefaultPlaybackSpeedForPlayer(id playerViewController) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (![defaults boolForKey:@"DYYYEnableFloatSpeedButton"] || ![defaults boolForKey:@"DYYYAutoRestoreSpeed"]) {
        return NO;
    }

    AWEAwemeModel *targetAweme = DYYYSpeedAwemeFromObject(playerViewController) ?: dyyyCurrentSpeedAweme;
    NSString *awemeIdentifier = DYYYSpeedAwemeIdentifier(targetAweme);
    return awemeIdentifier.length > 0 && ![awemeIdentifier isEqualToString:dyyyLastAutoRestoredSpeedAwemeIdentifier];
}

static double DYYYPreparedPlaybackSpeedForPlayer(id playerViewController) {
    // Auto-restore belongs to aweme transitions; current-video refreshes should keep the selected quick speed.
    if (DYYYShouldPrepareDefaultPlaybackSpeedForPlayer(playerViewController)) {
        return DYYYDefaultPlaybackSpeed();
    }
    return DYYYConfiguredPlaybackSpeed();
}

static void DYYYApplyPreparedPlaybackSpeedToPlayer(id playerViewController) {
    if (!DYYYShouldHandleSpeedFeatures() || !playerViewController || dyyyLongPressFastSpeedActive || dyyyLongPressLockedSpeedActive) {
        return;
    }

    double speed = DYYYPreparedPlaybackSpeedForPlayer(playerViewController);
    void (^applyBlock)(void) = ^{
      DYYYSetPlaybackRateOnTarget(playerViewController, speed);
    };
    if ([NSThread isMainThread]) {
        applyBlock();
    } else {
        dispatch_async(dispatch_get_main_queue(), applyBlock);
    }
}

static void DYYYBindAndApplyCurrentPlaybackSpeed(void) {
    if (!DYYYShouldHandleSpeedFeatures() || dyyyLongPressFastSpeedActive || dyyyLongPressLockedSpeedActive) {
        return;
    }

    AWEAwemeModel *targetAweme = dyyyCurrentSpeedAweme;
    AWEPlayInteractionViewController *currentController = DYYYResolveSpeedInteractionController(nil, targetAweme, targetAweme == nil);
    if (!currentController) {
        return;
    }

    DYYYEnsureFloatSpeedButton(currentController);
    DYYYApplyPlaybackSpeed(currentController, DYYYConfiguredPlaybackSpeed());
}

static void DYYYScheduleConfiguredPlaybackSpeedRestoreAfterDelay(NSTimeInterval delay) {
    dispatch_block_t restoreBlock = ^{
      DYYYBindAndApplyCurrentPlaybackSpeed();
    };
    if (delay <= 0.0) {
        dispatch_async(dispatch_get_main_queue(), restoreBlock);
    } else {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), restoreBlock);
    }
}

static void DYYYScheduleConfiguredPlaybackSpeedRestore(void) {
    DYYYScheduleConfiguredPlaybackSpeedRestoreAfterDelay(0.0);
    DYYYScheduleConfiguredPlaybackSpeedRestoreAfterDelay(0.2);
}

static void DYYYEndLockedLongPressSpeedAndRestoreIfNeeded(void) {
    if (!dyyyLongPressLockedSpeedActive) {
        return;
    }
    dyyyLongPressLockedSpeedActive = NO;
    DYYYScheduleConfiguredPlaybackSpeedRestore();
}

static void DYYYHandleCurrentSpeedAwemeChanged(id aweme) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
          DYYYHandleCurrentSpeedAwemeChanged(aweme);
        });
        return;
    }

    Class awemeClass = NSClassFromString(@"AWEAwemeModel");
    if (awemeClass && [aweme isKindOfClass:awemeClass]) {
        dyyyCurrentSpeedAweme = (AWEAwemeModel *)aweme;
    }
    if (!DYYYShouldHandleSpeedFeatures()) {
        return;
    }

    DYYYClearLongPressSpeedState();
    DYYYRestoreFloatSpeedButtonForAwemeIfNeeded(dyyyCurrentSpeedAweme);

    DYYYBindAndApplyCurrentPlaybackSpeed();
    DYYYScheduleConfiguredPlaybackSpeedRestore();
}

@interface AWEFeedProgressSlider (DYYYProgressLabel)
- (NSString *)dyyy_formatTimeFromSeconds:(CGFloat)seconds;
- (CGFloat)dyyy_modelDurationInSeconds;
- (CGFloat)dyyy_scheduleVerticalOffset;
- (void)dyyy_removeScheduleLabels;
- (void)dyyy_updateScheduleLabelsWithCurrentTime:(CGFloat)currentTime totalDuration:(CGFloat)totalDuration;
@end

@interface AWEPlayInteractionProgressController (DYYYProgressLabel)
- (void)dyyy_syncScheduleLabelsWithCurrentTime:(CGFloat)currentTime totalDuration:(CGFloat)totalDuration;
@end

@interface AWEDProgressCoreContainer (DYYYProgressLabel)
- (void)dyyy_syncScheduleLabelsWithCurrentTime:(CGFloat)currentTime totalDuration:(CGFloat)totalDuration;
@end

@interface UIView (DYYYProgressLabelLegacy)
- (void)dyyy_updateScheduleLabelsLegacyWithCurrentTime:(CGFloat)currentTime totalDuration:(CGFloat)totalDuration model:(id)model;
@end

@implementation UIView (DYYYProgressLabelLegacy)

- (NSString *)dyyy_legacyFormatTimeFromSeconds:(CGFloat)seconds {
    CGFloat safeSeconds = seconds;
    if (safeSeconds < 0) {
        safeSeconds = 0;
    }

    NSInteger total = (NSInteger)floor(safeSeconds);
    NSInteger hours = total / 3600;
    NSInteger minutes = (total % 3600) / 60;
    NSInteger secs = total % 60;

    if (hours > 0) {
        return [NSString stringWithFormat:@"%02ld:%02ld:%02ld", (long)hours, (long)minutes, (long)secs];
    }
    return [NSString stringWithFormat:@"%02ld:%02ld", (long)minutes, (long)secs];
}

- (CGFloat)dyyy_legacyScheduleVerticalOffset {
    // 默认 0：上下档位各自有「距进度条 3pt」的基准位置，这里只做额外微调。
    //
    // 旧实现默认 -12.5，且用 `configuredOffset != 0` 判断——0 被当成「未设置」
    // 而回退到 -12.5，导致把设置迁成 0 也无效，档位永远偏在进度条上方。
    // 现在只要设置里存了值就直接用，包括 0。
    CGFloat verticalOffset = 0;
    NSString *offsetValueString = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYTimelineVerticalPosition"];
    if (offsetValueString.length > 0) {
        verticalOffset = [offsetValueString floatValue];
    }
    return verticalOffset;
}

- (CGFloat)dyyy_legacyModelDurationInSeconds:(id)model {
    if (!model || ![model respondsToSelector:@selector(videoDuration)]) {
        return 0;
    }

    CGFloat videoDurationMs = [[model valueForKey:@"videoDuration"] doubleValue];
    if (videoDurationMs <= 0) {
        return 0;
    }
    return videoDurationMs / 1000.0;
}

- (void)dyyy_updateScheduleLabelsLegacyWithCurrentTime:(CGFloat)currentTime totalDuration:(CGFloat)totalDuration model:(id)model {
    UIView *parentView = self.superview;

    // 关掉总开关时把两个旧 tag 都清掉（兼容历史版本残留）
    if (!DYYYGetBool(@"DYYYShowScheduleDisplay")) {
        if (parentView) {
            [[parentView viewWithTag:10001] removeFromSuperview];
            [[parentView viewWithTag:10002] removeFromSuperview];
        }
        return;
    }

    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
          [self dyyy_updateScheduleLabelsLegacyWithCurrentTime:currentTime totalDuration:totalDuration model:model];
        });
        return;
    }

    if (!parentView) {
        return;
    }

    // 位置：4 档（左端/右端 × 上方/下方），不再有「两端」——同一时刻只显示一个标签。
    NSString *style = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYScheduleStyle"] ?: @"左端 · 上方";
    BOOL onLeft = ![style containsString:@"右端"];
    BOOL below = [style containsString:@"下方"];

    // 内容：剩余（倒计时）或完整（已播/总时长）
    NSString *content = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYScheduleContent"] ?: @"完整";
    BOOL showRemaining = [content containsString:@"剩余"];

    CGFloat effectiveCurrentTime = currentTime;
    CGFloat effectiveTotalDuration = totalDuration;
    if (effectiveTotalDuration < 0) {
        effectiveTotalDuration = 0;
    }
    if (effectiveCurrentTime < 0) {
        effectiveCurrentTime = 0;
    }
    if (effectiveTotalDuration > 0 && effectiveCurrentTime > effectiveTotalDuration) {
        effectiveCurrentTime = effectiveTotalDuration;
    }

    // 拖动时抖音刚算完新 frame 但视图层未刷，先强制刷出最新布局再取坐标，
    // 否则标签读到旧 frame 写错位置，下一帧被原生布局顶回——视觉上就是"跳"。
    [parentView layoutIfNeeded];
    [self layoutIfNeeded];

    CGRect sliderFrameInParent = [self convertRect:self.bounds toView:parentView];
    if (CGRectGetWidth(sliderFrameInParent) <= 1.0 || CGRectGetHeight(sliderFrameInParent) <= 1.0) {
        return;
    }
    CGFloat labelHeight = 15.0;
    UIFont *labelFont = [UIFont systemFontOfSize:8];
    CGFloat verticalOffset = [self dyyy_legacyScheduleVerticalOffset];

    // 位置基准：
    //   上方 —— 与初版一致：标签顶部 = 进度条顶部 − 12.5，即标签底边压住进度条 2.5pt。
    //          不能再往上抬：上方紧挨着文案区（y≈140~180），抬高 5pt 就会和文案重叠。
    //   下方 —— 进度条底边 + 3pt，与进度条分开但不多占空间。
    // verticalOffset（进度纵轴位置）作为额外微调叠加，默认已迁移为 0。
    CGFloat labelGap = 3.0;
    CGFloat baseY = below ? (CGRectGetMaxY(sliderFrameInParent) + labelGap)
                          : (CGRectGetMinY(sliderFrameInParent) - 12.5);
    CGFloat labelYPosition = baseY + verticalOffset;

    NSString *labelText = nil;
    if (showRemaining) {
        labelText = [self dyyy_legacyFormatTimeFromSeconds:MAX(effectiveTotalDuration - effectiveCurrentTime, 0)];
    } else {
        labelText = [NSString stringWithFormat:@"%@/%@",
                                               [self dyyy_legacyFormatTimeFromSeconds:effectiveCurrentTime],
                                               [self dyyy_legacyFormatTimeFromSeconds:effectiveTotalDuration]];
    }

    // 统一只维护 tag 10001 这一个标签；10002 属于旧「两端」模式的残留，见到就清。
    UILabel *label = (UILabel *)[parentView viewWithTag:10001];
    if (label && ![label isKindOfClass:[UILabel class]]) {
        [label removeFromSuperview];
        label = nil;
    }
    UIView *legacyRight = [parentView viewWithTag:10002];
    if (legacyRight) {
        [legacyRight removeFromSuperview];
    }

    if (!label) {
        label = [[UILabel alloc] init];
        label.backgroundColor = [UIColor clearColor];
        label.tag = 10001;
        [parentView addSubview:label];
    }
    label.font = labelFont;

    if (![label.text isEqualToString:labelText]) {
        label.text = labelText;
    }
    [label sizeToFit];

    CGFloat labelWidth = CGRectGetWidth(label.bounds);
    CGFloat labelX = onLeft
        ? CGRectGetMinX(sliderFrameInParent)
        : MAX(CGRectGetMaxX(sliderFrameInParent) - labelWidth, CGRectGetMinX(sliderFrameInParent));
    label.frame = CGRectMake(labelX, labelYPosition, labelWidth, labelHeight);

    // 颜色：模式 + 固定值 + 渐变值 三者折算成方案字符串。
    // 旧数据（直接把 random_gradient 之类存进颜色框）没有模式键，会走「固定颜色」分支
    // 把原值原样透传，仍由解析层识别，保持向后兼容。
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *colorScheme = [DYYYUtils colorSchemeForMode:[defaults objectForKey:@"DYYYProgressColorMode"]
                                               fixedValue:[defaults objectForKey:@"DYYYProgressLabelColor"]
                                            gradientValue:[defaults objectForKey:@"DYYYProgressGradientColors"]];
    // 必须无条件调用：这个 label 是我们自己 alloc 出来的，textColor 默认是黑。
    // 颜色值为空时 applyColorSettingsToLabel 内部会走白色分支，
    // 若在这里加 length > 0 守卫就会跳过应用，标签保持默认黑 —— 那正是「固定颜色显示成黑色」的成因。
    [DYYYUtils applyColorSettingsToLabel:label colorHexString:colorScheme seed:nil];
}

@end

// 关闭不可见水印

// 长按复制个人简介

@interface AWENowPlayingInfoCenter : NSObject
@property(nonatomic, weak) id playingPlayer;
@end

@interface MPNowPlayingInfoCenter : NSObject
@property(nonatomic, copy) NSDictionary *nowPlayingInfo;
+ (instancetype)defaultCenter;
@end

static BOOL dyyyClearingFeedNowPlayingSystemInfo = NO;
static CFTimeInterval dyyyLastFeedNowPlayingSystemClearTime = 0.0;

static void DYYYClearFeedNowPlayingSystemInfoThrottled(void) {
    if (!DYYYGetBool(@"DYYYDisableFeedNowPlayingInfo") || dyyyClearingFeedNowPlayingSystemInfo) {
        return;
    }

    CFTimeInterval currentTime = CFAbsoluteTimeGetCurrent();
    if (currentTime - dyyyLastFeedNowPlayingSystemClearTime < 0.25) {
        return;
    }
    dyyyLastFeedNowPlayingSystemClearTime = currentTime;

    Class nowPlayingInfoCenterClass = NSClassFromString(@"MPNowPlayingInfoCenter");
    if (!nowPlayingInfoCenterClass || ![nowPlayingInfoCenterClass respondsToSelector:@selector(defaultCenter)]) {
        return;
    }

    id center = ((id (*)(Class, SEL))objc_msgSend)(nowPlayingInfoCenterClass, @selector(defaultCenter));
    if (!center) {
        return;
    }

    dyyyClearingFeedNowPlayingSystemInfo = YES;
    @try {
        if ([center respondsToSelector:@selector(setNowPlayingInfo:)]) {
            ((void (*)(id, SEL, id))objc_msgSend)(center, @selector(setNowPlayingInfo:), nil);
        }

        SEL setPlaybackStateSelector = NSSelectorFromString(@"setPlaybackState:");
        if ([center respondsToSelector:setPlaybackStateSelector]) {
            ((void (*)(id, SEL, NSInteger))objc_msgSend)(center, setPlaybackStateSelector, 0);
        }
    } @catch (__unused NSException *exception) {
    } @finally {
        dyyyClearingFeedNowPlayingSystemInfo = NO;
    }
}

static BOOL DYYYShouldBlockFeedNowPlayingSystemInfoWrite(void) {
    return DYYYGetBool(@"DYYYDisableFeedNowPlayingInfo") && !dyyyClearingFeedNowPlayingSystemInfo;
}

%hook AWEAwemeBackgroundPlayModule

- (id)nowPlayingInfo {
    if (DYYYGetBool(@"DYYYDisableFeedNowPlayingInfo")) {
        DYYYClearFeedNowPlayingSystemInfoThrottled();
        return nil;
    }

    return %orig;
}

- (void)refreshNowPlayingInfoIfNeeded {
    if (DYYYGetBool(@"DYYYDisableFeedNowPlayingInfo")) {
        DYYYClearFeedNowPlayingSystemInfoThrottled();
        return;
    }

    %orig;
}

- (void)updateNowPlayingInfoPlayback {
    if (DYYYGetBool(@"DYYYDisableFeedNowPlayingInfo")) {
        DYYYClearFeedNowPlayingSystemInfoThrottled();
        return;
    }

    %orig;
}

%end

%hook AWEFeedBackgroundPlayManager

- (id)nowPlayingInfo {
    if (DYYYGetBool(@"DYYYDisableFeedNowPlayingInfo")) {
        DYYYClearFeedNowPlayingSystemInfoThrottled();
        return nil;
    }

    return %orig;
}

- (void)setNowPlayingInfo:(id)nowPlayingInfo {
    if (DYYYGetBool(@"DYYYDisableFeedNowPlayingInfo")) {
        DYYYClearFeedNowPlayingSystemInfoThrottled();
        return;
    }

    %orig;
}

- (void)resetNowPlayingInfo:(id)model {
    if (DYYYGetBool(@"DYYYDisableFeedNowPlayingInfo")) {
        DYYYClearFeedNowPlayingSystemInfoThrottled();
        return;
    }

    %orig;
}

- (void)refreshNowPlayingInfo {
    if (DYYYGetBool(@"DYYYDisableFeedNowPlayingInfo")) {
        DYYYClearFeedNowPlayingSystemInfoThrottled();
        return;
    }

    %orig;
}

- (void)refreshNowPlayingInfoIsForce:(BOOL)isForce {
    if (DYYYGetBool(@"DYYYDisableFeedNowPlayingInfo")) {
        DYYYClearFeedNowPlayingSystemInfoThrottled();
        return;
    }

    %orig;
}

- (void)updateNowPlayingInfoPlayback {
    if (DYYYGetBool(@"DYYYDisableFeedNowPlayingInfo")) {
        DYYYClearFeedNowPlayingSystemInfoThrottled();
        return;
    }

    %orig;
}

%end

// 采用 HideNowPlayingInfo 的强屏蔽思路：播放中心写入时直接清空系统 Now Playing，不再走原实现。
%hook AWENowPlayingInfoCenter

- (void)becomePlayingPlayer:(id)player {
    if (DYYYGetBool(@"DYYYDisableFeedNowPlayingInfo")) {
        DYYYClearFeedNowPlayingSystemInfoThrottled();
        return;
    }

    %orig;
}

- (void)setNowPlayingInfo:(id)nowPlayingInfo {
    if (DYYYGetBool(@"DYYYDisableFeedNowPlayingInfo")) {
        DYYYClearFeedNowPlayingSystemInfoThrottled();
        return;
    }

    %orig;
}

- (void)refreshNowPlayingInfo {
    if (DYYYGetBool(@"DYYYDisableFeedNowPlayingInfo")) {
        DYYYClearFeedNowPlayingSystemInfoThrottled();
        return;
    }

    %orig;
}

%end

// 耳机或系统媒体会话可能绕过抖音播放中心，最终都要写入 MPNowPlayingInfoCenter。
%hook MPNowPlayingInfoCenter

- (void)setNowPlayingInfo:(NSDictionary *)nowPlayingInfo {
    if (DYYYShouldBlockFeedNowPlayingSystemInfoWrite()) {
        %orig(nil);
        return;
    }

    %orig;
}

- (void)setPlaybackState:(NSInteger)playbackState {
    if (DYYYShouldBlockFeedNowPlayingSystemInfoWrite()) {
        %orig(0);
        return;
    }

    %orig;
}

%end

static BOOL DYYYShouldDisableAllHDR(void);
static NSArray *DYYYFilteredSDRBitrateModels(NSArray *models);
static NSArray *DYYYFilteredSDRRawBitrateData(NSArray *rawData);
static void DYYYStripHDRHintsFromBitrateModels(NSArray *models);

// 默认视频流最高画质
%hook AWEVideoModel

- (AWEURLModel *)playURL {
    if (!DYYYGetBool(@"DYYYEnableVideoHighestQuality")) {
        return %orig;
    }

    // 注意：这里【不能】做下载流优选。
    // playURL 是播放器取流的核心方法，实测每秒被调用数十次。
    // 若在此返回 downloadURL / endWatermarkDownloadURL 等下载字段，
    // 会把播放也切换到带水印的低压缩流（41.1 实测：保存下来的视频带水印）。
    // 下载流优选只放在保存路径（DYYYLongPressPanel / 双击保存）里。

    // 获取比特率模型数组
    NSArray *bitrateModels = [self bitrateModels];
    if (!bitrateModels || bitrateModels.count == 0) {
        return %orig;
    }

    // 画质优选：先比分辨率面积，再比码率。
    // 只按码率排序会选中"低分辨率高码率"的流，实际观感反而更差。
    id bestModel = nil;
    long long bestArea = 0;
    NSInteger bestBitrate = 0;

    for (id model in bitrateModels) {
        NSInteger bitrate = 0;
        long long area = 0;
        BOOL validModel = NO;

        if ([model isKindOfClass:NSClassFromString(@"AWEVideoBSModel")]) {
            id bitrateValue = [model bitrate];
            if (bitrateValue) {
                bitrate = [bitrateValue integerValue];
                validModel = YES;
            }
            id playAddr = [model valueForKey:@"playAddr"];
            NSNumber *w = nil, *h = nil;
            @try {
                w = [playAddr valueForKey:@"width"];
                h = [playAddr valueForKey:@"height"];
                if (!w || !h) {
                    w = [model valueForKey:@"width"];
                    h = [model valueForKey:@"height"];
                }
            } @catch (__unused NSException *e) {
            }
            if ([w isKindOfClass:[NSNumber class]] && [h isKindOfClass:[NSNumber class]]) {
                area = [w longLongValue] * [h longLongValue];
            }
        }

        if (!validModel) continue;

        // bytevc2（is_h265 == 2）相册无法解码，跳过
        id codecValue = [model valueForKey:@"isH265"];
        if ([codecValue isKindOfClass:[NSNumber class]] && [codecValue integerValue] == 2) {
            continue;
        }

        if (!bestModel || area > bestArea || (area == bestArea && bitrate > bestBitrate)) {
            bestArea = area;
            bestBitrate = bitrate;
            bestModel = model;
        }
    }

    if (bestModel) {
        @try {
            id playAddr = [bestModel valueForKey:@"playAddr"];
            if (playAddr && [playAddr isKindOfClass:%c(AWEURLModel)]) {
                return playAddr;
            }
        } @catch (__unused NSException *e) {
        }
    }

    return %orig;
}

- (NSArray *)bitrateModels {

    NSArray *originalModels = %orig;

    if (DYYYShouldDisableAllHDR()) {
        NSArray *filteredModels = DYYYFilteredSDRBitrateModels(originalModels);
        DYYYStripHDRHintsFromBitrateModels(filteredModels);
        originalModels = filteredModels;
    }

    if (!DYYYGetBool(@"DYYYEnableVideoHighestQuality")) {
        return originalModels;
    }

    if (originalModels.count == 0) {
        return originalModels;
    }

    // 查找比特率最高的模型
    id highestBitrateModel = nil;
    NSInteger highestBitrate = 0;

    for (id model in originalModels) {

        NSInteger bitrate = 0;
        BOOL validModel = NO;

        if ([model isKindOfClass:NSClassFromString(@"AWEVideoBSModel")]) {
            id bitrateValue = [model bitrate];
            if (bitrateValue) {
                bitrate = [bitrateValue integerValue];
                validModel = YES;
            }
        }

        if (validModel) {
            if (bitrate > highestBitrate) {
                highestBitrate = bitrate;
                highestBitrateModel = model;
            }
        }
    }

    if (highestBitrateModel) {
        return @[ highestBitrateModel ];
    }

    return originalModels;
}

- (void)setBitrateModels:(NSArray *)bitrateModels {
    if (DYYYShouldDisableAllHDR()) {
        NSArray *filteredModels = DYYYFilteredSDRBitrateModels(bitrateModels);
        DYYYStripHDRHintsFromBitrateModels(filteredModels);
        %orig(filteredModels);
        return;
    }
    %orig;
}

- (void)setManualBitrateModels:(NSArray *)manualBitrateModels {
    if (DYYYShouldDisableAllHDR()) {
        NSArray *filteredModels = DYYYFilteredSDRBitrateModels(manualBitrateModels);
        DYYYStripHDRHintsFromBitrateModels(filteredModels);
        %orig(filteredModels);
        return;
    }
    %orig;
}

- (NSArray *)manualBitrateModels {
    NSArray *models = %orig;
    if (DYYYShouldDisableAllHDR()) {
        models = DYYYFilteredSDRBitrateModels(models);
        DYYYStripHDRHintsFromBitrateModels(models);
    }
    return models;
}

// 41.1 移除：AWEVideoModel 的 bitrateRawData setter 已不存在（属性只读化），
// getter hook 保留，HDR 码率过滤走读取路径。

- (NSArray *)bitrateRawData {
    NSArray *rawData = %orig;
    if (DYYYShouldDisableAllHDR()) {
        rawData = DYYYFilteredSDRRawBitrateData(rawData);
    }
    return rawData;
}

- (void)setHasFilterHDR:(BOOL)hasFilterHDR {
    %orig(DYYYShouldDisableAllHDR() ? NO : hasFilterHDR);
}

- (BOOL)hasFilterHDR {
    if (DYYYShouldDisableAllHDR()) {
        return NO;
    }
    return %orig;
}

- (void)setIsSourceHDR:(NSInteger)isSourceHDR {
    %orig(DYYYShouldDisableAllHDR() ? 0 : isSourceHDR);
}

- (NSInteger)isSourceHDR {
    if (DYYYShouldDisableAllHDR()) {
        return 0;
    }
    return %orig;
}

%end

static NSString *const kDYYYHDRModeKey = @"DYYYHDRMode";
static NSString *const kDYYYHDRModeOff = @"关闭";
static NSString *const kDYYYHDRModeDisable = @"全局屏蔽HDR效果";
static NSString *const kDYYYHDRModeFilter = @"全局过滤HDR作品";
static char kDYYYHDRStrippedAwemeModelKey;
static char kDYYYHDRStrippedVideoModelKey;
static char kDYYYHDROnlyAwemeModelKey;
static char kDYYYHDROnlyVideoModelKey;

// 抖音 41.1：Swift 类运行时注册名为 mangled（_TtC…），Module.Class 点号名不再可查。
// 先按点号名取（兼容旧版本），失败再按 mangled 名取（兼容 41.1+）。统一实现见 DYYYClassRegistry。
static Class DYYYResolveSwiftClass(const char *dotName, const char *mangledName) {
    return [DYYYClassRegistry resolveSwiftClassDotName:dotName mangledName:mangledName];
}

static void DYYYMigrateCombinedHDRModeIfNeeded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        if ([defaults boolForKey:@"DYYYHDRModeMigratedV1"]) {
            return;
        }

        NSString *mode = [defaults stringForKey:kDYYYHDRModeKey];
        BOOL hasValidMode = [mode isEqualToString:kDYYYHDRModeOff] ||
                            [mode isEqualToString:kDYYYHDRModeDisable] ||
                            [mode isEqualToString:kDYYYHDRModeFilter];
        if (!hasValidMode) {
            if ([defaults boolForKey:@"DYYYDisableAllHDR"]) {
                mode = kDYYYHDRModeDisable;
            } else if ([defaults boolForKey:@"DYYYFilterFeedHDR"]) {
                mode = kDYYYHDRModeFilter;
            } else {
                mode = kDYYYHDRModeOff;
            }
        }

        [defaults setObject:mode forKey:kDYYYHDRModeKey];
        [defaults removeObjectForKey:@"DYYYDisableAllHDR"];
        [defaults removeObjectForKey:@"DYYYFilterFeedHDR"];
        [defaults setBool:YES forKey:@"DYYYHDRModeMigratedV1"];
    });
}

// HDR 处理策略（41.1 起）：
//   旧的「全局屏蔽 HDR / 全局过滤 HDR」两套做法都会降画质或吞作品：
//     · 过滤码率档 → 真 HDR 作品没有可播档，整条跳过
//     · 改写 hdrType/hdrBit → 解码器按 SDR 解 HDR 流，失败
//     · LUT 置 nil → 色调映射被跳过，画面发灰
//   这两个函数保留为恒 NO，让所有下游干预点自动失效。
//   HDR 亮度限制功能已放弃：实测提亮来自系统层 EDR，App 内部拦不住。
static BOOL DYYYShouldDisableAllHDR(void) {
    return NO;
}

static BOOL DYYYShouldFilterGlobalHDR(void) {
    return NO;
}

static id DYYYKVCValueIfPossible(id object, NSString *key) {
    if (!object || key.length == 0) {
        return nil;
    }

    @try {
        return [object valueForKey:key];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static void DYYYSetKVCValueIfPossible(id object, NSString *key, id value) {
    if (!object || key.length == 0) {
        return;
    }

    @try {
        [object setValue:value forKey:key];
    } @catch (__unused NSException *exception) {
    }
}

static id DYYYIvarValueIfPossible(id object, const char *ivarName) {
    if (!object || !ivarName) {
        return nil;
    }

    Class cls = object_getClass(object);
    while (cls) {
        Ivar ivar = class_getInstanceVariable(cls, ivarName);
        if (ivar) {
            return object_getIvar(object, ivar);
        }
        cls = class_getSuperclass(cls);
    }

    return nil;
}

static id DYYYValuePreferringIvar(id object, const char *ivarName, NSString *key) {
    id ivarValue = DYYYIvarValueIfPossible(object, ivarName);
    if (ivarValue) {
        return ivarValue;
    }
    return DYYYKVCValueIfPossible(object, key);
}

static NSInteger DYYYIntegerValueForKeyIfPossible(id object, NSString *key, NSInteger fallback) {
    id value = DYYYKVCValueIfPossible(object, key);
    if ([value respondsToSelector:@selector(integerValue)]) {
        return [value integerValue];
    }
    return fallback;
}

static BOOL DYYYStringValueLooksHDR(id value) {
    if (![value isKindOfClass:[NSString class]]) {
        return NO;
    }

    NSString *lowercaseValue = [(NSString *)value lowercaseString];
    return [lowercaseValue containsString:@"hdr"] ||
           [lowercaseValue containsString:@"hlg"] ||
           [lowercaseValue containsString:@"dolby"] ||
           [lowercaseValue containsString:@"vivid"] ||
           [lowercaseValue isEqualToString:@"pq"] ||
           [lowercaseValue containsString:@"_pq"] ||
           [lowercaseValue containsString:@"pq_"];
}

static BOOL DYYYRawBitrateDictionaryLooksHDR(NSDictionary *dictionary);

static BOOL DYYYBitrateModelLooksHDR(id bitrateModel) {
    if (!bitrateModel) {
        return NO;
    }

    if ([bitrateModel isKindOfClass:[NSDictionary class]]) {
        return DYYYRawBitrateDictionaryLooksHDR((NSDictionary *)bitrateModel);
    }

    id hdrTypeValue = DYYYKVCValueIfPossible(bitrateModel, @"hdrType");
    id hdrBitValue = DYYYKVCValueIfPossible(bitrateModel, @"hdrBit");
    NSInteger hdrType = DYYYIntegerValueForKeyIfPossible(bitrateModel, @"hdrType", 0);
    NSInteger hdrBit = DYYYIntegerValueForKeyIfPossible(bitrateModel, @"hdrBit", 0);
    BOOL hasHdrType = DYYYIntegerValueForKeyIfPossible(bitrateModel, @"hasHdrType", 0) > 0;
    BOOL hasHdrBit = DYYYIntegerValueForKeyIfPossible(bitrateModel, @"hasHdrBit", 0) > 0;

    return hdrType > 0 ||
           hdrBit >= 10 ||
           hasHdrType ||
           hasHdrBit ||
           DYYYStringValueLooksHDR(hdrTypeValue) ||
           DYYYStringValueLooksHDR(hdrBitValue);
}

static BOOL DYYYStringKeyLooksVideoBitrateList(NSString *key) {
    NSString *lowercaseKey = key.lowercaseString;
    if (lowercaseKey.length == 0 || [lowercaseKey containsString:@"audio"]) {
        return NO;
    }

    return [lowercaseKey containsString:@"bit_rate"] ||
           [lowercaseKey containsString:@"bitrate"] ||
           [lowercaseKey containsString:@"bit_rate_model"] ||
           [lowercaseKey containsString:@"bitratemodel"];
}

static BOOL DYYYRawBitrateDictionaryLooksHDR(NSDictionary *dictionary) {
    if (![dictionary isKindOfClass:[NSDictionary class]]) {
        return NO;
    }

    for (id rawKey in dictionary) {
        id value = dictionary[rawKey];
        NSString *key = [[rawKey description] lowercaseString];
        NSInteger numericValue = [value respondsToSelector:@selector(integerValue)] ? [value integerValue] : 0;

        if (([key isEqualToString:@"hdr_type"] ||
             [key isEqualToString:@"hdrtype"] ||
             [key isEqualToString:@"videohdrtype"] ||
             [key isEqualToString:@"video_hdr_type"] ||
             [key isEqualToString:@"source_hdr_type"]) && numericValue > 0) {
            return YES;
        }

        if (([key isEqualToString:@"hdr_bit"] ||
             [key isEqualToString:@"hdrbit"] ||
             [key isEqualToString:@"bit_depth"] ||
             [key isEqualToString:@"bitdepth"]) && numericValue >= 10) {
            return YES;
        }

        if (([key isEqualToString:@"is_source_hdr"] ||
             [key isEqualToString:@"source_hdr"] ||
             [key isEqualToString:@"is_hdr"] ||
             [key isEqualToString:@"ishdr"] ||
             [key isEqualToString:@"has_hdr"] ||
             [key isEqualToString:@"hashdr"] ||
             [key isEqualToString:@"has_filter_hdr"] ||
             [key isEqualToString:@"filter_hdr"] ||
             [key isEqualToString:@"has_hdr_type"] ||
             [key isEqualToString:@"hashdrtype"] ||
             [key isEqualToString:@"has_hdr_bit"] ||
             [key isEqualToString:@"hashdrbit"]) && numericValue > 0) {
            return YES;
        }

        if (DYYYStringValueLooksHDR(value)) {
            return YES;
        }
    }

    return NO;
}

static void DYYYCollectRawBitrateHDRStatus(id object, NSUInteger depth, BOOL *foundHDRBitrate, BOOL *foundSDRBitrate) {
    if (!object || depth > 8 || (foundSDRBitrate && *foundSDRBitrate)) {
        return;
    }

    if ([object isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dictionary = (NSDictionary *)object;
        for (id rawKey in dictionary) {
            id value = dictionary[rawKey];
            NSString *key = [rawKey description];

            if (DYYYStringKeyLooksVideoBitrateList(key) && [value isKindOfClass:[NSArray class]]) {
                for (id entry in (NSArray *)value) {
                    if (![entry isKindOfClass:[NSDictionary class]]) {
                        continue;
                    }

                    if (DYYYRawBitrateDictionaryLooksHDR((NSDictionary *)entry)) {
                        if (foundHDRBitrate) {
                            *foundHDRBitrate = YES;
                        }
                    } else if (foundSDRBitrate) {
                        *foundSDRBitrate = YES;
                        return;
                    }
                }
                continue;
            }

            if ([value isKindOfClass:[NSDictionary class]] || [value isKindOfClass:[NSArray class]]) {
                DYYYCollectRawBitrateHDRStatus(value, depth + 1, foundHDRBitrate, foundSDRBitrate);
            }
        }
    } else if ([object isKindOfClass:[NSArray class]]) {
        for (id value in (NSArray *)object) {
            DYYYCollectRawBitrateHDRStatus(value, depth + 1, foundHDRBitrate, foundSDRBitrate);
        }
    }
}

static BOOL DYYYRawObjectHasOnlyHDRBitrateModels(id object) {
    BOOL foundHDRBitrate = NO;
    BOOL foundSDRBitrate = NO;
    DYYYCollectRawBitrateHDRStatus(object, 0, &foundHDRBitrate, &foundSDRBitrate);
    return foundHDRBitrate && !foundSDRBitrate;
}

static BOOL DYYYVideoModelHasOnlyHDRBitrateModels(id video) {
    if (!video) {
        return NO;
    }

    NSNumber *cachedResult = objc_getAssociatedObject(video, &kDYYYHDROnlyVideoModelKey);
    if (cachedResult) {
        return cachedResult.boolValue;
    }

    NSMutableArray *models = [NSMutableArray array];
    NSArray *bitrateModels = DYYYValuePreferringIvar(video, "_bitrateModels", @"bitrateModels");
    if ([bitrateModels isKindOfClass:[NSArray class]]) {
        [models addObjectsFromArray:bitrateModels];
    }

    NSArray *manualBitrateModels = DYYYValuePreferringIvar(video, "_manualBitrateModels", @"manualBitrateModels");
    if ([manualBitrateModels isKindOfClass:[NSArray class]]) {
        [models addObjectsFromArray:manualBitrateModels];
    }

    NSArray *bitrateRawData = DYYYValuePreferringIvar(video, "_bitrateRawData", @"bitrateRawData");
    if ([bitrateRawData isKindOfClass:[NSArray class]]) {
        [models addObjectsFromArray:bitrateRawData];
    }

    if (models.count == 0) {
        return NO;
    }

    BOOL onlyHDR = YES;
    for (id model in models) {
        if (!DYYYBitrateModelLooksHDR(model)) {
            onlyHDR = NO;
            break;
        }
    }

    objc_setAssociatedObject(video, &kDYYYHDROnlyVideoModelKey, @(onlyHDR), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return onlyHDR;
}

static BOOL DYYYAwemeModelHasOnlyHDRBitrateModels(id aweme) {
    if (!aweme) {
        return NO;
    }

    NSNumber *cachedResult = objc_getAssociatedObject(aweme, &kDYYYHDROnlyAwemeModelKey);
    if (cachedResult) {
        return cachedResult.boolValue;
    }

    BOOL onlyHDR = NO;
    BOOL shouldCacheResult = NO;
    id video = DYYYValuePreferringIvar(aweme, "_video", @"video");
    if (video) {
        shouldCacheResult = YES;
    }
    if (DYYYVideoModelHasOnlyHDRBitrateModels(video)) {
        onlyHDR = YES;
    } else {
        NSArray *albumImages = DYYYValuePreferringIvar(aweme, "_albumImages", @"albumImages");
        if ([albumImages isKindOfClass:[NSArray class]]) {
            shouldCacheResult = shouldCacheResult || albumImages.count > 0;
            for (id imageModel in albumImages) {
                id clipVideo = DYYYValuePreferringIvar(imageModel, "_clipVideo", @"clipVideo");
                if (DYYYVideoModelHasOnlyHDRBitrateModels(clipVideo)) {
                    onlyHDR = YES;
                    break;
                }
            }
        }
    }

    if (shouldCacheResult || onlyHDR) {
        objc_setAssociatedObject(aweme, &kDYYYHDROnlyAwemeModelKey, @(onlyHDR), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return onlyHDR;
}

static NSArray *DYYYFilteredSDRRawBitrateData(NSArray *rawData) {
    if (![rawData isKindOfClass:[NSArray class]] || rawData.count == 0) {
        return rawData;
    }

    NSMutableArray *sdrData = [NSMutableArray arrayWithCapacity:rawData.count];
    NSUInteger hdrCount = 0;
    for (id entry in rawData) {
        if ([entry isKindOfClass:[NSDictionary class]] && DYYYRawBitrateDictionaryLooksHDR((NSDictionary *)entry)) {
            hdrCount++;
            continue;
        }
        [sdrData addObject:entry];
    }

    if (hdrCount == 0 || sdrData.count == 0) {
        return rawData;
    }

    return [sdrData copy];
}

static NSArray *DYYYFilteredSDRBitrateModels(NSArray *models) {
    if (![models isKindOfClass:[NSArray class]] || models.count == 0) {
        return models;
    }

    NSMutableArray *sdrModels = [NSMutableArray arrayWithCapacity:models.count];
    NSUInteger hdrCount = 0;
    for (id model in models) {
        if (DYYYBitrateModelLooksHDR(model)) {
            hdrCount++;
            continue;
        }
        [sdrModels addObject:model];
    }

    // 只有 HDR 档的作品在模型层过滤；这里不清空列表，避免播放器拿不到可播档导致有声黑屏。
    if (hdrCount == 0 || sdrModels.count == 0) {
        return models;
    }

    return [sdrModels copy];
}

static void DYYYStripHDRHintsFromBitrateModels(NSArray *models) {
    if (![models isKindOfClass:[NSArray class]]) {
        return;
    }

    for (id model in models) {
        DYYYSetKVCValueIfPossible(model, @"hdrType", @0);
        DYYYSetKVCValueIfPossible(model, @"hdrBit", @8);
        DYYYSetKVCValueIfPossible(model, @"hasHdrType", @NO);
        DYYYSetKVCValueIfPossible(model, @"hasHdrBit", @NO);
    }
}

static void DYYYStripHDRHintsFromVideoModel(id video) {
    if (!DYYYShouldDisableAllHDR() || !video) {
        return;
    }

    if (objc_getAssociatedObject(video, &kDYYYHDRStrippedVideoModelKey)) {
        return;
    }
    objc_setAssociatedObject(video, &kDYYYHDRStrippedVideoModelKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    if ([video respondsToSelector:@selector(setIsSourceHDR:)]) {
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(video, @selector(setIsSourceHDR:), 0);
    }
    if ([video respondsToSelector:@selector(setHasFilterHDR:)]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(video, @selector(setHasFilterHDR:), NO);
    }

    NSArray *bitrateModels = DYYYKVCValueIfPossible(video, @"bitrateModels");
    NSArray *filteredBitrateModels = DYYYFilteredSDRBitrateModels(bitrateModels);
    if (filteredBitrateModels && filteredBitrateModels != bitrateModels) {
        DYYYSetKVCValueIfPossible(video, @"bitrateModels", filteredBitrateModels);
        bitrateModels = filteredBitrateModels;
    }
    DYYYStripHDRHintsFromBitrateModels(bitrateModels);

    NSArray *manualBitrateModels = DYYYKVCValueIfPossible(video, @"manualBitrateModels");
    NSArray *filteredManualBitrateModels = DYYYFilteredSDRBitrateModels(manualBitrateModels);
    if (filteredManualBitrateModels && filteredManualBitrateModels != manualBitrateModels) {
        DYYYSetKVCValueIfPossible(video, @"manualBitrateModels", filteredManualBitrateModels);
        manualBitrateModels = filteredManualBitrateModels;
    }
    DYYYStripHDRHintsFromBitrateModels(manualBitrateModels);

    NSArray *bitrateRawData = DYYYValuePreferringIvar(video, "_bitrateRawData", @"bitrateRawData");
    NSArray *filteredBitrateRawData = DYYYFilteredSDRRawBitrateData(bitrateRawData);
    if (filteredBitrateRawData && filteredBitrateRawData != bitrateRawData) {
        DYYYSetKVCValueIfPossible(video, @"bitrateRawData", filteredBitrateRawData);
    }
}

static void DYYYStripHDRHintsFromAwemeModel(id aweme) {
    if (!DYYYShouldDisableAllHDR() || !aweme) {
        return;
    }

    if (objc_getAssociatedObject(aweme, &kDYYYHDRStrippedAwemeModelKey)) {
        return;
    }
    objc_setAssociatedObject(aweme, &kDYYYHDRStrippedAwemeModelKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    id video = DYYYValuePreferringIvar(aweme, "_video", @"video");
    DYYYStripHDRHintsFromVideoModel(video);

    NSArray *albumImages = DYYYValuePreferringIvar(aweme, "_albumImages", @"albumImages");
    if ([albumImages isKindOfClass:[NSArray class]]) {
        for (id imageModel in albumImages) {
            DYYYStripHDRHintsFromVideoModel(DYYYValuePreferringIvar(imageModel, "_clipVideo", @"clipVideo"));
        }
    }
}

// 头像加号可能由异步动画重建图层，需要在 CALayer 写入点继续压制。
static BOOL DYYYShouldForceHideAvatarActionLayer(CALayer *layer);
static BOOL DYYYShouldClearAvatarActionLayer(CALayer *layer);
static void DYYYPrepareAvatarActionSublayer(CALayer *parentLayer, CALayer *sublayer);

// EDR / 色调映射 / HDR 元数据相关的辅助函数已全部移除。
// 这些函数原本用于从显示层抹掉 HDR（关闭 EDR、清空 EDRMetadata、
// 关闭逐帧 HDR 元数据、去掉 LUT），会降画质。
// HDR 的亮度控制统一交给下方的 setTargetBrightness: 上限处理。





// HDR 亮度限制功能已移除。
// 实测 41.1 的提亮来自系统层 EDR 背光提升（iOS 为 HDR 内容自动做的），
// 抖音只是声明「这是 HDR」，提亮动作由系统完成，App 内部拦不住。
// 试过的路径全部无效：AWEVideoPlayerScreenBrightnessManager / UIScreen.setBrightness /
// AWEDPlayerBrightnessContainer / BDSimPlayerBizConfig 的开关与阈值。


// 41.1 移除：AWEECOMIMAppSettingsService.enableVideoPreviewSupportHDR 方法已删除，
// 空 hook 只会产生安装警告日志；商城私信预览的 HDR 由 CALayer 等其余 hook 覆盖。

// 直播 / TVL / 图像解码器 / HDRMT / CAMetalLayer 的 HDR 干预 hook 已移除。


%hook CALayer

- (void)setHidden:(BOOL)hidden {
    %orig(DYYYShouldForceHideAvatarActionLayer(self) ? YES : hidden);
}

- (void)setContents:(id)contents {
    %orig(DYYYShouldClearAvatarActionLayer(self) ? nil : contents);
}

- (void)setBackgroundColor:(CGColorRef)backgroundColor {
    %orig(DYYYShouldClearAvatarActionLayer(self) ? UIColor.clearColor.CGColor : backgroundColor);
}

- (void)setOpaque:(BOOL)opaque {
    %orig(DYYYShouldClearAvatarActionLayer(self) ? NO : opaque);
}

- (void)setBorderWidth:(CGFloat)borderWidth {
    %orig(DYYYShouldClearAvatarActionLayer(self) ? 0.0 : borderWidth);
}

- (void)setBorderColor:(CGColorRef)borderColor {
    %orig(DYYYShouldClearAvatarActionLayer(self) ? UIColor.clearColor.CGColor : borderColor);
}

- (void)setShadowOpacity:(float)shadowOpacity {
    %orig(DYYYShouldClearAvatarActionLayer(self) ? 0.0f : shadowOpacity);
}

- (void)setShadowColor:(CGColorRef)shadowColor {
    %orig(DYYYShouldClearAvatarActionLayer(self) ? UIColor.clearColor.CGColor : shadowColor);
}

- (void)addSublayer:(CALayer *)layer {
    DYYYPrepareAvatarActionSublayer(self, layer);
    %orig(layer);
}

- (void)insertSublayer:(CALayer *)layer atIndex:(unsigned int)index {
    DYYYPrepareAvatarActionSublayer(self, layer);
    %orig(layer, index);
}

- (void)insertSublayer:(CALayer *)layer below:(CALayer *)sibling {
    DYYYPrepareAvatarActionSublayer(self, layer);
    %orig(layer, sibling);
}

- (void)insertSublayer:(CALayer *)layer above:(CALayer *)sibling {
    DYYYPrepareAvatarActionSublayer(self, layer);
    %orig(layer, sibling);
}

- (void)setSublayers:(NSArray<CALayer *> *)sublayers {
    for (CALayer *layer in sublayers) {
        DYYYPrepareAvatarActionSublayer(self, layer);
    }
    %orig(sublayers);
}

- (void)setWantsExtendedDynamicRangeContent:(BOOL)wantsExtendedDynamicRangeContent {
    %orig(DYYYShouldDisableAllHDR() ? NO : wantsExtendedDynamicRangeContent);
}

- (BOOL)wantsExtendedDynamicRangeContent {
    return %orig;
}

- (void)setPreferredDynamicRange:(id)preferredDynamicRange {
    %orig;
}

- (id)preferredDynamicRange {
    return %orig;
}

%end

%hook CAShapeLayer

- (void)setFillColor:(CGColorRef)fillColor {
    %orig(DYYYShouldClearAvatarActionLayer(self) ? UIColor.clearColor.CGColor : fillColor);
}

- (void)setStrokeColor:(CGColorRef)strokeColor {
    %orig(DYYYShouldClearAvatarActionLayer(self) ? UIColor.clearColor.CGColor : strokeColor);
}

%end

// 直播间真实人数

// 评论具体时间



// 前面的AWEDateTimeFormatter会导致图文视频展开时间文本变成时间戳，这里处理下

// 禁用自动进入直播间


%hook AWELandscapeFeedViewController
- (void)viewDidLoad {
    %orig;

    // 尝试优先走属性
    gFeedCV = self.collectionView;

    // 保险起见再fallback,遍历 subviews
    if (!gFeedCV) {
        gFeedCV = [DYYYUtils findSubviewOfClass:[UICollectionView class] inContainer:self.view];
    }
}
%end

%hook UICollectionView

// 拦截手指拖动
- (void)handlePan:(UIPanGestureRecognizer *)pan {

    /* 仅处理横屏Feed列表。其余collectionView直接走系统逻辑 */
    if (self != gFeedCV || !DYYYGetBool(@"DYYYVideoGesture")) {
        %orig;
        return;
    }

    /* 取触点坐标、手势状态 */
    CGPoint loc = [pan locationInView:self];
    CGFloat w = self.bounds.size.width;
    CGFloat xPct = loc.x / w; // 0.0 ~ 1.0
    UIGestureRecognizerState st = pan.state;

    /* BEGAN：判定左右 20 % 区域 → 进入亮度 / 音量模式 */
    if (st == UIGestureRecognizerStateBegan) {

        gStartY = loc.y;

        if (xPct <= 0.20) { // 左边缘 → 亮度
            gMode = DYEdgeModeBrightness;
            gStartVal = [UIScreen mainScreen].brightness;

        } else if (xPct >= 0.80) { // 右边缘 → 音量
            gMode = DYEdgeModeVolume;
            gStartVal = [[objc_getClass("AVSystemController") sharedAVSystemController] volumeForCategory:@"Audio/Video"];

        } else {
            gMode = DYEdgeModeNone; // 中间区域走原逻辑
        }
    }

    /* 调节阶段：左右边缘时吞掉滚动、修改亮度/音量 */
    if (gMode != DYEdgeModeNone) {

        if (st == UIGestureRecognizerStateChanged) {

            CGFloat delta = (gStartY - loc.y) / self.bounds.size.height; // ↑ 为正
            const CGFloat kScale = 2.0;                                  // 灵敏度
            float newVal = gStartVal + delta * kScale;
            newVal = fminf(fmaxf(newVal, 0.0), 1.0); // Clamp 0~1

            if (gMode == DYEdgeModeBrightness) {
                [UIScreen mainScreen].brightness = newVal;
                // 弹系统亮度 HUD
                [[%c(SBHUDController) sharedInstance] presentHUDWithIcon:@"Brightness" level:newVal];

            } else { // DYEdgeModeVolume
                // iOS 18 音量控制 + 系统音量 HUD
                [[objc_getClass("AVSystemController") sharedAVSystemController] setVolumeTo:newVal forCategory:@"Audio/Video"];
            }

            // 吞掉滚动：归零 translation，防止内容位移
            [pan setTranslation:CGPointZero inView:self];
        }

        /* 结束／取消：状态复位 */
        if (st == UIGestureRecognizerStateEnded || st == UIGestureRecognizerStateCancelled || st == UIGestureRecognizerStateFailed) {
            gMode = DYEdgeModeNone;
        }

        return; // 左右边缘：彻底阻断 %orig，避免翻页
    }

    /* 中间区域：直接执行原先翻页逻辑 */
    %orig;
}

%end





// 设置修改顶栏标题




// 双指长按唤起设置的手势代理：允许与页面内手势同时识别，
// 避免头像预览等全屏覆盖层吞掉触摸导致手势失效。
@interface DYYYGesturePassthroughDelegate : NSObject <UIGestureRecognizerDelegate>
+ (instancetype)shared;
@end

@implementation DYYYGesturePassthroughDelegate
+ (instancetype)shared {
    static DYYYGesturePassthroughDelegate *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
      instance = [[DYYYGesturePassthroughDelegate alloc] init];
    });
    return instance;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return NO;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRequireFailureOfGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return NO;
}
@end



%hook AWEFeedVideoButton
- (id)touchUpInsideBlock {
    id r = %orig;

    // 只有收藏按钮才显示确认弹窗
    if (DYYYGetBool(@"DYYYCollectTips") && [self.accessibilityLabel isEqualToString:@"收藏"]) {

        dispatch_async(dispatch_get_main_queue(), ^{
          [DYYYBottomAlertView showAlertWithTitle:@"收藏确认"
                                          message:@"是否确认/取消收藏？"
                                        avatarURL:nil
                                 cancelButtonText:nil
                                confirmButtonText:nil
                                     cancelAction:nil
                                      closeAction:nil
                                    confirmAction:^{
                                      if (r && [r isKindOfClass:NSClassFromString(@"NSBlock")]) {
                                          ((void (^)(void))r)();
                                      }
                                    }];
        });

        return nil;
    }

    return r;
}
%end



%hook AWEPlayInteractionTimestampElement

- (id)timestampLabel {
    UILabel *label = %orig;
    BOOL isEnableArea = DYYYGetBool(@"DYYYEnableArea");
    if (!isEnableArea) {
        return label;
    }

    // 颜色：模式 + 固定值 + 渐变值 三者折算。
    // 向后兼容：旧版用「属地随机渐变」开关 + 直接把 random_gradient 写进颜色框，
    // 这里保留开关优先级——开关开着就强制随机渐变，否则走新模式折算。
    NSUserDefaults *regionDefaults = [NSUserDefaults standardUserDefaults];
    NSString *labelColorHex = nil;
    if (DYYYGetBool(@"DYYYEnableRandomGradient")) {
        labelColorHex = @"random_gradient";
    } else {
        labelColorHex = [DYYYUtils colorSchemeForMode:[regionDefaults objectForKey:@"DYYYRegionColorMode"]
                                          fixedValue:[regionDefaults objectForKey:@"DYYYLabelColor"]
                                       gradientValue:[regionDefaults objectForKey:@"DYYYRegionGradientColors"]];
    }

    if (DYYYGetBool(@"DYYYBoldTimestamp") && label.font) {
        label.font = [UIFont boldSystemFontOfSize:label.font.pointSize];
    }

    // 诊断：颜色值为空时应当走白色分支。若这里打出 scheme=(nil) 而实际显示是黑色，
    // 说明问题不在「取值」而在「应用」环节（例如 attributedText 被别处覆盖）。
    static NSString *lastLoggedScheme = nil;
    NSString *currentScheme = labelColorHex ?: @"";
    if (![currentScheme isEqualToString:lastLoggedScheme ?: @""]) {
        lastLoggedScheme = [currentScheme copy];
        NSUserDefaults *logDefaults = [NSUserDefaults standardUserDefaults];
        NSLog(@"[DYYY][region-color] mode=%@ value=%@ scheme=%@",
              [logDefaults objectForKey:@"DYYYRegionColorMode"] ?: @"(空)",
              [logDefaults objectForKey:@"DYYYLabelColor"] ?: @"(空)",
              currentScheme.length > 0 ? currentScheme : @"(空→白色)");
    }

    // 发布时间 + 发布地区：实现在 DYYYUtils，这边只负责开关与配色。
    //
    // 原先这里有 200 多行内联逻辑（本地表 / GeoNames / 缓存 / 拼接），
    // 与 DYYYUtils 里同名能力重复，且 Utils 那份更完整（磁盘缓存、1000 条内存缓存、
    // ipAttribution 兜底、异步过期防护），但从未被调用。
    // 现在统一走 Utils，Hook 层只做参数准备与布局收尾。
    [DYYYUtils processAndApplyIPLocationToLabel:label
                                       forModel:self.model
                                 withLabelColor:labelColorHex];

    // 缩放与上移属于布局，留在 Hook 层处理。
    NSString *ipScaleValue = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYNicknameScale"];
    if (ipScaleValue.length > 0) {
        CGFloat offset = DYYYGetFloat(@"DYYYIPLabelVerticalOffset");
        label.transform = CGAffineTransformMakeTranslation(0, offset > 0 ? -offset : -3);
    }

    return label;
}

+ (BOOL)shouldActiveWithData:(id)arg1 context:(id)arg2 {
    return DYYYGetBool(@"DYYYEnableArea");
}

%end




// 对新版文案的偏移（33.0以上）


%hook AWEFeedVideoButton

- (void)setImage:(id)arg1 {
    UIImage *imageToApply = arg1;
    NSString *nameString = nil;

    if ([self respondsToSelector:@selector(imageNameString)]) {
        IMP imp = [self methodForSelector:@selector(imageNameString)];
        if (imp) {
            NSString *(*func)(id, SEL) = (NSString * (*)(id, SEL)) imp;
            if (func) {
                nameString = func(self, @selector(imageNameString));
            }
        }
    }

    NSString *customFileName = DYYYCustomIconFileNameForButtonName(nameString);
    if (customFileName.length > 0) {
        UIImage *customImage = DYYYLoadCustomImage(customFileName, CGSizeMake(44.0, 44.0));
        if (customImage) {
            imageToApply = customImage;
        }
    }

    %orig(imageToApply);
}

%end


// 获取资源的地址

// 应用内推送毛玻璃效果

// 为 AWEUserActionSheetView 添加毛玻璃效果


// 启用自动勾选原图

// 屏蔽直播PCDN

// PCDN启动任务hook

// 投屏忽略 VPN 检测





// 调整直播默认清晰度功能
static NSArray<NSString *> *dyyy_qualityRank = nil;

%hook HTSLiveStreamQualityFragment

- (void)setupStreamQuality:(id)arg1 {
    %orig;

    NSString *preferredQuality = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYLiveQuality"];
    if (!preferredQuality || [preferredQuality isEqualToString:@"自动"]) {
        NSLog(@"[DYYY] Live quality auto - skipping hook");
        return;
    }

    BOOL preferLower = YES;
    NSLog(@"[DYYY] preferredQuality=%@ preferLower=%@", preferredQuality, @(preferLower));

    NSArray *qualities = self.streamQualityArray;
    if (!qualities || qualities.count == 0) {
        qualities = [self getQualities];
    }
    if (!qualities || qualities.count == 0) {
        return;
    }

    if (!dyyy_qualityRank) {
        dyyy_qualityRank = @[ @"蓝光帧彩", @"蓝光", @"超清", @"高清", @"标清" ];
    }
    NSArray *orderedNames = dyyy_qualityRank;

    // Map available names to their indices in the provided order
    NSMutableDictionary<NSString *, NSNumber *> *nameToIndex = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *availableNames = [NSMutableArray array];
    NSMutableArray<NSNumber *> *rankArray = [NSMutableArray array];
    for (NSInteger i = 0; i < qualities.count; i++) {
        id q = qualities[i];
        NSString *name = nil;
        if ([q respondsToSelector:@selector(name)]) {
            name = [q name];
        } else {
            name = [q valueForKey:@"name"];
        }
        if (name) {
            [availableNames addObject:name];
            nameToIndex[name] = @(i);
            NSInteger rank = [orderedNames indexOfObject:name];
            if (rank != NSNotFound) {
                [rankArray addObject:@(rank)];
            }
        }
    }
    NSLog(@"[DYYY] available qualities: %@", availableNames);

    BOOL qualityDesc = YES; // ranks ascending -> high to low
    BOOL qualityAsc = YES;  // ranks descending -> low to high
    for (NSInteger i = 1; i < rankArray.count; i++) {
        NSInteger prev = rankArray[i - 1].integerValue;
        NSInteger curr = rankArray[i].integerValue;
        if (curr < prev) {
            qualityDesc = NO;
        }
        if (curr > prev) {
            qualityAsc = NO;
        }
    }

    NSInteger count = availableNames.count;
    NSInteger (^convertIndex)(NSInteger) = ^NSInteger(NSInteger idx) {
      if (qualityAsc && !qualityDesc) {
          return count - 1 - idx;
      }
      return idx;
    };

    NSArray *searchOrder = orderedNames;

    NSNumber *indexToUse = nameToIndex[preferredQuality];
    if (indexToUse) {
        NSInteger finalIdx = convertIndex(indexToUse.integerValue);
        NSLog(@"[DYYY] exact quality %@ found at index %ld", preferredQuality, (long)finalIdx);
        [self setResolutionWithIndex:finalIdx isManual:YES beginChange:nil completion:nil];
        return;
    }

    NSInteger targetPos = [orderedNames indexOfObject:preferredQuality];
    if (targetPos == NSNotFound) {
        NSLog(@"[DYYY] preferred quality %@ not in list", preferredQuality);
        return;
    }

    NSInteger step = preferLower ? 1 : -1;
    BOOL applied = NO;
    for (NSInteger pos = targetPos + step; pos >= 0 && pos < searchOrder.count; pos += step) {
        NSString *candidate = searchOrder[pos];
        NSNumber *idx = nameToIndex[candidate];
        if (idx) {
            NSInteger finalIdx = convertIndex(idx.integerValue);
            NSLog(@"[DYYY] fallback quality %@ at index %ld", candidate, (long)finalIdx);
            [self setResolutionWithIndex:finalIdx isManual:YES beginChange:nil completion:nil];
            applied = YES;
            break;
        }
    }
    if (!applied) {
        NSLog(@"[DYYY] no suitable fallback quality found");
    }
}

%end

// 强制启用新版抖音长按 UI（现代风）



// 禁用个人资料自动进入橱窗


%hook AWEPlayInteractionSpeedController

static CGFloat currentLongPressSpeed = 0;
static CGFloat initialTouchX = 0;
static BOOL isGestureActive = NO;

- (CGFloat)longPressFastSpeedValue {
    float longPressSpeed = DYYYGetFloat(@"DYYYLongPressSpeed");
    if (longPressSpeed == 0) {
        longPressSpeed = 2.0;
    }
    return longPressSpeed;
}

- (void)changeSpeed:(double)speed {
    float longPressSpeed = DYYYGetFloat(@"DYYYLongPressSpeed");

    if (isGestureActive && currentLongPressSpeed > 0) {
        %orig(currentLongPressSpeed);
        return;
    }

    if (speed == 2.0 && longPressSpeed != 0 && longPressSpeed != 2.0) {
        %orig(longPressSpeed);
        return;
    }

    if (speed <= 1.0 && dyyyLongPressLockedSpeedActive) {
        DYYYEndLockedLongPressSpeedAndRestoreIfNeeded();
    }

    %orig(speed);
}

- (void)handleLongPressFastSpeed:(UILongPressGestureRecognizer *)gesture {
    BOOL enableSpeedGesture = DYYYGetBool(@"DYYYEnableLongPressSpeedGesture");
    CGPoint location = [gesture locationInView:gesture.view];
    static CGFloat initialTouchY = 0;
    BOOL isBeginning = gesture.state == UIGestureRecognizerStateBegan;
    BOOL isEnding = gesture.state == UIGestureRecognizerStateEnded ||
                    gesture.state == UIGestureRecognizerStateCancelled ||
                    gesture.state == UIGestureRecognizerStateFailed;

    if (isBeginning) {
        dyyyLongPressFastSpeedActive = YES;
        dyyyLongPressLockedSpeedActive = NO;
    } else if (isEnding) {
        isGestureActive = NO;
        currentLongPressSpeed = 0;
        initialTouchY = 0;
        dyyyLongPressFastSpeedActive = NO;
    }

    %orig;

    if (isEnding) {
        DYYYScheduleConfiguredPlaybackSpeedRestore();
    }

    if (!enableSpeedGesture) {
        return;
    }

    if (isBeginning) {
        initialTouchY = location.y;
        isGestureActive = YES;

        float longPressSpeed = DYYYGetFloat(@"DYYYLongPressSpeed");
        if (longPressSpeed == 0) {
            longPressSpeed = 2.0;
        }
        currentLongPressSpeed = longPressSpeed;
    }
    else if (gesture.state == UIGestureRecognizerStateChanged && isGestureActive) {
        CGFloat deltaY = location.y - initialTouchY;
        CGFloat threshold = 10.0;

        if (fabs(deltaY) > threshold) {
            CGFloat speedChange;
            speedChange = (deltaY > 0) ? 0.25 : -0.25;

            CGFloat newSpeed = currentLongPressSpeed + speedChange;
            newSpeed = MAX(0.5, MIN(3.0, newSpeed));

            if (newSpeed != currentLongPressSpeed) {
                currentLongPressSpeed = newSpeed;
                initialTouchY = location.y;
                [self changeSpeed:currentLongPressSpeed];
            }
        }
    }
}

%end

%group DYYYLongPressPointCallbacks
%hook AWEPlayInteractionSpeedController
- (void)handleLongPressLockedSpeedBegan {
    dyyyLongPressFastSpeedActive = YES;
    dyyyLongPressLockedSpeedActive = NO;
    %orig;
}

- (void)handleLongPressLockedDoubleSpeedChanged:(CGPoint)location gesture:(UIGestureRecognizer *)gesture {
    dyyyLongPressFastSpeedActive = YES;
    dyyyLongPressLockedSpeedActive = NO;
    %orig(location, gesture);
}

- (void)handleLongPressLockedDoubleSpeedEnded:(CGPoint)location gesture:(UIGestureRecognizer *)gesture {
    %orig(location, gesture);
    dyyyLongPressFastSpeedActive = NO;
    dyyyLongPressLockedSpeedActive = YES;
}

%end
%end

%group DYYYLongPressControlCallback
%hook AWEPlayInteractionSpeedController
- (void)longPressSpeedControlDidChangeSpeed:(id)speedControl {
    %orig(speedControl);
    // 回调参数是控件对象，是否退出锁速应读取原生状态。
    if (dyyyLongPressLockedSpeedActive && [self respondsToSelector:@selector(isLockSpeed)] && !self.isLockSpeed) {
        DYYYEndLockedLongPressSpeedAndRestoreIfNeeded();
    }
}
%end
%end

%hook UILabel

- (void)setText:(NSString *)text {
    UIView *superview = self.superview;

    if ([superview isKindOfClass:%c(AFDFastSpeedView)] && text) {
        CGFloat displaySpeed = isGestureActive && currentLongPressSpeed > 0 ? currentLongPressSpeed : DYYYGetFloat(@"DYYYLongPressSpeed");
        if (displaySpeed == 0) {
            displaySpeed = 2.0;
        }

        NSString *speedString = [NSString stringWithFormat:@"%.2f", displaySpeed];
        if ([speedString hasSuffix:@".00"]) {
            speedString = [speedString substringToIndex:speedString.length - 3];
        } else if ([speedString hasSuffix:@"0"] && [speedString containsString:@"."]) {
            speedString = [speedString substringToIndex:speedString.length - 1];
        }

        if ([text containsString:@"2"]) {
            text = [text stringByReplacingOccurrencesOfString:@"2" withString:speedString];
        }
    }

    %orig(text);
}
%end

// 强制启用保存他人头像



%group EnableStickerSaveMenu
static __weak YYAnimatedImageView *targetStickerView = nil;
static BOOL dyyyShouldUseLastStickerURL = NO;

%hook _TtCV28AWECommentPanelListSwiftImpl6NEWAPI27CommentCellStickerComponent

- (void)handleLongPressWithGes:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) {
        if ([gesture.view isKindOfClass:%c(YYAnimatedImageView)]) {
            targetStickerView = (YYAnimatedImageView *)gesture.view;
            NSLog(@"DYYY 长按表情：%@", targetStickerView);
        } else {
            targetStickerView = nil;
        }
    }

    %orig;
}

%end

%hook _TtC33AWECommentLongPressPanelSwiftImpl37CommentLongPressPanelSaveImageElement

- (BOOL)elementShouldShow {
    BOOL shouldShow = %orig;
    if (!DYYYGetBool(@"DYYYForceDownloadEmotion") && !DYYYGetBool(@"DYYYForceDownloadCommentAudio")) {
        return shouldShow;
    }
    AWECommentLongPressPanelContext *context = [self commentPageContext];
    AWECommentModel *selected = [context selectdComment] ?: [[context params] selectdComment];
    AWEIMStickerModel *sticker = [selected sticker];
    NSArray *originURLList = sticker.staticURLModel.originURLList;
    if (originURLList.count > 0) {
        return YES;
    }
    AWECommentAudioModel *audio = [selected audioModel];
    if (audio && audio.content) {
        return YES;
    }
    return shouldShow;
}

- (void)elementTapped {
    AWECommentLongPressPanelContext *context = [self commentPageContext];
    AWECommentLongPressPanelParam *params = [context params];
    AWECommentModel *comment = [context selectdComment] ?: [params selectdComment];
    
    // 判断保存类型(表情包/音频/图片)
    AWEIMStickerModel *sticker = [comment sticker];
    NSArray *stickerURLList = sticker.staticURLModel.originURLList;
    BOOL hasSticker = (stickerURLList.count > 0);

    AWECommentAudioModel *audio = [comment audioModel];
    BOOL hasAudio = (audio && audio.content);
    
    NSArray *imageList = nil;
    if ([comment respondsToSelector:@selector(imageList)]) {
        imageList = [comment imageList];
    }
    BOOL hasImages = (imageList && imageList.count > 0);
    
    // 表情包保存逻辑
    if (hasSticker && DYYYGetBool(@"DYYYForceDownloadEmotion")) {
        NSString *urlString = dyyyShouldUseLastStickerURL ? stickerURLList.lastObject : stickerURLList.firstObject;
        dyyyShouldUseLastStickerURL = NO;
        NSURL *stickerURL = [NSURL URLWithString:urlString];
        
        if (stickerURL) {
            [DYYYManager downloadMedia:stickerURL
                             mediaType:MediaTypeHeic
                                 audio:nil
                            completion:^(BOOL success) {
                              if (!success && stickerURLList.count > 1) {
                                  dyyyShouldUseLastStickerURL = YES;
                              }
                            }];
            return;
        }
    }

    // 音频保存逻辑
    if (hasAudio && DYYYGetBool(@"DYYYForceDownloadCommentAudio")) {
        NSString *audioContent = audio.content;
        
        NSString *userName = @"未知用户";
        if (comment.author && [comment.author respondsToSelector:@selector(nickname)]) {
            NSString *nickname = [comment.author performSelector:@selector(nickname)];
            if (nickname && nickname.length > 0) {
                userName = nickname;
            }
        }
        
        [DYYYManager downloadAndShareCommentAudio:audioContent
                                         userName:userName
                                       createTime:comment.createTime];
        return;
    }

    // 图片保存逻辑
    if (hasImages && DYYYGetBool(@"DYYYForceDownloadCommentImage")) {
        // 检查 is_pic_inflow 判断是保存全部还是单张
        // is_pic_inflow = 1: 点开具体图片后长按 -> 只保存当前图片
        // is_pic_inflow = 0: 直接在评论区长按 -> 保存全部图片
        NSDictionary *extraParams = [params extraParams];
        BOOL isPicInflow = NO;
        if (extraParams && [extraParams isKindOfClass:[NSDictionary class]]) {
            id isPicInflowValue = extraParams[@"is_pic_inflow"];
            if (isPicInflowValue) {
                isPicInflow = [isPicInflowValue integerValue] == 1;
            }
        }
        
        NSInteger currentIndex = -1; // -1 表示保存全部
        
        if (isPicInflow) {
            // 使用 DYYYUtils 封装的方法查找目标控制器
            UIViewController *topVC = [DYYYUtils topView];
            
            // 获取 Ivar 定义的类和目标控制器类
            // 41.1: CommentMediaFeedCellViewController 点号名不可查，mangled 名回退
            Class ivarClass = DYYYResolveSwiftClass("AWECommentMediaFeedSwfitImpl.CommentMediaFeedCellViewController",
                                                    "_TtC28AWECommentMediaFeedSwfitImpl34CommentMediaFeedCellViewController");
            Class targetClass = NSClassFromString(@"AWECommentMediaFeedSwfitImpl.CommentMediaFeedCommonImageCellViewController");
            
            if (ivarClass && targetClass && topVC) {
                Ivar multiIndexIvar = class_getInstanceVariable(ivarClass, "currentIndexInMultiImageList");
                if (multiIndexIvar) {
                    UIViewController *cellVC = [DYYYUtils findViewControllerOfClass:targetClass inViewController:topVC];
                    if (cellVC) {
                        ptrdiff_t offset = ivar_getOffset(multiIndexIvar);
                        NSInteger *ptr = (NSInteger *)((char *)(__bridge void *)cellVC + offset);
                        currentIndex = *ptr;
                    }
                }
            }
        }
        
        NSString *hint = (currentIndex >= 0) ? @"正在保存当前图片..." : 
            [NSString stringWithFormat:@"正在保存 %lu 张图片...", (unsigned long)imageList.count];
        [DYYYUtils showToast:hint];
        
        [DYYYManager saveCommentImages:imageList
                            currentIndex:currentIndex
                            completion:^(NSInteger successCount, NSInteger livePhotoCount, NSInteger failedCount) {
            NSMutableString *message = [NSMutableString stringWithFormat:@"成功保存 %ld 张", (long)successCount];
            if (livePhotoCount > 0) {
                [message appendFormat:@"\n(含 %ld 张实况照片)", (long)livePhotoCount];
            }
            if (failedCount > 0) {
                [message appendFormat:@"\n失败 %ld 张", (long)failedCount];
            }
            [DYYYUtils showToast:message];
        }];
        return;
    }
    
    // 默认行为
    %orig;
}

%end

%hook UIMenu

+ (instancetype)menuWithTitle:(NSString *)title image:(UIImage *)image identifier:(UIMenuIdentifier)identifier options:(UIMenuOptions)options children:(NSArray<UIMenuElement *> *)children {
    BOOL hasAddStickerOption = NO;
    BOOL hasSaveLocalOption = NO;

    for (UIMenuElement *element in children) {
        NSString *elementTitle = nil;

        if ([element isKindOfClass:%c(UIAction)]) {
            elementTitle = [(UIAction *)element title];
        } else if ([element isKindOfClass:%c(UICommand)]) {
            elementTitle = [(UICommand *)element title];
        }

        if ([elementTitle isEqualToString:@"添加到表情"]) {
            hasAddStickerOption = YES;
        } else if ([elementTitle isEqualToString:@"保存到相册"]) {
            hasSaveLocalOption = YES;
        }
    }

    if (hasAddStickerOption && !hasSaveLocalOption) {
        NSMutableArray *newChildren = [children mutableCopy];

        UIAction *saveAction = [%c(UIAction) actionWithTitle:@"保存到相册"
                                                                 image:nil
                                                            identifier:nil
                                                               handler:^(__kindof UIAction *_Nonnull action) {
                                                                 // 使用全局变量 targetStickerView 保存当前长按的表情
                                                                 if (targetStickerView) {
                                                                     [DYYYManager saveAnimatedSticker:targetStickerView];
                                                                 } else {
                                                                     [DYYYUtils showToast:@"无法获取表情视图"];
                                                                 }
                                                               }];

        [newChildren addObject:saveAction];
        return %orig(title, image, identifier, options, newChildren);
    }

    return %orig;
}

%end
%end


static NSString *DYYYIMMessageStringValue(id object, NSString *selectorName) {
    if (!object || selectorName.length == 0) {
        return nil;
    }
    SEL selector = NSSelectorFromString(selectorName);
    if (!selector || ![object respondsToSelector:selector]) {
        return nil;
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    id value = [object performSelector:selector];
#pragma clang diagnostic pop
    if ([value isKindOfClass:[NSString class]] && [value length] > 0) {
        return value;
    }
    return nil;
}

static NSURL *DYYYIMEmotionDownloadURLFromMessage(AWEIMGiphyMessage *giphyMessage) {
    if (!giphyMessage) {
        return nil;
    }
    NSString *urlString = nil;
    if (giphyMessage.giphyURL.originURLList.count > 0) {
        urlString = giphyMessage.giphyURL.originURLList.firstObject;
    }
    if (urlString.length == 0) {
        NSString *animateURL = DYYYIMMessageStringValue(giphyMessage, @"animateURL");
        if (animateURL.length > 0) {
            urlString = animateURL;
        }
    }
    if (urlString.length == 0) {
        NSString *displayIconURL = DYYYIMMessageStringValue(giphyMessage, @"displayIconURL");
        if (displayIconURL.length > 0) {
            urlString = displayIconURL;
        }
    }
    if (urlString.length == 0) {
        return nil;
    }
    return [NSURL URLWithString:urlString];
}

static AWEIMCustomMenuModel *DYYYIMCreateDownloadMenuItem(AWEIMReusableCommonCell *cell) {
    if (!cell) {
        return nil;
    }
    __weak AWEIMReusableCommonCell *weakCell = cell;
    AWEIMCustomMenuModel *menuItem = [%c(AWEIMCustomMenuModel) new];
    menuItem.title = @"保存表情";
    menuItem.imageName = @"im_emoticon_interactive_tab_new";
    menuItem.trackerName = @"保存表情";
    menuItem.willPerformMenuActionSelectorBlock = ^(id arg1) {
      AWEIMReusableCommonCell *strongCell = weakCell;
      if (!strongCell) {
          [DYYYUtils showToast:@"无法获取表情包信息"];
          return;
      }
      AWEIMMessageComponentContext *context = (AWEIMMessageComponentContext *)strongCell.currentContext;
      if (!context || ![context.message isKindOfClass:%c(AWEIMGiphyMessage)]) {
          [DYYYUtils showToast:@"无法获取表情包信息"];
          return;
      }
      NSURL *downloadURL = DYYYIMEmotionDownloadURLFromMessage((AWEIMGiphyMessage *)context.message);
      if (!downloadURL) {
          [DYYYUtils showToast:@"无法获取表情包链接"];
          return;
      }
      [DYYYManager downloadMedia:downloadURL
                       mediaType:MediaTypeHeic
                           audio:nil
                      completion:^(BOOL success){
                      }];
    };
    return menuItem;
}

static NSArray *DYYYIMMenuItemsByAddingDownloadAction(NSArray *menuItems, id cell) {
    if (!DYYYGetBool(@"DYYYForceDownloadIMEmotion")) {
        return menuItems;
    }
    if (!menuItems || !cell) {
        return menuItems;
    }
    AWEIMReusableCommonCell *commonCell = [cell isKindOfClass:%c(AWEIMReusableCommonCell)] ? (AWEIMReusableCommonCell *)cell : nil;
    if (!commonCell) {
        return menuItems;
    }
    AWEIMMessageComponentContext *context = (AWEIMMessageComponentContext *)commonCell.currentContext;
    if (!context || ![context.message isKindOfClass:%c(AWEIMGiphyMessage)]) {
        return menuItems;
    }
    for (AWEIMCustomMenuModel *item in menuItems) {
        if ([item isKindOfClass:%c(AWEIMCustomMenuModel)] && [item.title isEqualToString:@"保存表情"]) {
            return menuItems;
        }
    }
    NSMutableArray *newMenuItems = [menuItems mutableCopy];
    AWEIMCustomMenuModel *downloadItem = DYYYIMCreateDownloadMenuItem(commonCell);
    if (downloadItem) {
        [newMenuItems addObject:downloadItem];
    }
    return newMenuItems ?: menuItems;
}






static id DYYYAvatarObjectForSelector(id object, SEL selector) {
    if (!object || !selector || ![object respondsToSelector:selector]) {
        return nil;
    }
    NSMethodSignature *signature = [object methodSignatureForSelector:selector];
    if (signature.numberOfArguments != 2 || signature.methodReturnType[0] != '@') {
        return nil;
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    @try {
        return [object performSelector:selector];
    } @catch (__unused NSException *exception) {
        // 私有 getter 在旧版或初始化阶段不可用时，跳过当前附加视图。
        return nil;
    }
#pragma clang diagnostic pop
}

static UIView *DYYYAvatarViewForSelector(id object, SEL selector) {
    id value = DYYYAvatarObjectForSelector(object, selector);
    return [value isKindOfClass:[UIView class]] ? value : nil;
}

static char kDYYYAvatarFollowApplyingKey;
static char kDYYYAvatarFollowDeferredApplyKey;
static char kDYYYAvatarFollowScopeViewKey;
static char kDYYYAvatarActionHiddenViewKey;
static char kDYYYAvatarActionRemovedViewKey;
static char kDYYYAvatarActionChromeViewKey;
static char kDYYYAvatarActionHiddenLayerKey;
static char kDYYYAvatarActionChromeLayerKey;
static char kDYYYAvatarSurroundingHiddenViewKey;

static BOOL DYYYAvatarFollowOptionsEnabled(void) {
    return DYYYGetBool(@"DYYYHideLOTAnimationView") || DYYYGetBool(@"DYYYHideFollowPromptView");
}

static BOOL DYYYShouldForceHideAvatarActionLayer(CALayer *layer) {
    return layer && objc_getAssociatedObject(layer, &kDYYYAvatarActionHiddenLayerKey) && DYYYAvatarFollowOptionsEnabled();
}

static BOOL DYYYShouldClearAvatarActionLayer(CALayer *layer) {
    if (!layer || (!objc_getAssociatedObject(layer, &kDYYYAvatarActionChromeLayerKey) &&
                   !objc_getAssociatedObject(layer, &kDYYYAvatarActionHiddenLayerKey))) {
        return NO;
    }
    return DYYYAvatarFollowOptionsEnabled();
}

static void DYYYMarkAvatarActionLayerHidden(CALayer *layer) {
    if (!layer) {
        return;
    }

    objc_setAssociatedObject(layer, &kDYYYAvatarActionHiddenLayerKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    layer.hidden = YES;
    for (CALayer *sublayer in [layer.sublayers copy]) {
        DYYYMarkAvatarActionLayerHidden(sublayer);
    }
}

static void DYYYMarkAvatarActionLayerChrome(CALayer *layer) {
    if (!layer) {
        return;
    }

    objc_setAssociatedObject(layer, &kDYYYAvatarActionChromeLayerKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    layer.contents = nil;
    layer.opaque = NO;
    layer.backgroundColor = UIColor.clearColor.CGColor;
    layer.borderWidth = 0.0;
    layer.borderColor = UIColor.clearColor.CGColor;
    layer.shadowOpacity = 0.0;
    layer.shadowColor = UIColor.clearColor.CGColor;
    if ([layer isKindOfClass:[CAShapeLayer class]]) {
        CAShapeLayer *shapeLayer = (CAShapeLayer *)layer;
        shapeLayer.fillColor = UIColor.clearColor.CGColor;
        shapeLayer.strokeColor = UIColor.clearColor.CGColor;
    }

    for (CALayer *sublayer in [layer.sublayers copy]) {
        DYYYMarkAvatarActionLayerHidden(sublayer);
    }
}

static void DYYYPrepareAvatarActionSublayer(CALayer *parentLayer, CALayer *sublayer) {
    if (!parentLayer || !sublayer) {
        return;
    }

    BOOL isSuppressedTree = objc_getAssociatedObject(parentLayer, &kDYYYAvatarActionChromeLayerKey) ||
                            objc_getAssociatedObject(parentLayer, &kDYYYAvatarActionHiddenLayerKey);
    if (isSuppressedTree && DYYYAvatarFollowOptionsEnabled()) {
        DYYYMarkAvatarActionLayerHidden(sublayer);
    }
}

static void DYYYMarkAvatarActionViewHidden(UIView *view) {
    if (!view) {
        return;
    }

    objc_setAssociatedObject(view, &kDYYYAvatarActionHiddenViewKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!view.hidden) view.hidden = YES;
}

static BOOL DYYYShouldForceAvatarActionViewHidden(UIView *view) {
    if (!view) {
        return NO;
    }

    BOOL hideVisual = objc_getAssociatedObject(view, &kDYYYAvatarActionHiddenViewKey) != nil;
    BOOL removeView = objc_getAssociatedObject(view, &kDYYYAvatarActionRemovedViewKey) != nil;
    if (!hideVisual && !removeView) {
        return NO;
    }
    return (hideVisual && DYYYAvatarFollowOptionsEnabled()) || (removeView && DYYYGetBool(@"DYYYHideFollowPromptView"));
}

static BOOL DYYYShouldClearAvatarActionViewChrome(UIView *view) {
    return view && objc_getAssociatedObject(view, &kDYYYAvatarActionChromeViewKey) && DYYYGetBool(@"DYYYHideLOTAnimationView");
}

static void DYYYHideAvatarVisualForSelector(id object, SEL selector) {
    UIView *view = DYYYAvatarViewForSelector(object, selector);
    if (view) {
        view.hidden = YES;
    }
}

static void DYYYMarkAvatarSurroundingViewHidden(UIView *view) {
    if (!view) {
        return;
    }

    objc_setAssociatedObject(view, &kDYYYAvatarSurroundingHiddenViewKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!view.hidden) view.hidden = YES;
    if (view.userInteractionEnabled) view.userInteractionEnabled = NO;
}

static BOOL DYYYShouldForceAvatarSurroundingViewHidden(UIView *view) {
    return view && objc_getAssociatedObject(view, &kDYYYAvatarSurroundingHiddenViewKey) && DYYYGetBool(@"DYYYHideAvatarButton");
}

static void DYYYHideAvatarSurroundingVisualForSelector(id object, SEL selector) {
    UIView *view = DYYYAvatarViewForSelector(object, selector);
    DYYYMarkAvatarSurroundingViewHidden(view);
}

static void DYYYApplyAvatarSurroundingSettingsForOwner(id owner) {
    if (!owner || !DYYYGetBool(@"DYYYHideAvatarButton")) {
        return;
    }

    for (NSString *selectorName in @[
             @"colorRingView",
             @"storyRingView",
             @"story25RingView",
             @"decorationView",
             @"avatarDecorationView",
             @"avatarPendantView",
             @"avatarLiveMarkView",
             @"liveMarkView",
             @"avatarLiveTagView",
             @"liveTagView",
         ]) {
        DYYYHideAvatarSurroundingVisualForSelector(owner, NSSelectorFromString(selectorName));
    }
}

static void DYYYRemoveAvatarView(UIView *view) {
    if (!view) {
        return;
    }
    objc_setAssociatedObject(view, &kDYYYAvatarActionRemovedViewKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!view.hidden) view.hidden = YES;
    if (view.userInteractionEnabled) view.userInteractionEnabled = NO;
}

static void DYYYHideAvatarFollowLayerContents(UIView *view) {
    if (!view) {
        return;
    }
    objc_setAssociatedObject(view, &kDYYYAvatarActionChromeViewKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    view.backgroundColor = UIColor.clearColor;
    view.opaque = NO;
    DYYYMarkAvatarActionLayerChrome(view.layer);
}

static void DYYYClearAvatarActionLayerChrome(CALayer *layer) {
    DYYYMarkAvatarActionLayerChrome(layer);
}

static void DYYYClearAvatarActionSubviewChrome(UIView *view) {
    if (!view) {
        return;
    }

    objc_setAssociatedObject(view, &kDYYYAvatarActionChromeViewKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    view.backgroundColor = UIColor.clearColor;
    view.opaque = NO;
    DYYYClearAvatarActionLayerChrome(view.layer);

    for (UIView *subview in [view.subviews copy]) {
        DYYYClearAvatarActionSubviewChrome(subview);
    }
}

static void DYYYClearAvatarActionViewChrome(UIView *view) {
    if (!view) {
        return;
    }

    objc_setAssociatedObject(view, &kDYYYAvatarActionChromeViewKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    view.backgroundColor = UIColor.clearColor;
    view.opaque = NO;
    DYYYClearAvatarActionLayerChrome(view.layer);

    for (UIView *subview in [view.subviews copy]) {
        DYYYClearAvatarActionSubviewChrome(subview);
    }
}

static BOOL DYYYIsLegacyAvatarFollowAnimationView(UIView *view) {
    Class promptClass = NSClassFromString(@"AWEPlayInteractionFollowPromptView");
    UIView *ancestor = view.superview;
    for (NSInteger depth = 0; ancestor && depth < 6; depth++, ancestor = ancestor.superview) {
        if (promptClass && [ancestor isKindOfClass:promptClass]) {
            return YES;
        }
    }
    return NO;
}

static BOOL DYYYHideAvatarFollowIconInView(UIView *view) {
    if (!view) {
        return NO;
    }

    NSString *className = NSStringFromClass(view.class);
    if ([className isEqualToString:@"LOTAnimationView"]) {
        DYYYHideAvatarFollowLayerContents(view);
        return YES;
    }

    if ([className isEqualToString:@"AWEPlayInteractionStaticFollowAnimationView"]) {
        BOOL foundIcon = NO;
        for (NSString *selectorName in @[ @"plusImageView", @"tickImageView" ]) {
            UIView *iconView = DYYYAvatarViewForSelector(view, NSSelectorFromString(selectorName));
            if (iconView) {
                DYYYMarkAvatarActionViewHidden(iconView);
                foundIcon = YES;
            }
        }
        if (!foundIcon) {
            DYYYHideAvatarFollowLayerContents(view);
        }
        return YES;
    }

    BOOL foundIcon = NO;
    for (UIView *subview in view.subviews) {
        foundIcon = DYYYHideAvatarFollowIconInView(subview) || foundIcon;
    }
    return foundIcon;
}

static BOOL DYYYIsAvatarFollowContainerView(UIView *view) {
    NSString *className = NSStringFromClass(view.class);
    return [className containsString:@"Follow"] || [className containsString:@"follow"] ||
           [className containsString:@"Prompt"] || [className containsString:@"Add"] ||
           [className containsString:@"SendMessage"] || [className containsString:@"sendMessage"] ||
           [className containsString:@"SendMsg"] || [className containsString:@"sendMsg"] ||
           [className containsString:@"EnterStore"] || [className containsString:@"enterStore"] ||
           [className containsString:@"LinkIcon"] || [className containsString:@"linkIcon"];
}

static BOOL DYYYIsSmallAvatarFollowBadgeView(UIView *view) {
    CGFloat width = CGRectGetWidth(view.bounds);
    CGFloat height = CGRectGetHeight(view.bounds);
    return width > 0.0 && height > 0.0 && width <= 52.0 && height <= 52.0;
}

static UIView *DYYYAvatarFollowRemovalTargetForView(UIView *view, UIView *rootView) {
    UIView *target = view;
    UIView *ancestor = view.superview;
    while (ancestor && ancestor != rootView) {
        if (DYYYIsAvatarFollowContainerView(ancestor) || DYYYIsSmallAvatarFollowBadgeView(ancestor)) {
            target = ancestor;
            ancestor = ancestor.superview;
            continue;
        }
        break;
    }
    return target;
}

static BOOL DYYYHideAvatarAuxiliaryActionVisualsInView(UIView *view) {
    if (!view) {
        return NO;
    }

    NSString *className = NSStringFromClass(view.class);
    BOOL isActionVisual = [view isKindOfClass:[UIImageView class]] ||
                          [className containsString:@"GuideAnimation"] ||
                          [className containsString:@"SendMessageImage"] ||
                          [className containsString:@"SendMsgImage"] ||
                          [className containsString:@"EnterStoreImage"] ||
                          [className containsString:@"LinkIcon"];
    if (isActionVisual) {
        DYYYMarkAvatarActionViewHidden(view);
        return YES;
    }

    BOOL foundVisual = NO;
    for (UIView *subview in [view.subviews copy]) {
        foundVisual = DYYYHideAvatarAuxiliaryActionVisualsInView(subview) || foundVisual;
    }
    return foundVisual;
}

static NSArray<NSArray<NSString *> *> *DYYYAvatarAuxiliaryActionSelectorGroups(void) {
    return @[
        @[ @"sendMessageView", @"avatarSendMessageImageView", @"sendMessageGuideView" ],
        @[ @"enterStoreView", @"avatarEnterStoreImageView", @"enterStoreGuideView" ],
        @[ @"linkIconContainerView", @"userAvatarLinkIcon" ],
    ];
}

static BOOL DYYYApplyAvatarAuxiliaryActionSettingsForOwner(id owner) {
    BOOL hidePlus = DYYYGetBool(@"DYYYHideLOTAnimationView");
    BOOL removePlus = DYYYGetBool(@"DYYYHideFollowPromptView");
    if (!hidePlus && !removePlus) {
        return NO;
    }

    BOOL handled = NO;
    for (NSArray<NSString *> *selectorGroup in DYYYAvatarAuxiliaryActionSelectorGroups()) {
        UIView *containerView = DYYYAvatarViewForSelector(owner, NSSelectorFromString(selectorGroup.firstObject));
        NSMutableArray<UIView *> *visualViews = [NSMutableArray array];
        for (NSUInteger index = 1; index < selectorGroup.count; index++) {
            UIView *visualView = DYYYAvatarViewForSelector(owner, NSSelectorFromString(selectorGroup[index]));
            if (visualView) {
                [visualViews addObject:visualView];
            }
        }

        if (removePlus) {
            UIView *fallbackVisual = visualViews.firstObject;
            UIView *removalTarget = containerView ?: DYYYAvatarFollowRemovalTargetForView(fallbackVisual, nil);
            DYYYRemoveAvatarView(removalTarget);
            for (UIView *visualView in visualViews) {
                DYYYRemoveAvatarView(visualView);
            }
            handled = (removalTarget || visualViews.count > 0) || handled;
            continue;
        }

        for (UIView *visualView in visualViews) {
            visualView.hidden = YES;
            handled = YES;
        }
        if (containerView) {
            DYYYClearAvatarActionViewChrome(containerView);
            BOOL foundVisual = DYYYHideAvatarAuxiliaryActionVisualsInView(containerView);
            if (!foundVisual && visualViews.count == 0) {
                DYYYHideAvatarFollowLayerContents(containerView);
            }
            handled = YES;
        }
    }
    return handled;
}

static BOOL DYYYApplyAvatarFollowSettingsInView(UIView *view, UIView *rootView) {
    if (!view) {
        return NO;
    }

    BOOL hidePlus = DYYYGetBool(@"DYYYHideLOTAnimationView");
    BOOL removePlus = DYYYGetBool(@"DYYYHideFollowPromptView");
    if (!hidePlus && !removePlus) {
        return NO;
    }

    // 记录已识别的头像操作树，便于异步追加子视图时立即再识别。
    objc_setAssociatedObject(view, &kDYYYAvatarFollowScopeViewKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    NSString *className = NSStringFromClass(view.class);
    BOOL isAvatarView = [className isEqualToString:@"AWEPlayInteractionUserAvatarView"];
    BOOL isStaticFollowView = [className isEqualToString:@"AWEPlayInteractionStaticFollowAnimationView"];
    BOOL isLegacyFollowAnimation = [className isEqualToString:@"LOTAnimationView"] && DYYYIsLegacyAvatarFollowAnimationView(view);
    BOOL isLegacyPromptContainer = [className isEqualToString:@"AWEPlayInteractionFollowPromptView"];
    BOOL handled = NO;

    if (isAvatarView) {
        handled = DYYYApplyAvatarAuxiliaryActionSettingsForOwner(view) || handled;
    }

    if (isStaticFollowView || isLegacyFollowAnimation) {
        if (removePlus) {
            DYYYRemoveAvatarView(DYYYAvatarFollowRemovalTargetForView(view, rootView));
        } else {
            DYYYHideAvatarFollowIconInView(view);
        }
        handled = YES;
    } else if (removePlus && isLegacyPromptContainer) {
        view.hidden = YES;
        view.userInteractionEnabled = NO;
        handled = YES;
    }

    for (UIView *subview in [view.subviews copy]) {
        handled = DYYYApplyAvatarFollowSettingsInView(subview, rootView) || handled;
    }
    return handled;
}

static void DYYYApplyAvatarFollowSettingsForContext(id context) {
    UIView *elementView = DYYYAvatarViewForSelector(context, NSSelectorFromString(@"elementView"));
    if (elementView) {
        DYYYApplyAvatarFollowSettingsInView(elementView, elementView);
    }
}

static void DYYYApplyAvatarFollowPromptSettings(id owner) {
    BOOL hidePlus = DYYYGetBool(@"DYYYHideLOTAnimationView");
    BOOL removePlus = DYYYGetBool(@"DYYYHideFollowPromptView");
    if (!owner || (!hidePlus && !removePlus) || objc_getAssociatedObject(owner, &kDYYYAvatarFollowApplyingKey)) {
        return;
    }

    // 必须先建立屏障：旧版头像 getter 会同步触发配置回调，再进入本方法。
    objc_setAssociatedObject(owner, &kDYYYAvatarFollowApplyingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    @try {
        for (NSString *selectorName in @[ @"followAnimationView", @"unfollowAnimationView", @"staticFollowAnimationView" ]) {
            UIView *animationView = DYYYAvatarViewForSelector(owner, NSSelectorFromString(selectorName));
            if (!animationView) {
                continue;
            }
            if (removePlus) {
                DYYYRemoveAvatarView(DYYYAvatarFollowRemovalTargetForView(animationView, nil));
            } else {
                DYYYHideAvatarFollowIconInView(animationView);
            }
        }

        UIView *followAddView = DYYYAvatarViewForSelector(owner, NSSelectorFromString(@"followAddView"));
        if (removePlus) {
            DYYYRemoveAvatarView(followAddView);
        } else {
            BOOL foundIcon = DYYYHideAvatarFollowIconInView(followAddView);
            if (hidePlus && followAddView) {
                DYYYClearAvatarActionViewChrome(followAddView);
                if (!foundIcon) {
                    DYYYHideAvatarFollowLayerContents(followAddView);
                }
            }
        }

        UIView *followPromptView = DYYYAvatarViewForSelector(owner, NSSelectorFromString(@"followPromptView"));
        if (removePlus) {
            DYYYRemoveAvatarView(followPromptView);
        } else {
            DYYYApplyAvatarFollowSettingsInView(followPromptView, followPromptView);
        }

        DYYYApplyAvatarAuxiliaryActionSettingsForOwner(owner);

        if ([owner isKindOfClass:[UIView class]]) {
            DYYYApplyAvatarFollowSettingsInView((UIView *)owner, (UIView *)owner);
        } else if ([owner isKindOfClass:[UIViewController class]]) {
            DYYYApplyAvatarFollowSettingsInView(((UIViewController *)owner).viewIfLoaded, ((UIViewController *)owner).viewIfLoaded);
        }
        DYYYApplyAvatarFollowSettingsForContext(DYYYAvatarObjectForSelector(owner, NSSelectorFromString(@"userAvatarContext")));
    } @finally {
        objc_setAssociatedObject(owner, &kDYYYAvatarFollowApplyingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void DYYYApplyAvatarFollowPromptSettingsWithRetry(id owner) {
    if (!owner || !DYYYAvatarFollowOptionsEnabled()) return;
    if (!NSThread.isMainThread) {
        __weak id weakOwner = owner;
        dispatch_async(dispatch_get_main_queue(), ^{ DYYYApplyAvatarFollowPromptSettingsWithRetry(weakOwner); });
        return;
    }
    // 重入回调连延迟任务也不能再登记，避免原生 getter 反复初始化头像。
    if (objc_getAssociatedObject(owner, &kDYYYAvatarFollowApplyingKey)) return;
    DYYYApplyAvatarFollowPromptSettings(owner);
    if (objc_getAssociatedObject(owner, &kDYYYAvatarFollowDeferredApplyKey)) return;

    objc_setAssociatedObject(owner, &kDYYYAvatarFollowDeferredApplyKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak id weakOwner = owner;
    dispatch_async(dispatch_get_main_queue(), ^{
        id target = weakOwner;
        if (!target) return;
        DYYYApplyAvatarFollowPromptSettings(target);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            id currentOwner = weakOwner;
            if (!currentOwner) return;
            DYYYApplyAvatarFollowPromptSettings(currentOwner);
            objc_setAssociatedObject(currentOwner, &kDYYYAvatarFollowDeferredApplyKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        });
    });
}

// 隐藏头像加号和透明
%hook LOTAnimationView
- (void)layoutSubviews {
    %orig;
    // 旧版加号动画可能被额外容器包裹，沿父视图向上识别关注提示视图。
    if (DYYYIsLegacyAvatarFollowAnimationView(self)) {
        // 检查是否需要隐藏加号
        if (DYYYAvatarFollowOptionsEnabled()) {
            if (DYYYGetBool(@"DYYYHideFollowPromptView")) {
                DYYYRemoveAvatarView(DYYYAvatarFollowRemovalTargetForView(self, nil));
            } else {
                DYYYHideAvatarFollowLayerContents(self);
            }
            DYYYApplyAvatarFollowPromptSettingsWithRetry(self.superview ?: self);
            return;
        }
        // 应用透明度设置
        NSString *transparencyValue = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYAvatarViewTransparency"];
        if (transparencyValue && transparencyValue.length > 0) {
            CGFloat alphaValue = [transparencyValue floatValue];
            self.alpha = alphaValue;
        }
    }
}
%end

%hook AWEPlayInteractionStaticFollowAnimationView
- (void)layoutSubviews {
    %orig;
    if (DYYYAvatarFollowOptionsEnabled()) {
        DYYYApplyAvatarFollowSettingsInView((UIView *)self, nil);
        DYYYApplyAvatarFollowPromptSettingsWithRetry(self.superview ?: self);
    }
}
%end

// 首页头像隐藏和透明

// 移除同城吃喝玩乐提示框


// 隐藏右下音乐和取消静音按钮

// 隐藏弹幕按钮

// 隐藏评论区免费去看短剧

// 隐藏评论区定位

// 隐藏评论音乐

// Swift 类组

// 去除隐藏大家都在搜后的留白

// 隐藏观看历史搜索

// 隐藏校园提示



// 隐藏消息页顶栏头像气泡

// 隐藏消息页开启通知提示

// 隐藏消息页顶栏红包

// 隐藏我的添加朋友

// 隐藏朋友"关注/不关注"按钮

// 隐藏朋友日常按钮

// 隐藏分享给朋友提示



%hook AWEFeedVideoButton

- (void)layoutSubviews {
    %orig;

    NSString *accessibilityLabel = self.accessibilityLabel;

    BOOL hideBtn = NO;
    BOOL hideLabel = NO;

    if ([accessibilityLabel isEqualToString:@"点赞"]) {
        hideBtn = [[NSUserDefaults standardUserDefaults] boolForKey:@"DYYYHideLikeButton"];
        hideLabel = [[NSUserDefaults standardUserDefaults] boolForKey:@"DYYYHideLikeLabel"];
    } else if ([accessibilityLabel isEqualToString:@"评论"]) {
        hideBtn = [[NSUserDefaults standardUserDefaults] boolForKey:@"DYYYHideCommentButton"];
        hideLabel = [[NSUserDefaults standardUserDefaults] boolForKey:@"DYYYHideCommentLabel"];
    } else if ([accessibilityLabel isEqualToString:@"分享"]) {
        hideBtn = [[NSUserDefaults standardUserDefaults] boolForKey:@"DYYYHideShareButton"];
        hideLabel = [[NSUserDefaults standardUserDefaults] boolForKey:@"DYYYHideShareLabel"];
    } else if ([accessibilityLabel isEqualToString:@"收藏"]) {
        hideBtn = [[NSUserDefaults standardUserDefaults] boolForKey:@"DYYYHideCollectButton"];
        hideLabel = [[NSUserDefaults standardUserDefaults] boolForKey:@"DYYYHideCollectLabel"];
    }

    if (!hideBtn && !hideLabel) {
        return; // 设置未启用，无需额外处理
    }

    if (hideBtn) {
        [self removeFromSuperview];
        return;
    }

    static char kDYLabelCacheKey;
    NSArray *cachedLabels = objc_getAssociatedObject(self, &kDYLabelCacheKey);
    if (!cachedLabels) {
        NSMutableArray *labels = [NSMutableArray array];
        for (UIView *subview in self.subviews) {
            if ([subview isKindOfClass:[UILabel class]]) {
                [labels addObject:subview];
            }
        }
        cachedLabels = [labels copy];
        objc_setAssociatedObject(self, &kDYLabelCacheKey, cachedLabels, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    for (UILabel *label in cachedLabels) {
        label.hidden = hideLabel;
    }
}

%end







%hook AWEPlayInteractionFollowPromptView

- (void)layoutSubviews {
    %orig;

    if (DYYYAvatarFollowOptionsEnabled()) {
        DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
        if (DYYYGetBool(@"DYYYHideFollowPromptView")) {
            return;
        }
    }
}

- (void)didMoveToWindow {
    %orig;

    if (DYYYAvatarFollowOptionsEnabled()) {
        DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
    }
}

// 「移除头像加号」：光在 layoutSubviews 里设 hidden 不够——
// 抖音后面还会调用 setHidden: 把状态覆盖回去，表现为关掉开关时残留、开着时又冒出来。
// 在 setter 上再兜一次，保证整块隐藏且不可点。
- (void)setHidden:(BOOL)hidden {
    if (DYYYAvatarFollowOptionsEnabled() && DYYYGetBool(@"DYYYHideFollowPromptView")) {
        hidden = YES;
    }
    %orig(hidden);
}

- (void)didMoveToSuperview {
    %orig;

    if (DYYYAvatarFollowOptionsEnabled()) {
        DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
        return;
    }
}

%end




// 隐藏双指缩放虾线

// 隐藏状态栏

static const void *kDYYYLiveDurationViewKey = &kDYYYLiveDurationViewKey;
static const void *kDYYYLiveDurationTimerKey = &kDYYYLiveDurationTimerKey;
static const void *kDYYYLiveDurationRoomKey = &kDYYYLiveDurationRoomKey;
static NSString *const kDYYYLiveDurationCenterXPercentKey = @"DYYYLiveDurationCenterXPercent";
static NSString *const kDYYYLiveDurationCenterYPercentKey = @"DYYYLiveDurationCenterYPercent";
static NSString *const kDYYYLiveDurationPositionLockedKey = @"DYYYLiveDurationPositionLocked";

static UIEdgeInsets DYYYLiveDurationSafeInsets(UIView *root) {
    return [root respondsToSelector:@selector(safeAreaInsets)] ? root.safeAreaInsets : UIEdgeInsetsZero;
}

static CGPoint DYYYLiveDurationClampedCenter(CGPoint center, CGSize viewSize, UIView *root) {
    if (!root) {
        return center;
    }

    UIEdgeInsets safeInsets = DYYYLiveDurationSafeInsets(root);
    CGFloat halfWidth = viewSize.width / 2.0;
    CGFloat halfHeight = viewSize.height / 2.0;
    CGFloat minX = safeInsets.left + halfWidth + 4.0;
    CGFloat maxX = fmax(minX, CGRectGetWidth(root.bounds) - safeInsets.right - halfWidth - 4.0);
    CGFloat minY = safeInsets.top + halfHeight + 4.0;
    CGFloat maxY = fmax(minY, CGRectGetHeight(root.bounds) - safeInsets.bottom - halfHeight - 4.0);
    return CGPointMake(fmin(fmax(center.x, minX), maxX), fmin(fmax(center.y, minY), maxY));
}

@interface DYYYLiveDurationWeakViewBox : NSObject
@property(nonatomic, weak) UIView *view;
@end

@implementation DYYYLiveDurationWeakViewBox
@end

@interface DYYYLiveDurationView : UIView
@property(nonatomic, strong) UILabel *durationLabel;
@property(nonatomic, assign, getter=isDragging) BOOL dragging;
@property(nonatomic, assign, getter=isMovementLocked) BOOL movementLocked;
- (CGRect)frameByApplyingSavedPositionToFrame:(CGRect)frame inRoot:(UIView *)root;
@end

@implementation DYYYLiveDurationView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = YES;
        self.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.42];
        self.layer.cornerRadius = 7.0;
        self.layer.masksToBounds = YES;
        self.layer.borderColor = [[UIColor whiteColor] colorWithAlphaComponent:0.12].CGColor;
        self.layer.borderWidth = 0.5;
        self.accessibilityIdentifier = @"dyyy_live_duration_view";

        _durationLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _durationLabel.textColor = [UIColor whiteColor];
        _durationLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
        _durationLabel.textAlignment = NSTextAlignmentCenter;
        _durationLabel.adjustsFontSizeToFitWidth = YES;
        _durationLabel.minimumScaleFactor = 0.75;
        _durationLabel.shadowColor = [[UIColor blackColor] colorWithAlphaComponent:0.75];
        _durationLabel.shadowOffset = CGSizeMake(0.0, 1.0);
        [self addSubview:_durationLabel];

        _movementLocked = [[NSUserDefaults standardUserDefaults] boolForKey:kDYYYLiveDurationPositionLockedKey];

        UILongPressGestureRecognizer *longPressGesture = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
        longPressGesture.minimumPressDuration = 0.5;
        [self addGestureRecognizer:longPressGesture];

        UIPanGestureRecognizer *panGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        [panGesture requireGestureRecognizerToFail:longPressGesture];
        [self addGestureRecognizer:panGesture];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.durationLabel.frame = CGRectInset(self.bounds, 7.0, 2.0);
}

- (void)handlePan:(UIPanGestureRecognizer *)gesture {
    UIView *root = self.superview;
    if (self.isMovementLocked || !root) {
        return;
    }

    if (gesture.state == UIGestureRecognizerStateBegan) {
        self.dragging = YES;
        self.alpha = 0.8;
    }

    if (gesture.state == UIGestureRecognizerStateBegan || gesture.state == UIGestureRecognizerStateChanged) {
        CGPoint translation = [gesture translationInView:root];
        CGPoint newCenter = CGPointMake(self.center.x + translation.x, self.center.y + translation.y);
        self.center = DYYYLiveDurationClampedCenter(newCenter, self.bounds.size, root);
        [gesture setTranslation:CGPointZero inView:root];
    }

    if (gesture.state == UIGestureRecognizerStateEnded || gesture.state == UIGestureRecognizerStateCancelled || gesture.state == UIGestureRecognizerStateFailed) {
        self.dragging = NO;
        self.alpha = 1.0;
        [self savePosition];
    }
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) {
        return;
    }

    self.movementLocked = !self.isMovementLocked;
    [[NSUserDefaults standardUserDefaults] setBool:self.isMovementLocked forKey:kDYYYLiveDurationPositionLockedKey];
    if (self.isMovementLocked) {
        [self savePosition];
    }

    [DYYYUtils showToast:self.isMovementLocked ? @"开播时长位置已锁定" : @"开播时长位置已解锁"];
    if (@available(iOS 10.0, *)) {
        UIImpactFeedbackGenerator *generator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        [generator prepare];
        [generator impactOccurred];
    }
}

- (void)savePosition {
    UIView *root = self.superview;
    if (!root) {
        return;
    }

    CGFloat rootWidth = CGRectGetWidth(root.bounds);
    CGFloat rootHeight = CGRectGetHeight(root.bounds);
    if (rootWidth <= 0.0 || rootHeight <= 0.0) {
        return;
    }

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setDouble:self.center.x / rootWidth forKey:kDYYYLiveDurationCenterXPercentKey];
    [defaults setDouble:self.center.y / rootHeight forKey:kDYYYLiveDurationCenterYPercentKey];
}

- (CGRect)frameByApplyingSavedPositionToFrame:(CGRect)frame inRoot:(UIView *)root {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (![defaults objectForKey:kDYYYLiveDurationCenterXPercentKey] || ![defaults objectForKey:kDYYYLiveDurationCenterYPercentKey]) {
        return frame;
    }

    CGFloat rootWidth = CGRectGetWidth(root.bounds);
    CGFloat rootHeight = CGRectGetHeight(root.bounds);
    if (rootWidth <= 0.0 || rootHeight <= 0.0) {
        return frame;
    }

    CGFloat centerXPercent = fmin(fmax([defaults doubleForKey:kDYYYLiveDurationCenterXPercentKey], 0.0), 1.0);
    CGFloat centerYPercent = fmin(fmax([defaults doubleForKey:kDYYYLiveDurationCenterYPercentKey], 0.0), 1.0);
    CGPoint center = CGPointMake(centerXPercent * rootWidth, centerYPercent * rootHeight);
    center = DYYYLiveDurationClampedCenter(center, frame.size, root);
    return CGRectIntegral(CGRectMake(center.x - frame.size.width / 2.0, center.y - frame.size.height / 2.0, frame.size.width, frame.size.height));
}

@end

static id DYYYLiveDurationSafeValue(id obj, NSString *key) {
    if (!obj || key.length == 0) {
        return nil;
    }

    @try {
        return [obj valueForKey:key];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static long long DYYYLiveDurationLongValue(id obj, NSString *key) {
    id value = DYYYLiveDurationSafeValue(obj, key);
    return [value respondsToSelector:@selector(longLongValue)] ? [value longLongValue] : 0;
}

static BOOL DYYYLiveDurationBoolValue(id obj, NSString *key) {
    id value = DYYYLiveDurationSafeValue(obj, key);
    return [value respondsToSelector:@selector(boolValue)] ? [value boolValue] : NO;
}

static NSTimeInterval DYYYLiveDurationNowSeconds(void) {
    return [[NSDate date] timeIntervalSince1970];
}

static NSTimeInterval DYYYLiveDurationNormalizeTimestamp(long long timestamp) {
    if (timestamp <= 0) {
        return 0.0;
    }
    return timestamp > 20000000000LL ? ((NSTimeInterval)timestamp / 1000.0) : (NSTimeInterval)timestamp;
}

static long long DYYYLiveDurationFirstPositiveValue(id obj, NSArray<NSString *> *keys) {
    for (NSString *key in keys) {
        long long value = DYYYLiveDurationLongValue(obj, key);
        if (value > 0) {
            return value;
        }
    }
    return 0;
}

static BOOL DYYYLiveDurationLooksLikeRoomObject(id obj) {
    if (!obj) {
        return NO;
    }

    NSString *className = NSStringFromClass([obj class]);
    NSArray<NSString *> *excludedParts = @[ @"Cell", @"Item", @"Aisle", @"Context", @"Config", @"Controller", @"View", @"Factory" ];
    for (NSString *part in excludedParts) {
        if ([className rangeOfString:part options:NSCaseInsensitiveSearch].location != NSNotFound) {
            return NO;
        }
    }

    if ([className rangeOfString:@"LiveRoom" options:NSCaseInsensitiveSearch].location != NSNotFound ||
        [className rangeOfString:@"RoomModel" options:NSCaseInsensitiveSearch].location != NSNotFound ||
        [className rangeOfString:@"WebcastRoom" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        return YES;
    }

    return DYYYLiveDurationSafeValue(obj, @"roomID") || DYYYLiveDurationSafeValue(obj, @"idStr");
}

static NSTimeInterval DYYYLiveDurationElapsedSeconds(id roomModel) {
    if (!DYYYLiveDurationLooksLikeRoomObject(roomModel)) {
        return -1.0;
    }

    id rawRoom = DYYYLiveDurationSafeValue(roomModel, @"rawRoom") ?: roomModel;
    NSArray<NSString *> *startKeys = @[ @"startTime", @"createTime", @"liveStartTime", @"start_time", @"create_time" ];
    long long startTime = DYYYLiveDurationFirstPositiveValue(rawRoom, startKeys);
    if (startTime <= 0) {
        startTime = DYYYLiveDurationFirstPositiveValue(roomModel, startKeys);
    }

    NSTimeInterval timestamp = DYYYLiveDurationNormalizeTimestamp(startTime);
    NSTimeInterval now = DYYYLiveDurationNowSeconds();
    if (timestamp > 1000000000.0 && timestamp <= now + 3600.0) {
        return fmax(0.0, now - timestamp);
    }

    NSArray<NSString *> *durationKeys = @[ @"liveDuration", @"liveTime", @"duration", @"totalDuration" ];
    long long duration = DYYYLiveDurationFirstPositiveValue(rawRoom, durationKeys);
    if (duration <= 0) {
        duration = DYYYLiveDurationFirstPositiveValue(roomModel, durationKeys);
    }
    if (duration > 0 && duration < 365LL * 24LL * 3600LL) {
        return (NSTimeInterval)duration;
    }

    return -1.0;
}

static BOOL DYYYLiveDurationHasValidLiveTime(id obj) {
    return DYYYLiveDurationElapsedSeconds(obj) >= 0.0;
}

static id DYYYLiveDurationRoomFromCarrierDepth(id obj, NSUInteger depth);

static id DYYYLiveDurationRoomFromKnownKeys(id obj, NSUInteger depth) {
    if (!obj || depth > 3) {
        return nil;
    }

    NSArray<NSString *> *keys = @[
        @"rawHTSLiveRoomModel", @"rawDataRoomModel", @"roomModel", @"rawRoom", @"liveRoom", @"room", @"currentRoom",
        @"containerContext", @"roomDI", @"roomConfig", @"roomAisle"
    ];
    for (NSString *key in keys) {
        id value = DYYYLiveDurationSafeValue(obj, key);
        if (DYYYLiveDurationHasValidLiveTime(value)) {
            return value;
        }

        id nestedRawRoom = DYYYLiveDurationSafeValue(value, @"rawRoom");
        if (DYYYLiveDurationHasValidLiveTime(nestedRawRoom)) {
            return value;
        }

        id nestedRoom = DYYYLiveDurationRoomFromCarrierDepth(value, depth + 1);
        if (nestedRoom) {
            return nestedRoom;
        }
    }
    return nil;
}

static id DYYYLiveDurationRoomFromCarrierDepth(id obj, NSUInteger depth) {
    if (!obj || depth > 3) {
        return nil;
    }

    if (DYYYLiveDurationHasValidLiveTime(obj)) {
        return obj;
    }

    id room = DYYYLiveDurationRoomFromKnownKeys(obj, depth + 1);
    if (room) {
        return room;
    }

    if ([obj respondsToSelector:@selector(liveRoomModel)]) {
        @try {
            id value = ((id (*)(id, SEL))objc_msgSend)(obj, @selector(liveRoomModel));
            if (DYYYLiveDurationHasValidLiveTime(value)) {
                return value;
            }
        } @catch (__unused NSException *exception) {
        }
    }

    NSArray<NSString *> *carrierKeys = @[ @"itemModel", @"awemeModel", @"aweme", @"model", @"item" ];
    for (NSString *key in carrierKeys) {
        id carrier = DYYYLiveDurationSafeValue(obj, key);
        room = DYYYLiveDurationRoomFromCarrierDepth(carrier, depth + 1);
        if (room) {
            return room;
        }
    }

    return nil;
}

static id DYYYLiveDurationRoomFromCarrier(id obj) {
    return DYYYLiveDurationRoomFromCarrierDepth(obj, 0);
}

static NSString *DYYYLiveDurationFormatElapsed(NSTimeInterval seconds) {
    long long totalSeconds = (long long)fmax(0.0, floor(seconds));
    long long days = totalSeconds / 86400;
    long long hours = (totalSeconds % 86400) / 3600;
    long long minutes = (totalSeconds % 3600) / 60;
    long long secs = totalSeconds % 60;

    if (days > 0) {
        return [NSString stringWithFormat:@"已开播 %lld天%02lld:%02lld:%02lld", days, hours, minutes, secs];
    }
    return [NSString stringWithFormat:@"已开播 %02lld:%02lld:%02lld", hours, minutes, secs];
}

static DYYYLiveDurationView *DYYYLiveDurationEnsureView(UIView *root) {
    DYYYLiveDurationView *durationView = objc_getAssociatedObject(root, kDYYYLiveDurationViewKey);
    if (durationView && durationView.superview == root) {
        return durationView;
    }

    durationView = [[DYYYLiveDurationView alloc] initWithFrame:CGRectZero];
    objc_setAssociatedObject(root, kDYYYLiveDurationViewKey, durationView, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [root addSubview:durationView];
    return durationView;
}

static CGRect DYYYLiveDurationFrameForRoot(UIView *root, id roomModel, NSString *text) {
    UIEdgeInsets safeInsets = DYYYLiveDurationSafeInsets(root);

    CGFloat rootWidth = CGRectGetWidth(root.bounds);
    CGFloat rootHeight = CGRectGetHeight(root.bounds);
    BOOL isLandscape = rootWidth > rootHeight || DYYYLiveDurationBoolValue(roomModel, @"isLandscape");
    if (!isLandscape) {
        long long orientation = DYYYLiveDurationLongValue(roomModel, @"orientation");
        isLandscape = orientation == 2 || orientation == 90 || orientation == 270;
    }

    UIFont *font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
    CGSize textSize = [text ?: @"已开播 00:00:00" sizeWithAttributes:@{NSFontAttributeName : font}];
    CGFloat width = fmin(ceil(fmax(textSize.width + 18.0, 118.0)), isLandscape ? 190.0 : 170.0);
    CGFloat height = 26.0;

    CGFloat minX = safeInsets.left + 4.0;
    CGFloat maxX = fmax(minX, rootWidth - safeInsets.right - width - 4.0);
    CGFloat minY = safeInsets.top + 4.0;
    CGFloat maxY = fmax(minY, rootHeight - safeInsets.bottom - height - 4.0);

    CGFloat x = fmin(fmax(safeInsets.left + 12.0, minX), maxX);
    CGFloat y = fmin(fmax(safeInsets.top + (isLandscape ? 12.0 : 86.0), minY), maxY);
    return CGRectIntegral(CGRectMake(x, y, width, height));
}

static void DYYYLiveDurationRemoveFromView(UIView *root) {
    if (!root) {
        return;
    }

    NSTimer *timer = objc_getAssociatedObject(root, kDYYYLiveDurationTimerKey);
    [timer invalidate];
    objc_setAssociatedObject(root, kDYYYLiveDurationTimerKey, nil, OBJC_ASSOCIATION_ASSIGN);

    UIView *durationView = objc_getAssociatedObject(root, kDYYYLiveDurationViewKey);
    [durationView removeFromSuperview];
    objc_setAssociatedObject(root, kDYYYLiveDurationViewKey, nil, OBJC_ASSOCIATION_ASSIGN);
    objc_setAssociatedObject(root, kDYYYLiveDurationRoomKey, nil, OBJC_ASSOCIATION_ASSIGN);
}

static void DYYYLiveDurationUpdateView(UIView *root) {
    if (!root) {
        return;
    }

    if (!DYYYGetBool(@"DYYYShowLiveDuration")) {
        DYYYLiveDurationRemoveFromView(root);
        return;
    }

    id roomModel = objc_getAssociatedObject(root, kDYYYLiveDurationRoomKey);
    NSTimeInterval elapsed = DYYYLiveDurationElapsedSeconds(roomModel);
    DYYYLiveDurationView *durationView = objc_getAssociatedObject(root, kDYYYLiveDurationViewKey);
    if (elapsed < 0.0) {
        durationView.hidden = YES;
        return;
    }

    NSString *text = DYYYLiveDurationFormatElapsed(elapsed);
    durationView = DYYYLiveDurationEnsureView(root);
    durationView.durationLabel.text = text;
    if (!durationView.isDragging) {
        CGRect defaultFrame = DYYYLiveDurationFrameForRoot(root, roomModel, text);
        durationView.frame = [durationView frameByApplyingSavedPositionToFrame:defaultFrame inRoot:root];
        durationView.alpha = 1.0;
    }
    durationView.hidden = NO;
    [root bringSubviewToFront:durationView];
}

@interface DYYYLiveDurationTicker : NSObject
+ (instancetype)sharedTicker;
- (void)tick:(NSTimer *)timer;
@end

@implementation DYYYLiveDurationTicker

+ (instancetype)sharedTicker {
    static DYYYLiveDurationTicker *ticker = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
      ticker = [DYYYLiveDurationTicker new];
    });
    return ticker;
}

- (void)tick:(NSTimer *)timer {
    DYYYLiveDurationWeakViewBox *box = (DYYYLiveDurationWeakViewBox *)timer.userInfo;
    UIView *root = box.view;
    if (![root isKindOfClass:[UIView class]]) {
        [timer invalidate];
        return;
    }
    if (!root.window) {
        DYYYLiveDurationRemoveFromView(root);
        return;
    }
    DYYYLiveDurationUpdateView(root);
}

@end

static void DYYYLiveDurationEnsureTimer(UIView *root) {
    NSTimer *timer = objc_getAssociatedObject(root, kDYYYLiveDurationTimerKey);
    if (timer && timer.isValid) {
        return;
    }

    DYYYLiveDurationWeakViewBox *box = [DYYYLiveDurationWeakViewBox new];
    box.view = root;
    timer = [NSTimer timerWithTimeInterval:1.0 target:[DYYYLiveDurationTicker sharedTicker] selector:@selector(tick:) userInfo:box repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    objc_setAssociatedObject(root, kDYYYLiveDurationTimerKey, timer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void DYYYLiveDurationInstallOnView(UIView *root, id carrier) {
    if (!root) {
        return;
    }

    void (^installBlock)(void) = ^{
      if (!DYYYGetBool(@"DYYYShowLiveDuration")) {
          DYYYLiveDurationRemoveFromView(root);
          return;
      }

      id room = DYYYLiveDurationRoomFromCarrier(carrier);
      if (!DYYYLiveDurationHasValidLiveTime(room)) {
          UIViewController *viewController = [DYYYUtils firstAvailableViewControllerFromView:root];
          room = DYYYLiveDurationRoomFromCarrier(viewController);
      }

      if (DYYYLiveDurationHasValidLiveTime(room)) {
          objc_setAssociatedObject(root, kDYYYLiveDurationRoomKey, room, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
      }

      DYYYLiveDurationUpdateView(root);
      if (DYYYLiveDurationHasValidLiveTime(objc_getAssociatedObject(root, kDYYYLiveDurationRoomKey))) {
          DYYYLiveDurationEnsureTimer(root);
      }
    };

    if ([NSThread isMainThread]) {
        installBlock();
    } else {
        dispatch_async(dispatch_get_main_queue(), installBlock);
    }
}

static UIViewController *DYYYLiveDurationContainerAudienceVC(id container) {
    UIViewController *viewController = DYYYLiveDurationSafeValue(container, @"audienceVC");
    if (![viewController isKindOfClass:[UIViewController class]] && [container respondsToSelector:@selector(audienceViewController)]) {
        @try {
            viewController = ((id (*)(id, SEL))objc_msgSend)(container, @selector(audienceViewController));
        } @catch (__unused NSException *exception) {
            viewController = nil;
        }
    }
    return [viewController isKindOfClass:[UIViewController class]] ? viewController : nil;
}

static void DYYYLiveDurationInstallFromContainer(id container) {
    UIViewController *viewController = DYYYLiveDurationContainerAudienceVC(container);
    if ([viewController isKindOfClass:[UIViewController class]]) {
        DYYYLiveDurationInstallOnView(viewController.view, DYYYLiveDurationSafeValue(container, @"roomModel") ?: container);
    }
}

static void DYYYLiveDurationInstallFromAudienceWrapper(id wrapper) {
    UIViewController *viewController = DYYYLiveDurationSafeValue(wrapper, @"audienceViewController");
    if ([viewController isKindOfClass:[UIViewController class]]) {
        DYYYLiveDurationInstallOnView(viewController.view, DYYYLiveDurationSafeValue(wrapper, @"roomModel") ?: wrapper);
    }
}

static void DYYYLiveDurationInstallFromInnerFeedCell(id cell) {
    UIViewController *viewController = DYYYLiveDurationSafeValue(cell, @"audienceVC");
    if ([viewController isKindOfClass:[UIViewController class]]) {
        DYYYLiveDurationInstallOnView(viewController.view, cell);
    }
}

%hook AWELiveAudienceContainerController

- (id)initWithRoomModel:(id)roomModel {
    id result = %orig;
    __weak id weakResult = result;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      DYYYLiveDurationInstallFromContainer(weakResult);
    });
    return result;
}

- (id)initWithRoomModel:(id)roomModel config:(id)config {
    id result = %orig;
    __weak id weakResult = result;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      DYYYLiveDurationInstallFromContainer(weakResult);
    });
    return result;
}

- (id)initWithRoomModel:(id)roomModel context:(id)context {
    id result = %orig;
    __weak id weakResult = result;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      DYYYLiveDurationInstallFromContainer(weakResult);
    });
    return result;
}

- (id)initWithRoomModel:(id)roomModel context:(id)context player:(id)player {
    id result = %orig;
    __weak id weakResult = result;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      DYYYLiveDurationInstallFromContainer(weakResult);
    });
    return result;
}

- (void)setAudienceVC:(UIViewController *)audienceVC {
    %orig;
    DYYYLiveDurationInstallFromContainer(self);
}

- (void)setRoomModel:(id)roomModel {
    %orig;
    DYYYLiveDurationInstallFromContainer(self);
}

- (void)createAudienceViewController:(id)arg beginTime:(double)beginTime {
    %orig;
    __weak id weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      DYYYLiveDurationInstallFromContainer(weakSelf);
    });
}

- (id)audienceControllerWithRoom:(id)room beginTime:(double)beginTime {
    id result = %orig;
    __weak id weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
      DYYYLiveDurationInstallFromContainer(weakSelf);
    });
    return result;
}

- (void)updateWithRoomModel:(id)roomModel config:(id)config {
    %orig;
    DYYYLiveDurationInstallFromContainer(self);
}

- (void)updateWithRoomModel:(id)roomModel context:(id)context {
    %orig;
    DYYYLiveDurationInstallFromContainer(self);
}

- (void)updateWithRoomModel:(id)roomModel context:(id)context player:(id)player {
    %orig;
    DYYYLiveDurationInstallFromContainer(self);
}

- (void)clearAudience {
    UIViewController *viewController = DYYYLiveDurationContainerAudienceVC(self);
    if ([viewController isKindOfClass:[UIViewController class]]) {
        DYYYLiveDurationRemoveFromView(viewController.view);
    }
    %orig;
}

- (void)prepareForReuse {
    UIViewController *viewController = DYYYLiveDurationContainerAudienceVC(self);
    if ([viewController isKindOfClass:[UIViewController class]]) {
        DYYYLiveDurationRemoveFromView(viewController.view);
    }
    %orig;
}

- (void)dealloc {
    UIViewController *viewController = DYYYLiveDurationContainerAudienceVC(self);
    if ([viewController isKindOfClass:[UIViewController class]]) {
        DYYYLiveDurationRemoveFromView(viewController.view);
    }
    %orig;
}

%end

%hook AWELiveAudienceViewController

- (id)initWithRoomModel:(id)roomModel {
    id result = %orig;
    __weak id weakResult = result;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      DYYYLiveDurationInstallFromAudienceWrapper(weakResult);
    });
    return result;
}

- (void)setRoomModel:(id)roomModel {
    %orig;
    DYYYLiveDurationInstallFromAudienceWrapper(self);
}

- (void)setAudienceViewController:(UIViewController *)audienceViewController {
    %orig;
    DYYYLiveDurationInstallFromAudienceWrapper(self);
}

- (void)attachAudienceViewControllerDelegate:(id)delegate {
    %orig;
    DYYYLiveDurationInstallFromAudienceWrapper(self);
}

- (void)exitLiveRoomWithType:(unsigned long long)type {
    UIViewController *viewController = DYYYLiveDurationSafeValue(self, @"audienceViewController");
    if ([viewController isKindOfClass:[UIViewController class]]) {
        DYYYLiveDurationRemoveFromView(viewController.view);
    }
    %orig;
}

- (void)dealloc {
    UIViewController *viewController = DYYYLiveDurationSafeValue(self, @"audienceViewController");
    if ([viewController isKindOfClass:[UIViewController class]]) {
        DYYYLiveDurationRemoveFromView(viewController.view);
    }
    %orig;
}

%end

%hook IESLiveInnerFeedLiveRoomCell

- (void)setItemModel:(id)itemModel {
    %orig;
    DYYYLiveDurationInstallFromInnerFeedCell(self);
}

- (void)setRoomAisle:(id)roomAisle {
    %orig;
    DYYYLiveDurationInstallFromInnerFeedCell(self);
}

- (void)setAudienceVC:(UIViewController *)audienceVC {
    %orig;
    DYYYLiveDurationInstallFromInnerFeedCell(self);
}

- (void)updateWithItemModel:(id)itemModel {
    %orig;
    DYYYLiveDurationInstallFromInnerFeedCell(self);
}

- (void)prepareForReuse {
    UIViewController *viewController = DYYYLiveDurationSafeValue(self, @"audienceVC");
    if ([viewController isKindOfClass:[UIViewController class]]) {
        DYYYLiveDurationRemoveFromView(viewController.view);
    }
    %orig;
}

%end

// 直播状态栏
%hook IESLiveAudienceViewController
- (BOOL)prefersStatusBarHidden {
    if (DYYYGetBool(@"DYYYHideStatusbar")) {
        return YES;
    }
    if (DYYYGetBool(@"DYYYHideStatusBarOnClear") && hideButton && hideButton.isElementsHidden) {
        return YES;
    }
    if (class_getInstanceMethod([self class], @selector(prefersStatusBarHidden)) !=
        class_getInstanceMethod([%c(IESLiveAudienceViewController) class], @selector(prefersStatusBarHidden))) {
        return %orig;
    }
    return NO;
}

- (void)viewDidLoad {
    %orig;
    DYYYLiveDurationInstallOnView(self.view, self);
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DYYYLiveDurationInstallOnView(self.view, self);
}

- (void)viewDidLayoutSubviews {
    %orig;
    DYYYLiveDurationInstallOnView(self.view, self);
    DYYYLiveDurationUpdateView(self.view);
}

- (void)didEnterRoom:(id)room {
    %orig;
    DYYYLiveDurationInstallOnView(self.view, room ?: self);
}

- (void)didPreloadRoom:(id)room {
    %orig;
    DYYYLiveDurationInstallOnView(self.view, room ?: self);
}

- (void)didCloseRoom:(id)room closeType:(unsigned long long)type {
    DYYYLiveDurationRemoveFromView(self.view);
    %orig;
}

- (void)dealloc {
    if (self.isViewLoaded) {
        DYYYLiveDurationRemoveFromView(self.view);
    }
    %orig;
}
%end

// 主页状态栏
%hook AWEAwemeDetailTableViewController
- (void)viewDidLayoutSubviews {
    // 对齐已验证实现：只在布局【前后】各同步一次表高。
    // 不碰 inset、不做 beginUpdates/endUpdates、不分页状态——
    // 表高只有一个来源，避免两套体系各摆一次造成位移。
    if (DYYYGetBool(@"DYYYEnableFullScreen")) {
        [DYYYFullscreenCoordinator prepareDetailTableNew:self];
    }
    %orig;
    if (DYYYGetBool(@"DYYYEnableFullScreen")) {
        [DYYYFullscreenCoordinator prepareDetailTableNew:self];
    }
}


- (BOOL)prefersStatusBarHidden {
    if (DYYYGetBool(@"DYYYHideStatusbar")) {
        return YES;
    }
    if (DYYYGetBool(@"DYYYHideStatusBarOnClear") && hideButton && hideButton.isElementsHidden) {
        return YES;
    }
    if (class_getInstanceMethod([self class], @selector(prefersStatusBarHidden)) !=
        class_getInstanceMethod([%c(AWEAwemeDetailTableViewController) class], @selector(prefersStatusBarHidden))) {
        return %orig;
    }
    return NO;
}
%end

// 热点状态栏
// 行高查询（41.3 迁移说明）：
//   抖音 41.3 把"算行高 / 算落点 / 翻页吸附"交给 AWEDetailFeedScrollDelegateContainer，
//   VC 上的 fixedCellHeight / cellHeightAtIndex: / heightForRowAtIndexPath: 不再被调用
//   （真机诊断包 [rowq] 0 次可证）。这三个入口曾经是行高回答点，现在保留在原类上只会
//   造成"两个回答点"的歧义，因此已移除；行高改由下面的滚动容器 block 统一回答。
//   本 block 只保留布局前后准备表高与状态栏/建行入口，不改行高。
%hook AWEAwemeDetailTableViewController

// 详情页建行/落点/翻页入口（对齐已验证实现的同源纪律）：
// 每个入口都先 prepare 撑高表，再放行原生——建行、落点、分页看到同一个表高。
// 翻页入口在 %orig 前后各准备一次（落点在 %orig 内算定，前后都需同源）。
- (void)setupDetailTableView {
    // 撑高必须在建行之前：cell 高度按当时的表高确定，建成后不会因表变高重算。
    if (DYYYGetBool(@"DYYYEnableFullScreen")) {
        [DYYYFullscreenCoordinator prepareDetailTableNew:self];
    }
    %orig;
    if (DYYYGetBool(@"DYYYEnableFullScreen")) {
        [DYYYFullscreenCoordinator prepareDetailTableNew:self];
    }
}

- (void)viewWillLayoutSubviews {
    if (DYYYGetBool(@"DYYYEnableFullScreen")) {
        [DYYYFullscreenCoordinator prepareDetailTableNew:self];
    }
    %orig;
    if (DYYYGetBool(@"DYYYEnableFullScreen")) {
        [DYYYFullscreenCoordinator prepareDetailTableNew:self];
    }
}

- (double)contentOffsetYForCellAtIndex:(long long)index {
    if (DYYYGetBool(@"DYYYEnableFullScreen")) {
        [DYYYFullscreenCoordinator prepareDetailTableNew:self];
    }
    return %orig;
}

- (void)adjustTableViewHeightForTargetIndex:(long long)index {
    if (DYYYGetBool(@"DYYYEnableFullScreen")) {
        [DYYYFullscreenCoordinator prepareDetailTableNew:self];
    }
    %orig;
    if (DYYYGetBool(@"DYYYEnableFullScreen")) {
        [DYYYFullscreenCoordinator prepareDetailTableNew:self];
    }
}

%end

// 41.3 行高唯一回答点：详情滚动代理容器（AWEDetailFeedScrollDelegateContainer）。
// 只回答"行高"，不改 offset / 落点 / 分页——抖音按我们说出的行高自行推导档位与吸附，
// 若这里再改一遍落点，就变成两套坐标互相推翻（历史上 843/926 拔河就是这么来的）。
%hook AWEDetailFeedScrollDelegateContainer

- (CGFloat)fixedCellHeight {
    double native = %orig;
    return [DYYYFullscreenCoordinator detailRowHeightForScrollDelegate:self nativeHeight:native];
}

- (double)cellHeightAtIndex:(long long)index {
    double native = %orig;
    return [DYYYFullscreenCoordinator detailRowHeightForScrollDelegate:self nativeHeight:native];
}

%end

// 视频表写入通道（唯一撑高入口，对齐已验证实现）：
// 抖音把表高写回压缩值时，在【写入那一刻】就顶回满视口——不等下次布局。
// 首页表与详情表共用同一规则：详情表继承自 AWEFeedDataSafeTableView，
// 只挂基类即可覆盖；再挂子类会造成同一高度两处写（已证明会互相打架）。

// 首页表（独立类，不继承上面的基类）走同一规则。
%hook AWEFeedTableView

- (void)setFrame:(CGRect)frame {
    if (!DYYYGetBool(@"DYYYEnableFullScreen") || !NSThread.isMainThread) {
        %orig;
        return;
    }
    CGRect adjusted = [DYYYFullscreenCoordinator adjustDetailTableFrame:self frame:frame];
    if (CGRectIsNull(adjusted)) {
        %orig;
        return;
    }
    %orig(adjusted);
}

%end


// #34：诊断扳手挂载——独立顶层 hook，不受「禁用设置手势」开关影响。
// keyWindow 变化即刷新（原挂载埋在 DYYYSettingsGesture group 内，
// 用户开启禁用设置手势后整个 group 不注册，扳手随之失效）。



// 图文状态栏

// 纯净模式状态栏

%hook AFDPureModePageContainerViewController
- (CGRect)getPureModeContainerFrame {
    CGRect frame = %orig;
    return [DYYYFullscreenCoordinator frameForPureModeContainer:self proposed:frame];
}

- (BOOL)prefersStatusBarHidden {
    if (DYYYGetBool(@"DYYYHideStatusbar")) {
        return YES;
    }
    if (DYYYGetBool(@"DYYYHideStatusBarOnClear") && hideButton && hideButton.isElementsHidden) {
        return YES;
    }
    if (class_getInstanceMethod([self class], @selector(prefersStatusBarHidden)) !=
        class_getInstanceMethod([%c(AFDPureModePageContainerViewController) class], @selector(prefersStatusBarHidden))) {
        return %orig;
    }
    return NO;
}
%end




// 隐藏视频顶部搜索框、隐藏搜索框背景、应用全局透明

// 隐藏视频滑条

// 隐藏好友分享私信



// 隐藏直播发现








// 隐藏直播点歌

// 隐藏昵称右侧
%hook UILabel

- (void)setBackgroundColor:(UIColor *)color {
    %orig([DYYYCommentBlurCoordinator backgroundColorForTextView:self proposed:color]);
}
- (void)setOpaque:(BOOL)opaque {
    %orig([DYYYCommentBlurCoordinator opaqueForTextView:self proposed:opaque]);
}
- (void)didMoveToWindow {
    %orig;
    [DYYYCommentBlurCoordinator layoutTextView:self];
}

static NSHashTable *processedParentViews = nil;

+ (void)load {
    %orig;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
      processedParentViews = [NSHashTable weakObjectsHashTable];
    });
}

- (void)layoutSubviews {
    %orig;
    [DYYYCommentBlurCoordinator layoutTextView:self];

    BOOL hideRightLabel = DYYYGetBool(@"DYYYHideRightLabel");
    BOOL hideChapterPoints = DYYYGetBool(@"DYYYHideChapterPoints");
    if (!hideRightLabel && !hideChapterPoints)
        return;

    NSString *accessibilityLabel = self.accessibilityLabel;
    if (!accessibilityLabel || accessibilityLabel.length == 0)
        return;

    // 避免重复处理同一个父视图
    UIView *parentView = self.superview;
    if (!parentView)
        return;

    @synchronized(processedParentViews) {
        if ([processedParentViews containsObject:parentView]) {
            return;
        }
    }

    NSString *trimmedLabel = [accessibilityLabel stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    BOOL shouldRemove = NO;

    // 独立开关：只隐藏昵称旁边的章节要点
    if (hideChapterPoints && [trimmedLabel isEqualToString:@"章节要点"]) {
        shouldRemove = YES;
    }

    if (!shouldRemove && hideRightLabel) {
        if ([trimmedLabel hasSuffix:@"人共创"] && trimmedLabel.length > 3) {
            NSString *prefix = [trimmedLabel substringToIndex:trimmedLabel.length - 3];
            NSCharacterSet *nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
            shouldRemove = ([prefix rangeOfCharacterFromSet:nonDigits].location == NSNotFound);
        }

        if (!shouldRemove) {
            shouldRemove = [trimmedLabel isEqualToString:@"章节要点"] || [trimmedLabel isEqualToString:@"图集"] || [trimmedLabel isEqualToString:@"下一章"];
        }
    }

    if (shouldRemove) {
        @synchronized(processedParentViews) {
            [processedParentViews addObject:parentView];
        }

        UIView *grandparentView = parentView.superview; // 爷爷视图

        if (grandparentView) {

            dispatch_async(dispatch_get_main_queue(), ^{
              if ([grandparentView isKindOfClass:[UIStackView class]]) {
                  UIStackView *stackView = (UIStackView *)grandparentView;
                  [stackView removeArrangedSubview:parentView];
              }

              [parentView removeFromSuperview];

              // 强制刷新爷爷视图布局
              [grandparentView setNeedsLayout];
              [grandparentView layoutIfNeeded];
            });
        }
    }
}

%end

// 隐藏顶栏关注下的提示线


// 隐藏自己无公开作品的视图


// 41.1: 空主页发布引导单元格（替代已删除的 AWEProfilePostEmptyPublishGuideCollectionViewCell）


// 隐藏关注直播顶端的直播视图

// 隐藏关注直播


// 隐藏同城顶端

// 隐藏笔记

// 屏蔽模板按钮组件（底部互动）- hook button 方法返回 nil

// 隐藏右上搜索，但可点击

// ===== 详情页行高统一（停止对抗式写入）=====
// 41.1 实测（#14 日志）：详情页 cell 高度在一秒内 843↔926 交替 46 次，
// 用户感知为"上一页与下一页拔河"。根因：DYYY 行高 hook 返回窗口高(926)
// 与抖音内部布局（窗口高 - 底栏 83 = 843）每帧互斥写入，Auto Layout 与
// 内部缓存持续把 cell 压回 843，形成拉锯。
// 结论：对抗式写入无法获胜（内部写入路径不经过行高询问点），
// 改为停止对抗——行高完全交还抖音原生（843），全屏视觉由
// DYYYFullscreenCoordinator 的容器撑满补偿（容器在 cell 内铺满窗口，
// cell 与窗口的 83pt 差由下一页 cell 顶上来遮挡，与原生观感一致）。
// 设计原则：不改抖音的布局计算，只管理自己的视图。
static const CGFloat kDYYYDetailHeightTolerance = 0.5;

// 41.1 拔河根修：原「详情页行高统一」三 hook 已移除——行高交还原生，
// 全屏视觉由容器撑满补偿（说明见上方注释块）。
// 背景：抖音 41.1 删除了头像预览页的长按保存入口（原生实测无反应），
// 旧 hook（shouldShowSaveAvatarItem / allowsAvatarDownload 等）永远等不到调用。
// 因此不再复活原生功能，改为 DYYY 自行实现：
//   在头像预览页加大拇指长按手势 → 取头像原图 URL → 下载 → 存相册。
// 开关沿用 DYYYEnableSaveAvatar（设置页「启用保存他人头像」）。
static char kDYYYAvatarSaveGestureKey;

static void DYYYPerformAvatarSave(UIViewController *avatarVC) {
    if (!avatarVC) return;
    NSLog(@"[DYYY][avatar-save] 触发保存（VC=%s）", class_getName([avatarVC class]));

    // 取头像 URL：优先 avatarImageURL 属性，回退 user.avatarMedium.originURLList
    NSURL *imageURL = nil;
    @try {
        if ([avatarVC respondsToSelector:NSSelectorFromString(@"avatarImageURL")]) {
            NSURL *direct = [(AWEProfileAvatarViewController *)avatarVC avatarImageURL];
            if ([direct isKindOfClass:[NSURL class]]) imageURL = direct;
        }
        if (!imageURL && [avatarVC respondsToSelector:NSSelectorFromString(@"user")]) {
            id userModel = [(AWEProfileAvatarViewController *)avatarVC user];
            if ([userModel isKindOfClass:NSClassFromString(@"AWEUserModel")]) {
                // 保存质量优选：大图优先（avatarThumb / avatarMedium 都是缩略尺寸）
                // avatarLarger / avatar300 未在 header 声明，走 KVC
                id largerModel = nil;
                id avatar300Model = nil;
                id mediumModel = nil;
                @try {
                    largerModel = [userModel valueForKey:@"avatarLarger"];
                    avatar300Model = [userModel valueForKey:@"avatar300"];
                    mediumModel = [userModel valueForKey:@"avatarMedium"];
                } @catch (__unused NSException *e) {
                }
                NSString *best = DYYYPreferredImageURLString(@[
                    largerModel ?: (id)[NSNull null],
                    avatar300Model ?: (id)[NSNull null],
                    mediumModel ?: (id)[NSNull null]
                ]);
                if (best.length > 0) imageURL = [NSURL URLWithString:best];
                NSLog(@"[DYYY][avatar-save] user 回退路径 larger=%@ 300=%@ → %@",
                      largerModel ? @"有" : @"无",
                      avatar300Model ? @"有" : @"无",
                      best ? @"命中" : @"(空)");
            }
        }
    } @catch (NSException *exception) {
        NSLog(@"[DYYY][avatar-save] 取 URL 异常: %@", exception);
        imageURL = nil;
    }

    if (!imageURL) {
        NSLog(@"[DYYY][avatar-save] 失败：未取到头像地址");
        [DYYYToast showSuccessToastWithMessage:@"未取到头像地址"];
        return;
    }

    NSLog(@"[DYYY][avatar-save] 开始下载: %@", imageURL);
    // 下载 + 保存走统一通道（DYYYManager 内部处理并发、去重与授权）
    [DYYYManager downloadMedia:imageURL
                      mediaType:MediaTypeImage
                          audio:nil
                     completion:^(BOOL success) {
      dispatch_async(dispatch_get_main_queue(), ^{
        NSLog(@"[DYYY][avatar-save] 下载保存结果=%d", success ? 1 : 0);
        [DYYYToast showSuccessToastWithMessage:success ? @"头像已保存到相册" : @"保存失败，请检查网络与相册权限"];
      });
    }];
}

%hook AWEProfileAvatarViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (!DYYYGetBool(@"DYYYEnableSaveAvatar")) return;

    // 挂长按手势（只挂一次）
    if (!objc_getAssociatedObject(self, &kDYYYAvatarSaveGestureKey)) {
        UILongPressGestureRecognizer *gesture =
            [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                          action:@selector(dyyy_handleAvatarSaveLongPress:)];
        gesture.minimumPressDuration = 0.6;
        gesture.numberOfTouchesRequired = 1;
        objc_setAssociatedObject(self, &kDYYYAvatarSaveGestureKey, gesture, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self.view addGestureRecognizer:gesture];
    }
}

%new
- (void)dyyy_handleAvatarSaveLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    DYYYPerformAvatarSave((UIViewController *)self);
}

%new
- (void)dyyy_saveAvatarTapped {
    DYYYPerformAvatarSave((UIViewController *)self);
}

%end

// 隐藏点击进入直播间

// 去除消息群直播提示




// 隐藏首页直播胶囊

// 隐藏群商店

// 去除群聊天输入框上方快捷方式

// 隐藏相机定位

// 隐藏侧栏红点

// 隐藏搜同款

// 隐藏礼物展馆


// 隐藏直播广场

// 隐藏直播退出清屏、投屏按钮

// 隐藏直播间右上方关闭直播按钮

// 隐藏直播间流量弹窗

// 隐藏直播间商品和推广







// 隐藏直播间点赞动画

// 隐藏直播间文字贴纸

// 隐藏直播间礼物挑战

// 预约直播

// 隐藏会员进场特效

// 会员进场特效: 高版本启用swift类名

// 隐藏特殊进场特效

// 特殊视频进场特效:高版本启用swift类名








%hook AWEHotListDataController

%new
- (NSNumber *)dyyy_numberValueForLowLikesFilter:(id)rawValue {
    if (!rawValue || rawValue == [NSNull null]) {
        return nil;
    }

    if ([rawValue isKindOfClass:[NSNumber class]]) {
        return (NSNumber *)rawValue;
    }

    if ([rawValue isKindOfClass:[NSString class]]) {
        NSString *trimmed = [(NSString *)rawValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (trimmed.length == 0) {
            return nil;
        }

        NSString *normalized = [[trimmed componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] componentsJoinedByString:@""];
        normalized = [normalized stringByReplacingOccurrencesOfString:@"," withString:@""];
        normalized = [normalized stringByReplacingOccurrencesOfString:@"+" withString:@""];
        if ([normalized hasSuffix:@"赞"]) {
            normalized = [normalized substringToIndex:normalized.length - 1];
        }

        double multiplier = 1.0;
        NSString *lowercaseValue = [normalized lowercaseString];
        if ([normalized hasSuffix:@"亿"]) {
            multiplier = 100000000.0;
            normalized = [normalized substringToIndex:normalized.length - 1];
        } else if ([normalized hasSuffix:@"万"] || [lowercaseValue hasSuffix:@"w"]) {
            multiplier = 10000.0;
            normalized = [normalized substringToIndex:normalized.length - 1];
        } else if ([normalized hasSuffix:@"千"] || [lowercaseValue hasSuffix:@"k"]) {
            multiplier = 1000.0;
            normalized = [normalized substringToIndex:normalized.length - 1];
        }

        NSScanner *doubleScanner = [NSScanner scannerWithString:normalized];
        double doubleValue = 0.0;
        if ([doubleScanner scanDouble:&doubleValue] && doubleScanner.isAtEnd) {
            return @((long long)llround(doubleValue * multiplier));
        }
    }

    return nil;
}

%new
- (NSNumber *)dyyy_resolvedDiggCountForAweme:(AWEAwemeModel *)aweme {
    if (!aweme) {
        return nil;
    }

    static NSArray<NSString *> *diggKeyPaths = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        diggKeyPaths = @[
            @"statistics.diggCount",
            @"statistics.digg_count",
            @"diggCount",
            @"digg_count",
            @"feedSequenceExtendFeature.digg_count",
            @"feedSequenceExtendFeature.diggCount",
            @"recommendFeedExtendFeature.digg_count",
            @"recommendFeedExtendFeature.diggCount"
        ];
    });

    for (NSString *keyPath in diggKeyPaths) {
        id rawValue = nil;
        @try {
            rawValue = [aweme valueForKeyPath:keyPath];
        } @catch (__unused NSException *exception) {
            rawValue = nil;
        }

        NSNumber *resolved = [self dyyy_numberValueForLowLikesFilter:rawValue];
        if (resolved) {
            return resolved;
        }
    }

    return nil;
}

- (id)transferAwemeListIfNeededWithArray:(id)arg1 isInitFetch:(BOOL)arg2 {
    NSArray *orig = %orig;
    if (![orig isKindOfClass:[NSArray class]] || orig.count == 0) {
        return orig;
    }

    // --- 配置读取 ---
    NSInteger daysThreshold = DYYYGetInteger(@"DYYYFilterTimeLimit");
    BOOL skipFriendsVideo = DYYYGetBool(@"DYYYSkipFriendsVideo");
    BOOL skipLive = DYYYGetBool(@"DYYYSkipLive"); // 读取直播过滤开关
    NSInteger minLikesThreshold = DYYYGetInteger(@"DYYYFilterLowLikes"); // 读取低赞过滤阈值 (例如: 1000)
    BOOL skipPhotoText = DYYYGetBool(@"DYYYSkipPhotoText"); // 图文过滤
    BOOL skipPhoto = DYYYGetBool(@"DYYYSkipPhoto"); // 图集过滤
    BOOL skipMusic = DYYYGetBool(@"DYYYSkipMusic"); // 音乐过滤
    BOOL shouldDisableHDR = DYYYShouldDisableAllHDR();
    BOOL noAds = DYYYGetBool(@"DYYYNoAds");

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSTimeInterval thresholdInSeconds = MAX(daysThreshold, 0) * 86400.0;

    // 第一阶段：先做稳定字段过滤（直播/时间/类型）
    NSMutableArray *baseFiltered = [NSMutableArray arrayWithCapacity:orig.count];

    for (id obj in orig) {
        if (![obj isKindOfClass:%c(AWEAwemeModel)]) {
            [baseFiltered addObject:obj];
            continue;
        }

        AWEAwemeModel *m = (AWEAwemeModel *)obj;

        // 1. 广告过滤：合集、搜索内流、分页追加等旁路也会进入此共享转换。
        if (noAds && [DYYYUtils isAdvertisementAwemeModel:m]) {
            continue;
        }

        // 2. 直播过滤逻辑 (仅依赖 cellRoom)
        if (skipFriendsVideo && [m.referString isEqualToString:@"homepage_hot"] &&
            [m respondsToSelector:@selector(isFamiliarItem)] && m.isFamiliarItem) continue;

        if (skipLive && [m respondsToSelector:@selector(cellRoom)] && m.cellRoom != nil) {
            continue; // 命中直播过滤，跳过
        }

        // 2.1 图文模式过滤逻辑（推荐页）
        if (skipPhotoText &&
            [m respondsToSelector:@selector(isNewTextMode)] &&
            m.isNewTextMode &&
            [m respondsToSelector:@selector(referString)] &&
            [m.referString isEqualToString:@"homepage_hot"]) {
            continue; // 图文模式且来自推荐页，跳过
        }

        // 2.2 图集过滤逻辑（推荐页）
        if (skipPhoto &&
            [m respondsToSelector:@selector(awemeType)] &&
            m.awemeType == 68 &&
            [m respondsToSelector:@selector(referString)] &&
            [m.referString isEqualToString:@"homepage_hot"]) {
            continue; // 图集且来自推荐页，跳过
        }

        // 2.3 音乐过滤逻辑（推荐页）
        if (skipMusic &&
            [m respondsToSelector:@selector(referString)] &&
            [m.referString isEqualToString:@"homepage_hot"] &&
            [m respondsToSelector:@selector(musicCard)] &&
            m.musicCard) {
            continue; // 音乐卡片且来自推荐页，跳过
        }

        // 3. 时间限制过滤
        if (daysThreshold > 0 && [m respondsToSelector:@selector(createTime)]) {
            NSTimeInterval vTs = [m.createTime doubleValue];
            if (vTs > 1e12) {
                vTs /= 1000.0; // 毫秒转秒
            }

            if (vTs > 0 && (now - vTs) > thresholdInSeconds) {
                continue; // 超过设定时限，跳过
            }
        }

        // 4. 全局屏蔽 HDR 时，若作品没有 SDR 码率档，直接过滤，避免强播纯 HDR 源导致黑屏或 HDR 漏出。
        if (shouldDisableHDR &&
            ![m dyyy_shouldExcludeFromGlobalHDRFilter] &&
            DYYYAwemeModelHasOnlyHDRBitrateModels(m)) {
            continue;
        }

        if (shouldDisableHDR) {
            DYYYStripHDRHintsFromAwemeModel(m);
        }

        [baseFiltered addObject:obj];
    }

    if (minLikesThreshold <= 0 || baseFiltered.count == 0) {
        return [baseFiltered copy];
    }

    // 第二阶段：低赞过滤。字段缺失时放行；只要能解析到数值，就严格按阈值过滤。
    NSMutableArray *lowLikesFiltered = [NSMutableArray arrayWithCapacity:baseFiltered.count];

    for (id obj in baseFiltered) {
        if (![obj isKindOfClass:%c(AWEAwemeModel)]) {
            [lowLikesFiltered addObject:obj];
            continue;
        }

        AWEAwemeModel *m = (AWEAwemeModel *)obj;
        NSNumber *diggCountValue = [self dyyy_resolvedDiggCountForAweme:m];

        if (!diggCountValue) {
            [lowLikesFiltered addObject:obj];
            continue;
        }

        if (diggCountValue.integerValue < minLikesThreshold) {
            continue;
        }

        [lowLikesFiltered addObject:obj];
    }

    return [lowLikesFiltered copy];
}

%end

%hook AWEAwemeModel

- (id)initWithDictionary:(id)arg1 error:(id *)arg2 {
    id orig = %orig;
    if (orig) {
        BOOL shouldDisableHDR = DYYYShouldDisableAllHDR();
        BOOL shouldFilterOnlyHDRSource = NO;
        if (shouldDisableHDR && ![self dyyy_shouldExcludeFromGlobalHDRFilter]) {
            shouldFilterOnlyHDRSource = DYYYAwemeModelHasOnlyHDRBitrateModels(self);
            if (!shouldFilterOnlyHDRSource) {
                shouldFilterOnlyHDRSource = DYYYRawObjectHasOnlyHDRBitrateModels(arg1);
                if (shouldFilterOnlyHDRSource) {
                    objc_setAssociatedObject(self, &kDYYYHDROnlyAwemeModelKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
            }
        }
        BOOL shouldFilter = DYYYGetBool(@"DYYYNoAds") &&
                            ([DYYYUtils isAdvertisementAwemeModel:self] || [DYYYUtils isAdvertisementRawData:arg1]);
        if (!shouldFilter) {
            shouldFilter = [self contentFilter];
        }
        if (!shouldFilter && shouldFilterOnlyHDRSource) {
            shouldFilter = YES;
        }
        if (!shouldFilter && DYYYShouldFilterGlobalHDR() &&
            ![self dyyy_shouldExcludeFromGlobalHDRFilter] &&
            [self dyyy_containsHDRMetadataInObject:arg1 depth:0]) {
            shouldFilter = YES;
        }
        if (shouldFilter) {
            return nil;
        }
        if (shouldDisableHDR) {
            DYYYStripHDRHintsFromAwemeModel(self);
        }
    }
    return orig;
}

- (void)setVideo:(AWEVideoModel *)video {
    DYYYStripHDRHintsFromVideoModel(video);
    %orig;
}

- (AWEVideoModel *)video {
    return %orig;
}

- (void)setAlbumImages:(NSArray<AWEImageAlbumImageModel *> *)albumImages {
    if (DYYYShouldDisableAllHDR()) {
        for (AWEImageAlbumImageModel *imageModel in albumImages) {
            DYYYStripHDRHintsFromVideoModel(DYYYValuePreferringIvar(imageModel, "_clipVideo", @"clipVideo"));
        }
    }
    %orig;
}

- (NSArray<AWEImageAlbumImageModel *> *)albumImages {
    return %orig;
}

- (BOOL)awe_enableHDR {
    if (DYYYShouldDisableAllHDR()) {
        return NO;
    }
    return %orig;
}

- (id)awe_HDRValueFor:(long long)value enableHDR:(BOOL)enableHDR {
    return %orig(value, DYYYShouldDisableAllHDR() ? NO : enableHDR);
}

%new
- (BOOL)dyyy_shouldExcludeFromGlobalHDRFilter {
    NSString *referString = [self.referString lowercaseString];
    if (referString.length == 0) {
        return NO;
    }

    return [referString isEqualToString:@"chat"] ||
           [referString containsString:@"chat_room"] ||
           [referString containsString:@"message"] ||
           [referString containsString:@"forward"] ||
           [referString containsString:@"private"] ||
           [referString containsString:@"share"] ||
           [referString hasPrefix:@"im_"] ||
           [referString containsString:@"_im_"];
}

%new
- (BOOL)dyyy_containsHDRMetadataInObject:(id)object depth:(NSUInteger)depth {
    if (!object || depth > 8) {
        return NO;
    }

    if ([object isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dictionary = (NSDictionary *)object;
        for (id rawKey in dictionary) {
            id value = dictionary[rawKey];
            NSString *key = [[rawKey description] lowercaseString];
            NSInteger numericValue = [value respondsToSelector:@selector(integerValue)] ? [value integerValue] : 0;

            if (([key isEqualToString:@"is_source_hdr"] || [key isEqualToString:@"has_filter_hdr"]) && numericValue > 0) {
                return YES;
            }
            if ([key isEqualToString:@"hdr_type"] && numericValue > 0) {
                return YES;
            }
            if ([key isEqualToString:@"hdr_bit"] && numericValue >= 10) {
                return YES;
            }
            if (([value isKindOfClass:[NSDictionary class]] || [value isKindOfClass:[NSArray class]]) &&
                [self dyyy_containsHDRMetadataInObject:value depth:depth + 1]) {
                return YES;
            }
        }
    } else if ([object isKindOfClass:[NSArray class]]) {
        for (id value in (NSArray *)object) {
            if ([self dyyy_containsHDRMetadataInObject:value depth:depth + 1]) {
                return YES;
            }
        }
    }

    return NO;
}

%new
- (BOOL)contentFilter {
    BOOL noAds = DYYYGetBool(@"DYYYNoAds");
    BOOL skipAllLive = DYYYGetBool(@"DYYYSkipAllLive");
    BOOL skipHotSpot = DYYYGetBool(@"DYYYSkipHotSpot");
    BOOL skipPhoto = DYYYGetBool(@"DYYYSkipPhoto");
    BOOL skipPhotoText = DYYYGetBool(@"DYYYSkipPhotoText");
    BOOL skipMusic = DYYYGetBool(@"DYYYSkipMusic");
    BOOL skipAIInteraction = DYYYGetBool(@"DYYYSkipAIInteraction");
    BOOL filterHDR = DYYYShouldFilterGlobalHDR();

    BOOL shouldFilterAds = noAds && [DYYYUtils isAdvertisementAwemeModel:self];
    BOOL shouldFilterHotSpot = skipHotSpot && self.hotSpotLynxCardModel;
    BOOL shouldFilterAllLive = skipAllLive && [self.videoFeedTag isEqualToString:@"直播中"];
    BOOL isRecommendFeed = [self.referString isEqualToString:@"homepage_hot"];
    BOOL shouldskipPhoto = skipPhoto && (self.awemeType == 68) && isRecommendFeed;
    BOOL shouldskipPhotoText = skipPhotoText && self.isNewTextMode && isRecommendFeed;
    BOOL shouldFilterFriendsVideo = DYYYGetBool(@"DYYYSkipFriendsVideo") && isRecommendFeed &&
        [self respondsToSelector:@selector(isFamiliarItem)] && self.isFamiliarItem;
    BOOL shouldFilterMusic = skipMusic && self.musicCard && isRecommendFeed;
    BOOL shouldFilterAIInteraction = skipAIInteraction && (self.awemeType == 162) && isRecommendFeed;
    BOOL shouldFilterHDR = NO;
    BOOL shouldFilterLowLikes = NO;
    BOOL shouldFilterKeywords = NO;
    BOOL shouldFilterProp = NO;
    BOOL shouldFilterTime = NO;
    BOOL shouldFilterUser = NO;

    // 获取用户设置的需要过滤的关键词
    NSString *filterKeywords = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYFilterKeywords"];
    NSArray *keywordsList = nil;

    if (filterKeywords.length > 0) {
        keywordsList = [filterKeywords componentsSeparatedByString:@","];
    }

    // 过滤包含指定拍同款的视频
    NSString *filterProp = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYFilterProp"];
    NSArray *propKeywordsList = nil;

    if (filterProp.length > 0) {
        propKeywordsList = [filterProp componentsSeparatedByString:@","];
    }

    // 获取需要过滤的用户列表
    NSString *filterUsers = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYFilterUsers"];
    BOOL disableHDR = DYYYShouldDisableAllHDR();

    // 检查是否需要过滤特定用户
    if (isRecommendFeed && filterUsers.length > 0 && self.author) {
        NSArray *usersList = [filterUsers componentsSeparatedByString:@","];
        NSString *currentShortID = self.author.shortID;
        NSString *currentNickname = self.author.nickname;

        if (currentShortID.length > 0) {
            for (NSString *userInfo in usersList) {
                // 解析"昵称-id"格式
                NSArray *components = [userInfo componentsSeparatedByString:@"-"];
                if (components.count >= 2) {
                    NSString *userId = [components lastObject];
                    NSString *userNickname = [[components subarrayWithRange:NSMakeRange(0, components.count - 1)] componentsJoinedByString:@"-"];

                    if ([userId isEqualToString:currentShortID]) {
                        shouldFilterUser = YES;
                        break;
                    }
                }
            }
        }
    }

    // 仅在推荐页过滤关键词和道具
    if (isRecommendFeed) {
        // 过滤包含特定关键词的视频
        if (keywordsList.count > 0) {
            // 检查视频标题
            if (self.descriptionString.length > 0) {
                for (NSString *keyword in keywordsList) {
                    NSString *trimmedKeyword = [keyword stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                    if (trimmedKeyword.length > 0 && [self.descriptionString containsString:trimmedKeyword]) {
                        shouldFilterKeywords = YES;
                        break;
                    }
                }
            }
        }

        // 过滤包含特定道具的视频
        if (propKeywordsList.count > 0 && self.propGuideV2) {
            NSString *propName = self.propGuideV2.propName;
            if (propName.length > 0) {
                for (NSString *propKeyword in propKeywordsList) {
                    NSString *trimmedKeyword = [propKeyword stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                    if (trimmedKeyword.length > 0 && [propName containsString:trimmedKeyword]) {
                        shouldFilterProp = YES;
                        break;
                    }
                }
            }
        }
    }

    // 全局屏蔽 HDR 时，仍允许有 SDR 档的作品降档播放；纯 HDR 档作品直接过滤，避免黑屏或 HDR 漏出。
    if (disableHDR &&
        ![self dyyy_shouldExcludeFromGlobalHDRFilter] &&
        DYYYAwemeModelHasOnlyHDRBitrateModels(self)) {
        shouldFilterHDR = YES;
    }

    // 全场景过滤 HDR 作品，但保留私信、消息详情和转发链路。
    if (filterHDR && ![self dyyy_shouldExcludeFromGlobalHDRFilter] && self.video) {
        AWEVideoModel *video = self.video;
        if ([video respondsToSelector:@selector(isSourceHDR)] && video.isSourceHDR > 0) {
            shouldFilterHDR = YES;
        } else if ([video respondsToSelector:@selector(hasFilterHDR)] && video.hasFilterHDR) {
            shouldFilterHDR = YES;
        }

        if (!shouldFilterHDR) {
            for (id bitrateModel in video.bitrateModels) {
                @try {
                    NSNumber *hdrType = [bitrateModel valueForKey:@"hdrType"];
                    NSNumber *hdrBit = [bitrateModel valueForKey:@"hdrBit"];

                    // hdrType 覆盖 HDR10、HLG、HDR Vivid 等类型；无类型字段时保留 10bit 兜底。
                    if ((hdrType && [hdrType integerValue] > 0) ||
                        (!hdrType && hdrBit && [hdrBit integerValue] >= 10)) {
                        shouldFilterHDR = YES;
                        break;
                    }
                } @catch (__unused NSException *exception) {
                }
            }
        }
    }

    return shouldFilterAds || shouldFilterAllLive || shouldFilterHotSpot || shouldFilterFriendsVideo || shouldFilterMusic || shouldFilterHDR || shouldFilterKeywords || shouldFilterProp ||
           shouldFilterTime || shouldFilterUser;
}

- (AWEECommerceLabel *)ecommerceBelowLabel {
    if (DYYYGetBool(@"DYYYHideHisShop")) {
        return nil;
    }
    return %orig;
}

- (void)setEcommerceBelowLabel:(id)label {
	if (DYYYGetBool(@"DYYYHideHisShop")) {
		%orig(nil);
		return;
	}
	%orig;
}

- (void)setDescriptionString:(NSString *)desc {
    NSString *labelStyle = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYLabelStyle"];
    BOOL hideLabel = [labelStyle isEqualToString:@"文案标签隐藏"];
    if (hideLabel) {
        // 过滤掉所有以 # 开头的标签
        NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"#\\S+" options:0 error:nil];
        NSString *filtered = [regex stringByReplacingMatchesInString:desc options:0 range:NSMakeRange(0, desc.length) withTemplate:@""];
        // 去除首尾空白字符
        filtered = [filtered stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        // 为空则赋nil，避免显示空行
        desc = filtered.length > 0 ? filtered : nil;
    }
    %orig(desc);
}

- (void)setTextExtras:(NSArray *)extras {
    NSString *labelStyle = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYLabelStyle"];
    BOOL disableLabelSearch = [labelStyle isEqualToString:@"文案标签禁止跳转搜索"] || [labelStyle isEqualToString:@"文案标签隐藏"];
    if (disableLabelSearch && [extras isKindOfClass:[NSArray class]]) {
        NSMutableArray *filtered = [NSMutableArray array];
        for (AWEAwemeTextExtraModel *model in extras) {
            if (model.userID.length > 0) {
                [filtered addObject:model];
            }
        }
        extras = [filtered copy];
    }
    %orig(extras);
}

// 固定设置为 1，启用自定义背景色
- (NSUInteger)awe_playerBackgroundViewShowType {
    if ([[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYVideoBGColor"]) {
        return 1;
    }
    return %orig;
}

- (UIColor *)awe_smartBackgroundColor {
    NSString *colorHex = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYVideoBGColor"];
    if (colorHex && colorHex.length > 0) {
        CGFloat screenWidth = [UIScreen mainScreen].bounds.size.width;
        UIColor *customColor = [DYYYUtils colorFromSchemeHexString:colorHex targetWidth:screenWidth];
        if (customColor)
            return customColor;
    }
    return %orig;
}

//屏蔽章节要点数据
- (NSArray *)chapterList {
	BOOL hideChapterList = DYYYGetBool(@"DYYYHideChapterProgress");
	if (hideChapterList) {
		return @[]; // 返回空数组
	}
	return %orig;
}

// 屏蔽共创数据
- (id)acceptedCoCreators {
	BOOL DYYYHideGongChuang = DYYYGetBool(@"DYYYHideGongChuang");
	if (DYYYHideGongChuang) {
		return @[]; // 永远为空
	}
	return %orig;
}

- (id)unAcceptedCoCreators {
	BOOL DYYYHideGongChuang = DYYYGetBool(@"DYYYHideGongChuang");
	if (DYYYHideGongChuang) {
		return @[];
	}
	return %orig;
}

- (NSInteger)acceptedCoCreatorsNums {
	BOOL DYYYHideGongChuang = DYYYGetBool(@"DYYYHideGongChuang");
	if (DYYYHideGongChuang) {
		return 0;
	}
	return %orig;
}

- (id)awe_coCreatorPoster {
	BOOL DYYYHideGongChuang = DYYYGetBool(@"DYYYHideGongChuang");
	if (DYYYHideGongChuang) {
		return nil;
	}
	return %orig;
}

- (id)awe_coCreatorFromAuthor {
	BOOL DYYYHideGongChuang = DYYYGetBool(@"DYYYHideGongChuang");
	if (DYYYHideGongChuang) {
		return nil;
	}
	return %orig;
}

- (id)awe_userModelWithCoCreator:(id)creator {
	BOOL DYYYHideGongChuang = DYYYGetBool(@"DYYYHideGongChuang");
	if (DYYYHideGongChuang) {
		return nil;
	}
	return %orig;
}


// 屏蔽相关视频推荐
- (id)relatedVideoExtra {
	BOOL DYYYHideBottomRelated = DYYYGetBool(@"DYYYHideBottomRelated");
	if (DYYYHideBottomRelated) {
		return nil;
	}
	return %orig;
}

- (id)relatedVideo {
	BOOL DYYYHideBottomRelated = DYYYGetBool(@"DYYYHideBottomRelated");
	if (DYYYHideBottomRelated) {
		return nil;
	}
	return %orig;
}

- (id)playletRelatedVideoInfoModel {
	BOOL DYYYHideBottomRelated = DYYYGetBool(@"DYYYHideBottomRelated");
	if (DYYYHideBottomRelated) {
		return nil;
	}
	return %orig;
}

// 屏蔽评论搜索锚点
- (id)commonSearchAnchor {
	BOOL DYYYHideCommentLongPressSearch = DYYYGetBool(@"DYYYHideCommentLongPressSearch");
	if (DYYYHideCommentLongPressSearch) {
		return nil;
	}
	return %orig;
}

- (void)setCommonSearchAnchor:(id)arg {
	BOOL DYYYHideCommentLongPressSearch = DYYYGetBool(@"DYYYHideCommentLongPressSearch");
	if (DYYYHideCommentLongPressSearch) {
		%orig(nil);
		return;
	}
	%orig;
}

// 屏蔽汽水音乐锚点
- (id)relatedMusicAnchor {
	BOOL DYYYHideQuqishuiting = DYYYGetBool(@"DYYYHideQuqishuiting");
	if (DYYYHideQuqishuiting) {
		return nil;
	}
	return %orig;
}

- (void)setRelatedMusicAnchor:(id)anchor {
	BOOL DYYYHideQuqishuiting = DYYYGetBool(@"DYYYHideQuqishuiting");
	if (DYYYHideQuqishuiting) {
		%orig(nil);
		return;
	}
	%orig;
}

// 屏蔽底栏热点
- (id)hotSpotRawData {
	BOOL DYYYHideHotspot = DYYYGetBool(@"DYYYHideHotspot");
	if (DYYYHideHotspot) {
		return nil;
	}
	return %orig;
}

- (void)setHotSpotRawData:(id)data {
	BOOL DYYYHideHotspot = DYYYGetBool(@"DYYYHideHotspot");
	if (DYYYHideHotspot) {
		%orig(nil);
		return;
	}
	%orig;
}

- (id)hotSpotListModel {
	BOOL DYYYHideHotspot = DYYYGetBool(@"DYYYHideHotspot");
	if (DYYYHideHotspot) {
		return nil;
	}
	return %orig;
}

- (void)setHotSpotListModel:(id)model {
	BOOL DYYYHideHotspot = DYYYGetBool(@"DYYYHideHotspot");
	if (DYYYHideHotspot) {
		%orig(nil);
		return;
	}
	%orig;
}

- (NSString *)templateBarsString {
	BOOL DYYYHideHotspot = DYYYGetBool(@"DYYYHideHotspot");
	if (DYYYHideHotspot) {
		return @"";
	}
	return %orig;
}

- (void)setTemplateBarsString:(NSString *)string {
	BOOL DYYYHideHotspot = DYYYGetBool(@"DYYYHideHotspot");
	if (DYYYHideHotspot) {
		%orig(@"");
		return;
	}
	%orig;
}

// 屏蔽底部合集（只对推荐页生效）
- (id)mixInfo {
	BOOL DYYYHideTemplateVideo = DYYYGetBool(@"DYYYHideTemplateVideo");
	if (DYYYHideTemplateVideo && [self.referString isEqualToString:@"homepage_hot"]) {
		return nil;
	}
	return %orig;
}

// 屏蔽短剧信息（复用屏蔽合集开关，只对推荐页生效）
- (id)playletInfoModel {
	BOOL DYYYHideTemplatePlaylet = DYYYGetBool(@"DYYYHideTemplatePlaylet");
	if (DYYYHideTemplatePlaylet && [self.referString isEqualToString:@"homepage_hot"]) {
		return nil;
	}
	return %orig;
}

// 定位锚点独立控制；保留原始模型，切换开关时不丢失数据。
- (id)anchorInfo {
    AWEAnchorInfoModel *info = %orig;
    NSString *key = info.anchorType == kDYYYPOIAnchorType ? @"DYYYHideLocation" : @"DYYYHideFeedAnchorContainer";
    return DYYYGetBool(key) ? nil : info;
}

// 本地生活与同城锚点归入定位开关，不随普通视频锚点隐藏。
- (id)localLifeAnchorInfo {
    return DYYYGetBool(@"DYYYHideLocation") ? nil : %orig;
}

- (id)nearbyFeedDualAnchorInfo {
    return DYYYGetBool(@"DYYYHideLocation") ? nil : %orig;
}

- (id)minorAnchorInfo {
    return DYYYGetBool(@"DYYYHideFeedAnchorContainer") ? nil : %orig;
}

- (id)commonAnchor {
    AWECodeGenCommonAnchorModel *anchor = %orig;
    NSString *key = anchor.basicInfoModel.type == kDYYYPOIAnchorType ? @"DYYYHideLocation" : @"DYYYHideFeedAnchorContainer";
    return DYYYGetBool(key) ? nil : anchor;
}

// 屏蔽作者声明及风险提示
- (id)riskInfoModel {
	BOOL DYYYHideAntiAddictedNotice = DYYYGetBool(@"DYYYHideAntiAddictedNotice");
	if (DYYYHideAntiAddictedNotice) {
		return nil;
	}
	return %orig;
}

- (void)setRiskInfoModel:(id)model {
	BOOL DYYYHideAntiAddictedNotice = DYYYGetBool(@"DYYYHideAntiAddictedNotice");
	if (DYYYHideAntiAddictedNotice) {
		%orig(nil);
		return;
	}
	%orig;
}

%end



//以下部分为新增
// 屏蔽头像直播
%hook AWEUserModel

- (NSNumber *)roomID {
	BOOL DYYYHideAvatarLive = DYYYGetBool(@"DYYYHideAvatarLive") || DYYYGetBool(@"DYYYHideAvatarButton");
	if (DYYYHideAvatarLive) {
		return @(0);
	}
	return %orig;
}

%end


// 屏蔽头像光圈
%hook AWEUserModel

- (id)storyRing {
	BOOL DYYYHideAvatarButton = DYYYGetBool(@"DYYYHideAvatarButton");
	if (DYYYHideAvatarButton) {
		return nil;
	}
	return %orig;
}

- (void)setStoryRing:(id)ring {
	BOOL DYYYHideAvatarButton = DYYYGetBool(@"DYYYHideAvatarButton");
	if (DYYYHideAvatarButton) {
		%orig(nil);
		return;
	}
	%orig;
}

%end


// 屏蔽挑战贴纸

// 屏蔽互动贴纸


// 隐藏下面底部热点框

// 屏蔽精选标签

// 隐藏好友推荐

// 屏蔽汽水音乐锚点 - hook AWERelatedMusicAnchorModel

// 屏蔽汽水音乐 - 清空 commentTopBarInfo


// 拦截开屏广告 - hook TTAdSplashModel，直接返回 nil


// 屏蔽 AWEGeneralSearchModel 中的广告卡（搜索卡片、动态卡及其作品模型统一判定）

// 去除启动视频广告

// 屏蔽青少年模式弹窗

// 屏蔽青少年模式弹窗















%hook MTKView

- (void)layoutSubviews {
    %orig;
    UIViewController *vc = [DYYYUtils firstAvailableViewControllerFromView:self];
    Class playVCClass = NSClassFromString(@"AWEPlayVideoViewController");
    if (vc && playVCClass && [vc isKindOfClass:playVCClass]) {
        NSString *colorHex = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYVideoBGColor"];
        if (colorHex && colorHex.length > 0) {
            CGFloat screenWidth = [UIScreen mainScreen].bounds.size.width;
            UIColor *customColor = [DYYYUtils colorFromSchemeHexString:colorHex targetWidth:screenWidth];
            if (customColor)
                self.backgroundColor = customColor;
        }
    }
}

%end

%hook AWEPlayInteractionUserAvatarView
- (void)layoutSubviews {
    %orig;

    if (DYYYGetBool(@"DYYYHideAvatarButton")) {
        DYYYHideAvatarVisualForSelector(self, NSSelectorFromString(@"userAvatarView"));
        DYYYApplyAvatarSurroundingSettingsForOwner(self);
    }

    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)didMoveToWindow {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)didMoveToSuperview {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)updateRightContainerElement {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)p_resetFollowAnimation {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)playFollowAnimation:(id)completion {
    %orig(completion);
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)playUnFollowAnimation {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)changeSendMessageViewWithFlag:(BOOL)flag {
    %orig(flag);
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}
%end

%hook AWEPlayInteractionUserAvatarFollowPromptController
- (void)onFollowViewClicked:(UITapGestureRecognizer *)gesture {
    if (DYYYGetBool(@"DYYYHideFollowPromptView")) {
        return;
    }

    if (DYYYGetBool(@"DYYYFollowTips")) {
        AWEPlayInteractionUserAvatarContext *context = nil;
        if ([self respondsToSelector:@selector(userAvatarContext)]) {
            context = [self valueForKey:@"userAvatarContext"];
        }

        AWEUserModel *author = context.model.author;
        NSString *nickname = @"";
        NSString *signature = @"";
        NSString *avatarURL = @"";

        if (author) {
            if ([author respondsToSelector:@selector(nickname)]) {
                nickname = [author valueForKey:@"nickname"] ?: @"";
            }

            if ([author respondsToSelector:@selector(signature)]) {
                signature = [author valueForKey:@"signature"] ?: @"";
            }

            // 保存质量优选：大头像优先
            id authorLarger = nil;
            id author300 = nil;
            @try {
                authorLarger = [author valueForKey:@"avatarLarger"];
                author300 = [author valueForKey:@"avatar300"];
            } @catch (__unused NSException *e) {
            }
            NSString *pickedAvatar = DYYYPreferredImageURLString(@[
                authorLarger ?: [NSNull null],
                author300 ?: [NSNull null],
                [author respondsToSelector:@selector(avatarThumb)] ? ([author valueForKey:@"avatarThumb"] ?: [NSNull null]) : [NSNull null],
                [author respondsToSelector:@selector(avatarMedium)] ? ([author valueForKey:@"avatarMedium"] ?: [NSNull null]) : [NSNull null]
            ]);
            if (pickedAvatar.length > 0) {
                avatarURL = pickedAvatar;
            }
        }

        NSMutableString *messageContent = [NSMutableString string];
        if (signature.length > 0) {
            [messageContent appendFormat:@"%@", signature];
        }

        NSString *title = nickname.length > 0 ? nickname : @"关注确认";

        [DYYYBottomAlertView showAlertWithTitle:title
                                        message:messageContent
                                      avatarURL:avatarURL
                               cancelButtonText:@"取消"
                              confirmButtonText:@"关注"
                                   cancelAction:nil
                                    closeAction:nil
                                  confirmAction:^{
                                    %orig(gesture);
                                  }];
    } else {
        %orig;
    }
}

- (void)onUnFollowViewClicked:(id)arg1 {
    if (DYYYGetBool(@"DYYYHideFollowPromptView")) {
        return;
    }
    %orig(arg1);
}

- (void)followPromptViewClicked:(id)arg1 {
    if (DYYYGetBool(@"DYYYHideFollowPromptView")) {
        return;
    }
    %orig(arg1);
}

- (void)layoutElementView {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (BOOL)shouldShowFollowAddWithModel:(id)arg1 {
    if (DYYYGetBool(@"DYYYHideFollowPromptView")) {
        return NO;
    }
    return %orig(arg1);
}

- (BOOL)shouldShowSpecialFollowWithModel:(id)arg1 {
    if (DYYYGetBool(@"DYYYHideFollowPromptView")) {
        return NO;
    }
    return %orig(arg1);
}

- (void)showFollowAddView:(BOOL)show {
    %orig(show);
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)viewController_willDisplay {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)viewController_viewDidAppear {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)updateFollowStatus {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)followStatusChanged:(id)arg1 {
    %orig(arg1);
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)playFollowAnimation {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)playFollowAnimation:(id)completion {
    %orig(completion);
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)playUnFollowAnimation {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)_ensureStaticFollowAnimationView {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}
%end

%hook AWEPlayInteractionUserAvatarMainBusinessController
- (void)layoutElementView {
    %orig;
    if (DYYYGetBool(@"DYYYHideAvatarButton")) {
        DYYYHideAvatarVisualForSelector(self, NSSelectorFromString(@"avatarPicView"));
        id context = DYYYAvatarObjectForSelector(self, NSSelectorFromString(@"userAvatarContext"));
        DYYYHideAvatarVisualForSelector(context, NSSelectorFromString(@"avatarPicView"));
        DYYYApplyAvatarSurroundingSettingsForOwner(self);
    }
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}
%end

%hook AWEPlayInteractionUserAvatarOptElementElement
- (void)layoutElementView {
    %orig;
    if (DYYYGetBool(@"DYYYHideAvatarButton")) {
        id context = DYYYAvatarObjectForSelector(self, NSSelectorFromString(@"userAvatarContext"));
        DYYYHideAvatarVisualForSelector(context, NSSelectorFromString(@"avatarPicView"));
        DYYYApplyAvatarSurroundingSettingsForOwner(self);
    }
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)viewController_willDisplay {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)viewController_viewDidAppear {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)setAppear:(BOOL)appear {
    %orig(appear);
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}
%end

%hook AWEPlayInteractionUserAvatarStoryController
- (void)layoutElementView {
    %orig;
    DYYYApplyAvatarSurroundingSettingsForOwner(self);
}

- (void)showStory25RingView {
    %orig;
    DYYYApplyAvatarSurroundingSettingsForOwner(self);
}
%end

%hook AWEPlayInteractionUserAvatarDecorationController
- (void)layoutElementView {
    %orig;
    DYYYApplyAvatarSurroundingSettingsForOwner(self);
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)viewController_willDisplay {
    %orig;
    DYYYApplyAvatarSurroundingSettingsForOwner(self);
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)setDecorationStyle:(long long)style {
    %orig(style);
    DYYYApplyAvatarSurroundingSettingsForOwner(self);
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}
%end

%hook AWEPlayInteractionUserAvatarSendMessageController
- (void)controllerViewDidLayout {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)controllerStartConfigAvatarView:(id)view {
    %orig(view);
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
    DYYYApplyAvatarFollowPromptSettingsWithRetry(view);
}

- (void)controllerWillDisplay {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)controllerPlay {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)controllerReset {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)updateSendMessageView:(BOOL)show {
    %orig(show);
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)p_updateSendMessageView:(BOOL)show {
    %orig(show);
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)p_showSendMessageView:(id)view shouldShowSendMessageView:(BOOL)show animated:(BOOL)animated completion:(id)completion {
    %orig(view, show, animated, completion);
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
    DYYYApplyAvatarFollowPromptSettingsWithRetry(view);
}

- (BOOL)shouldShowSendMessageView {
    if (DYYYGetBool(@"DYYYHideFollowPromptView")) {
        return NO;
    }
    return %orig;
}

- (BOOL)shouldShowSendMessageGuideAnimation {
    if (DYYYAvatarFollowOptionsEnabled()) {
        return NO;
    }
    return %orig;
}

- (void)playSendMessageGuideAnimationIfNeeded {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)onSendMessageViewClicked:(id)arg1 {
    if (DYYYGetBool(@"DYYYHideFollowPromptView")) {
        return;
    }
    %orig(arg1);
}
%end

%hook AWEPlayInteractionUserAvatarSendMsgController
- (void)layoutElementView {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)viewController_willDisplay {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)viewController_viewDidDisappear {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)play {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)reset {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)changeSendMessageViewWithFlag:(BOOL)flag {
    %orig(flag);
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)showSendMessageView:(id)view show:(BOOL)show animated:(BOOL)animated completion:(id)completion {
    %orig(view, show, animated, completion);
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
    DYYYApplyAvatarFollowPromptSettingsWithRetry(view);
}

- (void)showSendMessageViewWithAnimation:(BOOL)animated {
    %orig(animated);
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (BOOL)shouldShowSendMessageView:(id)arg1 {
    if (DYYYGetBool(@"DYYYHideFollowPromptView")) {
        return NO;
    }
    return %orig(arg1);
}

- (BOOL)shouldShowSendMessageGuideAnimation {
    if (DYYYAvatarFollowOptionsEnabled()) {
        return NO;
    }
    return %orig;
}

- (void)updateSendMsgWithFollowShow:(BOOL)show animation:(BOOL)animated {
    %orig(show, animated);
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)handleAvatarFollowStatusChange:(id)arg1 {
    %orig(arg1);
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)playSendMessageGuideAnimationIfNeeded {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)onSendMessageViewClicked:(id)arg1 {
    if (DYYYGetBool(@"DYYYHideFollowPromptView")) {
        return;
    }
    %orig(arg1);
}
%end

%hook AWEPlayInteractionUserAvatarEnterStoreController
- (void)layoutElementView {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)viewController_willDisplay {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)viewController_viewDidAppear {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)play {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)reset {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)showEnterStore {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)hideEnterStore {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (BOOL)shouldShowEnterStoreView {
    if (DYYYGetBool(@"DYYYHideFollowPromptView")) {
        return NO;
    }
    return %orig;
}

- (BOOL)shouldShowEnterStoreGuideAnimation {
    if (DYYYAvatarFollowOptionsEnabled()) {
        return NO;
    }
    return %orig;
}

- (void)playEnterStoreGuideAnimationIfNeeded {
    if (DYYYAvatarFollowOptionsEnabled()) {
        DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
        return;
    }
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)handleAvatarFollowStatusChange:(id)arg1 {
    %orig(arg1);
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)onEnterStoreViewClicked:(id)arg1 {
    if (DYYYGetBool(@"DYYYHideFollowPromptView")) {
        return;
    }
    %orig(arg1);
}
%end

%hook AWEPlayInteractionUserAvatarAdLinkController
- (void)layoutElementView {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)reset {
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)updateCommerceHotSplashLinkIconImageIfNeeded:(id)arg1 {
    %orig(arg1);
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

- (void)onLinkIconContainerViewClicked:(id)arg1 {
    if (DYYYGetBool(@"DYYYHideFollowPromptView")) {
        return;
    }
    %orig(arg1);
}
%end

%hook AWEPlayInteractionViewController

- (void)performCommentAction {
    [DYYYFullscreenCoordinator beginCommentInWindow:self.viewIfLoaded.window];
    %orig;
    DYYYApplyAvatarFollowPromptSettingsWithRetry(self);
}

// 41.1 移除：AWEPlayInteractionViewController.setIsCommentVCShowing: 已不存在（Swift 属性合成名变更）。
// 该 hook 仅做评论开关后的头像提示重试，同文件 performCommentAction 路径已覆盖，行为不丢失。

- (void)onPlayer:(id)arg0 didDoubleClick:(id)arg1 {
    BOOL isPopupEnabled = DYYYGetBool(@"DYYYEnableDoubleTapMenu");
    BOOL isDirectCommentEnabled = DYYYGetBool(@"DYYYEnableDoubleOpenComment");

    // 直接打开评论区的情况
    if (isDirectCommentEnabled) {
        [self performCommentAction];
        return;
    }

    if (isPopupEnabled) {
        AWEAwemeModel *awemeModel = nil;

        awemeModel = [self performSelector:@selector(awemeModel)];
        [DYYYManager setAlbumDescriptionContextWithAwemeModel:awemeModel];

        AWEVideoModel *videoModel = awemeModel.video;
        AWEMusicModel *musicModel = awemeModel.music;
        NSURL *audioURL = nil;
        if (musicModel && musicModel.playURL && musicModel.playURL.originURLList.count > 0) {
            audioURL = [NSURL URLWithString:musicModel.playURL.originURLList.firstObject];
        }

        // 确定内容类型（视频或图片）
        BOOL isImageContent = (awemeModel.awemeType == 68);
        // 判断是否为新版实况照片
        BOOL isNewLivePhoto = (awemeModel.video && awemeModel.animatedImageVideoInfo != nil);
        NSString *downloadTitle;

        if (isImageContent) {
            AWEImageAlbumImageModel *currentImageModel = nil;
            if (awemeModel.currentImageIndex > 0 && awemeModel.currentImageIndex <= awemeModel.albumImages.count) {
                currentImageModel = awemeModel.albumImages[awemeModel.currentImageIndex - 1];
            } else {
                currentImageModel = awemeModel.albumImages.firstObject;
            }

            if (awemeModel.albumImages.count > 1) {
                downloadTitle = (currentImageModel.clipVideo != nil || awemeModel.isLivePhoto) ? @"保存当前实况" : @"保存当前图片";
            } else {
                downloadTitle = (currentImageModel.clipVideo != nil || awemeModel.isLivePhoto) ? @"保存实况" : @"保存图片";
            }
        } else if (isNewLivePhoto) {
            downloadTitle = @"保存实况";
        } else {
            downloadTitle = @"保存视频";
        }

        AWEUserActionSheetView *actionSheet = [[NSClassFromString(@"AWEUserActionSheetView") alloc] init];
        NSMutableArray *actions = [NSMutableArray array];

        // 添加下载选项
        if (DYYYGetBool(@"DYYYDoubleTapDownload") || ![[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYDoubleTapDownload"]) {

            AWEUserSheetAction *downloadAction = [NSClassFromString(@"AWEUserSheetAction")
                actionWithTitle:downloadTitle
                        imgName:nil
                        handler:^{
                          if (isImageContent) {
                              // 图片内容
                              AWEImageAlbumImageModel *currentImageModel = nil;
                              if (awemeModel.currentImageIndex > 0 && awemeModel.currentImageIndex <= awemeModel.albumImages.count) {
                                  currentImageModel = awemeModel.albumImages[awemeModel.currentImageIndex - 1];
                              } else {
                                  currentImageModel = awemeModel.albumImages.firstObject;
                              }

                              // 保存质量优选：
                              //   watermarkFreeUrlList  无水印（抖音服务端提供）
                              //   downloadURLList       下载专用
                              //   urlList               普通列表（旧逻辑）
                              // 全部为空或不可用时回退 nil，由下面提示处理。
                              NSArray *freeList = nil;
                              NSArray *dlList = nil;
                              @try {
                                  freeList = [currentImageModel valueForKey:@"watermarkFreeUrlList"];
                                  dlList = [currentImageModel valueForKey:@"downloadURLList"];
                              } @catch (__unused NSException *e) {
                              }
                              if (![freeList isKindOfClass:[NSArray class]]) freeList = nil;
                              if (![dlList isKindOfClass:[NSArray class]]) dlList = nil;

                              NSString *pickedImageURL = DYYYPreferredImageURLString(@[
                                  freeList ?: @[],
                                  dlList ?: @[],
                                  currentImageModel.urlList ?: @[]
                              ]);
                              NSURL *downloadURL = pickedImageURL.length > 0 ? [NSURL URLWithString:pickedImageURL] : nil;

                              NSLog(@"[DYYY][save] 作品图片 free=%lu dl=%lu url=%lu → %@",
                                    (unsigned long)freeList.count,
                                    (unsigned long)dlList.count,
                                    (unsigned long)currentImageModel.urlList.count,
                                    pickedImageURL ? @"命中" : @"回退");

                              if (currentImageModel.clipVideo != nil) {
                                  NSURL *videoURL = [currentImageModel.clipVideo.playURL getDYYYSrcURLDownload];
                                  [DYYYManager downloadLivePhoto:downloadURL
                                                        videoURL:videoURL
                                                      completion:^{
                                                      }];
                              } else if (currentImageModel && currentImageModel.urlList.count > 0) {
                                  if (downloadURL) {
                                      [DYYYManager downloadMedia:downloadURL
                                                       mediaType:MediaTypeImage
                                                           audio:nil
                                                      completion:^(BOOL success) {
                                                        if (success) {
                                                        } else {
                                                            [DYYYUtils showToast:@"图片保存已取消"];
                                                        }
                                                      }];
                                  } else {
                                      [DYYYUtils showToast:@"没有找到合适格式的图片"];
                                  }
                              }
                          } else if (isNewLivePhoto) {
                              // 新版实况照片
                              // 使用封面URL作为图片URL
                              NSURL *imageURL = nil;
                              // 保存质量优选：原图 > 终极通用 > 默认 coverURL
                              id originCoverModel = nil;
                              id ultimateCoverModel = nil;
                              @try {
                                  originCoverModel = [videoModel valueForKey:@"originCover"];
                                  ultimateCoverModel = [videoModel valueForKey:@"universalCoverUltimate"];
                              } @catch (__unused NSException *e) {
                              }
                              NSString *pickedCover = DYYYPreferredImageURLString(@[
                                  originCoverModel ?: [NSNull null],
                                  ultimateCoverModel ?: [NSNull null],
                                  videoModel.coverURL ?: [NSNull null]
                              ]);
                              if (pickedCover.length > 0) {
                                  imageURL = [NSURL URLWithString:pickedCover];
                              }
                              NSLog(@"[DYYY][save] 实况封面 origin=%@ ultimate=%@ → %@",
                                    originCoverModel ? @"有" : @"无",
                                    ultimateCoverModel ? @"有" : @"无",
                                    pickedCover ? @"命中" : @"回退");

                              // 视频URL从视频模型获取
                              NSURL *videoURL = nil;
                              if (videoModel && videoModel.playURL && videoModel.playURL.originURLList.count > 0) {
                                  videoURL = [NSURL URLWithString:videoModel.playURL.originURLList.firstObject];
                              } else if (videoModel && videoModel.h264URL && videoModel.h264URL.originURLList.count > 0) {
                                  videoURL = [NSURL URLWithString:videoModel.h264URL.originURLList.firstObject];
                              }

                              // 下载实况照片
                              if (imageURL && videoURL) {
                                  [DYYYManager downloadLivePhoto:imageURL
                                                        videoURL:videoURL
                                                      completion:^{
                                                      }];
                              }
                          } else {
                              // 保存质量优选（与长按面板一致）：playAddr 候选列表，失败自动降级
                              NSArray<NSDictionary *> *dblCandidates = DYYYWatermarkFreeVideoCandidates(videoModel);
                              if (dblCandidates.count > 0) {
                                  [DYYYManager downloadVideoWithCandidates:dblCandidates
                                                                     audio:audioURL
                                                                completion:nil];
                              } else {
                                  NSString *fallback = DYYYPreferredURLString(@[ videoModel.h264URL ?: [NSNull null] ]);
                                  NSLog(@"[DYYY][save] 双击视频 → 无候选，h264URL %@", fallback.length ? @"兜底" : @"也为空");
                                  if (fallback.length > 0) {
                                      [DYYYManager downloadMedia:[NSURL URLWithString:fallback]
                                                       mediaType:MediaTypeVideo
                                                           audio:audioURL
                                                      completion:^(BOOL success){
                                                      }];
                                  } else {
                                      [DYYYUtils showToast:@"没有取到可用的视频地址"];
                                  }
                              }
                          }
                        }];
            [actions addObject:downloadAction];

            // 如果是图集，添加下载所有图片选项
            if (isImageContent && awemeModel.albumImages.count > 1) {
                // 检查是否有实况照片
                BOOL hasLivePhoto = NO;
                for (AWEImageAlbumImageModel *imageModel in awemeModel.albumImages) {
                    if (imageModel.clipVideo != nil) {
                        hasLivePhoto = YES;
                        break;
                    }
                }

                NSString *actionTitle = hasLivePhoto ? @"保存所有实况" : @"保存所有图片";

                AWEUserSheetAction *downloadAllAction = [NSClassFromString(@"AWEUserSheetAction")
                    actionWithTitle:actionTitle
                            imgName:nil
                            handler:^{
                              NSMutableArray *imageURLs = [NSMutableArray array];
                              NSMutableArray *livePhotos = [NSMutableArray array];

                              for (AWEImageAlbumImageModel *imageModel in awemeModel.albumImages) {
                                  if (imageModel.urlList.count > 0) {
                                      // 查找非.image后缀的URL
                                      NSURL *downloadURL = nil;
                                      for (NSString *urlString in imageModel.urlList) {
                                          NSURL *url = [NSURL URLWithString:urlString];
                                          NSString *pathExtension = [url.path.lowercaseString pathExtension];
                                          if (![pathExtension isEqualToString:@"image"]) {
                                              downloadURL = url;
                                              break;
                                          }
                                      }

                                      if (!downloadURL && imageModel.urlList.count > 0) {
                                          downloadURL = [NSURL URLWithString:imageModel.urlList.firstObject];
                                      }

                                      // 检查是否是实况照片
                                      if (imageModel.clipVideo != nil) {
                                          NSURL *videoURL = [imageModel.clipVideo.playURL getDYYYSrcURLDownload];
                                          [livePhotos addObject:@{@"imageURL" : downloadURL.absoluteString, @"videoURL" : videoURL.absoluteString}];
                                      } else {
                                          [imageURLs addObject:downloadURL.absoluteString];
                                      }
                                  }
                              }

                              // 分别处理普通图片和实况照片
                              if (livePhotos.count > 0) {
                                  [DYYYManager downloadAllLivePhotos:livePhotos];
                              }

                              if (imageURLs.count > 0) {
                                  [DYYYManager downloadAllImages:imageURLs];
                              }

                              if (livePhotos.count == 0 && imageURLs.count == 0) {
                                  [DYYYUtils showToast:@"没有找到合适格式的图片"];
                              }
                            }];
                [actions addObject:downloadAllAction];
            }
        }

        // 添加下载音频选项
        if (DYYYGetBool(@"DYYYDoubleTapDownloadAudio") || ![[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYDoubleTapDownloadAudio"]) {

            AWEUserSheetAction *downloadAudioAction = [NSClassFromString(@"AWEUserSheetAction") actionWithTitle:@"保存音频"
                                                                                                        imgName:nil
                                                                                                        handler:^{
                                                                                                          if (musicModel && musicModel.playURL && musicModel.playURL.originURLList.count > 0) {
                                                                                                              NSURL *url = [NSURL URLWithString:musicModel.playURL.originURLList.firstObject];
                                                                                                              [DYYYManager downloadMedia:url mediaType:MediaTypeAudio audio:nil completion:nil];
                                                                                                          }
                                                                                                        }];
            [actions addObject:downloadAudioAction];
        }

        // 添加接口保存选项
        if (DYYYGetBool(@"DYYYDoubleInterfaceDownload")) {
            NSString *apiKey = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYInterfaceDownload"];
            if (apiKey.length > 0) {
                AWEUserSheetAction *apiDownloadAction = [NSClassFromString(@"AWEUserSheetAction") actionWithTitle:@"接口保存"
                                                                                                          imgName:nil
                                                                                                          handler:^{
                                                                                                            NSString *shareLink = [awemeModel valueForKey:@"shareURL"];
                                                                                                            if (shareLink.length == 0) {
                                                                                                                [DYYYUtils showToast:@"无法获取分享链接"];
                                                                                                                return;
                                                                                                            }

                                                                                                            // 使用封装的方法进行解析下载
                                                                                                            [DYYYManager parseAndDownloadVideoWithShareLink:shareLink apiKey:apiKey];
                                                                                                          }];
                [actions addObject:apiDownloadAction];
            }
        }

        // 添加制作视频功能
        if (DYYYGetBool(@"DYYYDoubleCreateVideo") || ![[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYDoubleCreateVideo"]) {
            if (isImageContent) {
                AWEUserSheetAction *createVideoAction = [NSClassFromString(@"AWEUserSheetAction")
                    actionWithTitle:@"制作视频"
                            imgName:nil
                            handler:^{
                              // 收集普通图片URL
                              NSMutableArray *imageURLs = [NSMutableArray array];
                              // 收集实况照片信息（图片URL+视频URL）
                              NSMutableArray *livePhotos = [NSMutableArray array];

                              // 获取背景音乐URL
                              NSString *bgmURL = nil;
                              if (musicModel && musicModel.playURL && musicModel.playURL.originURLList.count > 0) {
                                  bgmURL = musicModel.playURL.originURLList.firstObject;
                              }

                              // 处理所有图片和实况
                              for (AWEImageAlbumImageModel *imageModel in awemeModel.albumImages) {
                                  if (imageModel.urlList.count > 0) {
                                      // 查找非.image后缀的URL
                                      NSString *bestURL = nil;
                                      for (NSString *urlString in imageModel.urlList) {
                                          NSURL *url = [NSURL URLWithString:urlString];
                                          NSString *pathExtension = [url.path.lowercaseString pathExtension];
                                          if (![pathExtension isEqualToString:@"image"]) {
                                              bestURL = urlString;
                                              break;
                                          }
                                      }

                                      if (!bestURL && imageModel.urlList.count > 0) {
                                          bestURL = imageModel.urlList.firstObject;
                                      }

                                      // 如果是实况照片，需要收集图片和视频URL
                                      if (imageModel.clipVideo != nil) {
                                          NSURL *videoURL = [imageModel.clipVideo.playURL getDYYYSrcURLDownload];
                                          if (videoURL) {
                                              [livePhotos addObject:@{@"imageURL" : bestURL, @"videoURL" : videoURL.absoluteString}];
                                          }
                                      } else {
                                          // 普通图片
                                          [imageURLs addObject:bestURL];
                                      }
                                  }
                              }

                              // 调用视频创建API
                              [DYYYManager createVideoFromMedia:imageURLs
                                  livePhotos:livePhotos
                                  bgmURL:bgmURL
                                  progress:^(NSInteger current, NSInteger total, NSString *status) {
                                  }
                                  completion:^(BOOL success, NSString *message) {
                                    if (success) {
                                    } else {
                                        [DYYYUtils showToast:[NSString stringWithFormat:@"视频制作失败: %@", message]];
                                    }
                                  }];
                            }];
                [actions addObject:createVideoAction];
            }
        }

        // 添加复制文案选项
        if (DYYYGetBool(@"DYYYDoubleTapCopyDesc") || ![[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYDoubleTapCopyDesc"]) {

            AWEUserSheetAction *copyTextAction = [NSClassFromString(@"AWEUserSheetAction") actionWithTitle:@"复制文案"
                                                                                                   imgName:nil
                                                                                                   handler:^{
                                                                                                     NSString *descText = [awemeModel valueForKey:@"descriptionString"];
                                                                                                     [[UIPasteboard generalPasteboard] setString:descText];
                                                                                                     [DYYYToast showSuccessToastWithMessage:@"文案已复制"];
                                                                                                   }];
            [actions addObject:copyTextAction];
        }

        // 添加打开评论区选项
        if (DYYYGetBool(@"DYYYDoubleTapComment") || ![[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYDoubleTapComment"]) {

            AWEUserSheetAction *openCommentAction = [NSClassFromString(@"AWEUserSheetAction") actionWithTitle:@"打开评论"
                                                                                                      imgName:nil
                                                                                                      handler:^{
                                                                                                        [self performCommentAction];
                                                                                                      }];
            [actions addObject:openCommentAction];
        }

        // 添加分享选项
        if (DYYYGetBool(@"DYYYDoubleTapshowSharePanel") || ![[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYDoubleTapshowSharePanel"]) {

            AWEUserSheetAction *showSharePanel = [NSClassFromString(@"AWEUserSheetAction") actionWithTitle:@"分享视频"
                                                                                                   imgName:nil
                                                                                                   handler:^{
                                                                                                     [self showSharePanel];
                                                                                                   }];
            [actions addObject:showSharePanel];
        }

        // 添加点赞视频选项
        if (DYYYGetBool(@"DYYYDoubleTapLike") || ![[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYDoubleTapLike"]) {

            AWEUserSheetAction *likeAction = [NSClassFromString(@"AWEUserSheetAction") actionWithTitle:@"点赞视频"
                                                                                               imgName:nil
                                                                                               handler:^{
                                                                                                 [self performLikeAction];
                                                                                               }];
            [actions addObject:likeAction];
        }

        // 添加长按面板
        if (DYYYGetBool(@"DYYYDoubleTapshowDislikeOnVideo") || ![[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYDoubleTapshowDislikeOnVideo"]) {

            AWEUserSheetAction *showDislikeOnVideo = [NSClassFromString(@"AWEUserSheetAction") actionWithTitle:@"长按面板"
                                                                                                       imgName:nil
                                                                                                       handler:^{
                                                                                                         [self showDislikeOnVideo];
                                                                                                       }];
            [actions addObject:showDislikeOnVideo];
        }

        // 显示操作表
        [actionSheet setActions:actions];
        [actionSheet show];

        return;
    }

    // 默认行为
    %orig;
}

%end




// 底栏高度

%hook AWENormalModeTabBar

static Class generalButtonClass = nil;
static Class plusContainerButtonClass = nil;
static Class plusButtonClass = nil;
static Class plusInnerButtonClass = nil;
static Class tabBarButtonClass = nil;

+ (void)initialize {
    if (self == [%c(AWENormalModeTabBar) class]) {
        generalButtonClass = %c(AWENormalModeTabBarGeneralButton);
        plusContainerButtonClass = %c(AWENormalModeTabBarPlusButton);
        plusButtonClass = %c(AWENormalModeTabBarGeneralPlusButton);
        plusInnerButtonClass = %c(AWENormalModeTabBarGeneralPlusInnerButton);
        tabBarButtonClass = %c(UITabBarButton);
    }
}

%new
- (void)initializeOriginalTabBarHeight {
    if (originalTabBarHeight != kInvalidHeight) {
        if (gCurrentTabBarHeight == kInvalidHeight) {
            gCurrentTabBarHeight = originalTabBarHeight;
        }
        NSLog(@"[DYYY] initializeOriginalTabBarHeight: Skipped! originalTabBarHeight already initialized as %.1f.", originalTabBarHeight);
        return;
    }

    UIWindow *targetWindow = self.window ?: [DYYYUtils getActiveWindow];
    if (self.frame.size.height >= 30) {
        originalTabBarHeight = self.frame.size.height;
        NSLog(@"[DYYY] initializeOriginalTabBarHeight: Success! originalTabBarHeight set to %.1f (from self.frame.size.height)", originalTabBarHeight);
    } else if (targetWindow) {
        CGFloat bottomInset = targetWindow.safeAreaInsets.bottom;
        originalTabBarHeight = 49 + bottomInset;
        NSLog(@"[DYYY] initializeOriginalTabBarHeight: Success! originalTabBarHeight set to %.1f (fallback calculation: 49.0 + %.1f)", originalTabBarHeight, bottomInset);
    } else {
        NSLog(@"[DYYY] initializeOriginalTabBarHeight: Failed! No window available.");
    }
    if (originalTabBarHeight != kInvalidHeight) {
        gCurrentTabBarHeight = originalTabBarHeight;
        NSLog(@"[DYYY] initializeOriginalTabBarHeight: gCurrentTabBarHeight synced to %.1f.", gCurrentTabBarHeight);
    }
}

- (void)didMoveToWindow {
    %orig;
    if (self.window) {
        [self initializeOriginalTabBarHeight];
    }
    [DYYYFullscreenCoordinator registerTabBar:self];
}

- (void)layoutSubviews {
    %orig;

    if (originalTabBarHeight == kInvalidHeight) {
        NSLog(@"[DYYY] layoutSubviews: Fallback! originalTabBarHeight initialization triggered.");
        [self initializeOriginalTabBarHeight];
    }

    if (gCurrentTabBarHeight == kInvalidHeight) {
        gCurrentTabBarHeight = originalTabBarHeight;
        NSLog(@"[DYYY] layoutSubviews: gCurrentTabBarHeight fallback synced to %.1f.", gCurrentTabBarHeight);
    }

    BOOL hideShop = DYYYGetBool(@"DYYYHideShopButton");
    BOOL hideMsg = DYYYGetBool(@"DYYYHideMessageButton");
    BOOL hideFri = DYYYGetBool(@"DYYYHideFriendsButton");
    BOOL hideMe = DYYYGetBool(@"DYYYHideMyButton");
    BOOL hidePlus = DYYYGetBool(@"DYYYHidePlusButton");
    BOOL isPad = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);

    NSMutableArray *visibleButtons = [NSMutableArray array];
    UIView *ipadContainerView = nil;

    for (UIView *subview in self.subviews) {
        if ([subview isKindOfClass:generalButtonClass] || [subview isKindOfClass:plusContainerButtonClass] || [subview isKindOfClass:plusButtonClass] ||
            [subview isKindOfClass:plusInnerButtonClass]) {
            NSString *label = subview.accessibilityLabel;
            BOOL isPlusButton = [subview isKindOfClass:plusContainerButtonClass] || [subview isKindOfClass:plusButtonClass] || [subview isKindOfClass:plusInnerButtonClass] ||
                                [label isEqualToString:@"拍摄"];
            BOOL shouldHide = (isPlusButton && hidePlus) || ([label containsString:@"商城"] && hideShop) || ([label containsString:@"消息"] && hideMsg) || ([label containsString:@"朋友"] && hideFri) ||
                              ([label isEqualToString:@"我"] && hideMe);

            subview.userInteractionEnabled = !shouldHide;
            subview.hidden = shouldHide;

            if (!shouldHide) {
                [visibleButtons addObject:subview];
            }
        } else if ([subview isKindOfClass:tabBarButtonClass]) {
            subview.userInteractionEnabled = NO;
            subview.hidden = YES;
        } else if (isPad && !ipadContainerView && [subview isMemberOfClass:UIView.class] && fabs(subview.frame.size.width - self.bounds.size.width) > 0.1) {
            ipadContainerView = subview;
        }
    }

    [visibleButtons sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
      return [@(a.frame.origin.x) compare:@(b.frame.origin.x)];
    }];

    CGFloat offsetX, totalWidth;
    if (ipadContainerView) {
        offsetX = ipadContainerView.frame.origin.x;
        totalWidth = ipadContainerView.bounds.size.width;
    } else {
        offsetX = 0;
        totalWidth = self.bounds.size.width;
    }
    CGFloat buttonWidth = (visibleButtons.count > 0) ? (totalWidth / visibleButtons.count) : 0;

    // 均匀布局按钮
    for (NSInteger i = 0; i < visibleButtons.count; i++) {
        UIView *button = visibleButtons[i];
        button.frame = CGRectMake(offsetX + i * buttonWidth, button.frame.origin.y, buttonWidth, button.frame.size.height);
    }

    // 禁用首页刷新功能
    if (DYYYGetBool(@"DYYYDisableHomeRefresh")) {
        for (UIView *subview in self.subviews) {
            if ([subview isKindOfClass:generalButtonClass]) {
                AWENormalModeTabBarGeneralButton *button = (AWENormalModeTabBarGeneralButton *)subview;
                if ([button.accessibilityLabel isEqualToString:@"首页"]) {
                    // status == 2 表示选中状态
                    button.userInteractionEnabled = (button.status != 2);
                }
            }
        }
    }

    [DYYYFullscreenCoordinator registerTabBar:self];
}

- (void)setHidden:(BOOL)hidden {
    %orig(hidden);
    if (DYYYGetBool(@"DYYYDisableHomeRefresh")) {
        for (UIView *subview in self.subviews) {
            if ([subview isKindOfClass:generalButtonClass]) {
                AWENormalModeTabBarGeneralButton *button = (AWENormalModeTabBarGeneralButton *)subview;
                if ([button.accessibilityLabel isEqualToString:@"首页"]) button.userInteractionEnabled = (button.status != 2);
            }
        }
    }
    [DYYYFullscreenCoordinator registerTabBar:self];
}

%end

// 精简平板底栏


// 禁用点击首页刷新



%hook AWEConcernCellLastView
- (void)layoutSubviews {
    %orig;

    if (DYYYGetBool(@"DYYYEnableFullScreen") && gCurrentTabBarHeight > 0) {
        for (UIView *subview in self.subviews) {
            CGRect frame = subview.frame;
            frame.origin.y -= gCurrentTabBarHeight;
            subview.frame = frame;
        }
    }
}
%end

%hook AWECommentInputBackgroundView
- (void)layoutSubviews {
    %orig;

    if (DYYYGetBool(@"DYYYHideComment")) {
        [self removeFromSuperview];
        return;
    }

    CGAffineTransform newTransform = CGAffineTransformMakeTranslation(0, originalTabBarHeight - gCurrentTabBarHeight);

    if (!CGAffineTransformEqualToTransform(self.transform, newTransform)) {
        self.transform = newTransform;
    }
}
%end


// 毛玻璃只处理实际评论面板的材质，列表尺寸和边距由原生布局维护。

// 毛玻璃黑色真凶拦截（41.1 视图树实锤）：评论列表区的不透明分区背景
// AWEBaseListSectionBackgroundView（rgba(0.086,0.086,0.086,1.0)）盖在原生
// 毛玻璃层之上。一次性 BFS 清理会被 ListKit 复用/重绘写回（"偶发不透"的
// 机制），改为在写入点拦截：挂在评论面板状态下的视图，底色写入直接改
// clear， opaque 写入直接改 NO；非评论面板视图原样透传。

// ===== 视频几何钉位（对齐已验证的全屏机制）=====
// 全屏"画面满"的真正来源不是把 table 撑高，而是把【播放器容器】钉满：
//   · 写入方是 AWEDPlayerViewController_Merge（视频容器）→ 钉成 (0,0,W,H)
//   · 写入方是 AWEPlayInteractionViewController（HUD 互动层）→ 高度钉回原高
// 后者保证底部文案/点赞栏不随表撑高整体下移。
// 两个规则共用同一个 UIView setFrame 拦截点，按写入方归属分派，
// 避免多个 hook 抢同一个最热方法。

static const CGFloat kDYYYGeoAspectMin = 1.70;   // 高/宽达到此比例才拉满（竖屏视频）
static const CGFloat kDYYYGeoTolerance = 0.5;
static const long long kDYYYAwemeTypeImage = 68;
static char kDYYYGeoOriginalHeightKey;

static Class DYYYGeoMergeClass(void) {
    static Class cls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cls = NSClassFromString(@"AWEDPlayerViewController_Merge"); });
    return cls;
}

static Class DYYYGeoInteractionClass(void) {
    static Class cls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cls = NSClassFromString(@"AWEPlayInteractionViewController"); });
    return cls;
}

// 该视图往上第 8 层以内是否在视频表里；不在返回 nil。
// 用于 HUD 钉位：只有"表被撑高过"的页面才钉，其余页面 HUD 跟着原生走。
static UIView *DYYYGeoTableForView(UIView *view) {
    Class tableClass = NSClassFromString(@"AWEFeedDataSafeTableView");
    if (!tableClass) return nil;
    UIView *ancestor = view.superview;
    for (NSUInteger depth = 0; ancestor && depth < 8; depth++, ancestor = ancestor.superview) {
        if ([ancestor isKindOfClass:tableClass]) return ancestor;
    }
    return nil;
}

// cell 满高：播放器所在 cell contentView 的高度（视频要铺满的目标）
static CGFloat DYYYGeoFullCellHeight(UIView *view) {
    UIView *container = view.superview;
    for (NSUInteger depth = 0; container && depth < 6; depth++, container = container.superview) {
        if ([container isKindOfClass:[UITableViewCell class]] ||
            [container isKindOfClass:[UICollectionViewCell class]]) {
            break;
        }
    }
    // 找到 cell 的 contentView
    UIView *cell = nil;
    for (UIView *cursor = view.superview; cursor; cursor = cursor.superview) {
        if ([cursor isKindOfClass:[UITableViewCell class]] ||
            [cursor isKindOfClass:[UICollectionViewCell class]]) {
            cell = cursor;
            break;
        }
    }
    if (!cell) return 0.0;
    if ([cell isKindOfClass:[UITableViewCell class]]) {
        UIView *content = ((UITableViewCell *)cell).contentView;
        return content ? CGRectGetHeight(content.bounds) : 0.0;
    }
    return CGRectGetHeight(cell.bounds);
}

// 该视频是否应该拉满：图文、横屏、低比例竖屏都不拉（拉满会 aspect-fill 过裁）。
static BOOL DYYYGeoCanCoverScreen(UIView *view) {
    UIResponder *owner = view.nextResponder;
    Class mergeClass = DYYYGeoMergeClass();
    if (!mergeClass || ![owner isKindOfClass:mergeClass]) return NO;

    AWEDPlayerViewController_Merge *merge = (AWEDPlayerViewController_Merge *)owner;
    AWEAwemeModel *model = merge.model;
    if ([model respondsToSelector:@selector(awemeType)] && model.awemeType == kDYYYAwemeTypeImage) return NO;
    if ([merge respondsToSelector:@selector(hasInlandscape)] && merge.hasInlandscape) return NO;
    if ([merge respondsToSelector:@selector(isInLandscapeFeedStatus)] && [merge isInLandscapeFeedStatus]) return NO;

    AWEVideoModel *video = [model respondsToSelector:@selector(video)] ? model.video : nil;
    double width = [video respondsToSelector:@selector(width)] ? video.width.doubleValue : 0.0;
    double height = [video respondsToSelector:@selector(height)] ? video.height.doubleValue : 0.0;
    return width <= 0.0 || height <= 0.0 || (height / width) >= kDYYYGeoAspectMin;
}

// 视频容器的目标 frame；返回 CGRectNull 表示放行（不干预）。
static CGRect DYYYGeoContainerTarget(UIView *view) {
    if (!DYYYGetBool(@"DYYYEnableFullScreen")) return CGRectNull;
    // 作用域只到主窗口：画中画/横屏播放器自带一整套同样层级的视图，
    // 钉满会把小窗撑成盖住整页的全屏播放器。
    UIWindow *window = view.window;
    if (window && window.windowLevel != UIWindowLevelNormal) return CGRectNull;

    UIView *parent = view.superview;
    CGFloat width = CGRectGetWidth(parent.bounds);
    CGFloat height = CGRectGetHeight(parent.bounds);
    if (width <= 0.0 || height <= 0.0) return CGRectNull;

    if (DYYYGeoCanCoverScreen(view)) {
        CGFloat full = DYYYGeoFullCellHeight(view);
        if (full > height) height = full;
    }
    return CGRectMake(0.0, 0.0, width, height);
}

// HUD 钉位：写入高度超过"表撑高前的原高"时钉回原高；返回 CGRectNull 放行。
static CGRect DYYYGeoHUDAdjustFrame(UIView *view, CGRect frame) {
    if (!DYYYGetBool(@"DYYYEnableFullScreen")) return CGRectNull;
    UIView *table = DYYYGeoTableForView(view);
    if (!table) return CGRectNull;
    NSNumber *original = objc_getAssociatedObject(table, &kDYYYGeoOriginalHeightKey);
    if (!original) return CGRectNull;

    CGFloat pinned = original.doubleValue;
    if (!isfinite(pinned) || pinned <= 0.0) return CGRectNull;
    // 没超过原高 → 原生缩小态，放行
    if (CGRectGetHeight(frame) <= pinned + kDYYYGeoTolerance) return CGRectNull;

    frame.origin.y = 0.0;
    frame.size.height = pinned;
    return frame;
}

// 撑高 table 时顺带记录原高（HUD 钉位的依据）。
static void DYYYGeoRememberOriginalHeight(UIView *table, CGFloat height) {
    if (!table || height <= 0.0 || !isfinite(height)) return;
    if (objc_getAssociatedObject(table, &kDYYYGeoOriginalHeightKey)) return;
    objc_setAssociatedObject(table, &kDYYYGeoOriginalHeightKey, @(height), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// 统一分派：只在两个已知写入方上做几何修正，其余一律放行。
static CGRect DYYYGeoAdjustFrame(UIView *view, CGRect frame) {
    UIResponder *owner = view.nextResponder;
    if (!owner) return CGRectNull;

    Class mergeClass = DYYYGeoMergeClass();
    if (mergeClass && [owner isKindOfClass:mergeClass]) {
        CGRect target = DYYYGeoContainerTarget(view);
        if (CGRectIsNull(target)) return CGRectNull;
        if (fabs(CGRectGetMinX(frame) - target.origin.x) <= kDYYYGeoTolerance &&
            fabs(CGRectGetMinY(frame) - target.origin.y) <= kDYYYGeoTolerance &&
            fabs(CGRectGetWidth(frame) - target.size.width) <= kDYYYGeoTolerance &&
            fabs(CGRectGetHeight(frame) - target.size.height) <= kDYYYGeoTolerance) {
            return CGRectNull;   // 已经是目标值，不必重复写
        }
        return target;
    }

    Class interactionClass = DYYYGeoInteractionClass();
    if (interactionClass && [owner isKindOfClass:interactionClass]) {
        // 表撑高时记原高（HUD 后续按它钉位）
        UIView *table = DYYYGeoTableForView(view);
        if (table) DYYYGeoRememberOriginalHeight(table, CGRectGetHeight(frame));
        return DYYYGeoHUDAdjustFrame(view, frame);
    }
    return CGRectNull;
}

%hook UIView

- (void)setHidden:(BOOL)hidden {
    // 41.1 优化：两个头像功能开关都关闭时直接透传，省掉两次关联对象查询。
    // 标记视图在开关关闭时本就返回 NO，提前返回与旧行为一致。
    if (!DYYYAvatarFollowOptionsEnabled() && !DYYYGetBool(@"DYYYHideAvatarButton")) {
        %orig(hidden);
        return;
    }
    BOOL shouldForceHidden = DYYYShouldForceAvatarActionViewHidden(self) || DYYYShouldForceAvatarSurroundingViewHidden(self);
    %orig(shouldForceHidden ? YES : hidden);
}

- (void)didAddSubview:(UIView *)subview {
    %orig(subview);

    if (!subview) {
        return;
    }

    BOOL hasSuppressedChrome = objc_getAssociatedObject(self, &kDYYYAvatarActionChromeViewKey) != nil;
    BOOL isAvatarFollowScope = objc_getAssociatedObject(self, &kDYYYAvatarFollowScopeViewKey) != nil;
    if ((!hasSuppressedChrome && !isAvatarFollowScope) || !DYYYAvatarFollowOptionsEnabled()) {
        return;
    }

    if (hasSuppressedChrome) {
        DYYYClearAvatarActionSubviewChrome(subview);
        DYYYHideAvatarAuxiliaryActionVisualsInView(subview);
    }

    if (isAvatarFollowScope) {
        DYYYApplyAvatarFollowSettingsInView(subview, self);
    }
}

- (id)initWithFrame:(CGRect)frame {
    UIView *view = %orig;
    if (hideButton.isElementsHidden) [hideButton registerViewForHiding:view];
    return view;
}

- (void)didMoveToWindow {
    %orig;
    if (hideButton.isElementsHidden && self.window) {
        [hideButton registerViewForHiding:self];
    } else if (!hideButton.isElementsHidden) {
        DYYYRestoreClearTargetViewStateIfNeeded(self);
    }
}

- (void)setBackgroundColor:(UIColor *)backgroundColor {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
          [self setBackgroundColor:backgroundColor];
        });
        return;
    }

    if (DYYYShouldClearAvatarActionViewChrome(self)) {
        %orig([UIColor clearColor]);
        return;
    }

    backgroundColor = [DYYYFullscreenCoordinator backgroundForBottomView:self proposed:backgroundColor];
    if (DYYYGetBool(@"DYYYEnableFullScreen")) {
        UIViewController *vc = [DYYYUtils firstAvailableViewControllerFromView:self];
        if ([vc isKindOfClass:%c(AWEAwemeDetailTableViewController)] ||
            [vc isKindOfClass:%c(AWEAwemeDetailCellViewController)]) {
            %orig([UIColor clearColor]);
            return;
        }
    }

    %orig(backgroundColor);
}

- (void)layoutSubviews {
    %orig;

    if (DYYYGetBool(@"DYYYEnableFullScreen")) {
        if (self.frame.size.height == originalTabBarHeight && originalTabBarHeight > 0) {
            UIViewController *vc = [DYYYUtils firstAvailableViewControllerFromView:self];
            if ([vc isKindOfClass:NSClassFromString(@"AWEMixVideoPanelDetailTableViewController")] || [vc isKindOfClass:NSClassFromString(@"AWECommentInputViewController")] ||
                [vc isKindOfClass:NSClassFromString(@"AWEAwemeDetailTableViewController")]) {
                self.backgroundColor = [UIColor clearColor];
            }
        }
    }

    if (DYYYGetBool(@"DYYYEnableFullScreen") || DYYYGetBool(@"DYYYEnableCommentBlur")) {
        UIViewController *vc = nil;
        for (UIView *subview in self.subviews) {
            if (subview.hidden || !subview.backgroundColor || !CGColorEqualToColor(subview.backgroundColor.CGColor, UIColor.blackColor.CGColor)) continue;
            if (!vc) vc = [DYYYUtils firstAvailableViewControllerFromView:self];
            if (![vc isKindOfClass:%c(AWEPlayInteractionViewController)]) break;
            subview.hidden = YES;
        }
    }
}


// 只调整协调器注册的两个媒体承载视图，普通视图直接沿用传入值。
- (void)setBounds:(CGRect)bounds {
    if (![NSThread isMainThread]) {
        __weak UIView *weakView = self;
        dispatch_async(dispatch_get_main_queue(), ^{ weakView.bounds = bounds; });
        return;
    }
    %orig([DYYYFullscreenCoordinator boundsForMediaHost:self proposed:bounds]);
}

- (void)setCenter:(CGPoint)center {
    if (![NSThread isMainThread]) {
        __weak UIView *weakView = self;
        dispatch_async(dispatch_get_main_queue(), ^{ weakView.center = center; });
        return;
    }
    %orig([DYYYFullscreenCoordinator centerForMediaHost:self proposed:center]);
}

- (void)setFrame:(CGRect)frame {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
          [self setFrame:frame];
        });
        return;
    }

    // #70 视频几何钉位（先于毛玻璃逻辑执行）：
    // 播放器容器钉满 / HUD 高度钉回原高。只在两个已知写入方上生效。
    if (DYYYGetBool(@"DYYYEnableFullScreen")) {
        CGRect geoAdjusted = DYYYGeoAdjustFrame(self, frame);
        if (!CGRectIsNull(geoAdjusted)) {
            %orig(geoAdjusted);
            return;
        }
    }

    BOOL enableBlur = DYYYGetBool(@"DYYYEnableCommentBlur");
    BOOL enableFS = DYYYGetBool(@"DYYYEnableFullScreen");
    if (!enableFS && (!enableBlur || frame.origin.x == 0)) {
        %orig(frame);
        return;
    }

    frame = [DYYYFullscreenCoordinator frameForInteractionView:self proposed:frame];

    if (!enableBlur || frame.origin.x == 0) {
        %orig(frame);
        return;
    }

    UIViewController *vc = [DYYYUtils firstAvailableViewControllerFromView:self];
    static Class PlayVCClass1, PlayVCClass2, PlayVCClass3;
    static dispatch_once_t playClassesOnce;
    dispatch_once(&playClassesOnce, ^{
        PlayVCClass1 = NSClassFromString(@"AWEAwemePlayVideoViewController");
        PlayVCClass2 = NSClassFromString(@"AWEDPlayerFeedPlayerViewController");
        PlayVCClass3 = NSClassFromString(@"AWEDPlayerViewController_Merge");
    });

    BOOL isPlayVC = ((PlayVCClass1 && [vc isKindOfClass:PlayVCClass1]) ||
                     (PlayVCClass2 && [vc isKindOfClass:PlayVCClass2]) ||
                     (PlayVCClass3 && [vc isKindOfClass:PlayVCClass3]));

    if (isPlayVC) return;
    %orig(frame);
}

%new
- (void)dyyy_applyGlobalTransparency {
    if ([NSThread isMainThread]) {
        if (self.window && self.tag != DYYY_IGNORE_GLOBAL_ALPHA_TAG) {
            NSNumber *clearAlpha = hideButton.isElementsHidden ? objc_getAssociatedObject(self, &dyyyClearOriginalAlphaKey) : nil;
            NSNumber *stored = objc_getAssociatedObject(self, &kDYYYGlobalTransparencyBaseAlphaKey);
            CGFloat baseAlpha = stored ? stored.floatValue : (clearAlpha ? clearAlpha.floatValue : self.alpha);
            if (!stored) {
                objc_setAssociatedObject(self, &kDYYYGlobalTransparencyBaseAlphaKey, @(baseAlpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            CGFloat finalAlpha = baseAlpha;
            if (gGlobalTransparency != kInvalidAlpha) {
                CGFloat clampedAlpha = MIN(MAX(baseAlpha, 0.0), 1.0);
                finalAlpha = clampedAlpha * gGlobalTransparency;
            }
            // 清屏中只更新恢复值，预加载视图也保留正确的全局透明度。
            if (clearAlpha) {
                objc_setAssociatedObject(self, &dyyyClearOriginalAlphaKey, @(finalAlpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                return;
            }
            if (fabs(self.alpha - finalAlpha) >= 0.01) {
                [UIView animateWithDuration:0.2
                                 animations:^{
                                   dyyyGlobalTransparencyMutationDepth++;
                                   self.alpha = finalAlpha;
                                   if (dyyyGlobalTransparencyMutationDepth > 0) {
                                       dyyyGlobalTransparencyMutationDepth--;
                                   }
                                 }];
            }
        }
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
          [self dyyy_applyGlobalTransparency];
        });
    }
}

%end



%hook AWEPlayInteractionViewController


- (void)onVideoPlayerViewDoubleClicked:(id)arg1 {
    BOOL isSwitchOn = DYYYGetBool(@"DYYYDisableDoubleTapLike");
    if (!isSwitchOn) {
        %orig;
    }
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    dyyyCurrentSpeedAweme = self.model;
    DYYYRestoreFloatSpeedButtonForAwemeIfNeeded(self.model);
    DYYYEnsureFloatSpeedButton(self);
}

- (void)viewDidLayoutSubviews {
    %orig;

    // 离屏和复用中的互动层保留原生尺寸，避免回退布局与原生回收布局反复改高。
    if (!self.viewIfLoaded.window) return;

    [DYYYFloatingButtonCoordinator registerInteractionController:self];

    UIViewController *directParentVC = self.parentViewController;
    for (UIViewController *parent = directParentVC; parent; parent = parent.parentViewController) {
        if ([parent isKindOfClass:%c(AFDPlayRemoteFeedTableViewController)]) return;
    }
    if ([DYYYFullscreenCoordinator layoutNativeInteraction:self]) return;

    if ([DYYYFullscreenCoordinator usesRecommendedLayoutForController:self]) {
        [DYYYFullscreenCoordinator layoutInteraction:self];
        if (![DYYYFullscreenCoordinator isImageContentController:self]) return;
        if ([DYYYFullscreenCoordinator hasCommentInWindow:self.viewIfLoaded.window]) return;
    }

    if (!DYYYGetBool(@"DYYYEnableFullScreen")) {
        return;
    }

    if (!self.view.superview) {
        return;
    }

    CGRect frame = self.view.frame;
    UIView *container = self.view.superview;
    CGFloat superviewHeight = MAX(0, CGRectGetMaxY(container.bounds) - frame.origin.y);

    if (fabs(frame.size.width - container.bounds.size.width) > 1 || superviewHeight <= 0) {
        return;
    }

    NSString *currentReferString = self.referString;

    BOOL useFullHeight = [currentReferString isEqualToString:@"general_search"] || [currentReferString isEqualToString:@"search_result"] || [currentReferString isEqualToString:@"search_ecommerce"] ||
                         [currentReferString isEqualToString:@"close_friends_moment"] || [currentReferString isEqualToString:@"offline_mode"] || [currentReferString isEqualToString:@"challenge"] ||
                         [currentReferString isEqualToString:@"general_search_scan"] || currentReferString == nil;

    if (!useFullHeight && [currentReferString isEqualToString:@"co_play_watch"]) {
        Class richContentVCClass = NSClassFromString(@"AWEFriendsImpl.RichContentNewListViewController");
        for (UIViewController *parent = directParentVC; parent; parent = parent.parentViewController) {
            if (richContentVCClass && [parent isKindOfClass:richContentVCClass]) {
                useFullHeight = YES;
                break;
            }
        }
    }

    // 个人主页 / 作品页：抖音原生就带底栏（内容 843 + 底栏 83 = 926）。
    // 这类页面的 HUD referString 常为 nil，会被上面的规则误判成「该撑满」，
    // 撑到 926 后与停在 843 的底栏重叠 → 底栏回显/露出。
    // 排除优先：只要在 Profile 页面栈内，一律不撑满。
    if (useFullHeight) {
        static Class sProfileContainerClass;
        static Class sPostWorkClass;
        static dispatch_once_t profileOnce;
        dispatch_once(&profileOnce, ^{
          sProfileContainerClass = NSClassFromString(@"AWEProfileBaseContainerViewController");
          sPostWorkClass = NSClassFromString(@"AWEPostWorkViewControllerV2");
        });
        for (UIViewController *parent = directParentVC; parent; parent = parent.parentViewController) {
            BOOL isProfilePage = (sProfileContainerClass && [parent isKindOfClass:sProfileContainerClass]) ||
                                 (sPostWorkClass && [parent isKindOfClass:sPostWorkClass]);
            if (isProfilePage) {
                useFullHeight = NO;
                break;
            }
        }
    }

    // 41.1 清理：原 "chat 来源 + 版本号 <= 39.2.0 走全高" 分支已删除。
    // 目标版本固定 41.1，版本条件恒为假，整段为死代码（且注释自述依赖 abtest 不可靠）。

    if (useFullHeight) {
        frame.size.height = superviewHeight;
    } else {
        CGFloat occupied = [DYYYFullscreenCoordinator bottomOccupiedHeightForView:self.view];
        // 父容器已经比窗口矮出底栏的量，说明这一层早就让过位了，不能再扣第二次。
        // 聊天页/群聊视频的互动层父级是 cell（843 = 926 - 83 输入栏），
        // 早先无条件再减 83 会把互动层压成 760，进度条随之上移 83；
        // 拖动时抖音重排又写回 843，松手再被压回 760 —— 就是"拖动弹起、松手回落"。
        CGFloat windowHeight = CGRectGetHeight(self.view.window.bounds);
        if (occupied > 0 && windowHeight > 0 && superviewHeight <= windowHeight - occupied + 1.0) {
            occupied = 0;
        }
        frame.size.height = MAX(0, superviewHeight - occupied);
    }

    if (fabs(frame.size.height - self.view.frame.size.height) > 0.5) {
        self.view.frame = frame;
    }
    [DYYYFullscreenCoordinator rememberInteractionGuide:self];
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    [DYYYFloatingButtonCoordinator refresh];
}

%new
- (void)speedButtonTapped:(UIButton *)sender {
    [(FloatingSpeedButton *)sender resetFadeTimer];
    NSArray *speeds = getSpeedOptions();
    if (speeds.count == 0)
        return;

    NSInteger currentIndex = getCurrentSpeedIndex();
    NSInteger newIndex = (currentIndex + 1) % speeds.count;

    setCurrentSpeedIndex(newIndex);

    float newSpeed = [speeds[newIndex] floatValue];
    updateSpeedButtonUI();
    DYYYClearLongPressSpeedState();

    [UIView animateWithDuration:0.1
        delay:0
        options:UIViewAnimationOptionCurveEaseOut
        animations:^{
          sender.transform = CGAffineTransformMakeScale(1.1, 1.1);
        }
        completion:^(BOOL finished) {
          [UIView animateWithDuration:0.1
                                delay:0
                              options:UIViewAnimationOptionCurveEaseIn
                           animations:^{
                             sender.transform = CGAffineTransformIdentity;
                           }
                           completion:nil];
        }];

    AWEPlayInteractionViewController *currentController = DYYYResolveCurrentSpeedInteractionController(self);
    if (currentController) {
        speedButton.interactionController = currentController;
    }
    if (!DYYYApplyPlaybackSpeed(currentController, newSpeed)) {
        [DYYYUtils showToast:@"无法找到视频控制器"];
    }
}

%new
- (void)buttonTouchDown:(UIButton *)sender {
    [UIView animateWithDuration:0.1
                     animations:^{
                       sender.alpha = 0.7;
                       sender.transform = CGAffineTransformMakeScale(0.95, 0.95);
                     }];
}

%new
- (void)buttonTouchUp:(UIButton *)sender {
    [UIView animateWithDuration:0.1
                     animations:^{
                       sender.alpha = 1.0;
                       sender.transform = CGAffineTransformIdentity;
                     }];
}

%end

%hook AWEAwemePlayVideoViewController

- (void)setIsAutoPlay:(BOOL)arg0 {
    %orig(arg0);
    DYYYApplyPreparedPlaybackSpeedToPlayer(self);
}

- (void)prepareForDisplay {
    %orig;
    if (!DYYYShouldHandleSpeedFeatures()) {
        return;
    }

    DYYYApplyPreparedPlaybackSpeedToPlayer(self);
    updateSpeedButtonUI();
}

%new
- (void)adjustPlaybackSpeed:(float)speed {
    [self setVideoControllerPlaybackRate:speed];
}

%end

%hook AWEDPlayerFeedPlayerViewController

- (BOOL)enableHDR {
    if (DYYYShouldDisableAllHDR()) {
        return NO;
    }
    return %orig;
}

- (void)viewDidLayoutSubviews {
    %orig;
    [DYYYFullscreenCoordinator layoutPlayerContainer:self];

}

- (void)setIsAutoPlay:(BOOL)arg0 {
    %orig(arg0);
    DYYYApplyPreparedPlaybackSpeedToPlayer(self);
}

- (void)prepareForDisplay {
    %orig;
    if (!DYYYShouldHandleSpeedFeatures()) {
        return;
    }
    DYYYApplyPreparedPlaybackSpeedToPlayer(self);
    updateSpeedButtonUI();
}

%new
- (void)adjustPlaybackSpeed:(float)speed {
    [self setVideoControllerPlaybackRate:speed];
}

%end

%hook AWEDPlayerViewController_Merge

- (BOOL)enableHDR {
    if (DYYYShouldDisableAllHDR()) {
        return NO;
    }
    return %orig;
}

- (void)viewDidLayoutSubviews {
    %orig;
    [DYYYFullscreenCoordinator layoutPlayerContainer:self];
}

// 补钉（第二入口）：复用 cell 时抖音可能先写 frame、后绑 model，
// 那一帧算出的容器目标偏小，写完后不再写第二次；预备 cell 是 hidden 的
// 也不再触发布局，滑过去就成了 843 的不全屏 cell。
// willDisplay 时 model 与视图层级都已就位，补一次即可。
// layoutPlayerContainer 内部同值不写，因此幂等、不会成环。
- (void)willDisplay {
    %orig;
    [DYYYFullscreenCoordinator layoutPlayerContainer:self];
}

- (void)setIsAutoPlay:(BOOL)arg0 {
    %orig(arg0);
    DYYYApplyPreparedPlaybackSpeedToPlayer(self);
}

- (void)prepareForDisplay {
    %orig;
    if (!DYYYShouldHandleSpeedFeatures()) {
        return;
    }
    DYYYApplyPreparedPlaybackSpeedToPlayer(self);
    updateSpeedButtonUI();
}

%new
- (void)adjustPlaybackSpeed:(float)speed {
    [self setVideoControllerPlaybackRate:speed];
}

%end

// 首页 feed 表的撑高：必须在【控制器布局前后】做，不能等表自己 layoutSubviews。
// 原因（诊断包实证）：表在 layoutSubviews 里改高时，cell 已经按旧高度排完了，
// 表变高但 cell 没重排 → offset 按 926、cell 按 843，每页差 83，
// 累计到一页时就是画面错位/跳动。
// 改到控制器 viewDidLayoutSubviews 前后各同步一次，表高变化早于 cell 排版。

%hook AWEFeedTableView
- (void)layoutSubviews {
    %orig;

    // 首页 feed 表的撑高兜底（控制器入口已做，这里只处理关闭全屏时的收拢）。
    // 全屏时不在这里改高：此时 cell 已排版，改表高会让 offset 与 cell 网格错位。
    if (!DYYYGetBool(@"DYYYEnableFullScreen") && gCurrentTabBarHeight > 0) {
        UIWindow *keyWindow = [DYYYUtils getActiveWindow];
        if (keyWindow && keyWindow.safeAreaInsets.bottom == 0) {
            return;
        }

        CGRect frame = self.frame;
        frame.size.height = self.superview.frame.size.height - gCurrentTabBarHeight;
        self.frame = frame;
    }
}
%end




// 缓存中的 Feed 子控制器不一定重新出现，Tab 选中和内容替换必须主动刷新。

%hook AFDPureModePageContainerViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    [DYYYFloatingButtonCoordinator pureModeController:self visible:YES];
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    [DYYYFloatingButtonCoordinator pureModeController:self visible:NO];
    // 清屏页归还媒体和互动层后，再让原页面按自己的底栏更新布局。
    [DYYYFullscreenCoordinator invalidateGuides];
}
%end

%hook AWEFeedContainerViewController
- (void)aweme:(id)arg1 currentIndexWillChange:(NSInteger)arg2 {
    if (hideButton && hideButton.isElementsHidden) {
        [hideButton hideUIElements];
    }
    %orig;
}

- (void)aweme:(id)arg1 currentIndexDidChange:(NSInteger)arg2 {
    if (hideButton && hideButton.isElementsHidden) {
        [hideButton hideUIElements];
    }
    %orig;
    DYYYHandleCurrentSpeedAwemeChanged(arg1);
}

- (void)viewWillLayoutSubviews {
    %orig;
    if (hideButton && hideButton.isElementsHidden) {
        [hideButton hideUIElements];
    }
}
%end

static id dyyyWindowKeyObserverToken = nil;
static id dyyyDidBecomeActiveToken = nil;
static id dyyyWillResignActiveToken = nil;
static id dyyyKeyboardWillShowToken = nil;
static void *DYYYGlobalTransparencyContext = &DYYYGlobalTransparencyContext;

static void DYYYRemoveAppLifecycleObservers(void) {
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    if (dyyyWindowKeyObserverToken) {
        [center removeObserver:dyyyWindowKeyObserverToken];
        dyyyWindowKeyObserverToken = nil;
    }
    if (dyyyDidBecomeActiveToken) {
        [center removeObserver:dyyyDidBecomeActiveToken];
        dyyyDidBecomeActiveToken = nil;
    }
    if (dyyyWillResignActiveToken) {
        [center removeObserver:dyyyWillResignActiveToken];
        dyyyWillResignActiveToken = nil;
    }
}

static void DYYYRemoveKeyboardObserver(void) {
    if (dyyyKeyboardWillShowToken) {
        [[NSNotificationCenter defaultCenter] removeObserver:dyyyKeyboardWillShowToken];
        dyyyKeyboardWillShowToken = nil;
    }
}

%hook AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    BOOL result = %orig;
    initTargetClassNames();

    updateGlobalTransparencyCache();

    [[NSUserDefaults standardUserDefaults] addObserver:(NSObject *)self forKeyPath:kDYYYGlobalTransparencyKey options:NSKeyValueObservingOptionNew context:DYYYGlobalTransparencyContext];

    [DYYYFloatingButtonCoordinator reloadConfiguration];
    DYYYRemoveAppLifecycleObservers();

    dyyyWindowKeyObserverToken = [[NSNotificationCenter defaultCenter] addObserverForName:UIWindowDidBecomeKeyNotification
                                                                                   object:nil
                                                                                    queue:[NSOperationQueue mainQueue]
                                                                               usingBlock:^(NSNotification *_Nonnull notification) {
                                                                                 [DYYYFloatingButtonCoordinator reloadConfiguration];
                                                                               }];

    dyyyDidBecomeActiveToken = [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                                                 object:nil
                                                                                  queue:[NSOperationQueue mainQueue]
                                                                             usingBlock:^(NSNotification *_Nonnull notification) {
                                                                               [DYYYFloatingButtonCoordinator setApplicationActive:YES];
                                                                               [DYYYFloatingButtonCoordinator reloadConfiguration];
                                                                             }];

    dyyyWillResignActiveToken = [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationWillResignActiveNotification
                                                                                  object:nil
                                                                                   queue:[NSOperationQueue mainQueue]
                                                                              usingBlock:^(NSNotification *_Nonnull notification) {
                                                                                [DYYYFloatingButtonCoordinator setApplicationActive:NO];
                                                                              }];

    return result;
}

- (void)applicationWillTerminate:(UIApplication *)application {
    DYYYRemoveAppLifecycleObservers();
    DYYYRemoveKeyboardObserver();
    %orig;
}

- (void)dealloc {
    DYYYRemoveAppLifecycleObservers();
    DYYYRemoveKeyboardObserver();
    @try {
        [[NSUserDefaults standardUserDefaults] removeObserver:(NSObject *)self forKeyPath:kDYYYGlobalTransparencyKey context:DYYYGlobalTransparencyContext];
    } @catch (NSException *exception) {
        NSLog(@"[DYYY] KVO removeObserver failed: %@", exception);
    } 
    %orig;
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary<NSKeyValueChangeKey, id> *)change context:(void *)context {
    if (context == DYYYGlobalTransparencyContext) {
        dispatch_async(dispatch_get_main_queue(), ^{
          updateGlobalTransparencyCache();
          [[NSNotificationCenter defaultCenter] postNotificationName:kDYYYGlobalTransparencyDidChangeNotification object:nil];
        });
    } else {
        %orig(keyPath, object, change, context);
    }
}

%end

static Class GuideViewClass = nil;
static Class MuteViewClass = nil;
static Class TagViewClass = nil;

%hook AWEElementStackView

- (void)setAlpha:(CGFloat)alpha {
    BOOL isApplyingGlobal = (dyyyGlobalTransparencyMutationDepth > 0 || dyyyIsPerformingFloatClearOperation);
    if (!isApplyingGlobal) {
        objc_setAssociatedObject(self, &kDYYYGlobalTransparencyBaseAlphaKey, @(alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    // 值守全局透明度
    CGFloat finalAlpha = alpha;
    if (!isApplyingGlobal && self.tag != DYYY_IGNORE_GLOBAL_ALPHA_TAG && gGlobalTransparency != kInvalidAlpha) {
        CGFloat clampedAlpha = MIN(MAX(alpha, 0.0), 1.0);
        finalAlpha = clampedAlpha * gGlobalTransparency;
    }

    // 统一应用透明度
    if (fabs(self.alpha - finalAlpha) >= 0.01) {
        %orig(finalAlpha);
    }
}

+ (void)initialize {
    GuideViewClass = NSClassFromString(@"AWELivePrestreamGuideView");
    MuteViewClass = NSClassFromString(@"AFDCancelMuteAwemeView");
    TagViewClass = NSClassFromString(@"AWELiveFeedLabelTagView");
}

- (void)didMoveToWindow {
    %orig;
    if (self.window) {
        [self dyyy_applyGlobalTransparency];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(dyyy_applyGlobalTransparency) name:kDYYYGlobalTransparencyDidChangeNotification object:nil];
    } else {
        [[NSNotificationCenter defaultCenter] removeObserver:self name:kDYYYGlobalTransparencyDidChangeNotification object:nil];
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    %orig;
}

- (void)layoutSubviews {
    %orig;

    UIViewController *viewController = [DYYYUtils firstAvailableViewControllerFromView:self];

    if ([viewController isKindOfClass:%c(AWELiveNewPreStreamViewController)]) {
        const BOOL shouldShiftUp = DYYYGetBool(@"DYYYEnableFullScreen");
        const CGFloat labelScaleValue = DYYYGetFloat(@"DYYYNicknameScale");
        const CGFloat targetLabelScale = (labelScaleValue != 0.0) ? MAX(0.01, labelScaleValue) : 1.0;
        const CGFloat elementScaleValue = DYYYGetFloat(@"DYYYElementScale");
        const CGFloat targetElementScale = (elementScaleValue != 0.0) ? MAX(0.01, elementScaleValue) : 1.0;

        CGAffineTransform targetTransform = CGAffineTransformIdentity;
        CGFloat boundsWidth = self.bounds.size.width;
        CGFloat currentScale = 1.0;
        CGFloat targetHeight, tx, ty = 0;
        UIWindow *keyWindow = [DYYYUtils getActiveWindow];
        if (keyWindow && keyWindow.safeAreaInsets.bottom == 0) {
            targetHeight = gCurrentTabBarHeight - originalTabBarHeight;
        } else {
            targetHeight = gCurrentTabBarHeight;
        }

        if ([DYYYUtils containsSubviewOfClass:GuideViewClass inContainer:self]) {
            currentScale = targetLabelScale;
            tx = 0; // 中对齐
        } else if ([DYYYUtils containsSubviewOfClass:MuteViewClass inContainer:self]) {
            currentScale = targetElementScale;
            tx = (boundsWidth - boundsWidth * currentScale) / 2; // 右对齐
        } else if ([DYYYUtils containsSubviewOfClass:TagViewClass inContainer:self]) {
            currentScale = targetLabelScale;
            tx = (boundsWidth - boundsWidth * currentScale) / -2; // 左对齐
        }

        NSArray *subviews = [self.subviews copy];
        for (UIView *view in subviews) {
            CGFloat viewHeight = view.bounds.size.height;
            ty += (viewHeight - viewHeight * currentScale) / 2;
        }

        if (shouldShiftUp) {
            ty -= targetHeight;
        }

        targetTransform = CGAffineTransformMake(currentScale, 0, 0, currentScale, tx, ty);

        if (!CGAffineTransformEqualToTransform(self.transform, targetTransform)) {
            self.transform = targetTransform;
        }
    }

    if ([viewController isKindOfClass:%c(AWEPlayInteractionViewController)]) {
        NSString *label = self.accessibilityLabel ?: @"";
        BOOL hasAnchor = [DYYYUtils containsSubviewOfClass:NSClassFromString(@"AWEFeedAnchorContainerView") inContainer:self];
        BOOL hasAvatar = [DYYYUtils containsSubviewOfClass:NSClassFromString(@"AWEPlayInteractionUserAvatarView") inContainer:self];

        BOOL isRightStack = ([label isEqualToString:@"right"] || hasAvatar);
        if (!isRightStack) {
            NSArray *subviews = [self.subviews copy];
            for (NSInteger i = (NSInteger)subviews.count - 1; i >= 0; i--) {
                UIView *sub = subviews[i];
                if ([sub respondsToSelector:@selector(elementClassName)]) {
                    NSString *elementClassName = [sub performSelector:@selector(elementClassName)];
                    if ([elementClassName isEqualToString:@"AWEPlayInteractionUserAvatarOptElementElement"]) {
                        isRightStack = YES;
                        break;
                    }
                }
            }
        }

        BOOL isLeftStack = ([label isEqualToString:@"left"] || hasAnchor);
        if (!isLeftStack) {
            NSArray *subviews = [self.subviews copy];
            for (NSInteger i = (NSInteger)subviews.count - 1; i >= 0; i--) {
                UIView *sub = subviews[i];
                if ([sub respondsToSelector:@selector(elementClassName)]) {
                    NSString *elementClassName = [sub performSelector:@selector(elementClassName)];
                    if ([elementClassName isEqualToString:@"AWEPlayInteractionDescriptionElement"]) {
                        isLeftStack = YES;
                        break;
                    }
                }
            }
        }

        // 右侧元素的处理逻辑
        if (isRightStack) {
            NSString *scaleValue = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYElementScale"];
            self.transform = CGAffineTransformIdentity;
            if (scaleValue.length > 0) {
                CGFloat scale = [scaleValue floatValue];
                if (scale > 0 && scale != 1.0) {
                    NSArray *subviews = [self.subviews copy];
                    CGFloat ty = 0;
                    for (UIView *view in subviews) {
                        CGFloat viewHeight = view.frame.size.height;
                        ty += (viewHeight - viewHeight * scale) / 2;
                    }
                    CGFloat frameWidth = self.frame.size.width;
                    CGFloat right_tx = (frameWidth - frameWidth * scale) / 2;
                    self.transform = CGAffineTransformMake(scale, 0, 0, scale, right_tx, ty);
                } else {
                    self.transform = CGAffineTransformIdentity;
                }
            }
        }
        // 左侧元素的处理逻辑
        else if (isLeftStack) {
            NSString *scaleValue = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYNicknameScale"];
            if (scaleValue.length > 0) {
                CGFloat scale = [scaleValue floatValue];
                self.transform = CGAffineTransformIdentity;
                if (scale > 0 && scale != 1.0) {
                    NSArray *subviews = [self.subviews copy];
                    CGFloat ty = 0;
                    for (UIView *view in subviews) {
                        CGFloat viewHeight = view.frame.size.height;
                        ty += (viewHeight - viewHeight * scale) / 2;
                    }
                    CGFloat frameWidth = self.frame.size.width;
                    CGFloat left_tx = (frameWidth - frameWidth * scale) / 2 - frameWidth * (1 - scale);
                    CGAffineTransform newTransform = CGAffineTransformMakeScale(scale, scale);
                    newTransform = CGAffineTransformTranslate(newTransform, left_tx / scale, ty / scale);
                    self.transform = newTransform;
                }
            }
        }
    }
}

- (NSArray<__kindof UIView *> *)arrangedSubviews {

    UIViewController *viewController = [DYYYUtils firstAvailableViewControllerFromView:self];
    if ([viewController isKindOfClass:%c(AWEPlayInteractionViewController)]) {

        if ([self.accessibilityLabel isEqualToString:@"left"] || [DYYYUtils containsSubviewOfClass:NSClassFromString(@"AWEFeedAnchorContainerView") inContainer:self]) {
            NSString *scaleValue = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYNicknameScale"];
            if (scaleValue.length > 0) {
                CGFloat scale = [scaleValue floatValue];
                self.transform = CGAffineTransformIdentity;
                if (scale > 0 && scale != 1.0) {
                    NSArray *subviews = [self.subviews copy];
                    CGFloat ty = 0;
                    for (UIView *view in subviews) {
                        CGFloat viewHeight = view.frame.size.height;
                        ty += (viewHeight - viewHeight * scale) / 2;
                    }
                    CGFloat frameWidth = self.frame.size.width;
                    CGFloat left_tx = (frameWidth - frameWidth * scale) / 2 - frameWidth * (1 - scale);
                    CGAffineTransform newTransform = CGAffineTransformMakeScale(scale, scale);
                    newTransform = CGAffineTransformTranslate(newTransform, left_tx / scale, ty / scale);
                    self.transform = newTransform;
                }
            }
        }
    }

    NSArray *originalSubviews = %orig;
    return originalSubviews;
}

%end

%hook IESLiveStackView

+ (void)initialize {
    GuideViewClass = NSClassFromString(@"AWELivePrestreamGuideView");
    MuteViewClass = NSClassFromString(@"AFDCancelMuteAwemeView");
    TagViewClass = NSClassFromString(@"AWELiveFeedLabelTagView");
}

- (void)setAlpha:(CGFloat)alpha {
    BOOL isApplyingGlobal = (dyyyGlobalTransparencyMutationDepth > 0 || dyyyIsPerformingFloatClearOperation);
    if (!isApplyingGlobal) {
        objc_setAssociatedObject(self, &kDYYYGlobalTransparencyBaseAlphaKey, @(alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    CGFloat finalAlpha = alpha;
    if (!isApplyingGlobal && self.tag != DYYY_IGNORE_GLOBAL_ALPHA_TAG && gGlobalTransparency != kInvalidAlpha) {
        CGFloat clampedAlpha = MIN(MAX(alpha, 0.0), 1.0);
        finalAlpha = clampedAlpha * gGlobalTransparency;
    }

    if (fabs(self.alpha - finalAlpha) >= 0.01) {
        %orig(finalAlpha);
    }
}

- (void)didMoveToWindow {
    %orig;
    if (self.window) {
        [self dyyy_applyGlobalTransparency];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(dyyy_applyGlobalTransparency) name:kDYYYGlobalTransparencyDidChangeNotification object:nil];
    } else {
        [[NSNotificationCenter defaultCenter] removeObserver:self name:kDYYYGlobalTransparencyDidChangeNotification object:nil];
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    %orig;
}

- (void)layoutSubviews {
    %orig;

    UIViewController *viewController = [DYYYUtils firstAvailableViewControllerFromView:self];

    if ([viewController isKindOfClass:%c(AWELiveNewPreStreamViewController)]) {
        const BOOL shouldShiftUp = DYYYGetBool(@"DYYYEnableFullScreen");
        const CGFloat labelScaleValue = DYYYGetFloat(@"DYYYNicknameScale");
        const CGFloat targetLabelScale = (labelScaleValue != 0.0) ? MAX(0.01, labelScaleValue) : 1.0;
        const CGFloat elementScaleValue = DYYYGetFloat(@"DYYYElementScale");
        const CGFloat targetElementScale = (elementScaleValue != 0.0) ? MAX(0.01, elementScaleValue) : 1.0;

        CGAffineTransform targetTransform = CGAffineTransformIdentity;
        CGFloat boundsWidth = self.bounds.size.width;
        CGFloat currentScale = 1.0;
        CGFloat targetHeight, tx, ty = 0;
        UIWindow *keyWindow = [DYYYUtils getActiveWindow];
        if (keyWindow && keyWindow.safeAreaInsets.bottom == 0) {
            targetHeight = gCurrentTabBarHeight - originalTabBarHeight;
        } else {
            targetHeight = gCurrentTabBarHeight;
        }

        if ([DYYYUtils containsSubviewOfClass:GuideViewClass inContainer:self]) {
            currentScale = targetLabelScale;
            tx = 0; // 中对齐
        } else if ([DYYYUtils containsSubviewOfClass:MuteViewClass inContainer:self]) {
            currentScale = targetElementScale;
            tx = (boundsWidth - boundsWidth * currentScale) / 2; // 右对齐
        } else if ([DYYYUtils containsSubviewOfClass:TagViewClass inContainer:self]) {
            currentScale = targetLabelScale;
            tx = (boundsWidth - boundsWidth * currentScale) / -2; // 左对齐
        }

        NSArray *subviews = [self.subviews copy];
        for (UIView *view in subviews) {
            CGFloat viewHeight = view.bounds.size.height;
            ty += (viewHeight - viewHeight * currentScale) / 2;
        }

        if (shouldShiftUp) {
            ty -= targetHeight;
        }
        targetTransform = CGAffineTransformMakeTranslation(0, -20);

        if (!CGAffineTransformEqualToTransform(self.transform, targetTransform)) {
            self.transform = targetTransform;
        }
    }
}

%end

%hook AWEStoryContainerCollectionView
- (void)layoutSubviews {
    %orig;
    if ([self.subviews count] == 2)
        return;

    // 获取 enableEnterProfile 属性来判断是否是主页
    id enableEnterProfile = [self valueForKey:@"enableEnterProfile"];
    BOOL isHome = (enableEnterProfile != nil && [enableEnterProfile boolValue]);

    // 检查是否在作者主页
    BOOL isAuthorProfile = NO;
    UIResponder *responder = self;
    while ((responder = [responder nextResponder])) {
        if ([NSStringFromClass([responder class]) containsString:@"UserHomeViewController"] || [NSStringFromClass([responder class]) containsString:@"ProfileViewController"]) {
            isAuthorProfile = YES;
            break;
        }
    }

    // 如果不是主页也不是作者主页，直接返回
    if (!isHome && !isAuthorProfile)
        return;

    for (UIView *subview in self.subviews) {
        if ([subview isKindOfClass:[UIView class]]) {
            UIView *nextResponder = (UIView *)subview.nextResponder;

            // 处理主页的情况
            if (isHome && [nextResponder isKindOfClass:%c(AWEPlayInteractionViewController)]) {
                UIViewController *awemeBaseViewController = [nextResponder valueForKey:@"awemeBaseViewController"];
                if (![awemeBaseViewController isKindOfClass:%c(AWEFeedCellViewController)]) {
                    continue;
                }

                CGRect frame = subview.frame;
                if (DYYYGetBool(@"DYYYEnableFullScreen")) {
                    frame.size.height = subview.superview.frame.size.height - gCurrentTabBarHeight;
                    subview.frame = frame;
                }
            }
            // 处理作者主页的情况
            else if (isAuthorProfile) {
                // 检查是否是作品图片
                BOOL isWorkImage = NO;

                // 可以通过检查子视图、标签或其他特性来确定是否是作品图片
                for (UIView *childView in subview.subviews) {
                    if ([NSStringFromClass([childView class]) containsString:@"ImageView"] || [NSStringFromClass([childView class]) containsString:@"ThumbnailView"]) {
                        isWorkImage = YES;
                        break;
                    }
                }

                if (isWorkImage) {
                    // 修复作者主页作品图片上移问题
                    CGRect frame = subview.frame;
                    frame.origin.y += gCurrentTabBarHeight;
                    subview.frame = frame;
                }
            }
        }
    }
}
%end



// 隐藏图片滑条
%hook AWEStoryProgressContainerView
- (void)setCenter:(CGPoint)center {
    UIViewController *vc = [DYYYUtils firstAvailableViewControllerFromView:self];
    // 41.1: PureModePageCellViewController 点号名不可查，用 mangled 名回退
    Class pureModeCellClass = DYYYResolveSwiftClass("AWEFeedPlayControlImpl.PureModePageCellViewController",
                                                    "_TtC22AWEFeedPlayControlImpl30PureModePageCellViewController");
    if ([vc isKindOfClass:pureModeCellClass] && DYYYGetBool(@"DYYYEnableFullScreen")) {
        center.y -= gCurrentTabBarHeight;
    }
    %orig(center);
}

- (BOOL)isHidden {
    BOOL originalValue = %orig;
    BOOL customHide = DYYYGetBool(@"DYYYHideDotsIndicator");
    return originalValue || customHide;
}

- (void)setHidden:(BOOL)hidden {
    BOOL forceHide = DYYYGetBool(@"DYYYHideDotsIndicator");
    %orig(forceHide ? YES : hidden);
}
%end




// 隐藏图片滑条


%hook AWELandscapeFeedEntryView

- (void)setAlpha:(CGFloat)alpha {
    BOOL isApplyingGlobal = (dyyyGlobalTransparencyMutationDepth > 0 || dyyyIsPerformingFloatClearOperation);
    if (!isApplyingGlobal) {
        objc_setAssociatedObject(self, &kDYYYGlobalTransparencyBaseAlphaKey, @(alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    CGFloat finalAlpha = alpha;
    if (!isApplyingGlobal && self.tag != DYYY_IGNORE_GLOBAL_ALPHA_TAG && gGlobalTransparency != kInvalidAlpha) {
        CGFloat clampedAlpha = MIN(MAX(alpha, 0.0), 1.0);
        finalAlpha = clampedAlpha * gGlobalTransparency;
    }

    if (fabs(self.alpha - finalAlpha) >= 0.01) {
        %orig(finalAlpha);
    }
}

- (void)didMoveToWindow {
    %orig;
    if (self.window) {
        [self dyyy_applyGlobalTransparency];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(dyyy_applyGlobalTransparency) name:kDYYYGlobalTransparencyDidChangeNotification object:nil];
    } else {
        [[NSNotificationCenter defaultCenter] removeObserver:self name:kDYYYGlobalTransparencyDidChangeNotification object:nil];
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    %orig;
}

- (void)layoutSubviews {
    %orig;
    if (DYYYGetBool(@"DYYYRemoveEntry")) {
        [self removeFromSuperview];
        return;
    }
    if (DYYYGetBool(@"DYYYHideEntry")) {
        for (UIView *subview in self.subviews) {
            subview.hidden = YES;
        }
        return;
    }

    if (self.superview) {
        [self.superview bringSubviewToFront:self];
    }

    NSString *scaleValue = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYNicknameScale"];
    CGFloat scale = scaleValue.length > 0 ? [scaleValue floatValue] : 1.0;
    if (scale > 0 && scale != 1.0) {
        self.transform = CGAffineTransformMakeScale(scale, scale);
    } else {
        self.transform = CGAffineTransformIdentity;
    }
}

%end



// 聊天视频底部评论框背景透明

// 隐藏上次看到


%hook UIImageView
- (void)setImage:(UIImage *)image {
    %orig;
}

- (void)setHighlightedImage:(UIImage *)highlightedImage {
    %orig;
}

- (void)setAnimationImages:(NSArray<UIImage *> *)animationImages {
    %orig;
}

- (void)setHighlightedAnimationImages:(NSArray<UIImage *> *)highlightedAnimationImages {
    %orig;
}

- (void)layoutSubviews {
    %orig;
    if (DYYYGetBool(@"DYYYHideCommentDiscover")) {
        if (!self.accessibilityLabel) {
            UIView *parentView = self.superview;

            if (parentView && [parentView class] == [UIView class] && [parentView.accessibilityLabel isEqualToString:@"搜索"]) {
                self.hidden = YES;
            }

            else if (parentView && [NSStringFromClass([parentView class]) isEqualToString:@"AWESearchEntryHalfScreenElement"] && [parentView.accessibilityLabel isEqualToString:@"搜索"]) {
                self.hidden = YES;
            }
        }
    }
    return;
}
%end

// 移除极速版我的片面红包横幅

static NSString *const kHideRecentAppsKey = @"DYYYHideSidebarRecentApps";
static NSString *const kHideRecentUsersKey = @"DYYYHideSidebarRecentUsers";

%hook AWELeftSideBarModel

- (NSArray *)moduleModels {
    NSArray *originalModels = %orig;

    BOOL shouldHideRecentApps = DYYYGetBool(kHideRecentAppsKey);
    BOOL shouldHideRecentUsers = DYYYGetBool(kHideRecentUsersKey);

    if (!shouldHideRecentApps && !shouldHideRecentUsers) {
        return originalModels;
    }

    NSMutableArray *filteredModels = [NSMutableArray arrayWithCapacity:originalModels.count];

    for (id moduleModel in originalModels) {
        if ([moduleModel respondsToSelector:@selector(moduleID)]) {
            NSString *moduleID = [moduleModel moduleID];

            if (shouldHideRecentApps && [moduleID isEqualToString:@"recently_apps_module"]) {
                continue;
            }

            if (shouldHideRecentUsers && [moduleID isEqualToString:@"recently_users_module"]) {
                continue;
            }
        }

        id filteredModule = [self filterModuleItems:moduleModel];
        if (filteredModule) {
            [filteredModels addObject:filteredModule];
        }
    }

    return [filteredModels copy];
}

%new
- (id)filterModuleItems:(id)moduleModel {
    if (![moduleModel respondsToSelector:@selector(items)] || ![moduleModel respondsToSelector:@selector(moduleID)]) {
        return moduleModel;
    }

    NSString *moduleID = [moduleModel moduleID];
    NSArray *originalItems = [moduleModel items];

    if ([moduleID isEqualToString:@"top_area"]) {
        // 只保留天气、设置、扫一扫
        NSMutableArray *filteredItems = [NSMutableArray array];

        for (id item in originalItems) {
            if ([item respondsToSelector:@selector(businessType)]) {
                NSString *businessType = [item businessType];

                // 保留需要的组件
                if ([businessType isEqualToString:@"weather_time_tip_component"] || [businessType isEqualToString:@"setting_page_component"] ||
                    [businessType isEqualToString:@"top_area_vertical_cell"]) {
                    [filteredItems addObject:item];
                }
            }
        }

        // 创建新的模块对象，保持原有属性但更新items
        if ([moduleModel respondsToSelector:@selector(copy)]) {
            id newModule = [moduleModel copy];
            if ([newModule respondsToSelector:@selector(setItems:)]) {
                [newModule setItems:[filteredItems copy]];
            }
            return newModule;
        }
    }

    return moduleModel;
}

%end

// View scaling fix when comment blur is enabled

%hook AWEStoryContainerCollectionView

- (void)setFrame:(CGRect)frame {
    if (DYYYGetBool(@"DYYYEnableCommentBlur")) {
        if (frame.origin.y != 0) {
            return;
        }
    }
    %orig(frame);
}

%end



// 隐藏键盘 AI
static __weak UIView *cachedHideView = nil;
static void hideParentViewsSubviews(UIView *view) {
    if (!view)
        return;
    UIView *parentView = [view superview];
    if (!parentView)
        return;
    UIView *grandParentView = [parentView superview];
    if (!grandParentView)
        return;
    UIView *greatGrandParentView = [grandParentView superview];
    if (!greatGrandParentView)
        return;
    cachedHideView = greatGrandParentView;
    for (UIView *subview in greatGrandParentView.subviews) {
        subview.hidden = YES;
    }
}

// 递归查找目标视图
static void findTargetViewInView(UIView *view) {
    if (cachedHideView)
        return;
    if ([view isKindOfClass:NSClassFromString(@"AWESearchKeyboardVoiceSearchEntranceView")]) {
        hideParentViewsSubviews(view);
        return;
    }
    for (UIView *subview in view.subviews) {
        findTargetViewInView(subview);
        if (cachedHideView)
            break;
    }
}

// 在原生评论动画启动前锁定关闭态，避免缓存到动画中的媒体几何。



// ===== 以下 13 个 %group 由 DYYYHooksOther.xm 还回：它们的 %init 全在主文件 %ctor 里，
//      Logos 的 %init 是编译期符号，group 与 %init 必须同文件。=====

%hook AWEDateTimeFormatter

+ (id)formattedDateForTimestamp:(double)timestamp {
    if (!DYYYGetBool(@"DYYYCommentExactTime")) return %orig(timestamp);
    return [NSString stringWithFormat:@"%.0f ", timestamp];
}

%end

%hook AWERLVirtualLabel

- (void)setText:(NSString *)text {
    if (!DYYYGetBool(@"DYYYCommentExactTime") || !text || text.length == 0) {
        %orig(text);
        return;
    }

    if ([text isEqualToString:@"回复"]) {
        %orig(@"");
        return;
    }

    // 41.1 优化：正则 static 化（原实现每次 setText 现场编译），首字符非数字快速排除。
    unichar first = [text characterAtIndex:0];
    if (first < '0' || first > '9') {
        %orig(text);
        return;
    }

    static NSRegularExpression *s_timestampRegex = nil;
    static dispatch_once_t regexOnce;
    dispatch_once(&regexOnce, ^{
      s_timestampRegex = [NSRegularExpression regularExpressionWithPattern:@"^(\\d{10,13})([\\s\\S]*)" options:0 error:nil];
    });

    NSTextCheckingResult *match = [s_timestampRegex firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];

    if (match) {
        NSString *rawTs = [text substringWithRange:[match rangeAtIndex:1]];
        NSString *suffix = [text substringWithRange:[match rangeAtIndex:2]];
        
        long long ts = [rawTs longLongValue];
        
        if (ts > 100000000000) {
            ts = ts / 1000;
        }
        
        NSDate *date = [NSDate dateWithTimeIntervalSince1970:ts];
        NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
        [formatter setDateFormat:@"yyyy-MM-dd HH:mm:ss"];
        NSString *formattedDate = [formatter stringFromDate:date];
        
        NSString *newText = [NSString stringWithFormat:@"%@%@", formattedDate, suffix];
        %orig(newText);
    } else {
        %orig(text);
    }
}

%end

%group DYYYCommentBlurLabelGroup
// 「评论区毛玻璃」的漏网层：评论区的用户名 / 时间 / 回复文字是
// AWECommentSwiftBizUI.CommentInteractionBaseLabel，它们自带一层实色底，
// 盖在原生毛玻璃之上，表现为「开了毛玻璃但那一行是黑底」。
//
// 关键点（踩过的坑）：opaque 的层配透明底会渲染成黑块。
// 所以不能只把 backgroundColor 设 clear —— 必须同时把 opaque 关掉，
// 并且三项一起接才稳：写入点拦截（setBackgroundColor: / setOpaque:）
// 加上布局后复查（layoutSubviews），否则 ListKit 复用重绘会把实色写回去。
// 判定与清理统一交给 DYYYCommentBlurCoordinator，只在评论面板状态下生效。
%hook DYYYCommentBlurLabel

- (void)setBackgroundColor:(UIColor *)color {
    %orig([DYYYCommentBlurCoordinator backgroundColorForTextView:self proposed:color]);
}

- (void)setOpaque:(BOOL)opaque {
    %orig([DYYYCommentBlurCoordinator opaqueForTextView:self proposed:opaque]);
}

- (void)layoutSubviews {
    %orig;
    [DYYYCommentBlurCoordinator layoutTextView:self];
}

%end
%end

%group DYYYCommentExactTimeGroup
%hook AWECommentSwiftBizUI_CommentInteractionBaseLabel

- (void)setText:(NSString *)text {
    %orig(text); // 先让系统把文本赋上去
    
    if (!DYYYGetBool(@"DYYYCommentExactTime")) {
        return;
    }

    UILabel *label = (UILabel *)self;
    if (!text || text.length == 0) return;

    // --- 1. 拦截翻译文本，将其绝对定位在屏幕右侧 100 像素 ---
    if ([text isEqualToString:@"翻译"] || [text isEqualToString:@"隐藏翻译"]) {
        CGRect currentFrame = label.frame;
        CGFloat screenWidth = [UIScreen mainScreen].bounds.size.width;
        // 重新计算 X 坐标：屏幕宽度 - 100 - 标签自身宽度
        currentFrame.origin.x = screenWidth - 100.0 - currentFrame.size.width;
        label.frame = currentFrame;
        return;
    }

    // --- 2. 拦截时间文本，如果不够宽则扩充宽度 ---
    UIFont *font = label.font;
    if (font) {
        CGFloat expectedWidth = ceilf([text sizeWithAttributes:@{NSFontAttributeName: font}].width);
        CGRect currentFrame = label.frame;
        
        // 如果当前宽度不够，并且不是尚未初始化的状态（>0），则强行修改并重新赋值
        if (currentFrame.size.width < expectedWidth && currentFrame.size.width > 0) {
            currentFrame.size.width = expectedWidth;
            label.frame = currentFrame; 
            label.clipsToBounds = NO;
        }
    }
}

- (void)setFrame:(CGRect)frame {
    if (!DYYYGetBool(@"DYYYCommentExactTime") || ![self respondsToSelector:@selector(text)]) {
        %orig(frame);
        return;
    }

    UILabel *label = (UILabel *)self;
    NSString *text = label.text;

    if (text && text.length > 0) {
        // --- 1. 拦截翻译文本，将其绝对定位在屏幕右侧 100 像素 ---
        if ([text isEqualToString:@"翻译"] || [text isEqualToString:@"隐藏翻译"]) {
            CGFloat screenWidth = [UIScreen mainScreen].bounds.size.width;
            frame.origin.x = screenWidth - 100.0 - frame.size.width;
        } 
        // --- 2. 拦截时间文本，如果不够宽则扩充宽度 ---
        else if ([self respondsToSelector:@selector(font)]) {
            UIFont *font = label.font;
            if (font) {
                CGFloat expectedWidth = ceilf([text sizeWithAttributes:@{NSFontAttributeName: font}].width);
                if (frame.size.width < expectedWidth && frame.size.width > 0) {
                    frame.size.width = expectedWidth;
                    label.clipsToBounds = NO;
                }
            }
        }
    }

    %orig(frame);
}

%end
%end

%hook AWEHPTopTabItemTextContentView

- (void)layoutSubviews {
    %orig;
    NSDictionary<NSString *, NSString *> *titleMapping = DYYYTopTabTitleMapping();
    if (titleMapping.count == 0) {
        return;
    }

    NSString *accessibilityLabel = nil;
    if ([self.superview respondsToSelector:@selector(accessibilityLabel)]) {
        accessibilityLabel = self.superview.accessibilityLabel;
    }
    if (accessibilityLabel.length == 0) {
        return;
    }

    NSString *newTitle = titleMapping[accessibilityLabel];
    if (newTitle.length == 0) {
        return;
    }

    if ([self respondsToSelector:@selector(setContentText:)]) {
        [self setContentText:newTitle];
    } else {
        [self setValue:newTitle forKey:@"contentText"];
    }
}

%end

%hook AWEDanmakuContentLabel
- (void)setTextColor:(UIColor *)textColor {
    if (DYYYGetBool(@"DYYYEnableDanmuColor")) {
        // 颜色：模式 + 固定值 + 渐变值 折算。旧的「旋转彩虹」开关保留并优先，
        // 向后兼容；没开开关时走新的六种模式选择。
        NSUserDefaults *danmuDefaults = [NSUserDefaults standardUserDefaults];
        NSString *danmuColor = nil;
        if (DYYYGetBool(@"DYYYDanmuRainbowRotating")) {
            danmuColor = @"rainbow_rotating";
        } else {
            danmuColor = [DYYYUtils colorSchemeForMode:[danmuDefaults objectForKey:@"DYYYDanmuColorMode"]
                                            fixedValue:[danmuDefaults objectForKey:@"DYYYDanmuColor"]
                                         gradientValue:[danmuDefaults objectForKey:@"DYYYDanmuGradientColors"]];
        }
        // 无条件调用：同进度条时间，空值由内部走白色，加守卫会保留弹幕原色（黑）。
        [DYYYUtils applyColorSettingsToLabel:self colorHexString:danmuColor seed:nil];
    } else {
        %orig(textColor);
    }
}

- (void)setStrokeWidth:(double)strokeWidth {
    if (DYYYGetBool(@"DYYYEnableDanmuColor")) {
        %orig(FLT_MIN);
    } else {
        %orig(strokeWidth);
    }
}

- (void)setStrokeColor:(UIColor *)strokeColor {
    if (DYYYGetBool(@"DYYYEnableDanmuColor")) {
        %orig(nil);
    } else {
        %orig(strokeColor);
    }
}

%end

%hook DDanmakuPlayerView

- (void)setAlpha:(CGFloat)alpha {
    if (DYYYGetBool(@"DYYYCommentShowDanmaku") && alpha == 0.0) {
        return;
    } else {
        %orig(alpha);
    }
}

%end

%hook AWEMarkView

- (void)layoutSubviews {
    %orig;

    if (DYYYGetBool(@"DYYYHideLocation")) {
        self.hidden = YES;
        return;
    }
}

%end

%group DYYYSettingsGesture

%hook UIWindow
- (instancetype)initWithFrame:(CGRect)frame {
    UIWindow *window = %orig(frame);
    if (window) {
        UILongPressGestureRecognizer *doubleFingerLongPressGesture = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleDoubleFingerLongPressGesture:)];
        doubleFingerLongPressGesture.numberOfTouchesRequired = 2;
        // 41.1：头像预览页等全屏覆盖层会自带手势识别器并吞掉触摸，
        // 这里不拦截其它手势，且允许同时识别，保证任意页面双指长按都能唤起设置。
        doubleFingerLongPressGesture.cancelsTouchesInView = NO;
        doubleFingerLongPressGesture.delaysTouchesEnded = NO;
        // 允许与页面内手势并发识别（iOS 7+ 的 UIGestureRecognizer 属性）
        if ([doubleFingerLongPressGesture respondsToSelector:@selector(setDelegate:)]) {
            doubleFingerLongPressGesture.delegate = (id<UIGestureRecognizerDelegate>)DYYYGesturePassthroughDelegate.shared;
        }
        [window addGestureRecognizer:doubleFingerLongPressGesture];
    }
    return window;
}

%new
- (void)handleDoubleFingerLongPressGesture:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) {
        UIViewController *rootViewController = self.rootViewController;
        if (rootViewController) {
            UIViewController *settingVC = [[DYYYSettingViewController alloc] init];

            if (settingVC) {
                BOOL isIPad = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad;
                if (@available(iOS 15.0, *)) {
                    if (!isIPad) {
                        settingVC.modalPresentationStyle = UIModalPresentationPageSheet;
                    } else {
                        settingVC.modalPresentationStyle = UIModalPresentationFullScreen;
                    }
                } else {
                    settingVC.modalPresentationStyle = UIModalPresentationFullScreen;
                }

                if (settingVC.modalPresentationStyle == UIModalPresentationFullScreen) {
                    UIButton *closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
                    [closeButton setTitle:@"关闭" forState:UIControlStateNormal];
                    closeButton.translatesAutoresizingMaskIntoConstraints = NO;

                    [settingVC.view addSubview:closeButton];

                    [NSLayoutConstraint activateConstraints:@[
                        [closeButton.trailingAnchor constraintEqualToAnchor:settingVC.view.trailingAnchor constant:-10],
                        [closeButton.topAnchor constraintEqualToAnchor:settingVC.view.topAnchor constant:40], [closeButton.widthAnchor constraintEqualToConstant:80],
                        [closeButton.heightAnchor constraintEqualToConstant:40]
                    ]];

                    [closeButton addTarget:self action:@selector(closeSettings:) forControlEvents:UIControlEventTouchUpInside];
                }

                UIView *handleBar = [[UIView alloc] init];
                handleBar.backgroundColor = [UIColor whiteColor];
                handleBar.layer.cornerRadius = 2.5;
                handleBar.translatesAutoresizingMaskIntoConstraints = NO;
                [settingVC.view addSubview:handleBar];

                [NSLayoutConstraint activateConstraints:@[
                    [handleBar.centerXAnchor constraintEqualToAnchor:settingVC.view.centerXAnchor], [handleBar.topAnchor constraintEqualToAnchor:settingVC.view.topAnchor constant:8],
                    [handleBar.widthAnchor constraintEqualToConstant:40], [handleBar.heightAnchor constraintEqualToConstant:5]
                ]];

                [rootViewController presentViewController:settingVC animated:YES completion:nil];
            }
        }
    }
}

%new
- (void)closeSettings:(UIButton *)button {
    [button.superview.window.rootViewController dismissViewControllerAnimated:YES completion:nil];
}

- (void)makeKeyAndVisible {
    %orig;

    if (!isFloatSpeedButtonEnabled)
        return;

    if (speedButton && ![speedButton isDescendantOfView:self]) {
        dispatch_async(dispatch_get_main_queue(), ^{
          [self addSubview:speedButton];
          [speedButton loadSavedPosition];
          [speedButton resetFadeTimer];
        });
    }
}
%end

%end

%hook AWEDProgressCoreContainer

%new
- (void)dyyy_syncScheduleLabelsWithCurrentTime:(CGFloat)currentTime totalDuration:(CGFloat)totalDuration {
    [DYYYUtils syncScheduleLabelsFromOwner:self currentTime:currentTime totalDuration:totalDuration];
}

- (void)updateProgressSliderWithTime:(CGFloat)arg1 totalDuration:(CGFloat)arg2 {
    %orig;
    [self dyyy_syncScheduleLabelsWithCurrentTime:arg1 totalDuration:arg2];
}

%end

%hook AWEUserNameLabel

- (void)layoutSubviews {
    %orig;

    self.transform = CGAffineTransformIdentity;

    // 添加垂直偏移支持
    NSString *verticalOffsetValue = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYNicknameVerticalOffset"];
    CGFloat verticalOffset = 0;
    if (verticalOffsetValue.length > 0) {
        verticalOffset = [verticalOffsetValue floatValue];
    }

    UIView *parentView = self.superview;
    UIView *grandParentView = nil;

    if (parentView) {
        grandParentView = parentView.superview;
    }

    // 检查祖父视图是否为 AWEBaseElementView 类型
    if (grandParentView && [grandParentView.superview isKindOfClass:%c(AWEBaseElementView)]) {
        CGRect scaledFrame = grandParentView.frame;
        CGFloat translationX = -scaledFrame.origin.x;

        CGAffineTransform translationTransform = CGAffineTransformMakeTranslation(translationX, verticalOffset);
        grandParentView.transform = translationTransform;
    }
    [DYYYFullscreenCoordinator layoutInformationLabel:self];
}

%end

%hook AWEURLModel
%new - (NSURL *)getDYYYSrcURLDownload {
    NSURL *bestURL;
    for (NSString *url in self.originURLList) {
        if ([url containsString:@"video_mp4"] || [url containsString:@".jpeg"] || [url containsString:@".mp3"]) {
            bestURL = [NSURL URLWithString:url];
        }
    }

    if (bestURL == nil) {
        bestURL = [NSURL URLWithString:[self.originURLList firstObject]];
    }

    return bestURL;
}
%end

%hook AWEUserActionSheetView

- (void)layoutSubviews {
    %orig;
    if (DYYYGetBool(@"DYYYEnableSheetBlur")) {
        [self applyBlurEffectAndWhiteText];
    }
}

%new
- (void)applyBlurEffectAndWhiteText {
    // 应用毛玻璃效果到容器视图
    if (self.containerView) {
        self.containerView.backgroundColor = [UIColor clearColor];

        // 动态获取用户设置的透明度
        float userTransparency = [[[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYSheetBlurTransparent"] floatValue];
        if (userTransparency <= 0 || userTransparency > 1) {
            userTransparency = 0.9; // 默认值0.9
        }

        [DYYYUtils applyBlurEffectToView:self.containerView transparency:userTransparency blurViewTag:9999];
        [DYYYUtils clearBackgroundRecursivelyInView:self.containerView];
        // 调用新的通用方法设置文本颜色，这里没有排除需求，所以传入 nil Block
        [DYYYUtils applyTextColorRecursively:[UIColor whiteColor] inView:self.containerView shouldExcludeViewBlock:nil];
    }
}

%end

%hook _TtC33AWECommentLongPressPanelSwiftImpl32CommentLongPressPanelCopyElement

- (void)elementTapped {
    if (!DYYYGetBool(@"DYYYCommentCopyText")) {
        %orig;
        return;
    }

    AWECommentLongPressPanelContext *commentPageContext = [self commentPageContext];
    AWECommentModel *selectdComment = [commentPageContext selectdComment];
    if (!selectdComment) {
        AWECommentLongPressPanelParam *params = [commentPageContext params];
        selectdComment = [params selectdComment];
    }
    NSString *descText = [selectdComment content];
    if (descText.length == 0) {
        %orig;
        return;
    }

    [[UIPasteboard generalPasteboard] setString:descText];
    [DYYYToast showSuccessToastWithMessage:@"评论已复制"];
}
%end

%hook BDByteCastUtils

+ (BOOL)netVPNStatus {
    if (DYYYGetBool(@"DYYYDisableCastVPNCheck")) {
        return NO;
    }
    return %orig;
}

%end

%hook BDByteCastNetUtilities

- (BOOL)getVPNStatus {
    if (DYYYGetBool(@"DYYYDisableCastVPNCheck")) {
        return NO;
    }
    return %orig;
}

%end

%hook BDByteCastMonitorManager

- (BOOL)netVPNStatus {
    if (DYYYGetBool(@"DYYYDisableCastVPNCheck")) {
        return NO;
    }
    return %orig;
}

- (void)setNetVPNStatus:(BOOL)netVPNStatus {
    if (DYYYGetBool(@"DYYYDisableCastVPNCheck")) {
        %orig(NO);
        return;
    }
    %orig(netVPNStatus);
}

%end

%hook BDByteCastEnvInfo

- (BOOL)isVPNActive {
    if (DYYYGetBool(@"DYYYDisableCastVPNCheck")) {
        return NO;
    }
    return %orig;
}

- (void)setIsVPNActive:(BOOL)isVPNActive {
    if (DYYYGetBool(@"DYYYDisableCastVPNCheck")) {
        %orig(NO);
        return;
    }
    %orig(isVPNActive);
}

%end

%hook BDByteScreenCastContext

- (BOOL)isVPNActive {
    if (DYYYGetBool(@"DYYYDisableCastVPNCheck")) {
        return NO;
    }
    return %orig;
}

- (void)setIsVPNActive:(BOOL)isVPNActive {
    if (DYYYGetBool(@"DYYYDisableCastVPNCheck")) {
        %orig(NO);
        return;
    }
    %orig(isVPNActive);
}

%end

%hook AWELongPressPanelDataManager
+ (BOOL)enableModernLongPressPanelConfigWithSceneIdentifier:(id)arg1 {
    return DYYYGetBool(@"DYYYEnableModernPanel");
}
%end

%hook AWELongPressPanelABSettings
+ (NSUInteger)modernLongPressPanelStyleMode {
    if (!DYYYGetBool(@"DYYYEnableModernPanel")) {
        return %orig;
    }

    BOOL forceBlur = DYYYGetBool(@"DYYYLongPressPanelBlur");
    BOOL forceDark = DYYYGetBool(@"DYYYLongPressPanelDark");

    if (forceBlur && forceDark) {
        return 1;
    } else if (!forceBlur && !forceDark) {
        BOOL isDarkMode = [DYYYUtils isDarkMode];
        return isDarkMode ? 1 : 2;
    }
}
%end

%hook AWEModernLongPressPanelUIConfig
+ (NSUInteger)modernLongPressPanelStyleMode {
    if (!DYYYGetBool(@"DYYYEnableModernPanel")) {
        return %orig;
    }

    BOOL forceBlur = DYYYGetBool(@"DYYYLongPressPanelBlur");
    BOOL forceDark = DYYYGetBool(@"DYYYLongPressPanelDark");

    if (forceBlur && forceDark) {
        return 1;
    } else if (!forceBlur && !forceDark) {
        BOOL isDarkMode = [DYYYUtils isDarkMode];
        return isDarkMode ? 1 : 2;
    }
}
%end

%hook AWEUserTabListModel

- (NSInteger)profileLandingTab {
    if (DYYYGetBool(@"DYYYDefaultEnterWorks")) {
        return 0;
    } else {
        return %orig;
    }
}

%end

// 前向声明：探针函数实体在下方（%group AutoPlay 之后），
// 这里先声明供 AutoPlay 组内的调用计数使用。
static void DYYYAutoPlayProbe(NSString *tag, NSString *payload);

// 调用计数：验证 isAutoPlayOpen / getFeedIphoneAutoPlayState 到底有没有人调用。
//
// 已知事实（行为对照的第三方插件实测）：同样只 hook 这两个方法、同样硬编码
// 返回 YES，在 41.3.0 上一样失效。两个插件钩点相同、返回值相同、结果相同，
// 因此问题不在钩点选择，也不在是否调用 %orig。
//
// 既然写对了却不生效，首先要排除的就是这两个方法根本没人调用：
//   反汇编 41.3 两条方法体都只有 b #0x1FE3145C → ldrb w0,[x0,#8]，
//   纯粹读 ivar，没有任何副作用，如果调用方改走了别的入口，hook 等于空转。
//
// 计数走 os_unfair_lock（项目统一用法），首次与每 50 次各记一条，避免刷屏。
static os_unfair_lock gDYYYAutoPlayCountLock = OS_UNFAIR_LOCK_INIT;
static int32_t gDYYYAutoPlayIsOpenCalls = 0;
static int32_t gDYYYAutoPlayStateCalls = 0;

static void DYYYAutoPlayCountCall(int32_t *counter, NSString *name) {
    if (!counter) {
        return;
    }
    os_unfair_lock_lock(&gDYYYAutoPlayCountLock);
    int32_t n = (*counter) + 1;
    *counter = n;
    os_unfair_lock_unlock(&gDYYYAutoPlayCountLock);

    if (n == 1 || n % 50 == 0) {
        DYYYAutoPlayProbe([NSString stringWithFormat:@"callCount.%@", name],
                          [NSString stringWithFormat:@"累计 %d 次", n]);
    }
}

%group AutoPlay

%hook AWEAwemeDetailTableViewController

- (BOOL)hasIphoneAutoPlaySwitch {
    return YES;
}

%end

%hook AWEAwemeDetailContainerPlayControlConfig

- (BOOL)enableUserProfilePostAutoPlay {
    return YES;
}

%end

%hook AWEFeedIPhoneAutoPlayManager

- (BOOL)isAutoPlayOpen {
    DYYYAutoPlayCountCall(&gDYYYAutoPlayIsOpenCalls, @"isAutoPlayOpen");
    return YES;
}

%end

%hook AWEFeedModuleService

- (BOOL)getFeedIphoneAutoPlayState {
    DYYYAutoPlayCountCall(&gDYYYAutoPlayStateCalls, @"moduleService.getFeedIphoneAutoPlayState");
    return YES;
}
%end

%hook AWEFeedIPhoneAutoPlayManager

- (BOOL)getFeedIphoneAutoPlayState {
    DYYYAutoPlayCountCall(&gDYYYAutoPlayStateCalls, @"manager.getFeedIphoneAutoPlayState");
    BOOL r = %orig;
    return YES;
}
%end

%end

// ============================================================
// 自动播放诊断探针（临时，定位完成后整组删除）
// ------------------------------------------------------------
// 反汇编 41.3 AwemeCore 得到的事实：
//   isAutoPlayOpen            编译结果是 b #0x1FE3145C → ldrb w0,[x0,#8]
//   getFeedIphoneAutoPlayState 同上，都是一条读缓存的 getter，不是判定。
//   真正判定在 autoPlayEnable：读 settingDic 里的 "main_switch"，
//   字典没有这个 key 就直接 return NO（0x20CD04F0 mov w0,#0）。
//   按场景的 autoPlayEnableWithReferString: 读 config["enable"]，
//   再用 "disable_scene" 数组做场景黑名单。
//
// 本组只读不改：全部 %orig 放行、返回值原样返回，不改变抖音行为。
// 目的只是把 settingDic 的真实内容与各闸门返回值抓进诊断包。
// ============================================================

static NSMutableDictionary<NSString *, NSString *> *gDYYYAutoPlayProbeSeen = nil;
static NSMutableDictionary<NSString *, NSNumber *> *gDYYYAutoPlayProbeStamps = nil;

// 单行长度上限：整个配置字典可能很长，避免把一行撑爆
static NSString *DYYYAutoPlayProbeTrim(NSString *text) {
    static const NSUInteger kMaxLength = 1500;
    if (text.length <= kMaxLength) {
        return text;
    }
    return [[text substringToIndex:kMaxLength] stringByAppendingString:@"…(截断)"];
}

// payload 用 block 惰性求值：settingDic 这类可能每帧被调，
// 先做时间节流与去重，命中就不必序列化整个字典，避免探针本身造成卡顿。
static void DYYYAutoPlayProbeLazy(NSString *tag, NSTimeInterval minInterval, NSString * (^payload)(void)) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
      gDYYYAutoPlayProbeSeen = [NSMutableDictionary dictionary];
      gDYYYAutoPlayProbeStamps = [NSMutableDictionary dictionary];
    });

    if (tag.length == 0 || !payload) {
        return;
    }

    NSTimeInterval now = CACurrentMediaTime();
    NSNumber *stamp = nil;
    @synchronized(gDYYYAutoPlayProbeStamps) {
      stamp = gDYYYAutoPlayProbeStamps[tag];
    }
    if (stamp && (now - stamp.doubleValue) < minInterval) {
        return;
    }

    NSString *body = payload();
    if (body.length == 0) {
        body = @"(nil)";
    }

    @synchronized(gDYYYAutoPlayProbeSeen) {
      // 时间够了但内容没变，同样不必重复记
      if ([gDYYYAutoPlayProbeSeen[tag] isEqualToString:body]) {
          if (gDYYYAutoPlayProbeStamps) {
              gDYYYAutoPlayProbeStamps[tag] = @(now);
          }
          return;
      }
      // 场景 key 会随 referString 变多，设个上限防止无限增长
      if (gDYYYAutoPlayProbeSeen.count > 200) {
          [gDYYYAutoPlayProbeSeen removeAllObjects];
          [gDYYYAutoPlayProbeStamps removeAllObjects];
      }
      gDYYYAutoPlayProbeSeen[tag] = body;
      if (gDYYYAutoPlayProbeStamps) {
          gDYYYAutoPlayProbeStamps[tag] = @(now);
      }
    }

    [DYYYDiagnostics appendRuntimeLogLine:
                      [NSString stringWithFormat:@"[DYYY][autoplay] %@ -> %@",
                                                 tag,
                                                 DYYYAutoPlayProbeTrim(body)]];
}

// 轻量包装：内容已经算好、不需要惰性求值的场景用这个
static void DYYYAutoPlayProbe(NSString *tag, NSString *payload) {
    DYYYAutoPlayProbeLazy(tag, 0.0, ^NSString * {
      return payload;
    });
}

// ============================================================
// KMP 连播决策层：只读反射探测
// ------------------------------------------------------------
// 反汇编 41.3 AwemeCore 的事实：
//   AWEFeedKMPAutoPlayComponent -handleCompletionNotification:
//     取 AWEKMPFeedAutoPlayControlService 单例 → 问 isEnabled
//     返回 NO 就直接 return（0xE7CF74 cbz w22）
//     通过后再拿 [x20+0x10] 的状态位与 2 比较（0xE83A98）
//
// 这些 AWEKMP* 类都是 Kotlin 类，父类 AWEKMPBase，
// 二进制里方法表为空（方法在 Kotlin 侧动态分发）。
// 所以【不能】%hook 它们 —— 没有可 hook 的 selector，
// 只能用运行时反射读：类在不在、方法有没有、单例给什么值。
// 全程 respondsToSelector 守卫，拿不到就记录「拿不到」，不调用。
// ============================================================

static NSString *DYYYAutoPlayProbeClassMethods(Class cls, NSUInteger limit) {
    if (!cls) {
        return @"(类不存在)";
    }
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    if (!methods) {
        return @"(方法表为空)";
    }
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (unsigned int i = 0; i < count && names.count < limit; i++) {
        [names addObject:NSStringFromSelector(method_getName(methods[i]))];
    }
    free(methods);
    if (names.count == 0) {
        return @"(方法表为空)";
    }
    return [names componentsJoinedByString:@","];
}

// 探测单个类的运行时形态：是否存在、实例方法数、类方法数
static void DYYYAutoPlayProbeKMPClass(const char *name) {
    if (!name) {
        return;
    }
    NSString *className = [NSString stringWithUTF8String:name];
    Class cls = objc_getClass(name);
    if (!cls) {
        DYYYAutoPlayProbe([NSString stringWithFormat:@"KMP.class[%@]", className],
                          @"不存在");
        return;
    }
    DYYYAutoPlayProbe([NSString stringWithFormat:@"KMP.class[%@]", className],
                      [NSString stringWithFormat:@"存在 inst=%@ cls=%@",
                                                 DYYYAutoPlayProbeClassMethods(cls, 12),
                                                 DYYYAutoPlayProbeClassMethods(object_getClass(cls), 8)]);
}

// 读数 1：KMP 连播控制服务（决定 0xE7CF74 那个 cbz 的总闸）
static void DYYYAutoPlayProbeKMPControlService(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
      DYYYAutoPlayProbeKMPClass("AWEKMPFeedAutoPlayControlService");
      DYYYAutoPlayProbeKMPClass("AWEKMPFeedAutoPlayStillnessConfig");
      DYYYAutoPlayProbeKMPClass("AWEKMPFeedAutoPlayDecider");
      DYYYAutoPlayProbeKMPClass("AWEKMPFeedAutoPlayPageState");
      DYYYAutoPlayProbeKMPClass("AWEKMPFeedAutoPlayBlocker");
    });

    Class serviceClass = objc_getClass("AWEKMPFeedAutoPlayControlService");
    if (!serviceClass) {
        DYYYAutoPlayProbe(@"KMP.controlService", @"类不存在，无法读数");
        return;
    }

    // 单例：Kotlin 侧可能叫 shared / sharedInstance，逐个试
    id service = nil;
    NSString *viaSelector = nil;
    NSArray<NSString *> *singletonSelectors = @[ @"shared", @"sharedInstance", @"companion" ];
    for (NSString *selName in singletonSelectors) {
        SEL sel = NSSelectorFromString(selName);
        if (![serviceClass respondsToSelector:sel]) {
            continue;
        }
        id value = ((id (*)(id, SEL))objc_msgSend)((id)serviceClass, sel);
        if (value) {
            service = value;
            viaSelector = selName;
            break;
        }
    }

    if (!service) {
        DYYYAutoPlayProbe(@"KMP.controlService",
                          @"拿不到单例（shared/sharedInstance/companion 均无）");
        return;
    }

    // isEnabled：0xE7CF60 那处调用，返回 NO 则连播直接终止
    SEL enabledSel = NSSelectorFromString(@"isEnabled");
    NSString *enabledText = @"(无 isEnabled)";
    if ([service respondsToSelector:enabledSel]) {
        BOOL enabled = ((BOOL (*)(id, SEL))objc_msgSend)(service, enabledSel);
        enabledText = [NSString stringWithFormat:@"isEnabled=%d", enabled ? 1 : 0];
    }

    DYYYAutoPlayProbe(@"KMP.controlService",
                      [NSString stringWithFormat:@"经 %@ 取得，%@，方法=%@",
                                                 viaSelector ?: @"?",
                                                 enabledText,
                                                 DYYYAutoPlayProbeClassMethods(
                                                     object_getClass(service), 16)]);
}

// ============================================================
// 路线 A：追 isEnabled 的写入来源
// ------------------------------------------------------------
// 诊断包已证明 AWEKMPFeedAutoPlayControlService.shared.isEnabled = 0，
// 而连播执行入口在 isEnabled 返回 NO 时直接 return（0xE7CF74 cbz）。
//
// 现在要回答的问题只有两个：
//   ① 有人主动把它设成 0 —— 谁、什么时候、为什么
//   ② 从来没人设过，默认就是 0 —— 那就是配置/初始化的问题
//
// 做法：替换 setter 记录调用栈，原值原样转发，不改变行为。
// 类在 %ctor 执行时可能还没注册，所以延迟重试安装。
// ============================================================

static IMP gDYYYAutoPlayOriginalSetEnabled = NULL;

static void DYYYAutoPlaySetEnabledHook(id self, SEL _cmd, BOOL enabled) {
    // 调用栈开销大，放进惰性 block：节流命中时根本不会计算
    DYYYAutoPlayProbeLazy([NSString stringWithFormat:@"KMP.setEnabled(%d)", enabled ? 1 : 0],
                          0.5, ^NSString * {
                            return [[NSThread callStackSymbols] componentsJoinedByString:@" <- "];
                          });

    if (gDYYYAutoPlayOriginalSetEnabled) {
        ((void (*)(id, SEL, BOOL))gDYYYAutoPlayOriginalSetEnabled)(self, _cmd, enabled);
    }
}

// 返回 YES 表示本次调用完成安装（含"已经装过"）
static BOOL DYYYAutoPlayInstallSetEnabledHook(void) {
    static BOOL installed = NO;
    if (installed) {
        return YES;
    }

    Class cls = objc_getClass("AWEKMPFeedAutoPlayControlService");
    if (!cls) {
        return NO;
    }

    // Kotlin 属性的 setter 名是 set + 属性名 + 参数标签，运行时已实测为
    // setEnabledEnabled:（见诊断包的 isEnabled 方法清单）
    SEL sel = NSSelectorFromString(@"setEnabledEnabled:");
    Method method = class_getInstanceMethod(cls, sel);
    if (!method) {
        DYYYAutoPlayProbe(@"KMP.setEnabledHook", @"方法不存在，未安装");
        installed = YES;
        return YES;
    }

    gDYYYAutoPlayOriginalSetEnabled = method_getImplementation(method);
    if (!gDYYYAutoPlayOriginalSetEnabled) {
        DYYYAutoPlayProbe(@"KMP.setEnabledHook", @"拿不到原实现，未安装");
        installed = YES;
        return YES;
    }

    method_setImplementation(method, (IMP)DYYYAutoPlaySetEnabledHook);
    installed = YES;

    DYYYAutoPlayProbe(@"KMP.setEnabledHook",
                      [NSString stringWithFormat:@"已安装 类型编码=%s",
                                                 method_getTypeEncoding(method) ?: "?"]);
    return YES;
}

// 递归 dispatch_after 重试：不依赖 dispatch_source，
// 也不用静态定时器对象，1 秒一次、最多 60 次。
static void DYYYAutoPlayScheduleSetEnabledHookRetry(NSInteger attempt) {
    static const NSInteger kMaxAttempts = 60;
    if (attempt >= kMaxAttempts) {
        DYYYAutoPlayProbe(@"KMP.setEnabledHook", @"60 秒内未安装（类始终未注册）");
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)NSEC_PER_SEC),
                   dispatch_get_main_queue(), ^{
                     if (DYYYAutoPlayInstallSetEnabledHook()) {
                         return;
                     }
                     DYYYAutoPlayScheduleSetEnabledHookRetry(attempt + 1);
                   });
}

%group DYYYAutoPlayProbeGroup

%hook AWEFeedIPhoneAutoPlayManager

// 配置字典本体：main_switch / inherent_need / enable / disable_scene 都在这里。
// 这个 getter 可能被高频调用，所以用惰性求值 + 2 秒节流，
// 内容没变就不序列化字典，避免探针自己把主线程拖慢。
- (NSDictionary *)settingDic {
    NSDictionary *dic = %orig;
    DYYYAutoPlayProbeLazy(@"settingDic", 2.0, ^NSString * {
      if (!dic) {
          return @"(nil)";
      }
      if (dic.count == 0) {
          return @"(空字典)";
      }
      return dic.description;
    });
    return dic;
}

// 总闸：没有 main_switch 就直接 NO
- (BOOL)autoPlayEnable {
    BOOL result = %orig;
    DYYYAutoPlayProbe(@"autoPlayEnable",
                      [NSString stringWithFormat:@"ret=%d", result ? 1 : 0]);
    return result;
}

// 按场景闸：config[enable] + disable_scene 黑名单
- (BOOL)autoPlayEnableWithReferString:(NSString *)referString {
    BOOL result = %orig;
    DYYYAutoPlayProbe([NSString stringWithFormat:@"autoPlayEnableWithReferString[%@]",
                                                 referString ?: @"?"],
                      [NSString stringWithFormat:@"ret=%d", result ? 1 : 0]);
    return result;
}

// 读的是 settingDic 里的 inherent_need
- (BOOL)inherentStateIfNeed {
    BOOL result = %orig;
    DYYYAutoPlayProbe(@"inherentStateIfNeed",
                      [NSString stringWithFormat:@"ret=%d", result ? 1 : 0]);
    return result;
}

%end

// 模块服务侧的两个入口：KMP 服务可用时走 KMP，不可用才回落 manager
%hook AWEFeedModuleService

- (BOOL)isFeedIPhoneAutoPlayEnabled {
    BOOL result = %orig;
    id kmpService = nil;
    // self 在编译期只有前向声明，先落到 id 再发消息，
    // 否则报 "receiver type for instance message is a forward declaration"。
    id moduleService = (id)self;
    SEL serviceSel = @selector(availableFeedKMPAutoPlayService);
    if ([moduleService respondsToSelector:serviceSel]) {
        kmpService = ((id (*)(id, SEL))objc_msgSend)(moduleService, serviceSel);
    }
    DYYYAutoPlayProbe(@"isFeedIPhoneAutoPlayEnabled",
                      [NSString stringWithFormat:@"ret=%d kmp服务=%@",
                                                 result ? 1 : 0,
                                                 kmpService ? NSStringFromClass([kmpService class])
                                                            : @"(未提供)"]);
    return result;
}

- (BOOL)shouldEnableFeedIPhoneAutoPlayWithReferString:(NSString *)referString {
    BOOL result = %orig;
    DYYYAutoPlayProbe([NSString stringWithFormat:@"shouldEnableFeedIPhoneAutoPlay[%@]",
                                                 referString ?: @"?"],
                      [NSString stringWithFormat:@"ret=%d", result ? 1 : 0]);
    return result;
}

// KMP 链路是否接管：为 YES 时上面的 manager 一套会被整条旁路
- (BOOL)shouldEnableKMPAutoPlay {
    BOOL result = %orig;
    DYYYAutoPlayProbe(@"shouldEnableKMPAutoPlay",
                      [NSString stringWithFormat:@"ret=%d", result ? 1 : 0]);
    return result;
}

%end

// 连播真正的执行入口：视频播完通知进来，这里才决定"要不要下一条"。
// 这条一旦在日志里出现，说明链路是通的、问题在闸门；
// 一次都不出现，说明根本没人调，链路在更上游就被掐了。
%hook AWEFeedKMPAutoPlayComponent

- (void)handleCompletionNotification:(id)notification {
    DYYYAutoPlayProbe(@"KMP.handleCompletionNotification", @"已触发");
    // 断点 2：通知已到组件，先看 KMP 控制服务这一层的总体状态
    DYYYAutoPlayProbeKMPControlService();
    // 兜底：若启动期重试没装上，这里再试一次
    DYYYAutoPlayInstallSetEnabledHook();
    %orig;
}

- (void)handleInnerVideoCompletionNotification:(id)notification {
    DYYYAutoPlayProbe(@"KMP.handleInnerVideoCompletion", @"已触发");
    %orig;
}

%end

// 执行侧：首页连播真正"翻下一条"的地方。
// ------------------------------------------------------------
// 上游所有闸门（ABTest / shouldEnableKMP / shouldEnableFeedIPhone）
// 在诊断包里都返回 1，KMP 完成通知也已送达，但视频就是不动。
// 那么问题只可能在两处：要么执行入口压根没被调用，
// 要么调用了但被内部某一层过滤挡回。
//
// 这个类的方法链就是完整判定过程，逐个读数即可定位：
//   handleFeedAutoPlayNextNotification:  通知入口
//   realFeedAutoPlayNextIfNeeded         执行总入口
//   shouldAutoPlayNextWithSupplementFilter:  补位过滤
//   playEnvironmentFilterWithPlaybackProgressCheck:  播放环境过滤
//   autoPlayScrollToNext(ForOptimized)   真正滚动翻页
//
// 全部只读：%orig 放行、返回值原样透传。
%hook AWEFeedAutoPlayController

- (void)handleFeedAutoPlayNextNotification:(id)notification {
    DYYYAutoPlayProbe(@"FeedAutoPlayController.handleNextNotification", @"已触发");
    %orig;
}

- (void)handleFeedAutoPlayNextNewNoti:(id)notification {
    DYYYAutoPlayProbe(@"FeedAutoPlayController.handleNextNewNoti", @"已触发");
    %orig;
}

- (void)realFeedAutoPlayNextIfNeeded {
    DYYYAutoPlayProbe(@"FeedAutoPlayController.realNextIfNeeded", @"已触发");
    %orig;
}

- (BOOL)shouldAutoPlayNextWithSupplementFilter:(BOOL)filter {
    BOOL result = %orig;
    DYYYAutoPlayProbe([NSString stringWithFormat:@"FeedAutoPlayController.shouldNext[filter=%d]",
                                                 filter ? 1 : 0],
                      [NSString stringWithFormat:@"ret=%d", result ? 1 : 0]);
    return result;
}

- (BOOL)playEnvironmentFilterWithPlaybackProgressCheck:(BOOL)check {
    BOOL result = %orig;
    DYYYAutoPlayProbe([NSString stringWithFormat:@"FeedAutoPlayController.playEnv[check=%d]",
                                                 check ? 1 : 0],
                      [NSString stringWithFormat:@"ret=%d", result ? 1 : 0]);
    return result;
}

- (void)autoPLayScrollToNext {
    DYYYAutoPlayProbe(@"FeedAutoPlayController.scrollToNext", @"已触发");
    %orig;
}

- (void)autoPlayScrollToNextForOptimized {
    DYYYAutoPlayProbe(@"FeedAutoPlayController.scrollToNextOptimized", @"已触发");
    %orig;
}

- (BOOL)userInteractFilter {
    BOOL result = %orig;
    DYYYAutoPlayProbe(@"FeedAutoPlayController.userInteractFilter",
                      [NSString stringWithFormat:@"ret=%d", result ? 1 : 0]);
    return result;
}

%end

// KMP 连播控制服务的 isEnabled：诊断"谁在问它、问它之前做了什么"。
//
// 已知：该值恒为 0，setter 从未被调用，说明是抖音内部状态机算出来的
// 初始值，不是被人主动关闭。直接覆盖返回 YES 属于绕过，会连带影响
// KMP 内部其他能力（后台播放、画中画、特定业务页等）。
//
// 这里只读不改：调用 %orig 取原值，记录返回值与调用栈，原样返回。
// 调用栈能暴露"谁在问、问之前做了什么"，据此定位计算这一层的输入，
// 从输入侧修复，让抖音自己算出 1。
%hook AWEKMPFeedAutoPlayControlService

- (BOOL)isEnabled {
    BOOL result = %orig;
    // 调用栈开销大，放进惰性 block：节流命中时不计算
    DYYYAutoPlayProbeLazy([NSString stringWithFormat:@"KMP.isEnabled(%d)", result ? 1 : 0],
                          0.5, ^NSString * {
                            return [[NSThread callStackSymbols] componentsJoinedByString:@" <- "];
                          });
    return result;
}

%end

// KMP 读配置的真实入口：KMP 侧所有下发的 AB/设置项都从这里取。
//
// 之前所有探针都追 settingDic → autoPlayEnable → isEnabled 这条链，
// 从没查过 KMP 自己从哪里读配置。这解释了为什么 ABTest 那边全是 1、
// 执行链却全不触发：KMP 读的是另一套来源。
//
// 这里只读不改：拿到 %orig 的原值，把 feed_auto_play_config 的
// main_switch 与 disable_scene 摘出来。这两个字段决定：
//   main_switch    连播总闸
//   disable_scene  不连播的场景黑名单
//
// 如果 main_switch 为 false，根因就是它，修正配置即可，不必覆盖 isEnabled。
%hook AWEKMPHostSettingsServiceImpl

- (id)getSettingsDictionaryJSONKey:(NSString *)key isAB:(BOOL)isAB default:(id)fallback {
    id config = %orig;
    if (![key isKindOfClass:[NSString class]]) {
        return config;
    }
    // 只在自动播放相关 key 上打日志，避免刷屏
    if ([key containsString:@"auto_play"] || [key containsString:@"autoplay"]) {
        DYYYAutoPlayProbeLazy([NSString stringWithFormat:@"KMP.settings[%@][ab=%d]",
                                                         key, isAB ? 1 : 0],
                              1.0, ^NSString * {
                                if (!config) {
                                    return [NSString stringWithFormat:@"(nil) fallback=%@",
                                                                      fallback ?: @"nil"];
                                }
                                // 配置可能是 JSON 字符串，也可能是字典
                                NSDictionary *dic = nil;
                                if ([config isKindOfClass:[NSDictionary class]]) {
                                    dic = config;
                                } else if ([config isKindOfClass:[NSString class]]) {
                                    NSData *data = [(NSString *)config
                                        dataUsingEncoding:NSUTF8StringEncoding];
                                    if (data) {
                                        id parsed = [NSJSONSerialization JSONObjectWithData:data
                                                                                    options:0
                                                                                      error:NULL];
                                        if ([parsed isKindOfClass:[NSDictionary class]]) {
                                            dic = parsed;
                                        }
                                    }
                                }
                                if (!dic) {
                                    return [NSString stringWithFormat:@"(非字典) %@ 摘要=%@",
                                                                      NSStringFromClass([config class]),
                                                                      [config description]];
                                }
                                id mainSwitch = dic[@"main_switch"];
                                id disableScene = dic[@"disable_scene"];
                                return [NSString stringWithFormat:
                                                     @"main_switch=%@ disable_scene=%@ 键数=%lu",
                                                     mainSwitch ?: @"(缺)",
                                                     disableScene ?: @"(缺)",
                                                     (unsigned long)dic.count];
                              });
    }
    return config;
}

- (id)getSettingsStringKey:(NSString *)key default:(id)fallback {
    id value = %orig;
    if ([key isKindOfClass:[NSString class]]
        && ([key containsString:@"auto_play"] || [key containsString:@"autoplay"])) {
        DYYYAutoPlayProbeLazy([NSString stringWithFormat:@"KMP.settingsString[%@]", key],
                              1.0, ^NSString * {
                                return [NSString stringWithFormat:@"value=%@",
                                                                  value ?: @"(nil)"];
                              });
    }
    return value;
}

%end

%end

// 配置来源：settingDic 为 nil 时才回落到 +feedAutoPlayConfig，
// 后者读的热更新 key 是 "feed_auto_play_config"，不经过 AWEABTestManager。
//
// 41.4 变化：AWEFeedABTestServiceObjc 的方法表已清空（类还在，方法没了），
// 直接 %hook 会让审计报钩子失效。改为运行时条件挂载：
// 类存在且方法都在才挂，否则记一条跳过原因。
//
// 注意：这段必须在 %group 之外。Logos 的 %group 块只容纳 %hook/%end 与
// 钩子方法，静态 C 函数写在里面会编译失败。
// 用静态 C 函数而不是 imp_implementationWithBlock：
// block 形式的 IMP 需要自己管生命周期，这里只在启动时挂一次、进程内不卸载，
// 静态函数最直接，也不引入额外的 block 保留问题。
static IMP gDYYYAutoPlayOrigABTestConfig = NULL;
static IMP gDYYYAutoPlayOrigABTestKmp = NULL;

static id DYYYAutoPlayABTestConfigHook(id self, SEL _cmd) {
    id dic = gDYYYAutoPlayOrigABTestConfig
                 ? ((id (*)(id, SEL))gDYYYAutoPlayOrigABTestConfig)(self, _cmd)
                 : nil;
    DYYYAutoPlayProbeLazy(@"ABTest.feedAutoPlayConfig", 1.0, ^NSString * {
      if (!dic) {
          return @"(nil)";
      }
      if (![dic isKindOfClass:[NSDictionary class]]) {
          return [NSString stringWithFormat:@"(非字典) %@", NSStringFromClass([dic class])];
      }
      return [(NSDictionary *)dic count] ? [(NSDictionary *)dic description] : @"(空字典)";
    });
    return dic;
}

static BOOL DYYYAutoPlayABTestKmpHook(id self, SEL _cmd) {
    BOOL result = gDYYYAutoPlayOrigABTestKmp
                      ? ((BOOL (*)(id, SEL))gDYYYAutoPlayOrigABTestKmp)(self, _cmd)
                      : NO;
    DYYYAutoPlayProbe(@"ABTest.feedAutoPlayKmp",
                      [NSString stringWithFormat:@"ret=%d", result ? 1 : 0]);
    return result;
}

static void DYYYAutoPlayInstallABTestProbes(void) {
    static BOOL installed = NO;
    if (installed) {
        return;
    }

    Class cls = objc_getClass("AWEFeedABTestServiceObjc");
    if (!cls) {
        installed = YES;
        DYYYAutoPlayProbe(@"ABTest.install", @"跳过：类不存在");
        return;
    }

    SEL configSel = NSSelectorFromString(@"feedAutoPlayConfig");
    SEL kmpSel = NSSelectorFromString(@"feedAutoPlayKmp");
    Method configMethod = class_getClassMethod(cls, configSel);
    Method kmpMethod = class_getClassMethod(cls, kmpSel);

    if (!configMethod && !kmpMethod) {
        installed = YES;
        DYYYAutoPlayProbe(@"ABTest.install",
                          @"跳过：feedAutoPlayConfig / feedAutoPlayKmp 均不存在（41.4 已清空）");
        return;
    }

    if (configMethod) {
        gDYYYAutoPlayOrigABTestConfig = method_getImplementation(configMethod);
        if (gDYYYAutoPlayOrigABTestConfig) {
            method_setImplementation(configMethod, (IMP)DYYYAutoPlayABTestConfigHook);
        }
    }

    if (kmpMethod) {
        gDYYYAutoPlayOrigABTestKmp = method_getImplementation(kmpMethod);
        if (gDYYYAutoPlayOrigABTestKmp) {
            method_setImplementation(kmpMethod, (IMP)DYYYAutoPlayABTestKmpHook);
        }
    }

    installed = YES;
    DYYYAutoPlayProbe(@"ABTest.install",
                      [NSString stringWithFormat:@"已安装 config=%d kmp=%d",
                                                 gDYYYAutoPlayOrigABTestConfig ? 1 : 0,
                                                 gDYYYAutoPlayOrigABTestKmp ? 1 : 0]);
}

%group DYYYIMMenuLegacyGroup
%hook AWEIMCustomMenuComponent
- (void)msg_showMenuForBubbleFrameInScreen:(CGRect)bubbleFrame tapLocationInScreen:(CGPoint)tapLocation menuItemList:(NSArray *)menuItems moreEmoticon:(BOOL)moreEmoticon onCell:(id)cell extra:(id)extra {
    NSArray *updatedMenuItems = DYYYIMMenuItemsByAddingDownloadAction(menuItems, cell);
    %orig(bubbleFrame, tapLocation, updatedMenuItems, moreEmoticon, cell, extra);
}
%end
%end

%group DYYYIMMenuTapLocationGroup
%hook AWEIMCustomMenuComponent
- (void)msg_showMenuForBubbleFrameInScreen:(CGRect)bubbleFrame tapLocationInScreen:(CGPoint)tapLocation menuItemList:(NSArray *)menuItems menuPanelOptions:(unsigned long long)menuPanelOptions moreEmoticon:(BOOL)moreEmoticon onCell:(id)cell extra:(id)extra {
    NSArray *updatedMenuItems = DYYYIMMenuItemsByAddingDownloadAction(menuItems, cell);
    %orig(bubbleFrame, tapLocation, updatedMenuItems, menuPanelOptions, moreEmoticon, cell, extra);
}
%end
%end

%group DYYYIMMenuHighLowGroup
%hook AWEIMCustomMenuComponent
- (void)msg_showMenuForBubbleFrameInScreen:(CGRect)bubbleFrame highLocationInScreen:(CGPoint)highLocation lowLocationInScreen:(CGPoint)lowLocation tryHighLocationFirst:(BOOL)tryHighLocationFirst menuItemList:(NSArray *)menuItems menuPanelOptions:(unsigned long long)menuPanelOptions onCell:(id)cell extra:(id)extra {
    NSArray *updatedMenuItems = DYYYIMMenuItemsByAddingDownloadAction(menuItems, cell);
    %orig(bubbleFrame, highLocation, lowLocation, tryHighLocationFirst, updatedMenuItems, menuPanelOptions, cell, extra);
}
%end
%end

%hook AWEAdAvatarView
- (void)layoutSubviews {
    %orig;

    // 检查是否需要隐藏头像
    if (DYYYGetBool(@"DYYYHideAvatarButton")) {
        self.hidden = YES;
        return;
    }

    // 应用透明度设置
    NSString *transparencyValue = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYAvatarViewTransparency"];
    if (transparencyValue && transparencyValue.length > 0) {
        CGFloat alphaValue = [transparencyValue floatValue];
        if (alphaValue >= 0.0 && alphaValue <= 1.0) {
            self.alpha = alphaValue;
        }
    }
}
%end

%hook AWENearbySkyLightCapsuleView
- (void)layoutSubviews {
    if (DYYYGetBool(@"DYYYHideNearbyCapsuleView")) {
        [self removeFromSuperview];
        return;
    }
    %orig;
}
%end

%hook AFDCancelMuteAwemeView
- (void)layoutSubviews {
    %orig;

    UIView *superview = self.superview;

    if ([superview isKindOfClass:NSClassFromString(@"AWEBaseElementView")]) {
        if (DYYYGetBool(@"DYYYHideCancelMute")) {
            self.hidden = YES;
            return;
        }
    }
}
%end

%hook AWEPlayDanmakuInputContainView

- (void)layoutSubviews {
    %orig;

    if (DYYYGetBool(@"DYYYHideDanmuButton")) {
        self.hidden = YES;
        return;
    }
}

%end

%hook AWEShowPlayletCommentHeaderView
- (void)layoutSubviews {
    %orig;
    if (DYYYGetBool(@"DYYYHideCommentViews")) {
        self.hidden = YES;
        return;
    }
}

%end

%hook AWEPOIEntryAnchorView

- (void)p_addViews {
    if (DYYYGetBool(@"DYYYHideCommentViews")) {
        return;
    }
    %orig;
}

%end

%group CommentHeaderGeneralGroup
%hook AWECommentPanelHeaderSwiftImpl_CommentHeaderGeneralView
- (void)layoutSubviews {
    %orig;

    if (DYYYGetBool(@"DYYYHideCommentViews")) {
        [self setHidden:YES];
    }
}
%end
%end

%group CommentHeaderGoodsGroup
%hook AWECommentPanelHeaderSwiftImpl_CommentHeaderGoodsView
- (void)layoutSubviews {
    %orig;

    if (DYYYGetBool(@"DYYYHideCommentViews")) {
        [self setHidden:YES];
    }
}
%end
%end

%group CommentHeaderTemplateGroup
%hook AWECommentPanelHeaderSwiftImpl_CommentHeaderTemplateAnchorView
- (void)layoutSubviews {
    %orig;

    if (DYYYGetBool(@"DYYYHideCommentViews")) {
        [self setHidden:YES];
    }
}
%end
%end

%group CommentBottomTipsVCGroup
%hook AWECommentPanelListSwiftImpl_CommentBottomTipsContainerViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig(animated);
    if (DYYYGetBool(@"DYYYHideCommentTips")) {
        ((UIViewController *)self).view.hidden = YES;
    }
}
%end
%end

%hook AWEDiscoverFeedEntranceView
- (id)init {
    if (DYYYGetBool(@"DYYYHideInteractionSearch")) {
        return nil;
    }
    return %orig;
}
%end

%hook AWETemplateTagsCommonView

- (void)layoutSubviews {
    %orig;

    if (DYYYGetBool(@"DYYYHideTemplateTags")) {
        UIView *parentView = self.superview;
        if (parentView) {
            parentView.hidden = YES;
        } else {
            self.hidden = YES;
        }
    }
}

%end

%hook AWEFamiliarSkylightBubbleView
- (void)layoutSubviews {
    if (DYYYGetBool(@"DYYYHideAvatarBubble")) {
        [self removeFromSuperview];
    }
    %orig;
}
%end

// 「隐藏朋友日常按钮」= 朋友页顶栏左上角那个限时日常头像（抖音内部叫 Skylight / Story）。
//
// 原来的实现是把整条 AWEFamiliarNavView 藏掉——但那一条里除了日常头像，
// 还有加好友、好友请求、发布入口，整条隐藏属于「藏多了」，表现为开关没反应
// 或者连不该藏的一起消失。
// 现在只处理 storyAvatarCamera（限时日常头像本身）：
// 拿得到就只藏它，拿不到才退回整条隐藏（保证开关至少有效果）。
static void DYYYHideFamiliarStoryAvatar(AWEFamiliarNavView *nav) {
    if (!nav || !DYYYGetBool(@"DYYYHideFamiliar")) return;
    id camera = [nav storyAvatarCamera];
    if ([camera isKindOfClass:[UIView class]]) {
        ((UIView *)camera).hidden = YES;
        return;
    }
    nav.hidden = YES;
}

%hook AWEFamiliarNavView

- (void)layoutSubviews {
    %orig;
    DYYYHideFamiliarStoryAvatar(self);
}

- (void)setupStoryAvatarView {
    %orig;
    DYYYHideFamiliarStoryAvatar(self);
}

- (void)refreshStoryAvatarView {
    %orig;
    DYYYHideFamiliarStoryAvatar(self);
}

%end

%hook AWEHPSearchBubbleEntranceView
- (void)layoutSubviews {
    %orig;

    if (DYYYGetBool(@"DYYYHideSearchBubble")) {
        [self removeFromSuperview];
        return;
    }
}

%end

%hook AWEGradientView
- (void)layoutSubviews {
    if (DYYYGetBool(@"DYYYHideGradient")) {
        UIView *parent = self.superview;
        if ([parent.accessibilityLabel isEqualToString:@"暂停，按钮"] || [parent.accessibilityLabel isEqualToString:@"播放，按钮"] || [parent.accessibilityLabel isEqualToString:@"“切换视角，按钮"] ||
            [parent isKindOfClass:%c(AWEStoryProgressContainerView)]) {
            self.hidden = YES;
        }
        return;
    }
    %orig;
}
%end

%hook AWELoadingAndVolumeView

- (void)layoutSubviews {
    %orig;
    self.hidden = YES;
    return;
}

%end

%hook AWEAwemeHotSpotTableViewController
- (BOOL)prefersStatusBarHidden {
    if (DYYYGetBool(@"DYYYHideStatusbar")) {
        return YES;
    }
    if (DYYYGetBool(@"DYYYHideStatusBarOnClear") && hideButton && hideButton.isElementsHidden) {
        return YES;
    }
    if (class_getInstanceMethod([self class], @selector(prefersStatusBarHidden)) !=
        class_getInstanceMethod([%c(AWEAwemeHotSpotTableViewController) class], @selector(prefersStatusBarHidden))) {
        return %orig;
    }
    return NO;
}
%end

%hook AWEFullPageFeedContainerViewController
- (BOOL)prefersStatusBarHidden {
    if (DYYYGetBool(@"DYYYHideStatusbar")) {
        return YES;
    }
    if (DYYYGetBool(@"DYYYHideStatusBarOnClear") && hideButton && hideButton.isElementsHidden) {
        return YES;
    }
    if (class_getInstanceMethod([self class], @selector(prefersStatusBarHidden)) !=
        class_getInstanceMethod([%c(AWEFullPageFeedContainerViewController) class], @selector(prefersStatusBarHidden))) {
        return %orig;
    }
    return NO;
}
%end

%hook AFDPureModePageListViewController
- (void)viewWillLayoutSubviews {
    // 先提供完整视口，再由原生更新 cell 尺寸、分页偏移和进度条。
    [DYYYFullscreenCoordinator layoutPlayerContainer:self];
    %orig;
}
%end

%hook AFDNewFastReplyView

- (void)layoutSubviews {
    %orig;

    if (DYYYGetBool(@"DYYYHidePrivateMessages")) {
        UIView *parentView = self.superview;
        if (parentView) {
            parentView.hidden = YES;
        } else {
            self.hidden = YES;
        }
    }
}

%end

%hook _TtC18IESLiveRevenueImpl34IESLiveDynamicRankListEntranceView
- (void)layoutSubviews {
    %orig;
    if (DYYYGetBool(@"DYYYHideLiveDetail")) {
        self.hidden = YES;
        return;
    }
}
%end

%hook AFDRecommendToFriendEntranceLabel
- (void)layoutSubviews {
    %orig;
    if (DYYYGetBool(@"DYYYHideRecommendTips")) {
        if (self.accessibilityLabel) {
            [self removeFromSuperview];
        }
    }
}

%end

%hook AWENewLiveSkylightViewController

- (void)showSkylight:(BOOL)arg0 animated:(BOOL)arg1 actionMethod:(unsigned long long)arg2 {
    if (DYYYGetBool(@"DYYYHideLiveView")) {
        return;
    }
    %orig(arg0, arg1, arg2);
}

- (void)updateIsSkylightShowing:(BOOL)arg0 {
    if (DYYYGetBool(@"DYYYHideLiveView")) {
        %orig(NO);
    } else {
        %orig(arg0);
    }
}

%end

%hook AWENearbyFullScreenViewModel

- (void)setShowSkyLight:(id)arg1 {
    if (DYYYGetBool(@"DYYYHideMenuView")) {
        arg1 = nil;
    }
    %orig(arg1);
}

- (void)setHaveSkyLight:(id)arg1 {
    if (DYYYGetBool(@"DYYYHideMenuView")) {
        arg1 = nil;
    }
    %orig(arg1);
}

%end

%hook AWECorrelationItemTag

- (void)layoutSubviews {
    %orig;
    if (DYYYGetBool(@"DYYYHideItemTag")) {
        self.hidden = YES;
        return;
    }
}

%end

%hook AWEHPDiscoverFeedEntranceView

- (void)layoutSubviews {
    %orig;

    if (DYYYGetBool(@"DYYYHideDiscover")) {
        UIView *firstSubview = self.subviews.firstObject;
        if ([firstSubview isKindOfClass:[UIImageView class]]) {
            ((UIImageView *)firstSubview).image = nil;
        }
    }
}

%end

%hook AWEHPTopTabItemBadgeContentView
- (void)layoutSubviews {
    if (DYYYGetBool(@"DYYYHideConcernCapsuleView")) {
        self.hidden = YES;
        return;
    }
    %orig;
}
%end

%hook AWETemplateCommonView
- (void)layoutSubviews {
    %orig;
    if (DYYYGetBool(@"DYYYHideCameraLocation")) {
        [self removeFromSuperview];
    }
}
%end

%hook AWEHPTopBarCTAItemView

- (void)showRedDot {
    if (![[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYHideSidebarDot"])
        %orig;
}

- (void)hideCountRedDot {
    if (![[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYHideSidebarDot"])
        %orig;
}

- (void)layoutSubviews {
    %orig;

    if (![[NSUserDefaults standardUserDefaults] boolForKey:@"DYYYHideSidebarDot"]) {
        return;
    }

    static char kDYSidebarBadgeCacheKey;
    NSArray *cachedBadges = objc_getAssociatedObject(self, &kDYSidebarBadgeCacheKey);
    if (!cachedBadges) {
        NSMutableArray *badges = [NSMutableArray array];
        for (UIView *subview in self.subviews) {
            if ([subview isKindOfClass:%c(DUXBadge)]) {
                [badges addObject:subview];
            }
        }
        cachedBadges = [badges copy];
        objc_setAssociatedObject(self, &kDYSidebarBadgeCacheKey, cachedBadges, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    for (UIView *badge in cachedBadges) {
        badge.hidden = YES;
    }
}
%end

%hook ACCStickerContainerView
- (void)layoutSubviews {
    %orig;
    if (DYYYGetBool(@"DYYYHideSearchSame")) {
        [self removeFromSuperview];
    }
}
%end

%hook BDXWebView
- (void)layoutSubviews {
    %orig;

    BOOL enabled = DYYYGetBool(@"DYYYHideGiftPavilion");
    if (!enabled)
        return;

    NSString *title = [self valueForKey:@"title"];

    if ([title containsString:@"任务Banner"] || [title containsString:@"活动Banner"]) {
        self.hidden = YES;
    }
}
%end

%hook IESECLivePluginLayoutView
- (void)layoutSubviews {
    if (DYYYGetBool(@"DYYYHideLiveGoodsMsg")) {
        self.hidden = YES;
        return;
    }
    %orig;
}
%end

%hook IESECLiveCardSizeComponent
- (void)layoutSubviews {
    if (DYYYGetBool(@"DYYYHideLiveGoodsMsg")) {
        self.hidden = YES;
        return;
    }
    %orig;
}
%end

%hook IESECLiveGoodsCardView
- (void)layoutSubviews {
    if (DYYYGetBool(@"DYYYHideLiveGoodsMsg")) {
        self.hidden = YES;
        return;
    }
    %orig;
}
%end

%hook IESLLLivePurchaseAtmosphereView
- (void)layoutSubviews {
    if (DYYYGetBool(@"DYYYHideLiveGoodsMsg") && self.superview) {
        self.superview.hidden = YES;
        return;
    }
    %orig;
}
%end

%hook _TtC18IESLiveRevenueImpl32IESLiveSwiftDynamicUserEnterView
- (void)layoutSubviews {
    if (DYYYGetBool(@"DYYYHideLivePopup")) {
        self.hidden = YES;
        return;
    }
    %orig;
}
%end

%hook PlatformCanvasView
- (void)layoutSubviews {
    %orig;
    if (DYYYGetBool(@"DYYYHideLivePopup")) {
        UIView *pview = self.superview;
        UIView *gpview = pview.superview;
        // 基于accessibilitylabel的判断
        BOOL isLynxView = [pview isKindOfClass:%c(UILynxView)] && [gpview isKindOfClass:%c(LynxView)] && [gpview.accessibilityLabel isEqualToString:@"lynxview"];
        // 基于最近的视图控制器IESLiveAudienceViewController的判断
        UIViewController *vc = [DYYYUtils firstAvailableViewControllerFromView:self];
        BOOL isLiveAudienceVC = [vc isKindOfClass:%c(IESLiveAudienceViewController)];
        if (isLynxView && isLiveAudienceVC) {
            self.hidden = YES;
        }
    }
    return;
}
%end

%hook _TtC18IESLiveRevenueImpl35IESLiveSwiftVideoLayerUserEnterView
- (void)layoutSubviews {
    if (DYYYGetBool(@"DYYYHideLivePopup")) {
        self.hidden = YES;
        return;
    }
    %orig;
}
%end

%hook AWEListDataController

- (void)setDataSource:(NSMutableArray *)dataSource {
    NSArray *filtered = [DYYYUtils arrayByRemovingAdvertisements:dataSource];
    %orig(filtered);
}

- (NSMutableArray *)dataSource {
    NSMutableArray *dataSource = %orig;
    NSArray *filtered = [DYYYUtils arrayByRemovingAdvertisements:dataSource];
    if (filtered != dataSource && [dataSource isKindOfClass:[NSMutableArray class]]) {
        [dataSource setArray:filtered];
    } else if (filtered != dataSource) {
        return [filtered mutableCopy];
    }
    return dataSource;
}

- (void)setFilteredDataSource:(NSMutableArray *)filteredDataSource {
    NSArray *filtered = [DYYYUtils arrayByRemovingAdvertisements:filteredDataSource];
    %orig(filtered);
}

- (NSMutableArray *)filteredDataSource {
    NSMutableArray *filteredDataSource = %orig;
    NSArray *filtered = [DYYYUtils arrayByRemovingAdvertisements:filteredDataSource];
    if (filtered != filteredDataSource && [filteredDataSource isKindOfClass:[NSMutableArray class]]) {
        [filteredDataSource setArray:filtered];
    } else if (filtered != filteredDataSource) {
        return [filtered mutableCopy];
    }
    return filteredDataSource;
}

%end

%hook AWEMixVideoListDataController

- (void)setDataSource:(id)dataSource {
    NSArray *filtered = [DYYYUtils arrayByRemovingAdvertisements:dataSource];
    %orig(filtered);
}

- (id)dataSource {
    id dataSource = %orig;
    NSArray *filtered = [DYYYUtils arrayByRemovingAdvertisements:dataSource];
    if (filtered != dataSource && [dataSource isKindOfClass:[NSMutableArray class]]) {
        [dataSource setArray:filtered];
    } else if (filtered != dataSource) {
        return filtered;
    }
    return dataSource;
}

%end

%hook AWEMixVideoDetailPlayListDataController

- (void)setDataSource:(id)dataSource {
    NSArray *filtered = [DYYYUtils arrayByRemovingAdvertisements:dataSource];
    %orig(filtered);
}

%end

%hook AWEMixVideoRelatedListDataController

- (void)setDataSource:(id)dataSource {
    NSArray *filtered = [DYYYUtils arrayByRemovingAdvertisements:dataSource];
    %orig(filtered);
}

- (id)dataSource {
    id dataSource = %orig;
    NSArray *filtered = [DYYYUtils arrayByRemovingAdvertisements:dataSource];
    if (filtered != dataSource && [dataSource isKindOfClass:[NSMutableArray class]]) {
        [dataSource setArray:filtered];
    } else if (filtered != dataSource) {
        return filtered;
    }
    return dataSource;
}

%end

%hook AWECodeGenStoryRingInfoModel

- (NSArray *)storyRingsModelArray {
	BOOL DYYYHideAvatarButton = DYYYGetBool(@"DYYYHideAvatarButton");
	if (DYYYHideAvatarButton) {
		return @[];
	}
	return %orig;
}

- (void)setStoryRingsModelArray:(NSArray *)array {
	BOOL DYYYHideAvatarButton = DYYYGetBool(@"DYYYHideAvatarButton");
	if (DYYYHideAvatarButton) {
		%orig(@[]);
		return;
	}
	%orig;
}

%end

%hook AWEInteractionHashtagStickerModel

- (id)hashtagInfo {
	BOOL DYYYHideChallengeStickers = DYYYGetBool(@"DYYYHideChallengeStickers");
	if (DYYYHideChallengeStickers) {
		return nil;
	}
	return %orig;
}

- (void)setHashtagInfo:(id)info {
	BOOL DYYYHideChallengeStickers = DYYYGetBool(@"DYYYHideChallengeStickers");
	if (DYYYHideChallengeStickers) {
		%orig(nil);
		return;
	}
	%orig;
}

- (id)hashtagId {
	BOOL DYYYHideChallengeStickers = DYYYGetBool(@"DYYYHideChallengeStickers");
	if (DYYYHideChallengeStickers) {
		return nil;
	}
	return %orig;
}

- (id)hashtagName {
	BOOL DYYYHideChallengeStickers = DYYYGetBool(@"DYYYHideChallengeStickers");
	if (DYYYHideChallengeStickers) {
		return nil;
	}
	return %orig;
}

%end

%hook AWEInteractionEditTagStickerModel

- (id)editTagInfo {
	if (DYYYGetBool(@"DYYYHideEditTag")) {
		return nil;
	}
	return %orig;
}

- (void)setEditTagInfo:(id)info {
	if (DYYYGetBool(@"DYYYHideEditTag")) {
		%orig(nil);
		return;
	}
	%orig;
}

%end

%hook AWETemplateStaticLabelInfoModel

- (NSArray *)containers {
	if (DYYYGetBool(@"DYYYHideTemplateLabel")) {
		return @[];
	}
	return %orig;
}

- (void)setContainers:(NSArray *)containers {
	if (DYYYGetBool(@"DYYYHideTemplateLabel")) {
		%orig(@[]);
		return;
	}
	%orig;
}

%end

%hook AFDFriendRecommendTagView

- (void)layoutSubviews {
	if (DYYYGetBool(@"DYYYHideFriendRecommend")) {
		self.hidden = YES;
		return;
	}
	%orig;
}

%end

%hook AWERelatedMusicAnchorModel

- (instancetype)init {
	BOOL DYYYHideQuqishuiting = DYYYGetBool(@"DYYYHideQuqishuiting");
	if (DYYYHideQuqishuiting) {
		return nil;
	}
	return %orig;
}

- (instancetype)initWithDictionary:(id)dict error:(NSError **)error {
	BOOL DYYYHideQuqishuiting = DYYYGetBool(@"DYYYHideQuqishuiting");
	if (DYYYHideQuqishuiting) {
		return nil;
	}
	return %orig;
}

%end

%hook TTAdSplashModel

+ (id)alloc {
	if (DYYYGetBool(@"DYYYNoAds")) {
		return nil;  // 直接返回 nil，阻止对象创建
	}
	return %orig;
}

%end

%hook AWEOriginalAdModel
- (instancetype)init {
	BOOL noAds = DYYYGetBool(@"DYYYNoAds");
	if (noAds) {
		return nil;  // 阻止创建，直接返回 nil
	}
	return %orig;
}

- (instancetype)initWithDictionary:(id)dict error:(NSError **)error {
	BOOL noAds = DYYYGetBool(@"DYYYNoAds");
	if (noAds) {
		return nil;  // 阻止创建，直接返回 nil
	}
	return %orig;
}
%end

%hook AWEGeneralSearchModel
- (instancetype)initWithDictionary:(id)dict error:(NSError **)error {
	id orig = %orig;
	
	BOOL noAds = DYYYGetBool(@"DYYYNoAds");
	if (!noAds || !orig) {
		return orig;
	}
	
	if ([DYYYUtils isAdvertisementContainerModel:orig] || [DYYYUtils isAdvertisementRawData:dict]) {
		return nil;
	}
	
	return orig;
}
%end

%hook AWEAwesomeSplashLiveCellAccessoryView

- (id)ddExtraView {
	if (DYYYGetBool(@"DYYYNoAds")) {
		return NULL;
	}

	return %orig;
}

%end

%hook AWETeenModeAlertView
- (BOOL)show {
	if (DYYYGetBool(@"DYYYHideTeenMode")) {
		return NO;
	}
	return %orig;
}
%end

%hook AWETeenModeSimpleAlertView
- (BOOL)show {
	if (DYYYGetBool(@"DYYYHideTeenMode")) {
		return NO;
	}
	return %orig;
}
%end

%hook AWEAwemeStatusModel
- (void)setListenVideoStatus:(NSInteger)status {
    if (status == 1 && DYYYGetBool(@"DYYYEnableBackgroundListen")) {
        status = 2;
    }
    %orig(status);
}
%end

%hook AFDPrivacyHalfScreenViewController

%new
- (void)updateDarkModeAppearance {
    BOOL isDarkMode = [DYYYUtils isDarkMode];

    UIView *contentView = self.view.subviews.count > 1 ? self.view.subviews[1] : nil;
    if (contentView) {
        if (isDarkMode) {
            contentView.backgroundColor = [UIColor colorWithRed:0.13 green:0.13 blue:0.13 alpha:1.0];
        } else {
            contentView.backgroundColor = [UIColor whiteColor];
        }
    }

    // 修改标题文本颜色
    if (self.titleLabel) {
        if (isDarkMode) {
            self.titleLabel.textColor = [UIColor whiteColor];
        } else {
            self.titleLabel.textColor = [UIColor blackColor];
        }
    }

    // 修改内容文本颜色
    if (self.contentLabel) {
        if (isDarkMode) {
            self.contentLabel.textColor = [UIColor lightGrayColor];
        } else {
            self.contentLabel.textColor = [UIColor darkGrayColor];
        }
    }

    // 修改左侧按钮颜色和文字颜色
    if (self.leftCancelButton) {
        if (isDarkMode) {
            [self.leftCancelButton setBackgroundColor:[UIColor colorWithRed:0.25 green:0.25 blue:0.25 alpha:1.0]]; // 暗色模式按钮背景色
            [self.leftCancelButton setTitleColor:[UIColor lightGrayColor] forState:UIControlStateNormal];          // 暗色模式文字颜色
        } else {
            [self.leftCancelButton setBackgroundColor:[UIColor colorWithRed:0.9 green:0.9 blue:0.9 alpha:1.0]]; // 默认按钮背景色
            [self.leftCancelButton setTitleColor:[UIColor darkTextColor] forState:UIControlStateNormal];        // 默认文字颜色
        }
    }
}

- (void)viewDidLoad {
    %orig;
    [self updateDarkModeAppearance];
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    [self updateDarkModeAppearance];
}

- (void)configWithImageView:(UIImageView *)imageView
                  lockImage:(UIImage *)lockImage
           defaultLockState:(BOOL)defaultLockState
             titleLabelText:(NSString *)titleText
           contentLabelText:(NSString *)contentText
       leftCancelButtonText:(NSString *)leftButtonText
     rightConfirmButtonText:(NSString *)rightButtonText
       rightBtnClickedBlock:(void (^)(void))rightBtnBlock
     leftButtonClickedBlock:(void (^)(void))leftBtnBlock {

    %orig;
    [self updateDarkModeAppearance];
}

%end

%hook UITextField

- (void)willMoveToWindow:(UIWindow *)newWindow {
    %orig;

    if (newWindow) {
        BOOL isDarkMode = [DYYYUtils isDarkMode];
        self.keyboardAppearance = isDarkMode ? UIKeyboardAppearanceDark : UIKeyboardAppearanceLight;
    }
}

- (BOOL)becomeFirstResponder {
    BOOL isDarkMode = [DYYYUtils isDarkMode];
    self.keyboardAppearance = isDarkMode ? UIKeyboardAppearanceDark : UIKeyboardAppearanceLight;
    return %orig;
}

%end

%hook UITextView

- (void)willMoveToWindow:(UIWindow *)newWindow {
    %orig;

    if (newWindow) {
        BOOL isDarkMode = [DYYYUtils isDarkMode];
        self.keyboardAppearance = isDarkMode ? UIKeyboardAppearanceDark : UIKeyboardAppearanceLight;
    }
}

- (BOOL)becomeFirstResponder {
    BOOL isDarkMode = [DYYYUtils isDarkMode];
    self.keyboardAppearance = isDarkMode ? UIKeyboardAppearanceDark : UIKeyboardAppearanceLight;
    return %orig;
}

%end

%hook AWEListKitMagicCollectionView

- (void)layoutSubviews {
    %orig;
    [DYYYCommentBlurCoordinator layoutListView:self];

}

%end

%hook AFDPureModePageTapController

- (void)onVideoPlayerViewDoubleClicked:(id)arg1 {
    BOOL isSwitchOn = DYYYGetBool(@"DYYYDisableDoubleTapLike");
    if (!isSwitchOn) {
        %orig;
    }
}

%end

%hook AFDFastSpeedView
- (void)layoutSubviews {
    %orig;

    if (![[NSUserDefaults standardUserDefaults] boolForKey:@"DYYYEnableFullScreen"]) {
        return;
    }

    static char kDYFastSpeedBgKey;
    NSArray *bgViews = objc_getAssociatedObject(self, &kDYFastSpeedBgKey);
    if (!bgViews) {
        NSMutableArray *tmp = [NSMutableArray array];
        for (UIView *subview in self.subviews) {
            if ([subview class] == [UIView class]) {
                [tmp addObject:subview];
            }
        }
        bgViews = [tmp copy];
        objc_setAssociatedObject(self, &kDYFastSpeedBgKey, bgViews, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    for (UIView *view in bgViews) {
        view.backgroundColor = [UIColor clearColor];
    }
}
%end

%hook TTPlayerView
- (void)setFrame:(CGRect)frame {
    if (![NSThread isMainThread]) {
        __weak UIView *weakView = self;
        dispatch_async(dispatch_get_main_queue(), ^{ weakView.frame = frame; });
        return;
    }
    %orig([DYYYFullscreenCoordinator frameForPlayer:self proposed:frame]);
}

- (void)layoutSubviews {
    [DYYYFullscreenCoordinator preparePlayer:self];
    %orig;
    UIView *parent = self.superview;
    if (parent) parent.backgroundColor = self.backgroundColor;
    [DYYYFullscreenCoordinator finishPlayer:self];
}
%end

%hook TTMetalView
- (void)setCenter:(CGPoint)center {
    BOOL shouldAdjust = NO;
    UIView *view = (UIView *)self;
    if (DYYYGetBool(@"DYYYEnableFullScreen")) {
        CGFloat viewWidth = CGRectGetWidth(view.bounds);
        CGFloat containerWidth = view.superview.bounds.size.width;
        if (containerWidth > 0 && fabs(viewWidth - containerWidth) <= 1) {
            UIViewController *vc = [DYYYUtils firstAvailableViewControllerFromView:view];
            Class playClass = %c(AWEPlayVideoViewController);
            if (playClass && [vc isKindOfClass:playClass] && [DYYYFullscreenCoordinator usesRecommendedLayoutForController:vc] && [DYYYFullscreenCoordinator isImageContentController:vc]) {
                AWEPlayVideoViewController *playVC = (AWEPlayVideoViewController *)vc;
                AWEAwemeModel *model = playVC.model;
                if ([model respondsToSelector:@selector(isShowLandscapeEntryView)] && model.isShowLandscapeEntryView) {
                    shouldAdjust = YES;
                }
            }
        }
    }

    if (shouldAdjust) {
        CGFloat offset = [DYYYFullscreenCoordinator bottomOccupiedHeightForView:view];
        if (offset > 0) {
            center.y -= offset * 0.5;
        }
    }

    %orig(center);
}
%end

%hook TTMetalViewNew
- (void)setCenter:(CGPoint)center {
    BOOL shouldAdjust = NO;
    UIView *view = (UIView *)self;
    if (DYYYGetBool(@"DYYYEnableFullScreen")) {
        CGFloat viewWidth = CGRectGetWidth(view.bounds);
        CGFloat containerWidth = view.superview.bounds.size.width;
        if (containerWidth > 0 && fabs(viewWidth - containerWidth) <= 1) {
            UIViewController *vc = [DYYYUtils firstAvailableViewControllerFromView:view];
            Class playClass = %c(AWEPlayVideoViewController);
            if (playClass && [vc isKindOfClass:playClass] && [DYYYFullscreenCoordinator usesRecommendedLayoutForController:vc] && [DYYYFullscreenCoordinator isImageContentController:vc]) {
                AWEPlayVideoViewController *playVC = (AWEPlayVideoViewController *)vc;
                AWEAwemeModel *model = playVC.model;
                if ([model respondsToSelector:@selector(isShowLandscapeEntryView)] && model.isShowLandscapeEntryView) {
                    shouldAdjust = YES;
                }
            }
        }
    }

    if (shouldAdjust) {
        CGFloat offset = [DYYYFullscreenCoordinator bottomOccupiedHeightForView:view];
        if (offset > 0) {
            center.y -= offset * 0.5;
        }
    }

    %orig(center);
}
%end

%hook TTMetalViewVP
- (void)setCenter:(CGPoint)center {
    BOOL shouldAdjust = NO;
    UIView *view = (UIView *)self;
    if (DYYYGetBool(@"DYYYEnableFullScreen")) {
        CGFloat viewWidth = CGRectGetWidth(view.bounds);
        CGFloat containerWidth = view.superview.bounds.size.width;
        if (containerWidth > 0 && fabs(viewWidth - containerWidth) <= 1) {
            UIViewController *vc = [DYYYUtils firstAvailableViewControllerFromView:view];
            Class playClass = %c(AWEPlayVideoViewController);
            if (playClass && [vc isKindOfClass:playClass] && [DYYYFullscreenCoordinator usesRecommendedLayoutForController:vc] && [DYYYFullscreenCoordinator isImageContentController:vc]) {
                AWEPlayVideoViewController *playVC = (AWEPlayVideoViewController *)vc;
                AWEAwemeModel *model = playVC.model;
                if ([model respondsToSelector:@selector(isShowLandscapeEntryView)] && model.isShowLandscapeEntryView) {
                    shouldAdjust = YES;
                }
            }
        }
    }

    if (shouldAdjust) {
        CGFloat offset = [DYYYFullscreenCoordinator bottomOccupiedHeightForView:view];
        if (offset > 0) {
            center.y -= offset * 0.5;
        }
    }

    %orig(center);
}
%end

%hook AWEMixVideoPanelMoreView

- (void)setFrame:(CGRect)frame {
    if (DYYYGetBool(@"DYYYEnableFullScreen")) {
        CGFloat bottomHeight = [DYYYFullscreenCoordinator bottomOccupiedHeightForView:self];
        CGFloat targetY = frame.origin.y - bottomHeight;
        CGFloat screenHeightMinusGDiff = CGRectGetMaxY(self.superview.bounds) - bottomHeight;

        CGFloat tolerance = 10.0;

        if (self.superview && bottomHeight > 0 && fabs(targetY - screenHeightMinusGDiff) <= tolerance) {
            frame.origin.y = targetY;
        }
    }
    %orig(frame);
}

- (void)layoutSubviews {
    %orig;

    if (DYYYGetBool(@"DYYYEnableFullScreen")) {
        self.backgroundColor = [UIColor clearColor];
    }
}

%end

%hook CommentInputContainerView

- (void)layoutSubviews {
    %orig;
    UIViewController *parentVC = nil;
    if ([self respondsToSelector:@selector(viewController)]) {
        id viewController = [self performSelector:@selector(viewController)];
        if ([viewController respondsToSelector:@selector(parentViewController)]) {
            parentVC = [viewController parentViewController];
        }
    }

    [DYYYFullscreenCoordinator layoutBottomInput:self controller:parentVC];
}

%end

%hook DUXPopover
- (void)layoutSubviews {
    %orig;

    if (!DYYYGetBool(@"DYYYHidePopover")) {
        return;
    }

    id rawContent = nil;
    @try {
        rawContent = [self valueForKey:@"content"];
    } @catch (__unused NSException *e) {
        return;
    }

    NSString *text = [rawContent isKindOfClass:NSString.class] ? (NSString *)rawContent : [rawContent description];

    if ([text containsString:@"上次看到"]) {
        self.hidden = YES;
        return;
    }
}
%end

%hook _TtC21AWEIncentiveSwiftImpl20PendantContainerView
- (void)layoutSubviews {
    %orig;
    if (DYYYGetBool(@"DYYYHidePendantGroup")) {
        [self removeFromSuperview];
    }
}
%end

// 招财猫活动横幅（限时活动，通常在春节前后出现）
//
// 状态说明：
//   · 41.1 运行时查不到 AWELuckyCatBannerView，但二进制里仍有该字符串
//     → 说明当前版本该类未被注册（活动未开启），不代表功能永久移除
//   · 41.1 存在新方案：AWEIncentiveSwiftImpl.AITXBridgeUgLuckycatShowLottieAsBannerMethod
//     → 招财猫机制还在，只是换了 Swift 实现
//
// 保留旧 hook：活动回归时可自动生效（类不存在时空转，无副作用）。
// 若活动回归但本 hook 未生效，说明已切换到 AITXBridge 方案，需针对新版再加 hook。
%hook AWELuckyCatBannerView
- (id)initWithFrame:(CGRect)frame {
    return nil;
}

- (id)init {
    return nil;
}
%end

%hook AFDViewedBottomView
- (void)layoutSubviews {
    %orig;

    if (DYYYGetBool(@"DYYYEnableFullScreen")) {

        self.backgroundColor = [UIColor clearColor];

        self.effectView.hidden = YES;
    }
}
%end

%group BDMultiContentImageViewGroup
%hook BDMultiContentContainer_ImageContentView

- (void)setTransform:(CGAffineTransform)transform {
    %orig([DYYYFullscreenCoordinator transformForImageView:self proposed:transform]);
}

- (void)layoutSubviews {
    %orig;
    [DYYYFullscreenCoordinator layoutImageView:self];
}

%end
%end

%group DYYYFullscreenCommentGroup
%hook AWECommentPanelContainerSwiftImpl_CommentContainerInnerViewController
- (void)viewDidLayoutSubviews {
    %orig;
    [DYYYCommentBlurCoordinator layoutController:self];
    [DYYYFullscreenCoordinator commentController:self visible:YES];
    [DYYYFloatingButtonCoordinator commentController:self visible:YES];
}
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    [DYYYFullscreenCoordinator commentController:self visible:NO];
    [DYYYFloatingButtonCoordinator commentController:self visible:NO];
}
%end
%end

%group DYYYFullscreenCommentPanelGroup
// 41.1：评论区外层面板是 CommentPanelViewController（38 字符类），
// 首次从 Feed 打开评论区走它而不经过 InnerViewController，
// 旧 hook 全部旁路（用户实测毛玻璃不透 + 日志无第二次 [DYYY][blur]）。
// 面板级 hook 保证任意打开路径都会触发毛玻璃布局与全屏协调。
%hook AWECommentPanelContainerSwiftImpl_CommentPanelViewController
- (void)viewDidLayoutSubviews {
    %orig;
    [DYYYCommentBlurCoordinator layoutController:self];
    [DYYYFullscreenCoordinator commentController:self visible:YES];
    [DYYYFloatingButtonCoordinator commentController:self visible:YES];
}
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    [DYYYFullscreenCoordinator commentController:self visible:NO];
    [DYYYFloatingButtonCoordinator commentController:self visible:NO];
}
%end
%end


// ===== 评论分享横栏诊断 =====
//
// 「隐藏评论分享」这条功能一直没生效：旧做法是 hook 分享面板的 cell
// （AWECommentShareContainerCell / AWEIMCommentShareTableViewCell），
// 但 41.1 的实际数据源来自 Swift 类 ShareCommentHorizontalSectionViewModel。
//
// 本组只打日志、不做过滤，先看清 fetchSectionDataSource 返回什么结构、
// 每一项靠什么字段区分「私信联系人」，再决定过滤条件。
//
// Swift 类在运行时是 mangled 名，%hook 直接写不了，
// 必须用 %group + %init(占位名 = 运行时类) 挂载。
%group DYYYCommentShareDiagGroup

%hook ShareCommentHorizontalSectionViewModel

- (id)fetchSectionDataSource {
    id data = nil;
    @try {
        data = %orig;
    } @catch (__unused NSException *e) {
        data = nil;
    }

    // fetchSectionDataSource 返回的是 ViewModel 自己（builder 风格），
    // 真正的好友列表在 cellModels 属性里（对照 ObjC 版
    // AWECommentShareSectionViewModel 的 cellModels / noFriends）。
    @try {
        id models = [self valueForKey:@"cellModels"];
        NSLog(@"[DYYY][share] cellModels=%@ class=%@",
              models, NSStringFromClass([models class]));

        if ([models isKindOfClass:[NSArray class]]) {
            NSArray *arr = (NSArray *)models;
            NSLog(@"[DYYY][share] 共 %lu 项", (unsigned long)arr.count);
            NSUInteger limit = MIN(arr.count, (NSUInteger)12);
            for (NSUInteger i = 0; i < limit; i++) {
                id item = arr[i];
                NSString *desc = @"";
                @try {
                    desc = [item description];
                } @catch (__unused NSException *e) {
                    desc = @"<desc 失败>";
                }
                if (desc.length > 260) desc = [desc substringToIndex:260];
                NSLog(@"[DYYY][share]   [%lu] %@ → %@", (unsigned long)i,
                      NSStringFromClass([item class]), desc);
            }
        }
    } @catch (__unused NSException *e) {
        NSLog(@"[DYYY][share] 读 cellModels 失败: %@", e.reason);
    }

    @try {
        id noFriends = [self valueForKey:@"noFriends"];
        NSLog(@"[DYYY][share] noFriends=%@", noFriends);
    } @catch (__unused NSException *e) {
    }

    return data;
}

- (double)sectionTotalHeight {
    double h = 0;
    @try {
        h = %orig;
    } @catch (__unused NSException *e) {
        h = 0;
    }

    // 「隐藏评论分享」：横栏 section 高度归零。
    //
    // 演进过程（都实测过）：
    //   ① 隐藏 cell → section 仍占 147pt，留白条；且干扰评论面板触摸链
    //   ② 只把高度归零 → 不留白条，但 cell 被压扁后头像溢出显示
    //   ③ 本版：高度归零 + 让 cell 内容层透明 + 裁剪，两者配合才干净
    //
    // 内容层处理放在 ShareCommentHorizontalSectionCell 的 layoutSubviews 里，
    // 因为这里只拿到高度，拿不到 cell 实例。
    if (DYYYGetBool(@"DYYYHideCommentShareToFriends")) {
        return 0;
    }

    NSLog(@"[DYYY][share] sectionTotalHeight=%.1f", h);
    return h;
}

%end

%end

// ===== 群聊进度条诊断 =====
//
// 现象：群聊聊天窗内视频拖动进度条时出现「异常进度条」。
// 从导出的视图树看，进度容器 AWEPlayInteractionProgressContainerView 里
// 除了主滑块 AWEFeedProgressSlider，还有一条 AWEProgressPreviewSlider，
// 它挂在一个 hidden=1 alpha=0 的浮层里（含缩略图 + 两个时间标签）。
//
// 本组只记录显隐/透明度变化（值真的变了才打），用来看拖动时到底哪层被点亮。
// 群聊「拖动时进度条上移」的探针挂在 DYYYProgressUnderlineFix.xm 里
// 已有的 AWEPlayInteractionProgressContainerView hook 上，
// 避免同一方法跨文件重复 %hook 造成符号冲突。
%hook AWEProgressPreviewSlider

- (void)setHidden:(BOOL)hidden {
    BOOL old = self.hidden;
    %orig;
    if (old != hidden) {
        NSLog(@"[DYYY][prog] PreviewSlider hidden %d → %d", old ? 1 : 0, hidden ? 1 : 0);
    }
}

- (void)setAlpha:(CGFloat)alpha {
    CGFloat old = self.alpha;
    %orig;
    if (fabs(old - alpha) > 0.01) {
        NSLog(@"[DYYY][prog] PreviewSlider alpha %.2f → %.2f", old, alpha);
    }
}

- (void)layoutSubviews {
    %orig;
    static CGRect lastFrame;
    CGRect f = self.frame;
    if (!CGRectEqualToRect(lastFrame, f)) {
        lastFrame = f;
        NSLog(@"[DYYY][prog] PreviewSlider frame=%@", NSStringFromCGRect(f));
    }
}

%end

// 评论分享横栏的控制器：cell 的 model 从这里流过去。
//
// ViewModel 的 cellModels 是 Swift 私有 stored property，KVC 读不到（返回 nil），
// 所以改从控制器这两个方法拿真实数据项：
//   sizeForItemAtIndex:model:collectionViewSize:
//   configCell:index:model:
%group DYYYCommentShareCellDiagGroup

%hook ShareCommentHorizontalSectionController

- (id)configCell:(id)cell index:(long long)index model:(id)model {
    @try {
        NSString *desc = @"";
        @try {
            desc = [model description];
        } @catch (__unused NSException *e) {
            desc = @"<desc 失败>";
        }
        if (desc.length > 260) desc = [desc substringToIndex:260];
        NSLog(@"[DYYY][share] configCell[%lld] cell=%@ model=%@ → %@",
              index, NSStringFromClass([cell class]),
              NSStringFromClass([model class]), desc);
    } @catch (__unused NSException *e) {
    }
    return %orig;
}

%end

%end

// 横栏真实 cell：
//   _TtC14AWEIMShareImplP33_DB14BB85C1CC09CCB67653826FB30C8028CommentHorizontalSectionCell
//
// 「隐藏评论分享」的两段配合：
//   ① ViewModel 的 sectionTotalHeight 返回 0  → 不留白条
//   ② 本 hook 让 cell 内容层透明 + 裁剪      → 压扁后头像不溢出
//
// 注意不能用 hidden：实测设 hidden 会干扰评论面板的触摸链，
// 返回时界面卡死只能点扳手。这里只改 alpha 与 clipsToBounds，不碰交互。
%group DYYYCommentShareCellHideGroup

%hook ShareCommentHorizontalSectionCell

- (void)layoutSubviews {
    %orig;

    if (DYYYGetBool(@"DYYYHideCommentShareToFriends")) {
        UIView *cellView = (UIView *)self;
        // 裁剪：高度被压到 0 时，子视图不会溢出来画头像
        cellView.clipsToBounds = YES;
        // 透明：即使有 1pt 残影也看不见
        cellView.alpha = 0;
    } else {
        UIView *cellView = (UIView *)self;
        if (cellView.alpha == 0) {
            cellView.alpha = 1;
        }
    }
}

%end

%end

%ctor {
    // 诊断浮层：启动早期一次性安装（hidden 待命），不抢焦点、不参与转场
    DYYYDiagnosticsOverlayInstall();
    [DYYYDiagnostics installUncaughtExceptionHandler];
    // 一次性设置迁移（幂等）：进度纵轴位置旧默认 -12.5 的语义已变，重置为 0。
    [DYYYSettingsHelper migrateLegacySettingsIfNeeded];
    // 41.1 优化：启动自检关键 hook 类存在性，改版失效时日志直接给出缺失类清单。
    // 注意：%ctor 执行时抖音自己的 ObjC 类可能尚未全部注册（dyld 尚未完成其初始化），
    // 立即检查会产生"类未找到"误报。延后到启动完成后执行，保证结果可信。
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                     [DYYYClassRegistry runStartupAudit];
                     // hook 健康度：期望值 = 编译期 hook 块内方法总数（见脚本统计）。
                     // 实际生效数靠运行时扫 _logos_method$ 前缀得到。
                     // 数字对不上说明「类在、但方法签名变了导致 hook 静默失效」。
                     // 41.3 行高钩点迁移后的净变化：VC 侧移除 3 个死钩点
                     // （fixedCellHeight / cellHeightAtIndex: / heightForRowAtIndexPath:），
                     // 滚动容器侧新增 2 个（fixedCellHeight / cellHeightAtIndex:），净 −1。
                     // 自动播放诊断探针新增 11 个钩点，其中 9 个落在审计表内的类上
                     // （AWEFeedIPhoneAutoPlayManager 4 个 + AWEFeedModuleService 3 个
                     //  + AWEFeedABTestServiceObjc 2 个）。
                     // AWEFeedKMPAutoPlayComponent 的 2 个不在审计表里、不计入。
                     // 738 + 9 = 747。探针组删除后要同步改回 738。
                     [DYYYClassRegistry setExpectedHookCount:747];
                     NSString *health = [DYYYClassRegistry hookHealthText];
                     NSLog(@"[DYYY][compat] %@", health);
                     // 状态自证日志：导出的日志首段即可确认实验档是否生效，
                     // 避免"拨了开关但代码没干活"与"没拨开关"两种情况混淆。
                     NSLog(@"[DYYY][fullscreen] 启动状态：全屏=%d 评论避让视频=%d 毛玻璃=%d",
                           DYYYGetBool(@"DYYYEnableFullScreen") ? 1 : 0,
                           DYYYGetBool(@"DYYYCommentAvoidVideo") ? 1 : 0,
                           DYYYGetBool(@"DYYYEnableCommentBlur") ? 1 : 0);
                   });

    Class fullscreenCommentClass = DYYYResolveSwiftClass("AWECommentPanelContainerSwiftImpl.CommentContainerInnerViewController",
                                                        "_TtC33AWECommentPanelContainerSwiftImpl35CommentContainerInnerViewController");
    if (fullscreenCommentClass && [fullscreenCommentClass isSubclassOfClass:[UIViewController class]]) {
        %init(DYYYFullscreenCommentGroup, AWECommentPanelContainerSwiftImpl_CommentContainerInnerViewController = fullscreenCommentClass);
    }
    // 41.1：外层面板类（首次打开评论区的实际入口）
    Class commentPanelClass = DYYYResolveSwiftClass("AWECommentPanelContainerSwiftImpl.CommentPanelViewController",
                                                    "_TtC33AWECommentPanelContainerSwiftImpl38CommentPanelViewController");
    if (commentPanelClass && [commentPanelClass isSubclassOfClass:[UIViewController class]]) {
        %init(DYYYFullscreenCommentPanelGroup, AWECommentPanelContainerSwiftImpl_CommentPanelViewController = commentPanelClass);
    }
    [[NSUserDefaults standardUserDefaults] registerDefaults:@{
        @"DYYYDisableFeedNowPlayingInfo" : @YES
    }];

    DYYYMigrateCombinedHDRModeIfNeeded();

    Class interactionBaseLabelClass = DYYYResolveSwiftClass("AWECommentSwiftBizUI.CommentInteractionBaseLabel",
                                                            "_TtC20AWECommentSwiftBizUI27CommentInteractionBaseLabel");
    if (interactionBaseLabelClass) {
        %init(DYYYCommentExactTimeGroup, AWECommentSwiftBizUI_CommentInteractionBaseLabel = interactionBaseLabelClass);
        // 同一个类再挂一组毛玻璃清理（评论具体时间与本组互不影响，各自 hook 不同方法）
        %init(DYYYCommentBlurLabelGroup, DYYYCommentBlurLabel = interactionBaseLabelClass);
    }

    // 评论分享横栏诊断：41.1 的数据源是 Swift 类，必须按运行时 mangled 名挂载。
    Class shareSectionVMClass = DYYYResolveSwiftClass("AWEIMShareImpl.ShareCommentHorizontalSectionViewModel",
                                                       "_TtC14AWEIMShareImpl38ShareCommentHorizontalSectionViewModel");
    if (shareSectionVMClass) {
        %init(DYYYCommentShareDiagGroup, ShareCommentHorizontalSectionViewModel = shareSectionVMClass);
    }

    // 控制器：cell 的 model 从这里过，能拿到真实数据项。
    Class shareSectionVCClass = DYYYResolveSwiftClass("AWEIMShareImpl.ShareCommentHorizontalSectionController",
                                                      "_TtC14AWEIMShareImpl39ShareCommentHorizontalSectionController");
    if (shareSectionVCClass) {
        %init(DYYYCommentShareCellDiagGroup, ShareCommentHorizontalSectionController = shareSectionVCClass);
    }

    // 横栏 cell：配合 sectionTotalHeight 归零，让内容层透明并裁剪。
    Class shareCellClass = objc_getClass("_TtC14AWEIMShareImplP33_DB14BB85C1CC09CCB67653826FB30C8028CommentHorizontalSectionCell");
    if (shareCellClass) {
        %init(DYYYCommentShareCellHideGroup, ShareCommentHorizontalSectionCell = shareCellClass);
    } else {
        NSLog(@"[DYYY][share] 未找到横栏 cell 类");
    }

    Class imMenuComponentClass = objc_getClass("AWEIMCustomMenuComponent");
    if (imMenuComponentClass) {
        SEL legacySelector = NSSelectorFromString(@"msg_showMenuForBubbleFrameInScreen:tapLocationInScreen:menuItemList:moreEmoticon:onCell:extra:");
        SEL tapLocationSelector = NSSelectorFromString(@"msg_showMenuForBubbleFrameInScreen:tapLocationInScreen:menuItemList:menuPanelOptions:moreEmoticon:onCell:extra:");
        SEL highLowSelector = NSSelectorFromString(@"msg_showMenuForBubbleFrameInScreen:highLocationInScreen:lowLocationInScreen:tryHighLocationFirst:menuItemList:menuPanelOptions:onCell:extra:");
        if (legacySelector && class_getInstanceMethod(imMenuComponentClass, legacySelector)) {
            %init(DYYYIMMenuLegacyGroup);
        }
        if (tapLocationSelector && class_getInstanceMethod(imMenuComponentClass, tapLocationSelector)) {
            %init(DYYYIMMenuTapLocationGroup);
        }
        if (highLowSelector && class_getInstanceMethod(imMenuComponentClass, highLowSelector)) {
            %init(DYYYIMMenuHighLowGroup);
        }
    }

    if (!DYYYGetBool(@"DYYYDisableSettingsGesture")) {
        %init(DYYYSettingsGesture);
    }
    if (DYYYGetBool(@"DYYYUserAgreementAccepted")) {
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
          Class wSwiftImpl = objc_getClass("AWECommentInputViewSwiftImpl.CommentInputContainerView");
          %init(CommentInputContainerView = wSwiftImpl);
        });
        BOOL isAutoPlayEnabled = DYYYGetBool(@"DYYYEnableAutoPlay");
        if (isAutoPlayEnabled) {
            %init(AutoPlay);
        }
        // 自动播放诊断探针：只读不改，与上面的开关无关。
        // 开关即使被关掉也照样挂，才能在"为什么没生效"时拿到配置原文。
        %init(DYYYAutoPlayProbeGroup);
        // 路线 A：追踪 isEnabled 的写入方。
        // Kotlin 类在 %ctor 时可能尚未注册，先试一次，失败则按秒重试。
        if (!DYYYAutoPlayInstallSetEnabledHook()) {
            DYYYAutoPlayScheduleSetEnabledHookRetry(0);
        }
        // 配置来源探针：41.4 下 AWEFeedABTestServiceObjc 方法表已清空，
        // 走运行时条件挂载，类或方法缺失时只记一条跳过原因。
        DYYYAutoPlayInstallABTestProbes();
        if (DYYYGetBool(@"DYYYForceDownloadEmotion") ||
            DYYYGetBool(@"DYYYForceDownloadCommentAudio") ||
            DYYYGetBool(@"DYYYForceDownloadCommentImage")) {
            %init(EnableStickerSaveMenu);
        }
        [DYYYFloatingButtonCoordinator reloadConfiguration];
        DYYYStartHideMessageAndMinePageHooks();
        DYYYStartExactInteractionCountHooks();


        // 各版本原生回调参数有差异，签名匹配时才接管锁速状态。
        Class speedClass = NSClassFromString(@"AWEPlayInteractionSpeedController");
        NSMethodSignature *changed = [speedClass instanceMethodSignatureForSelector:@selector(handleLongPressLockedDoubleSpeedChanged:gesture:)];
        NSMethodSignature *ended = [speedClass instanceMethodSignatureForSelector:@selector(handleLongPressLockedDoubleSpeedEnded:gesture:)];
        if (changed.numberOfArguments == 4 && ended.numberOfArguments == 4 &&
            strcmp(changed.methodReturnType, @encode(void)) == 0 && strcmp(ended.methodReturnType, @encode(void)) == 0 &&
            strcmp([changed getArgumentTypeAtIndex:2], @encode(CGPoint)) == 0 && strcmp([ended getArgumentTypeAtIndex:2], @encode(CGPoint)) == 0 &&
            [changed getArgumentTypeAtIndex:3][0] == '@' && [ended getArgumentTypeAtIndex:3][0] == '@') {
            %init(DYYYLongPressPointCallbacks);
        }
        NSMethodSignature *control = [speedClass instanceMethodSignatureForSelector:@selector(longPressSpeedControlDidChangeSpeed:)];
        NSMethodSignature *locked = [speedClass instanceMethodSignatureForSelector:@selector(isLockSpeed)];
        if (control.numberOfArguments == 3 && strcmp(control.methodReturnType, @encode(void)) == 0 &&
            [control getArgumentTypeAtIndex:2][0] == '@' && locked.numberOfArguments == 2 &&
            (locked.methodReturnType[0] == 'B' || locked.methodReturnType[0] == 'c')) {
            %init(DYYYLongPressControlCallback);
        }

        // 41.1：BDMultiContentContainer 模块重排，ImageContentView 只剩 mangled 形式
        // （_TtC23BDMultiContentContainer16ImageContentView），点号名已不可查。
        // 用 DYYYResolveSwiftClass 先点号后 mangled，两版通吃。
        Class imageContentClass = DYYYResolveSwiftClass("BDMultiContentContainer.ImageContentView",
                                                        "_TtC23BDMultiContentContainer16ImageContentView");
        if (imageContentClass) {
            %init(BDMultiContentImageViewGroup, BDMultiContentContainer_ImageContentView = imageContentClass);
        }

        // 41.1: CommentHeaderGeneralView/GoodsView 迁移到 AWECommentCommerceSwiftImpl 模块（mangled 名），旧模块点号名保留作回退
        Class commentHeaderGeneralClass = DYYYResolveSwiftClass("AWECommentPanelHeaderSwiftImpl.CommentHeaderGeneralView",
                                                                "_TtC27AWECommentCommerceSwiftImpl24CommentHeaderGeneralView");
        if (commentHeaderGeneralClass) {
            %init(CommentHeaderGeneralGroup, AWECommentPanelHeaderSwiftImpl_CommentHeaderGeneralView = commentHeaderGeneralClass);
        }

        Class commentHeaderGoodsClass = DYYYResolveSwiftClass("AWECommentPanelHeaderSwiftImpl.CommentHeaderGoodsView",
                                                              "_TtC27AWECommentCommerceSwiftImpl22CommentHeaderGoodsView");
        if (commentHeaderGoodsClass) {
            %init(CommentHeaderGoodsGroup, AWECommentPanelHeaderSwiftImpl_CommentHeaderGoodsView = commentHeaderGoodsClass);
        }
        Class commentHeaderTemplateClass = DYYYResolveSwiftClass("AWECommentPanelHeaderSwiftImpl.CommentHeaderTemplateAnchorView",
                                                                 "_TtC30AWECommentPanelHeaderSwiftImpl31CommentHeaderTemplateAnchorView");
        if (commentHeaderTemplateClass) {
            %init(CommentHeaderTemplateGroup, AWECommentPanelHeaderSwiftImpl_CommentHeaderTemplateAnchorView = commentHeaderTemplateClass);
        }

        Class tipsVCClass = objc_getClass("AWECommentPanelListSwiftImpl.CommentBottomTipsContainerViewController");
        if (tipsVCClass) {
            %init(CommentBottomTipsVCGroup, AWECommentPanelListSwiftImpl_CommentBottomTipsContainerViewController = tipsVCClass);
        }

        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        DYYYRemoveKeyboardObserver();
        dyyyKeyboardWillShowToken = [center addObserverForName:UIKeyboardWillShowNotification
                                                        object:nil
                                                         queue:[NSOperationQueue mainQueue]
                                                    usingBlock:^(NSNotification *notification) {
                                                      if (DYYYGetBool(@"DYYYHideKeyboardAI")) {
                                                          if (cachedHideView) {
                                                              for (UIView *subview in cachedHideView.subviews) {
                                                                  subview.hidden = YES;
                                                              }
                                                          } else {
                                                              for (UIWindow *window in [UIApplication sharedApplication].windows) {
                                                                  findTargetViewInView(window);
                                                                  if (cachedHideView)
                                                                      break;
                                                              }
                                                          }
                                                      }
                                                    }];
    }
}
