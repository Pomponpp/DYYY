//
//  DYYYGlassPlate.m
//

#import "DYYYGlassPlate.h"
#import "DYYYGlassArtwork.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

// 贴图横向不拉伸区（pt）：Rim 左右各 32，Shadow 左右各 54。
static const CGFloat kDYYYGlassRimCap = 32.0;
static const CGFloat kDYYYGlassShadowCap = 54.0;

// 贴图设计高度（pt）：@3x 的 192/3 = 64，324/3 = 108。
static const CGFloat kDYYYGlassRimDesignHeight = 64.0;
static const CGFloat kDYYYGlassShadowDesignHeight = 108.0;

// 基准高度：低于它时贴图内边距按比例收紧。
static const CGFloat kDYYYGlassReferenceHeight = 60.0;

static UIImage *DYYYGlassImageFromBase64(const char *base64, CGFloat cap) {
    if (!base64) return nil;
    NSString *encoded = [NSString stringWithUTF8String:base64];
    if (encoded.length == 0) return nil;
    NSData *data = [[NSData alloc] initWithBase64EncodedString:encoded
                                                      options:NSDataBase64DecodingIgnoreUnknownCharacters];
    if (data.length == 0) return nil;
    UIImage *image = [UIImage imageWithData:data scale:3];
    if (!image) return nil;
    return [image resizableImageWithCapInsets:UIEdgeInsetsMake(0, cap, 0, cap)
                                 resizingMode:UIImageResizingModeStretch];
}

BOOL DYYYGlassTabBarMinimized = NO;
NSUInteger DYYYGlassTabBarButtonCount = 0;

// —— 底栏几何：与行为对照完全同源 ——

// 胶囊高度上限、左右边距、每个按钮的基准宽度
static const CGFloat kDYYYGlassCapsuleMaxHeight = 56.0;
static const CGFloat kDYYYGlassCapsuleSideInset = 18.0;
static const CGFloat kDYYYGlassButtonBaseWidth = 84.0;
static const CGFloat kDYYYGlassCapsulePadding = 6.0;
static const CGFloat kDYYYGlassButtonVerticalInset = 3.0;
static const CGFloat kDYYYGlassSafeBottomReserve = 8.0;

static CGFloat DYYYGlassCapsuleHeight(CGRect barBounds) {
    return MIN(kDYYYGlassCapsuleMaxHeight, MAX(0.0, CGRectGetHeight(barBounds) - 2.0));
}

static CGFloat DYYYGlassCapsuleTop(CGRect barBounds, UIEdgeInsets safeInsets, CGFloat height) {
    CGFloat barHeight = CGRectGetHeight(barBounds);
    CGFloat safeBottom = safeInsets.bottom;
    CGFloat top = safeBottom > 0 ? barHeight - MAX(0.0, safeBottom - kDYYYGlassSafeBottomReserve) - height
                                 : barHeight - height;
    return MAX(2.0, top);
}

// 展开时的完整宽度：跟着按钮数量走，被可用宽度卡住
static CGFloat DYYYGlassCapsuleFullWidth(CGRect barBounds, CGFloat height, NSUInteger buttonCount) {
    CGFloat barWidth = CGRectGetWidth(barBounds);
    CGFloat maxWidth = MAX(0.0, barWidth - 2.0 * kDYYYGlassCapsuleSideInset);
    if (buttonCount == 0) return height;
    return MIN(maxWidth, MAX(height, buttonCount * kDYYYGlassButtonBaseWidth + kDYYYGlassCapsulePadding));
}

CGRect DYYYGlassCapsuleFrame(CGRect barBounds, UIEdgeInsets safeInsets, NSUInteger buttonCount, BOOL minimized) {
    CGFloat height = DYYYGlassCapsuleHeight(barBounds);
    CGFloat top = DYYYGlassCapsuleTop(barBounds, safeInsets, height);
    CGFloat fullWidth = DYYYGlassCapsuleFullWidth(barBounds, height, buttonCount);
    CGFloat width = minimized ? height : fullWidth;
    return CGRectMake(kDYYYGlassCapsuleSideInset, top, width, height);
}

