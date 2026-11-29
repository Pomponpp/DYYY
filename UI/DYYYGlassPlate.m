//
//  DYYYGlassPlate.m
//

#import "DYYYGlassPlate.h"
#import "DYYYGlassArtwork.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

// 贴图横向不拉伸区（pt）。Rim 左右各 32，Shadow 左右各 54，与 XHSNative 一致。
static const CGFloat kDYYYGlassRimCap = 32.0;
static const CGFloat kDYYYGlassShadowCap = 54.0;

// 贴图原始尺寸（@3x）换算成 pt。
static const CGFloat kDYYYGlassRimWidthPT = 65.0;
static const CGFloat kDYYYGlassShadowWidthPT = 109.0;

static UIImage *DYYYGlassImageFromBase64(const char *base64, CGFloat cap, CGSize sizeHint) {
    if (!base64) return nil;
    NSString *encoded = [NSString stringWithUTF8String:base64];
    if (encoded.length == 0) return nil;
    NSData *data = [[NSData alloc] initWithBase64EncodedString:encoded options:NSDataBase64DecodingIgnoreUnknownCharacters];
    if (data.length == 0) return nil;
    UIImage *image = [UIImage imageWithData:data scale:3];
    if (!image) return nil;
    // 只保护左右，纵向随高度拉伸——与 XHSNative 的用法一致。
    return [image resizableImageWithCapInsets:UIEdgeInsetsMake(0, cap, 0, cap)
                                 resizingMode:UIImageResizingModeStretch];
}

@implementation DYYYGlassPlate {
    UIVisualEffectView *_blur;
    UIViewPropertyAnimator *_blurAnimator;
    UIView *_fillView;
    UIImageView *_shadowView;
    UIImageView *_rimView;
    BOOL _fromTop;
    BOOL _blurNeedsRebuild;
}

// 用关联对象把玻璃层绑在宿主上，避免重复叠加。
static const void *kDYYYGlassPlateKey = &kDYYYGlassPlateKey;

