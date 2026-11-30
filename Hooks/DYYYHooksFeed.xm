//
//  DYYYHooksFeed.xm
//  从 DYYY.xm 拆出：Feed 域 18 个 hook 块。
//
//  这些块原本不依赖 DYYY.xm 的块外 static 状态，因此可以独立成文件。
//  搬出时按原顺序整块复制，内容未改。
//

#import "DYYYShared.h"
#import "DYYYGlassPlate.h"
#import "DYYYTargets.h"
#import <QuartzCore/QuartzCore.h>
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <float.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <syslog.h>
#import "AwemeHeaders.h"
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
#import "DYYYFullscreenCoordinator.h"
#import "DYYYCommentBlurCoordinator.h"
#import "DYYYFloatingButtonCoordinator.h"
#import "DYYYClassRegistry.h"
#import "DYYYDiagnosticsOverlay.h"

%hook AWEHPChannelInvisibleWaterMarkModel

- (BOOL)isEnter {
    return NO;
}

- (BOOL)isAppear {
    return NO;
}

%end

%hook AWEFeedChannelManager

- (void)reloadChannelWithChannelModels:(id)arg1 currentChannelIDList:(id)arg2 reloadType:(id)arg3 selectedChannelID:(id)arg4 {
    NSArray *channelModels = arg1;
    NSMutableArray *newChannelModels = [NSMutableArray array];
    NSArray *currentChannelIDList = arg2;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSMutableArray *newCurrentChannelIDList = [NSMutableArray arrayWithArray:currentChannelIDList];

    if (!arg1 || !arg2) {
        %orig(arg1, arg2, arg3, arg4);
        return;
    }

    if (![channelModels isKindOfClass:[NSArray class]] || ![currentChannelIDList isKindOfClass:[NSArray class]]) {
        %orig(arg1, arg2, arg3, arg4);
        return;
    }

    if (channelModels.count == 0) {
        %orig(arg1, arg2, arg3, arg4);
        return;
    }

    for (AWEHPTopTabItemModel *tabItemModel in channelModels) {
        NSString *channelID = tabItemModel.channelID;
        BOOL isHideChannel = NO;

        if ([channelID isEqualToString:@"homepage_hot_container"]) {
            isHideChannel = [defaults boolForKey:@"DYYYHideHotContainer"];
        } else if ([channelID isEqualToString:@"homepage_follow"]) {
            isHideChannel = [defaults boolForKey:@"DYYYHideFollow"];
        } else if ([channelID isEqualToString:@"homepage_mall"]) {
            isHideChannel = [defaults boolForKey:@"DYYYHideMall"];
        } else if ([channelID isEqualToString:@"homepage_nearby"]) {
            isHideChannel = [defaults boolForKey:@"DYYYHideNearby"];
        } else if ([channelID isEqualToString:@"homepage_groupon"]) {
            isHideChannel = [defaults boolForKey:@"DYYYHideGroupon"];
        } else if ([channelID isEqualToString:@"homepage_tablive"]) {
            isHideChannel = [defaults boolForKey:@"DYYYHideTabLive"];
        } else if ([channelID isEqualToString:@"homepage_pad_hot"]) {
            isHideChannel = [defaults boolForKey:@"DYYYHidePadHot"];
        } else if ([channelID isEqualToString:@"homepage_hangout"]) {
            isHideChannel = [defaults boolForKey:@"DYYYHideHangout"];
        } else if ([channelID isEqualToString:@"homepage_familiar"]) {
            isHideChannel = [defaults boolForKey:@"DYYYHideFriend"];
        } else if ([channelID isEqualToString:@"homepage_playlet_stream"]) {
            isHideChannel = [defaults boolForKey:@"DYYYHidePlaylet"];
        } else if ([channelID isEqualToString:@"homepage_pad_cinema"]) {
            isHideChannel = [defaults boolForKey:@"DYYYHideCinema"];
        } else if ([channelID isEqualToString:@"homepage_pad_kids_v2"]) {
            isHideChannel = [defaults boolForKey:@"DYYYHideKidsV2"];
        } else if ([channelID isEqualToString:@"homepage_pad_game"]) {
            isHideChannel = [defaults boolForKey:@"DYYYHideGame"];
        } else if ([channelID isEqualToString:@"homepage_mediumvideo"]) {
            isHideChannel = [defaults boolForKey:@"DYYYHideMediumVideo"];
        }

        if (!isHideChannel) {
            [newChannelModels addObject:tabItemModel];
        } else {
            [newCurrentChannelIDList removeObject:channelID];
        }
    }

    %orig(newChannelModels, newCurrentChannelIDList, arg3, arg4);
}

