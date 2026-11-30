//
//  DYYYHooksFullscreen.xm
//  从 DYYY.xm 拆出：Fullscreen 域 16 个 hook 块。
//
//  这些块原本不依赖 DYYY.xm 的块外 static 状态，因此可以独立成文件。
//  搬出时按原顺序整块复制，内容未改。
//

#import "DYYYShared.h"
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

// 「隐藏头像及周边」：41.x 右侧头像不是一个视图，而是三层——
//   AWEPlayInteractionUserProfileContainerView（头像图 + 直播环 + 关注气泡，整块容器）
//   AWEPlayInteractionUserAvatarElement / ...AvatarOptElementElement（内部元素）
// 只隐藏其中一层会露出残留（比如直播环还在转）。这里三层一起处理：
// 容器层直接 hidden；元素层走各自的 setHide:（原生入口，会同时停掉内部动画）。
// setHide: 不一定在本类，先 respondsToSelector 再调，拿不到就退回 hidden。

static void DYYYHideInteractionElement(id element) {
    if (!element) return;
    if ([element respondsToSelector:@selector(setHide:)]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(element, @selector(setHide:), YES);
        return;
    }
    if ([element isKindOfClass:[UIView class]]) {
        ((UIView *)element).hidden = YES;
    }
}

%hook AWEPlayInteractionUserProfileContainerView
- (void)layoutSubviews {
    %orig;
    if (DYYYGetBool(@"DYYYHideAvatarButton")) {
        ((UIView *)self).hidden = YES;
    }
}
%end

%hook AWEPlayInteractionUserAvatarElement
- (void)layoutElementView {
    %orig;
    if (DYYYGetBool(@"DYYYHideAvatarButton")) {
        DYYYHideInteractionElement(self);
    }
}
%end