+ (void)syncGlassOnView:(UIView *)host
                fromTop:(BOOL)fromTop
              toggleKey:(NSString *)toggleKey
                blurKey:(NSString *)blurKey {
    if (!host) return;

    BOOL enabled = toggleKey.length > 0 && [[NSUserDefaults standardUserDefaults] boolForKey:toggleKey];
    DYYYGlassPlate *plate = objc_getAssociatedObject(host, kDYYYGlassPlateKey);

    if (!enabled) {
        if (plate) {
            [plate removeFromSuperview];
            objc_setAssociatedObject(host, kDYYYGlassPlateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }

    if (!plate || plate.superview != host) {
        if (plate) [plate removeFromSuperview];
        plate = [[DYYYGlassPlate alloc] initWithFrame:host.bounds fromTop:fromTop];
        // 放到最底层：玻璃必须在所有内容之下，否则会盖住按钮和文字。
        [host insertSubview:plate atIndex:0];
        objc_setAssociatedObject(host, kDYYYGlassPlateKey, plate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        plate.frame = host.bounds;
    }

    NSInteger percent = [[NSUserDefaults standardUserDefaults] integerForKey:blurKey];
    if (percent <= 0) percent = 85;   // 未设置时给一个偏实的默认值
    plate.blurPercent = MIN(100, MAX(0, percent)) / 100.0;
    [plate refreshAppearance];
}


- (instancetype)initWithFrame:(CGRect)frame fromTop:(BOOL)fromTop {
    if ((self = [super initWithFrame:frame])) {
        _fromTop = fromTop;
        _blurPercent = 0.85;
        _plateAlpha = 1.0;
        self.userInteractionEnabled = NO;
        self.clipsToBounds = NO;
        self.backgroundColor = UIColor.clearColor;

        _blur = [[UIVisualEffectView alloc] initWithEffect:nil];
        _blur.userInteractionEnabled = NO;
        _blur.clipsToBounds = YES;
        _blur.layer.cornerCurve = kCACornerCurveContinuous;
        [self addSubview:_blur];

        _fillView = [UIView new];
        _fillView.userInteractionEnabled = NO;
        [self addSubview:_fillView];

        _shadowView = [[UIImageView alloc] initWithImage:DYYYGlassImageFromBase64(kDYYYShadowPNGBase64, kDYYYGlassShadowCap, CGSizeZero)];
        _shadowView.userInteractionEnabled = NO;
        _shadowView.contentMode = UIViewContentModeScaleToFill;
        [self addSubview:_shadowView];

        _rimView = [[UIImageView alloc] initWithImage:DYYYGlassImageFromBase64(kDYYYRimPNGBase64, kDYYYGlassRimCap, CGSizeZero)];
        _rimView.userInteractionEnabled = NO;
        _rimView.contentMode = UIViewContentModeScaleToFill;
        [self addSubview:_rimView];

        _blurNeedsRebuild = YES;
        [self refreshAppearance];
    }
    return self;
}

- (void)dealloc {
    [_blurAnimator stopAnimation:YES];
    _blurAnimator = nil;
}

#pragma mark - 属性

- (void)setBlurPercent:(CGFloat)blurPercent {
    CGFloat clamped = MIN(1.0, MAX(0.0, blurPercent));
    if (fabs(_blurPercent - clamped) < 0.001) return;
    _blurPercent = clamped;
    [self applyBlurFraction];
}

- (void)setPlateAlpha:(CGFloat)plateAlpha {
    CGFloat clamped = MIN(1.0, MAX(0.0, plateAlpha));
    if (fabs(_plateAlpha - clamped) < 0.001) return;
    _plateAlpha = clamped;
    // 只影响整体可见度，不重建模糊（重建会掉帧）。
    self.alpha = clamped;
}

- (void)setCornerRadius:(CGFloat)cornerRadius {
    _cornerRadius = cornerRadius;
    _blur.layer.cornerRadius = cornerRadius;
    _fillView.layer.cornerRadius = cornerRadius;
    _fillView.clipsToBounds = cornerRadius > 0.5;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _blur.frame = self.bounds;
    _fillView.frame = self.bounds;
    _shadowView.frame = self.bounds;
    _rimView.frame = self.bounds;
    [self applyBlurFraction];
}

#pragma mark - 模糊

// 用一个停在完成点的动画器，通过 fractionComplete 任意设定模糊强度（iOS 13+ 标准做法）。
- (void)applyBlurFraction {
    if (!self.window) return;

    BOOL reduceTransparency = UIAccessibilityIsReduceTransparencyEnabled();
    CGFloat fraction = reduceTransparency ? 0.0 : _blurPercent;
    _blur.hidden = (fraction <= 0.001);
    if (fraction <= 0.001) {
        [_blurAnimator stopAnimation:YES];
        _blurAnimator = nil;
        _blur.effect = nil;
        _blurNeedsRebuild = YES;
        return;
    }

    if (_blurNeedsRebuild || !_blurAnimator || _blurAnimator.state == UIViewAnimatingStateStopped) {
        [_blurAnimator stopAnimation:YES];
        _blurAnimator = nil;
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

#pragma mark - 配色

- (void)refreshAppearance {
    BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    UIColor *base = dark ? [UIColor colorWithRed:0.06 green:0.06 blue:0.07 alpha:1.0] : UIColor.whiteColor;

    // 底色：靠近内容一侧更实，远离内容一侧渐隐，避免出现生硬的横线。
    _fillView.backgroundColor = [base colorWithAlphaComponent:(dark ? 0.55 : 0.45)];

    // 贴图配色：深色下压暗，浅色下保持原图。
    _rimView.tintColor = nil;
    _rimView.alpha = dark ? 0.75 : 0.9;
    _shadowView.alpha = dark ? 0.85 : 0.7;

    if (!_fromTop) {
        // 底栏：贴图上下翻转，让高光落在靠近内容的那一侧。
        _rimView.transform = CGAffineTransformMakeScale(1.0, -1.0);
        _shadowView.transform = CGAffineTransformMakeScale(1.0, -1.0);
    } else {
        _rimView.transform = CGAffineTransformIdentity;
        _shadowView.transform = CGAffineTransformIdentity;
    }

    self.alpha = _plateAlpha;
    [self applyBlurFraction];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (@available(iOS 13.0, *)) {
        if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
            [self refreshAppearance];
        }
    }
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) {
        _blurNeedsRebuild = YES;
        [self applyBlurFraction];
    }
}

@end