%end

// 隐藏顶栏红点。
//
// 定位依据（诊断包 181727 视图树）：
//   AWEHPTopTabItemBadgeContentView   46.67×44   ← 红点容器
//     └─ UIView (39.67, 12) 0×0
//          └─ DUXBadge (-1,-5) 8×8              ← 红点本体
//
// 原先误以为由 AWEFeedTopBarContainer 的 dotSceneStyle 控制，实测无效——
// 那是「频道 tab」的场景样式，与顶栏入口红点是两套东西。
// 这个容器只装红点，整体隐藏即可；每次 layout 都重设，防抖音覆盖。
%hook AWEHPTopTabItemBadgeContentView

- (void)layoutSubviews {
    %orig;
    if (DYYYGetBool(@"DYYYHideTopBarBadge")) {
        self.hidden = YES;
    }
}

%end

%hook AWEFeedTopBarContainer
- (void)didMoveToSuperview {
    %orig;
    applyTopBarTransparency(self);
}

- (void)layoutSubviews {
    %orig;
    // 液态玻璃：只铺顶栏这 44pt，不延伸到状态栏。幂等，不重复叠加。
    [DYYYGlassPlate syncGlassOnView:self
                             fromTop:YES
                           toggleKey:@"DYYYTopGlass"
                             blurKey:@"DYYYTopGlassBlur"
                             fillKey:@"DYYYTopGlassFill"
                        drivesTabBar:NO];
}
- (void)setAlpha:(CGFloat)alpha {
    NSString *transparentValue = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYTopBarTransparent"];
    if (transparentValue && transparentValue.length > 0) {
        CGFloat alphaValue = [transparentValue floatValue];
        if (alphaValue >= 0.0 && alphaValue <= 1.0) {
            CGFloat finalAlpha = (alphaValue < 0.011) ? 0.011 : alphaValue;
            %orig(finalAlpha);
        } else {
            %orig(1.0);
        }
    } else {
        %orig(1.0);
    }
}
%end

// 「显示进度时长」强制 alpha 的作用域限制：
//   只在首页 Feed（AWEFeedRootViewController / AWEFeedTableViewController）生效。
//   群聊视频（AWEAwemeIMDetailTableViewController）、直播、搜索等场景下，
//   抖音自己管理进度条显隐状态机；无条件强制 alpha=1.0 会破坏它，
//   表现为拖动进度条时出现异常进度条（41.1 实测）。
static BOOL DYYYIsInHomeFeedContext(UIView *view) {
    UIResponder *responder = view;
    while (responder) {
        if ([responder isKindOfClass:[UIViewController class]]) {
            NSString *cls = NSStringFromClass([responder class]);
            if ([cls containsString:@"AWEFeedRootViewController"] ||
                [cls containsString:@"AWEFeedTableViewController"]) {
                return YES;
            }
            if ([cls containsString:@"AWENormalModeTabBarController"]) {
                return NO;
            }
        }
        responder = responder.nextResponder;
    }
    return NO;
}

// 声明给编译器看。
// %new 方法只在 %hook 块内定义，没有 @interface 条目，编译器在 layoutSubviews
// 里调用时会报 no visible @interface declares the selector。
// 这里补一个 Category 声明（不实现），与 %new 的定义并存即可。
@interface AWEFeedProgressSlider (DYYYProgressMask)
- (void)dyyy_applyProgressSliderMasks;
@end

%hook AWEFeedProgressSlider