CGRect DYYYGlassButtonFrame(CGRect barBounds, UIEdgeInsets safeInsets, NSUInteger buttonCount, NSUInteger index, BOOL minimized) {
    CGFloat height = DYYYGlassCapsuleHeight(barBounds);
    CGFloat top = DYYYGlassCapsuleTop(barBounds, safeInsets, height);
    CGFloat fullWidth = DYYYGlassCapsuleFullWidth(barBounds, height, buttonCount);
    CGFloat innerHeight = height - 2.0 * kDYYYGlassButtonVerticalInset;

    if (minimized || buttonCount == 0) {
        // 收起：全部叠在胶囊内，尺寸等于胶囊内高
        return CGRectMake(kDYYYGlassCapsuleSideInset,
                          top + kDYYYGlassButtonVerticalInset,
                          height,
                          innerHeight);
    }

    CGFloat width = MIN(kDYYYGlassButtonBaseWidth,
                        MAX(0.0, (fullWidth - kDYYYGlassCapsulePadding) / (CGFloat)buttonCount));
    CGFloat step = buttonCount > 1 ? (fullWidth - kDYYYGlassCapsulePadding - width) / (CGFloat)(buttonCount - 1) : 0.0;
    return CGRectMake(kDYYYGlassCapsuleSideInset + kDYYYGlassButtonVerticalInset + (CGFloat)index * step,
                      top + kDYYYGlassButtonVerticalInset,
                      width,
                      innerHeight);
}

// 用关联对象把玻璃层绑在宿主上，避免重复叠加。
static const void *kDYYYGlassPlateKey = &kDYYYGlassPlateKey;

@implementation DYYYGlassPlate {
    UIVisualEffectView *_blur;
    UIViewPropertyAnimator *_blurAnimator;
    UIView *_fillView;
    UIImageView *_shadowView;
    UIImageView *_rimView;
    BOOL _fromTop;
    BOOL _blurNeedsRebuild;
    BOOL _blurSyncScheduled;
    CGSize _lastArtworkSize;
    __weak UIScrollView *_trackedScrollView;
    CGFloat _lastScrollY;
    // _drivesTabBar 由 @synthesize 生成，不在这里重复声明
}

@synthesize drivesTabBar = _drivesTabBar;