%hook AWEPlayInteractionUserAvatarElement
- (void)onFollowViewClicked:(UITapGestureRecognizer *)gesture {
    if (DYYYGetBool(@"DYYYFollowTips")) {
        // 获取用户信息
        AWEUserModel *author = nil;
        NSString *nickname = @"";
        NSString *signature = @"";
        NSString *avatarURL = @"";

        if ([self respondsToSelector:@selector(model)]) {
            id model = [self model];
            if ([model isKindOfClass:NSClassFromString(@"AWEAwemeModel")]) {
                author = [model valueForKey:@"author"];
            }
        }

        if (author) {
            // 获取昵称
            if ([author respondsToSelector:@selector(nickname)]) {
                nickname = [author valueForKey:@"nickname"] ?: @"";
            }

            // 获取签名
            if ([author respondsToSelector:@selector(signature)]) {
                signature = [author valueForKey:@"signature"] ?: @"";
            }

            // 获取头像URL
            if ([author respondsToSelector:@selector(avatarThumb)]) {
                AWEURLModel *avatarThumb = [author valueForKey:@"avatarThumb"];
                if (avatarThumb && avatarThumb.originURLList.count > 0) {
                    avatarURL = avatarThumb.originURLList.firstObject;
                }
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

%end

%hook AWEPlayInteractionUserAvatarFollowController
- (void)onFollowViewClicked:(UITapGestureRecognizer *)gesture {
    if (DYYYGetBool(@"DYYYFollowTips")) {
        // 获取用户信息
        AWEUserModel *author = nil;
        NSString *nickname = @"";
        NSString *signature = @"";
        NSString *avatarURL = @"";

        if ([self respondsToSelector:@selector(model)]) {
            id model = [self model];
            if ([model isKindOfClass:NSClassFromString(@"AWEAwemeModel")]) {
                author = [model valueForKey:@"author"];
            }
        }

        if (author) {
            // 获取昵称
            if ([author respondsToSelector:@selector(nickname)]) {
                nickname = [author valueForKey:@"nickname"] ?: @"";
            }

            // 获取签名
            if ([author respondsToSelector:@selector(signature)]) {
                signature = [author valueForKey:@"signature"] ?: @"";
            }

            // 获取头像URL
            if ([author respondsToSelector:@selector(avatarThumb)]) {
                AWEURLModel *avatarThumb = [author valueForKey:@"avatarThumb"];
                if (avatarThumb && avatarThumb.originURLList.count > 0) {
                    avatarURL = avatarThumb.originURLList.firstObject;
                }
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

%end

// 对齐测试对象：聊天页/详情页的进度容器交给抖音原生管理（它不 hook 这个类）。
// 原先在这里反复改子视图背景/状态，干扰了进度条原生让位，造成拖动上移回落（弹）。
// 清黑线由 DYYYProgressUnderlineFix.xm 独立负责；
// 清屏隐藏进度由 DYYYFloatClearButton 的周期定时器负责，均不依赖此 hook。

%hook AWEPlayInteractionProgressController

%new
- (void)dyyy_syncScheduleLabelsWithCurrentTime:(CGFloat)currentTime totalDuration:(CGFloat)totalDuration {
    [DYYYUtils syncScheduleLabelsFromOwner:self currentTime:currentTime totalDuration:totalDuration];
}

- (void)updateProgressSliderWithTime:(CGFloat)arg1 totalDuration:(CGFloat)arg2 {
    %orig;
    [self dyyy_syncScheduleLabelsWithCurrentTime:arg1 totalDuration:arg2];
}

%end

// 文案下移（DYYYDescriptionVerticalOffset）
//
// 类名演变：
//   41.0  AWEPlayInteractionDescriptionScrollView（容器本身就是 ScrollView）
//   41.1  该类已移除，文案改为 Element 体系装配：
//           AWEPlayInteractionDescriptionLabel
//             → UIView
//               → UIScrollView    ← 对这一层做 transform
//
// 该 hook 同时承担：文案下移 + 长按复制手势。
// 合并为一个 %hook 块（Logos 同组重复 %hook 同一个类会报 redefinition）。
%hook AWEPlayInteractionDescriptionLabel

static char kLongPressGestureKey;
static NSString *const kDYYYLongPressCopyEnabledKey = @"DYYYLongPressCopyTextEnabled";

- (void)didMoveToWindow {
    %orig;

    BOOL longPressCopyEnabled = DYYYGetBool(kDYYYLongPressCopyEnabledKey);

    if (![[NSUserDefaults standardUserDefaults] objectForKey:kDYYYLongPressCopyEnabledKey]) {
        longPressCopyEnabled = NO;
        [[NSUserDefaults standardUserDefaults] setBool:NO forKey:kDYYYLongPressCopyEnabledKey];
    }

    UIGestureRecognizer *existingGesture = objc_getAssociatedObject(self, &kLongPressGestureKey);
    if (existingGesture && !longPressCopyEnabled) {
        [self removeGestureRecognizer:existingGesture];
        objc_setAssociatedObject(self, &kLongPressGestureKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    if (longPressCopyEnabled && !objc_getAssociatedObject(self, &kLongPressGestureKey)) {
        UILongPressGestureRecognizer *highPriorityLongPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleHighPriorityLongPress:)];
        highPriorityLongPress.minimumPressDuration = 0.3;

        [self addGestureRecognizer:highPriorityLongPress];

        UIView *currentView = self;
        while (currentView.superview) {
            currentView = currentView.superview;

            for (UIGestureRecognizer *recognizer in currentView.gestureRecognizers) {
                if ([recognizer isKindOfClass:[UILongPressGestureRecognizer class]] || [recognizer isKindOfClass:[UIPinchGestureRecognizer class]]) {
                    [recognizer requireGestureRecognizerToFail:highPriorityLongPress];
                }
            }
        }

        objc_setAssociatedObject(self, &kLongPressGestureKey, highPriorityLongPress, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

%new
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    if ([gestureRecognizer.view isEqual:self] && [gestureRecognizer isKindOfClass:[UILongPressGestureRecognizer class]]) {
        return NO;
    }
    return YES;
}

%new
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    if ([gestureRecognizer.view isEqual:self] && [gestureRecognizer isKindOfClass:[UILongPressGestureRecognizer class]]) {
        return YES;
    }
    return NO;
}

%new
- (void)handleHighPriorityLongPress:(UILongPressGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer.state == UIGestureRecognizerStateBegan) {

        NSString *description = self.text;

        if (description.length > 0) {
            [[UIPasteboard generalPasteboard] setString:description];
            [DYYYToast showSuccessToastWithMessage:@"视频文案已复制"];
        }
    }
}

- (void)layoutSubviews {
    %orig;

    // 文案下移：41.1 起 Label 往上两层是真正的容器
    // （Label → UIView → UIScrollView），与旧版 ScrollView 类的相对位置一致。
    NSString *descriptionOffsetValue = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYDescriptionVerticalOffset"];
    if (descriptionOffsetValue.length > 0) {
        CGFloat verticalOffset = [descriptionOffsetValue floatValue];
        if (verticalOffset != 0) {
            UIView *containerView = self.superview.superview;
            if (containerView) {
                // 先归零再设值，避免多次 layout 叠加
                if (!CGAffineTransformIsIdentity(containerView.transform)) {
                    containerView.transform = CGAffineTransformIdentity;
                }
                containerView.transform = CGAffineTransformMakeTranslation(0, verticalOffset);
            }
        }
    }
    [DYYYFullscreenCoordinator layoutInformationLabel:self];
}

%end

%hook AWEPlayInteractionStrongifyShareContentView

- (void)layoutSubviews {
    %orig;
    if (DYYYGetBool(@"DYYYHideShareContentView")) {
        UIView *parentView = self.superview;
        if (parentView) {
            parentView.hidden = YES;
        } else {
            self.hidden = YES;
        }
    }
}

%end

%hook AWEPlayInteractionListenFeedView
- (void)layoutSubviews {
    %orig;

    if (DYYYGetBool(@"DYYYHideMusicButton")) {
        [self removeFromSuperview];
        return;
    }
}
%end


// 清黑线：互动层的进度容器里有一层深色垫层（drag/播放时出现）。
// 只挂这个类（首页/详情页视频的进度容器），只扫直接子视图、只认严格 UIView、
// 只按亮度判定，不动位置也不碰状态——不带清屏状态，避免干扰进度条原生让位。
%hook AWEPlayInteractionProgressContainerView

- (void)layoutSubviews {
    %orig;

    if (![[NSUserDefaults standardUserDefaults] boolForKey:@"DYYYEnableFullScreen"]) {
        return;
    }

    for (UIView *subview in self.subviews) {
        if (![subview isMemberOfClass:[UIView class]]) continue;
        UIColor *bg = subview.backgroundColor;
        if (!bg) continue;
        CGFloat h = 0, s = 0, v = 0, a = 0;
        if ([bg getHue:&h saturation:&s brightness:&v alpha:&a] && v < 0.2) {
            subview.backgroundColor = [UIColor clearColor];
        }
    }
}

%end
%hook AWEFeedDataSafeTableView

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
    if (DYYYGetBool(@"DYYYDiagEntryEnabled")) {
        NSLog(@"[DYYY][table] setFrame 顶高 %.1f → %.1f", CGRectGetHeight(frame), CGRectGetHeight(adjusted));
    }
    %orig(adjusted);
}

%end

%hook AWEPlayInteractionSearchAnchorView

- (void)layoutSubviews {
    if (DYYYGetBool(@"DYYYHideInteractionSearch")) {
        [self removeFromSuperview];
        return;
    }
    %orig;
}

%end

%hook AWEPlayInteractionTemplateButton
- (id)button {
	BOOL DYYYHideBottomInteraction = DYYYGetBool(@"DYYYHideBottomInteraction");
	if (DYYYHideBottomInteraction) {
		return nil;
	}
	return %orig;
}

- (void)setButton:(id)button {
	BOOL DYYYHideBottomInteraction = DYYYGetBool(@"DYYYHideBottomInteraction");
	if (DYYYHideBottomInteraction) {
		return;  // 不设置按钮
	}
	%orig;
}
%end

%hook AWEPlayInteractionLiveExtendGuideView
- (void)layoutSubviews {
    if (DYYYGetBool(@"DYYYHideLiveCapsuleView")) {
        [self removeFromSuperview];
        return;
    }
    %orig;
}
%end

%hook AWEFeedTableViewController

- (void)viewDidLayoutSubviews {
    [DYYYFullscreenCoordinator syncFeedTableHeight:self];
    %orig;
    [DYYYFullscreenCoordinator syncFeedTableHeight:self];
}

%end

%hook AWEPlayInteractionCommentPanelController
- (void)performCommentAction {
    [DYYYFullscreenCoordinator beginCommentInWindow:[DYYYUtils getActiveWindow]];
    %orig;
}
%end


#pragma mark - 诊断探针：谁把详情 cell 写成 843（#148，抓完即删）

// 现象：详情页列表里同一个 cell 滑到屏幕中央时高度从 926 塌成 843，
// 视觉上视频矮一截（错位）。诊断包只能看到快照，抓不到写入瞬间的来源。
//
// 本探针在 cell 的 setFrame: 里，只要高度落在 843 附近就打一条栈 +
// 表高/父高/屏幕高等上下文，用来定位是哪个方法把高度写成 843。
// 只诊断、不改值；受 DYYYDiagEntryEnabled 控制。

static char kDYYYCell843CountKey;

%hook AWEAwemeDetailTableViewCell

- (void)setFrame:(CGRect)frame {
    if (DYYYGetBool(@"DYYYDiagEntryEnabled")) {
        CGFloat h = CGRectGetHeight(frame);
        // 843 是「满屏 926 − 底栏 83」，1pt 容差
        if (fabs(h - 843.0) < 1.0) {
            NSNumber *count = objc_getAssociatedObject(self, &kDYYYCell843CountKey);
            NSInteger n = count.integerValue;
            // 每个 cell 最多打 3 条，避免刷屏
            if (n < 3) {
                objc_setAssociatedObject(self, &kDYYYCell843CountKey, @(n + 1),
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                UITableView *table = nil;
                for (UIView *v = self.superview; v; v = v.superview) {
                    if ([v isKindOfClass:[UITableView class]]) { table = (UITableView *)v; break; }
                }
                CGFloat tableH = table ? CGRectGetHeight(table.bounds) : -1;
                CGFloat superH = self.superview ? CGRectGetHeight(self.superview.bounds) : -1;
                CGFloat winH = CGRectGetHeight(self.window.bounds);
                NSArray<NSString *> *stack = [NSThread callStackSymbols];
                NSMutableString *out = [NSMutableString stringWithFormat:
                    @"[DYYY][cell843] #%ld h=%.1f y=%.1f 表高=%.1f 父高=%.1f 屏高=%.1f",
                    (long)(n + 1), h, CGRectGetMinY(frame), tableH, superH, winH];
                NSUInteger limit = MIN(stack.count, (NSUInteger)18);
                for (NSUInteger i = 1; i < limit; i++) {
                    NSRange r = [stack[i] rangeOfString:@"["];
                    NSString *tail = r.location != NSNotFound ? [stack[i] substringFromIndex:r.location] : stack[i];
                    [out appendFormat:@"\n    %@", tail];
                }
                NSLog(@"%@", out);
                [DYYYDiagnostics appendRuntimeLogLine:out];
            }
        }
    }
    %orig;
}

%end

// 全屏模式下隐藏「全屏适配静态模糊层」。
//
// 诊断包 di.zip 视图树显示：这两块模糊挂在视频播放器 TTPlayerView 内部，
// 不在 AWENormalModeTabBar 的子树里 —— 所以 DYYYFullscreenCoordinator 的
// 底栏清理逻辑（它只遍历底栏子树）根本扫不到，表现为「推荐页底栏模糊、
// 详情页透明」的差异（详情页播放器结构不同，没有这套模糊层）。
//
// 全屏本来就是要让内容铺满、底栏透明，这两块模糊属于反效果，直接隐藏。
%hook AWEAllScreenAdaptionStaticBlurView

- (void)layoutSubviews {
    %orig;
    // 这层同样挂在视频/底栏交界处，属于底栏背景的一部分，
    // 一并归「隐藏底栏背景」。
    if (DYYYGetBool(@"DYYYHideBottomBg")) {
        self.hidden = YES;
    }
}

// 临时诊断：记录谁在改 hidden，只打日志不改行为。
// 现象是顶栏/底栏毛玻璃偶发，怀疑抖音在布局之后又把 hidden 设回 NO。
- (void)setHidden:(BOOL)hidden {
    static NSInteger sCount = 0;
    if (sCount < 40) {
        sCount++;
        NSLog(@"[DYYY][blur-trace] AdaptionBlur setHidden(%d) size=%@ hideBottom=%@",
              hidden ? 1 : 0, NSStringFromCGRect(self.bounds),
              DYYYGetBool(@"DYYYHideBottomBg") ? @"ON" : @"OFF");
    }
    %orig(hidden);
}

%end

// 底栏毛玻璃：全屏时隐藏。
//
// 诊断包 200539 证据：AWENormalModeTabBarBlurView {{0,0},{428,83}} hidden=0，
// 就在底栏子树里，但 DYYYFullscreenCoordinator 的 backgroundOnly 判定不认它
// （它既不是 skinContainerView，类名也不含 Background，也不是 UIImageView），
// 于是 hidden 那一步被跳过，模糊一直留着 —— 表现为「偶发模糊」。
%hook AWENormalModeTabBarBlurView

- (void)layoutSubviews {
    %orig;
    // 这是底栏自己的毛玻璃，按「底栏管底栏」归「隐藏底栏背景」，
    // 不再跟着全屏开关走。
    if (DYYYGetBool(@"DYYYHideBottomBg")) {
        self.hidden = YES;
    }
}

// 临时诊断：同上，记录 hidden / alpha 的每一次改动。
- (void)setHidden:(BOOL)hidden {
    static NSInteger sCount = 0;
    if (sCount < 40) {
        sCount++;
        NSLog(@"[DYYY][blur-trace] TabBarBlur setHidden(%d) size=%@ hideBottom=%@",
              hidden ? 1 : 0, NSStringFromCGRect(self.bounds),
              DYYYGetBool(@"DYYYHideBottomBg") ? @"ON" : @"OFF");
    }
    %orig(hidden);
}

- (void)setAlpha:(CGFloat)alpha {
    static NSInteger sCount = 0;
    if (sCount < 20 && alpha < 0.99) {
        sCount++;
        NSLog(@"[DYYY][blur-trace] TabBarBlur setAlpha(%.2f) size=%@",
              alpha, NSStringFromCGRect(self.bounds));
    }
    %orig(alpha);
}

%end