// 整条透明度 + 只显示已播轨道，都用 layer.mask 实现。
//
// 为什么不用 alpha / backgroundColor / hidden：
//   · setAlpha: 被抖音和我们自己的「强制显示」逻辑占用（见下面那个方法），写了会被覆盖
//   · 轨道颜色由 updateSliderFrame:...minColor:maxColor:... 每次更新时写入
//   · mask 是抖音不碰的地方，最稳
//
// 两个 mask 作用在不同图层，互不冲突：
//   self.layer.mask            → 整条进度条
//   sliderRightView.layer.mask → 未播放的那段轨道
%new
- (void)dyyy_applyProgressSliderMasks {
    // ① 整条透明度（设置项 0–100，缺省 100）
    CGFloat opacity = 1.0;
    NSString *opacityValue = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYProgressSliderOpacity"];
    if ([opacityValue isKindOfClass:NSString.class] && opacityValue.length > 0) {
        CGFloat percent = opacityValue.doubleValue;
        if (percent >= 0.0 && percent <= 100.0) {
            opacity = percent / 100.0;
        }
    }
    if (opacity < 0.999) {
        UIView *maskView = [[UIView alloc] initWithFrame:self.bounds];
        maskView.backgroundColor = [UIColor colorWithWhite:0.0 alpha:opacity];
        maskView.userInteractionEnabled = NO;
        self.layer.mask = maskView.layer;
    } else if (self.layer.mask) {
        self.layer.mask = nil;
    }

    // ② 只显示已播轨道：把未播放的那段底轨整体隐藏
    UIView *rightTrack = nil;
    if ([self respondsToSelector:@selector(sliderRightView)]) {
        rightTrack = self.sliderRightView;
    }
    if (!rightTrack) {
        return;
    }
    if (DYYYGetBool(@"DYYYProgressPlayedOnly")) {
        UIView *trackMask = [[UIView alloc] initWithFrame:rightTrack.bounds];
        trackMask.backgroundColor = [UIColor clearColor];   // alpha=0 → 整层不可见
        trackMask.userInteractionEnabled = NO;
        rightTrack.layer.mask = trackMask.layer;
    } else if (rightTrack.layer.mask) {
        rightTrack.layer.mask = nil;
    }
}

- (void)layoutSubviews {
    %orig;
    DYYYApplyFloatClearProgressStateToView(self);
    [self dyyy_applyProgressSliderMasks];
}


- (void)setAlpha:(CGFloat)alpha {
    if (DYYYGetBool(@"DYYYShowScheduleDisplay") && DYYYIsInHomeFeedContext(self)) {
        if (DYYYGetBool(@"DYYYHideVideoProgress")) {
            %orig(0);
        } else {
            %orig(1.0);
        }
    } else {
        %orig;
    }
}