+ (void)syncGlassOnView:(UIView *)host
                fromTop:(BOOL)fromTop
              toggleKey:(NSString *)toggleKey
                blurKey:(NSString *)blurKey
                fillKey:(NSString *)fillKey
           drivesTabBar:(BOOL)drivesTabBar {
    if (!host) return;

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];

    // 总开关优先：禁用液态玻璃时，所有区域一律按「未开启」处理。
    if ([defaults boolForKey:@"DYYYDisableGlass"]) {
        DYYYGlassPlate *existing = objc_getAssociatedObject(host, kDYYYGlassPlateKey);
        if (existing) {
            [existing removeFromSuperview];
            objc_setAssociatedObject(host, kDYYYGlassPlateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }

    BOOL enabled = toggleKey.length > 0 && [defaults boolForKey:toggleKey];
    DYYYGlassPlate *plate = objc_getAssociatedObject(host, kDYYYGlassPlateKey);

    if (!enabled) {
        if (plate) {
            [plate removeFromSuperview];
            objc_setAssociatedObject(host, kDYYYGlassPlateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }

    // 底栏用「胶囊条」，不是铺满整个 bar：
    //   高度 = MIN(56, barHeight - 2)，比 bar 矮一截
    //   左右各留 18pt，y 贴底并避开安全区
    // 顶栏暂时按整条处理（按钮级圆形玻璃后续再补）。
    CGRect plateFrame = host.bounds;
    if (!fromTop) {
        // 与底栏 hook 共用同一套几何：宽度跟着按钮数量走，
        // 收起时收到 height 成圆，展开时按 count * 84 + 6 计算。
        plateFrame = DYYYGlassCapsuleFrame(host.bounds,
                                           host.safeAreaInsets,
                                           DYYYGlassTabBarButtonCount,
                                           DYYYGlassTabBarMinimized);
    }

    if (!plate || plate.superview != host) {
        if (plate) [plate removeFromSuperview];
        // 宿主若开了 clipsToBounds，描边与阴影会被裁掉，这里先关掉。
        if (host.clipsToBounds) host.clipsToBounds = NO;
        plate = [[DYYYGlassPlate alloc] initWithFrame:plateFrame fromTop:fromTop];
        plate.drivesTabBar = drivesTabBar;
        NSUInteger insertIndex = MIN(1, host.subviews.count);
        [host insertSubview:plate atIndex:insertIndex];
        objc_setAssociatedObject(host, kDYYYGlassPlateKey, plate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        plate.drivesTabBar = drivesTabBar;
        if (!CGRectEqualToRect(plate.frame, plateFrame)) {
            plate.frame = plateFrame;
        }
    }

    // 默认值取行为对照的设定：模糊 60、填充 0。
    // 用 objectForKey 判断是否设置过——否则用户主动设 0 会被当成「未设置」改回默认。
    id storedBlur = blurKey.length > 0 ? [defaults objectForKey:blurKey] : nil;
    NSInteger blurPercent = storedBlur ? [storedBlur integerValue] : 60;
    plate.blurPercent = MIN(100, MAX(0, blurPercent)) / 100.0;

    id storedFill = fillKey.length > 0 ? [defaults objectForKey:fillKey] : nil;
    NSInteger fillPercent = storedFill ? [storedFill integerValue] : 0;
    plate.fillPercent = MIN(100, MAX(0, fillPercent)) / 100.0;

    // 绑定内容滚动视图（只在这一处做，绑定失效时才重新查找）。
    if (host.window && ![plate hasLiveScrollViewInWindow:host.window]) {
        [plate attachToScrollView:DYYYGlassFindScrollView(host.window)];
    }

    [plate refreshAppearance];
}

#pragma mark - 生命周期

- (instancetype)initWithFrame:(CGRect)frame fromTop:(BOOL)fromTop {
    if ((self = [super initWithFrame:frame])) {
        _fromTop = fromTop;
        _blurPercent = 0.85;
        _fillPercent = 0.0;
        _plateAlpha = 1.0;
        _cornerRadius = -1.0;
        self.userInteractionEnabled = NO;
        self.clipsToBounds = NO;
        self.backgroundColor = UIColor.clearColor;

        UIVisualEffectView *blurView = [[UIVisualEffectView alloc] initWithEffect:nil];
        blurView.layer.cornerCurve = kCACornerCurveContinuous;
        blurView.clipsToBounds = YES;
        blurView.userInteractionEnabled = NO;
        _blur = blurView;
        [self addSubview:_blur];

        _fillView = [UIView new];
        _fillView.userInteractionEnabled = NO;
        [self addSubview:_fillView];

        _shadowView = [[UIImageView alloc] initWithImage:DYYYGlassImageFromBase64(kDYYYShadowPNGBase64, kDYYYGlassShadowCap)];
        _shadowView.userInteractionEnabled = NO;
        [self addSubview:_shadowView];

        _rimView = [[UIImageView alloc] initWithImage:DYYYGlassImageFromBase64(kDYYYRimPNGBase64, kDYYYGlassRimCap)];
        _rimView.userInteractionEnabled = NO;
        [self addSubview:_rimView];

        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(appWillEnterForeground:)
                                                   name:UIApplicationWillEnterForegroundNotification
                                                 object:nil];
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    if (_trackedScrollView) {
        @try {
            [_trackedScrollView removeObserver:self forKeyPath:@"contentOffset"];
        } @catch (__unused NSException *exception) {
        }
    }
    [_blurAnimator stopAnimation:YES];
    _blurAnimator = nil;
}

- (void)appWillEnterForeground:(NSNotification *)note {
    _blurNeedsRebuild = YES;
    [self refreshAppearance];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) {
        // 视图进窗口后异步重建动画器：不在布局/转场动画栈内同步操作
        // UIViewPropertyAnimator，避免它的暂停态劫持上层转场动画。
        _blurNeedsRebuild = YES;
        [self refreshAppearance];
    }
}

#pragma mark - 属性

- (BOOL)drivesTabBar {
    return _drivesTabBar;
}

- (void)setDrivesTabBar:(BOOL)drivesTabBar {
    _drivesTabBar = drivesTabBar;
}

- (void)setBlurPercent:(CGFloat)blurPercent {
    CGFloat clamped = MIN(1.0, MAX(0.0, blurPercent));
    if (fabs(_blurPercent - clamped) < 0.001) return;
    _blurPercent = clamped;
    [self refreshAppearance];
}

- (void)setFillPercent:(CGFloat)fillPercent {
    CGFloat clamped = MIN(1.0, MAX(0.0, fillPercent));
    if (fabs(_fillPercent - clamped) < 0.001) return;
    _fillPercent = clamped;
    [self refreshAppearance];
}

- (void)setPlateAlpha:(CGFloat)plateAlpha {
    CGFloat clamped = MIN(1.0, MAX(0.0, plateAlpha));
    if (fabs(_plateAlpha - clamped) < 0.001) return;
    _plateAlpha = clamped;
    // 只影响整体可见度，不重建模糊（重建会掉帧）。
    self.alpha = clamped;

    // 模糊跟着淡：alpha 低时模糊也弱，避免"玻璃没了但底下还是糊的"。
    // 用 0.5~1.0 区间，不完全关掉，观感更连贯。
    if (_blurAnimator && _blurAnimator.state != UIViewAnimatingStateStopped) {
        CGFloat target = _blurPercent * (0.5 + 0.5 * clamped);
        if (fabs(_blurAnimator.fractionComplete - target) > 0.002) {
            _blurAnimator.fractionComplete = target;
        }
    }
}

- (void)setCornerRadius:(CGFloat)cornerRadius {
    _cornerRadius = cornerRadius;
    [self refreshAppearance];
}

#pragma mark - 模糊

#pragma mark - 滚动视图查找

// 从窗口里找面积最大的、可垂直滚动的列表作为驱动源。
// 只在绑定失效时调用，不在每帧布局里跑。
static UIScrollView *DYYYGlassFindScrollView(UIWindow *window) {
    UIView *root = window.rootViewController.view ?: window;
    if (!root) return nil;

    UIScrollView *best = nil;
    CGFloat bestArea = 0;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    NSUInteger guard = 0;

    while (queue.count > 0 && guard < 3000) {
        guard++;
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];

        if ([view isKindOfClass:UIScrollView.class]) {
            UIScrollView *scrollView = (UIScrollView *)view;
            CGFloat viewportH = CGRectGetHeight(scrollView.bounds);
            BOOL vertical = scrollView.contentSize.height > viewportH + 20.0;
            if (vertical && viewportH > 200.0 && scrollView.alpha > 0.01 && !scrollView.hidden) {
                CGFloat area = CGRectGetWidth(scrollView.bounds) * viewportH;
                if (area > bestArea) {
                    bestArea = area;
                    best = scrollView;
                }
            }
        }
        [queue addObjectsFromArray:view.subviews];
    }
    return best;
}

- (BOOL)hasLiveScrollViewInWindow:(UIWindow *)window {
    return _trackedScrollView != nil && _trackedScrollView.window == window;
}

#pragma mark - 滚动驱动

- (void)attachToScrollView:(UIScrollView *)scrollView {
    if (_trackedScrollView == scrollView) return;
    if (_trackedScrollView) {
        @try {
            [_trackedScrollView removeObserver:self forKeyPath:@"contentOffset"];
        } @catch (__unused NSException *exception) {
        }
    }
    _trackedScrollView = scrollView;
    _lastScrollY = 0;
    if (!scrollView) return;
    [scrollView addObserver:self forKeyPath:@"contentOffset" options:NSKeyValueObservingOptionNew context:NULL];
    [self updateScrollDrivenState];
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change
                       context:(void *)context {
    if (object == _trackedScrollView && [keyPath isEqualToString:@"contentOffset"]) {
        [self updateScrollDrivenState];
    }
    // 不调 super：本类只注册这一个 KVO，NSObject 的默认实现会抛异常。
}

// 一次滚动回调里同时算两件事：
//   ① 玻璃可见度（距顶/距底 16pt 内从 0 淡到 1）
//   ② 底栏收起状态（上滑收起、回到顶部或下滑展开）
- (void)updateScrollDrivenState {
    if (![NSThread isMainThread]) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
          [weakSelf updateScrollDrivenState];
        });
        return;
    }

    UIScrollView *list = _trackedScrollView;
    if (!list || !list.window) {
        self.plateAlpha = 1.0;
        return;
    }

    CGFloat insetTop = list.adjustedContentInset.top;
    CGFloat insetBottom = list.adjustedContentInset.bottom;
    CGFloat offsetY = list.contentOffset.y;
    CGFloat viewportH = CGRectGetHeight(list.bounds);

    CGFloat distance;
    if (_fromTop) {
        distance = offsetY + insetTop;
    } else {
        distance = list.contentSize.height + insetBottom - viewportH - offsetY;
    }

    CGFloat alpha = MIN(1.0, MAX(0.0, (distance - 0.5) / 16.0));
    self.plateAlpha = alpha;

    // 收起判定只由底栏那一层驱动：
    // 评论输入栏同样是 fromTop:NO，但它不该改底栏状态，所以靠 drivesTabBar 拦住。
    if (!_drivesTabBar) return;

    CGFloat currentY = offsetY + insetTop;
    CGFloat delta = currentY - _lastScrollY;
    _lastScrollY = currentY;

    // 内容长度突变（切频道/首屏加载）时不要判定方向
    if (fabs(delta) > 200.0) return;

    BOOL minimized = DYYYGlassTabBarMinimized;
    if (delta > 8.0 && currentY > 40.0) {
        minimized = YES;
    } else if (delta < -8.0 || currentY <= 40.0) {
        minimized = NO;
    }

    if (minimized != DYYYGlassTabBarMinimized) {
        DYYYGlassTabBarMinimized = minimized;
        UIView *host = self.superview;
        if (host) [host setNeedsLayout];
    }
}