%new
- (NSString *)dyyy_formatTimeFromSeconds:(CGFloat)seconds {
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

%new
- (CGFloat)dyyy_modelDurationInSeconds {
    id delegate = self.progressSliderDelegate;
    if (!delegate || ![delegate respondsToSelector:@selector(model)]) {
        return 0;
    }

    id model = [delegate valueForKey:@"model"];
    if (!model || ![model respondsToSelector:@selector(videoDuration)]) {
        return 0;
    }

    CGFloat videoDurationMs = [[model valueForKey:@"videoDuration"] doubleValue];
    if (videoDurationMs <= 0) {
        return 0;
    }
    return videoDurationMs / 1000.0;
}

%new
- (CGFloat)dyyy_scheduleVerticalOffset {
    // 与 DYYY.xm 的 dyyy_legacyScheduleVerticalOffset 保持同一语义（默认 0）。
    // 注：本方法当前无调用者，随进度标签实现合并后保留作备用。
    CGFloat verticalOffset = 0;
    NSString *offsetValueString = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYTimelineVerticalPosition"];
    if (offsetValueString.length > 0) {
        verticalOffset = [offsetValueString floatValue];
    }
    return verticalOffset;
}

%new
- (void)dyyy_removeScheduleLabels {
    UIView *parentView = self.superview;
    if (!parentView) {
        return;
    }
    [[parentView viewWithTag:10001] removeFromSuperview];
    [[parentView viewWithTag:10002] removeFromSuperview];
}

// setLimitUpperActionArea: 原先在这里 %new 了一个空实现，只为了在里面调进度标签刷新。
// 进度标签刷新已统一走 DYYY.xm → DYYYUtils.syncScheduleLabelsFromOwner:，
// 这个空壳不再需要（%new 方法里用 %orig 本身也是无效的）。

- (void)setHidden:(BOOL)hidden {
    %orig;
    BOOL hideVideoProgress = DYYYGetBool(@"DYYYHideVideoProgress");
    BOOL showScheduleDisplay = DYYYGetBool(@"DYYYShowScheduleDisplay");
    if (hideVideoProgress && showScheduleDisplay && !hidden) {
        self.alpha = 0;
    }
}

%end

%hook AWEFeedTabJumpGuideView

- (void)layoutSubviews {
    %orig;
    [self removeFromSuperview];
}

%end

%hook AWEFeedLiveMarkView
- (void)setHidden:(BOOL)hidden {
    if (DYYYGetBool(@"DYYYHideAvatarLive") || DYYYGetBool(@"DYYYHideAvatarButton")) {
        hidden = YES;
    }

    %orig(hidden);
}
%end

%hook AWESearchAnchorListModel

- (BOOL)hideWords {
    return DYYYGetBool(@"DYYYHideCommentViews");
}

%end

%hook AWEFeedUnfollowFamiliarFollowAndDislikeView
- (void)showUnfollowFamiliarView {
    if (DYYYGetBool(@"DYYYHideFamiliar")) {
        self.hidden = YES;
        return;
    }
    %orig;
}
%end

%hook AWEFeedLiveTabTopSelectionView
- (void)setHideTimer:(id)timer {
    if (DYYYGetBool(@"DYYYDisableAutoHideLive")) {
        timer = nil;
    }
    %orig(timer);
}
%end

%hook AWEHotSpotBlurView
- (void)layoutSubviews {
    if (DYYYGetBool(@"DYYYHideGradient")) {
        self.hidden = YES;
        return;
    }
    %orig;
}
%end

%hook AWEHotSearchInnerBottomView
- (void)layoutSubviews {
    if (DYYYGetBool(@"DYYYHideHotSearch")) {
        [self removeFromSuperview];
        return;
    }
    %orig;
}
%end

%hook AWEFeedRootViewController
- (BOOL)prefersStatusBarHidden {
    if (DYYYGetBool(@"DYYYHideStatusbar")) {
        return YES;
    }
    if (DYYYGetBool(@"DYYYHideStatusBarOnClear") && hideButton && hideButton.isElementsHidden) {
        return YES;
    }
    if (class_getInstanceMethod([self class], @selector(prefersStatusBarHidden)) != class_getInstanceMethod([%c(AWEFeedRootViewController) class], @selector(prefersStatusBarHidden))) {
        return %orig;
    }
    return NO;
}
%end

%hook AWESearchEntranceView

- (void)layoutSubviews {

    if (DYYYGetBool(@"DYYYHideSearchEntrance")) {
        self.hidden = YES;
        return;
    }
    if ([[NSUserDefaults standardUserDefaults] boolForKey:@"DYYYHideSearchEntranceIndicator"]) {
        static char kDYSearchIndicatorKey;
        NSArray *indicatorViews = objc_getAssociatedObject(self, &kDYSearchIndicatorKey);
        if (!indicatorViews) {
            NSMutableArray *tmp = [NSMutableArray array];
            for (UIView *subviews in self.subviews) {
                if ([subviews isKindOfClass:%c(UIImageView)] && [NSStringFromClass([((UIImageView *)subviews).image class]) isEqualToString:@"_UIResizableImage"]) {
                    [tmp addObject:subviews];
                }
            }
            indicatorViews = [tmp copy];
            objc_setAssociatedObject(self, &kDYSearchIndicatorKey, indicatorViews, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }

        for (UIImageView *imgView in indicatorViews) {
            imgView.hidden = YES;
        }
    }

    %orig;
}

%end

%hook AWEFeedLiveTabRevisitControlView

- (void)layoutSubviews {
    %orig;

    if (DYYYGetBool(@"DYYYHideLiveDiscovery")) {
        self.hidden = YES;
        return;
    }
}
%end

%hook AWEFeedMultiTabSelectedContainerView

- (void)layoutSubviews {
    %orig;
    if (DYYYGetBool(@"DYYYHideTopBarLine")) {
        self.hidden = YES;
    }
}

%end

%hook AWEHotSpotListModel

- (BOOL)disableDisplay {
	BOOL DYYYHideHotspot = DYYYGetBool(@"DYYYHideHotspot");
	if (DYYYHideHotspot) {
		return YES;
	}
	return %orig;
}

- (BOOL)disableDisplayInner {
	BOOL DYYYHideHotspot = DYYYGetBool(@"DYYYHideHotspot");
	if (DYYYHideHotspot) {
		return YES;
	}
	return %orig;
}

- (NSString *)hotSpotTipTitleHeader {
	BOOL DYYYHideHotspot = DYYYGetBool(@"DYYYHideHotspot");
	if (DYYYHideHotspot) {
		return @"";
	}
	return %orig;
}

- (NSString *)hotSpotTipTitle {
	BOOL DYYYHideHotspot = DYYYGetBool(@"DYYYHideHotspot");
	if (DYYYHideHotspot) {
		return @"";
	}
	return %orig;
}

- (NSString *)hotSpotTipTitleFooter {
	BOOL DYYYHideHotspot = DYYYGetBool(@"DYYYHideHotspot");
	if (DYYYHideHotspot) {
		return @"";
	}
	return %orig;
}

- (NSString *)hotInfoWord {
	BOOL DYYYHideHotspot = DYYYGetBool(@"DYYYHideHotspot");
	if (DYYYHideHotspot) {
		return @"";
	}
	return %orig;
}

- (NSString *)i18NTipTitle {
	BOOL DYYYHideHotspot = DYYYGetBool(@"DYYYHideHotspot");
	if (DYYYHideHotspot) {
		return @"";
	}
	return %orig;
}

- (NSString *)tipSchema {
	BOOL DYYYHideHotspot = DYYYGetBool(@"DYYYHideHotspot");
	if (DYYYHideHotspot) {
		return nil;
	}
	return %orig;
}

- (NSDictionary *)extraDictionary {
	BOOL DYYYHideHotspot = DYYYGetBool(@"DYYYHideHotspot");
	if (DYYYHideHotspot) {
		return @{};
	}
	return %orig;
}

- (NSDictionary *)relativityExtra {
	BOOL DYYYHideHotspot = DYYYGetBool(@"DYYYHideHotspot");
	if (DYYYHideHotspot) {
		return @{};
	}
	return %orig;
}

%end

%hook AWEFeedCommentConfigModel
- (void)setCommentInputConfigText:(NSString *)text {
    NSString *customText = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYCommentContent"];
    if (customText && customText.length > 0) {
        text = customText;
    }
    %orig(text);
}
%end

%hook AWEFeedViewCell
- (void)layoutSubviews {
    if (hideButton && hideButton.isElementsHidden) {
        [hideButton hideUIElements];
    }
    %orig;
}

- (void)setModel:(id)model {
    if (hideButton && hideButton.isElementsHidden) {
        [hideButton hideUIElements];
    }
    %orig;
}

// 41.2.0：AWEFeedViewCell 的模型入口改为 configWithModel:，
// 旧 setModel: 不再被调用（保留兼容旧版）。清屏状态重挂两个入口都覆盖。
- (void)configWithModel:(id)model {
    if (hideButton && hideButton.isElementsHidden) {
        [hideButton hideUIElements];
    }
    %orig;
}
%end

// ============================================================
// 液态玻璃：评论输入栏 与 个人页顶栏
// ============================================================
// 挂点来自诊断包 101150（评论页）和 101214 / 101305（两个主页）：
//   评论输入栏   CommentInputContainerView  {0,844},{428,82}
//   个人页顶栏   AWEProfileNavigationPlatformV2ContainerView {0,0},{428,44}
//
// 「别人主页」和「我的主页」用的是同一个类，所以只挂一处、只给一个开关，
// 不做两个开关管同一个视图（那样会出现开着 A 却关掉 B 的拧巴状态）。
//
// Dual 那个容器也在页面上（{0,47},{428,44}），但它是双栏布局的副容器，
// 主容器已经覆盖了整个导航区，挂两个会导致玻璃叠两层，所以只挂主容器。

// 评论输入栏是 Swift 类，真实运行名带 mangled 前缀：
//   _TtC28AWECommentInputViewSwiftImpl25CommentInputContainerView
// %hook 只能写编译期类名，这里是运行时查类再挂方法。
void DYYYInstallCommentInputGlassHook(void) {
    Class commentInputClass = objc_getClass("_TtC28AWECommentInputViewSwiftImpl25CommentInputContainerView");
    if (!commentInputClass) {
        NSLog(@"[DYYY][glass] 评论输入栏类未找到，跳过挂载");
        return;
    }
    SEL layoutSel = @selector(layoutSubviews);
    Method original = class_getInstanceMethod(commentInputClass, layoutSel);
    if (!original) {
        NSLog(@"[DYYY][glass] 评论输入栏没有 layoutSubviews，跳过挂载");
        return;
    }
    IMP originalIMP = method_getImplementation(original);
    void (^block)(id) = ^(id self) {
        ((void (*)(id, SEL))originalIMP)(self, layoutSel);
        UIView *view = (UIView *)self;
        [DYYYGlassPlate syncGlassOnView:view
                                 fromTop:NO
                               toggleKey:@"DYYYCommentInputGlass"
                                 blurKey:@"DYYYCommentInputGlassBlur"
                                 fillKey:@"DYYYCommentInputGlassFill"
                            drivesTabBar:NO];
    };
    IMP newIMP = imp_implementationWithBlock(block);
    method_setImplementation(original, newIMP);
    NSLog(@"[DYYY][glass] 评论输入栏玻璃已挂载");
}

%hook AWEProfileNavigationPlatformV2ContainerView
- (void)layoutSubviews {
    %orig;
    [DYYYGlassPlate syncGlassOnView:self
                             fromTop:YES
                           toggleKey:@"DYYYProfileTopGlass"
                             blurKey:@"DYYYProfileTopGlassBlur"
                             fillKey:@"DYYYProfileTopGlassFill"
                        drivesTabBar:NO];
}
%end