- (void)scheduleBlurSync {
    if (_blurSyncScheduled || !self.window) return;
    _blurSyncScheduled = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
      __strong typeof(self) strongSelf = weakSelf;
      if (!strongSelf) return;
      strongSelf->_blurSyncScheduled = NO;
      if (!strongSelf.window) return;
      // 转场进行中时等它结束再同步，避免动画器进入暂停态干扰转场。
      UIViewController *root = strongSelf.window.rootViewController;
      id<UIViewControllerTransitionCoordinator> coordinator = root.transitionCoordinator;
      if (coordinator) {
          [coordinator animateAlongsideTransition:nil
                                       completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
                                         [strongSelf scheduleBlurSync];
                                       }];
          return;
      }
      [strongSelf applyBlurFractionNow];
    });
}

- (void)applyBlurFractionNow {
    if (!self.window) return;

    BOOL reduceTransparency = UIAccessibilityIsReduceTransparencyEnabled();
    CGFloat fraction = reduceTransparency ? 0.0 : _blurPercent;
    _blur.hidden = (reduceTransparency || fraction <= 0.001);

    if (reduceTransparency || fraction <= 0.001) {
        if (_blurAnimator) {
            [_blurAnimator stopAnimation:YES];
            _blurAnimator = nil;
        }
        _blur.effect = nil;
        _blurNeedsRebuild = NO;
        return;
    }

    if (_blurNeedsRebuild || !_blurAnimator || _blurAnimator.state == UIViewAnimatingStateStopped) {
        if (_blurAnimator) {
            [_blurAnimator stopAnimation:YES];
            _blurAnimator = nil;
        }
        _blur.effect = nil;
        __weak UIVisualEffectView *weakBlur = _blur;
        _blurAnimator = [[UIViewPropertyAnimator alloc] initWithDuration:1.0
                                                                   curve:UIViewAnimationCurveLinear
                                                              animations:^{
                                                                weakBlur.effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial];
                                                              }];
        _blurAnimator.pausesOnCompletion = YES;
        _blurNeedsRebuild = NO;
    }

    if (_blurAnimator.state == UIViewAnimatingStateInactive ||
        fabs(_blurAnimator.fractionComplete - fraction) > 0.001) {
        _blurAnimator.fractionComplete = fraction;
    }
}

#pragma mark - 外观

- (void)refreshAppearance {
    BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    BOOL solid = UIAccessibilityIsReduceTransparencyEnabled();

    CGFloat height = CGRectGetHeight(self.bounds);
    CGFloat width = CGRectGetWidth(self.bounds);
    if (height <= 0 || width <= 0) return;

    // 圆角：默认取 height / 2（胶囊形），这是「液态」外观的关键。
    CGFloat radius = _cornerRadius >= 0 ? _cornerRadius : height / 2.0;
    self.layer.cornerRadius = radius;
    self.layer.cornerCurve = kCACornerCurveContinuous;

    _blur.frame = self.bounds;
    _blur.layer.cornerRadius = radius;
    _blur.layer.cornerCurve = kCACornerCurveContinuous;

    // 1px 描边：让玻璃边缘有实体感，浅色下更明显。
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _blur.layer.borderWidth = solid ? 0.0 : (1.0 / UIScreen.mainScreen.scale);
    _blur.layer.borderColor = (dark ? [UIColor colorWithWhite:1.0 alpha:0.22] : [UIColor colorWithWhite:1.0 alpha:0.62]).CGColor;
    [CATransaction commit];

    _fillView.frame = self.bounds;
    _fillView.layer.cornerRadius = radius;
    _fillView.layer.cornerCurve = kCACornerCurveContinuous;

    // 贴图按高度等比缩放：低于基准高度时内边距收紧，避免边缘糊成一团。
    CGFloat scale = MIN(1.0, height / kDYYYGlassReferenceHeight);
    CGFloat rimInset = 2.0 * scale;
    CGFloat shadowInset = 24.0 * scale;
    if (!CGSizeEqualToSize(self.bounds.size, _lastArtworkSize)) {
        _lastArtworkSize = self.bounds.size;

        CGFloat rimTargetH = height + 2.0 * rimInset;
        CGFloat rimScale = rimTargetH / kDYYYGlassRimDesignHeight;
        _rimView.transform = CGAffineTransformIdentity;
        _rimView.bounds = CGRectMake(0, 0, (width + 2.0 * rimInset) / rimScale, kDYYYGlassRimDesignHeight);
        _rimView.center = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
        _rimView.transform = CGAffineTransformMakeScale(rimScale, rimScale);

        CGFloat shadowTargetH = height + 2.0 * shadowInset;
        CGFloat shadowScale = shadowTargetH / kDYYYGlassShadowDesignHeight;
        _shadowView.transform = CGAffineTransformIdentity;
        _shadowView.bounds = CGRectMake(0, 0, (width + 2.0 * shadowInset) / shadowScale, kDYYYGlassShadowDesignHeight);
        _shadowView.center = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
        _shadowView.transform = CGAffineTransformMakeScale(shadowScale, shadowScale);
    }

    // 底色与贴图透明度由填充度驱动：0 = 纯玻璃，1 = 完全不透明。
    UIColor *neutral = dark ? [UIColor colorWithRed:0.13 green:0.13 blue:0.15 alpha:1.0] : UIColor.whiteColor;
    CGFloat fillAlpha = solid ? 1.0 : MAX(0.05, _fillPercent);
    _fillView.backgroundColor = [neutral colorWithAlphaComponent:fillAlpha];
    _shadowView.alpha = 0.34 + 0.30 * _fillPercent;
    _rimView.alpha = 0.42 + 0.25 * _fillPercent;

    self.alpha = _plateAlpha;

    // 模糊在异步队列里同步，转场中会等结束再执行。
    if (self.window &&
        (_blurNeedsRebuild ||
         !_blurAnimator ||
         _blurAnimator.state != UIViewAnimatingStateActive ||
         fabs(_blurAnimator.fractionComplete - (_blurPercent)) > 0.001)) {
        [self scheduleBlurSync];
    }
}

- (void)setBounds:(CGRect)bounds {
    bounds.origin = CGPointZero;
    [super setBounds:bounds];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self refreshAppearance];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self refreshAppearance];
}

@end