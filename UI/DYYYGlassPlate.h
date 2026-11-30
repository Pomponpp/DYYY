//
//  DYYYGlassPlate.h
//  液态玻璃层（低系统仿制）。
//
//  结构（自下而上）：
//    UIVisualEffectView  —— 可调强度的毛玻璃（UIViewPropertyAnimator 控制 fractionComplete）
//    fillView            —— 半透明底色，深浅色自适应
//    shadowView          —— Shadow.png 外阴影，按高度等比缩放
//    rimView             —— Rim.png 边缘高光，按高度等比缩放
//
//  外观完全对齐行为对照：胶囊圆角（height/2）、1px 描边、填充度驱动底色与贴图透明度。
//  不接管触摸：userInteractionEnabled = NO，所有交互仍由宿主视图处理。
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * 底栏胶囊与按钮的几何计算。
 *
 * 与行为对照完全一致：胶囊高度 = MIN(56, barHeight - 2)，左右各留 18pt，
 * y 贴底并避开安全区；胶囊宽度 = MIN(可用宽, MAX(height, count * 84 + 6))；
 * 收起时宽度收到 height（成圆）。
 *
 * 玻璃层和底栏 hook 都调这两个函数，保证两者永远对齐。
 */
/// 底栏当前可见按钮数量。由底栏 hook 在收集完按钮后写入，
/// 玻璃层用它算胶囊宽度（两边必须同源，否则胶囊和按钮对不齐）。
FOUNDATION_EXPORT NSUInteger DYYYGlassTabBarButtonCount;

FOUNDATION_EXPORT CGRect DYYYGlassCapsuleFrame(CGRect barBounds, UIEdgeInsets safeInsets,
                                               NSUInteger buttonCount, BOOL minimized);
FOUNDATION_EXPORT CGRect DYYYGlassButtonFrame(CGRect barBounds, UIEdgeInsets safeInsets,
                                              NSUInteger buttonCount, NSUInteger index,
                                              BOOL minimized);

/// 底栏是否处于「滚动收起」状态。
/// 由玻璃层在滚动回调里更新，底栏 hook 读它决定按钮排布。
extern BOOL DYYYGlassTabBarMinimized;

@interface DYYYGlassPlate : UIView

/// fromTop = YES 时渐变自上而下（顶栏用），NO 时自下而上（底栏用）。
- (instancetype)initWithFrame:(CGRect)frame fromTop:(BOOL)fromTop NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(CGRect)frame NS_UNAVAILABLE;
- (instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

/// 0.0–1.0，控制毛玻璃强度。0 表示不加模糊，只留底色与描边。
@property (nonatomic, assign) CGFloat blurPercent;

/// 0.0–1.0，填充度。0 = 纯玻璃（底色 0.05），1 = 完全不透明。默认 0。
@property (nonatomic, assign) CGFloat fillPercent;

/// 整体可见度，用于滚动淡入。0 完全透明。
@property (nonatomic, assign) CGFloat plateAlpha;

/// YES 时参与「滚动收起底栏」判定。只有底栏那一层是 YES，其余区域都是 NO。
@property (nonatomic, assign) BOOL drivesTabBar;

/// 圆角。默认 -1 表示自动取 height / 2（胶囊形，与行为对照一致）。
@property (nonatomic, assign) CGFloat cornerRadius;

/// 设置变化后刷新配色/贴图比例。
- (void)refreshAppearance;

/// 绑定内容滚动视图：滚动时玻璃跟随淡入/淡出，底栏顺便更新收起状态。
/// 传 nil 解除绑定。
- (void)attachToScrollView:(nullable UIScrollView *)scrollView;

/**
 * 把玻璃层挂到宿主视图最底层，并按设置刷新。
 *
 * host      —— 顶栏或底栏视图
 * fromTop   —— YES 顶栏（自上而下渐隐）/ NO 底栏（自下而上渐隐）
 * toggleKey —— 开关的 NSUserDefaults key，关闭时玻璃层移除
 * blurKey   —— 模糊度（0–100）的 NSUserDefaults key
 * fillKey   —— 填充度（0–100）的 NSUserDefaults key，可传 nil（按 0 处理）
 * drivesTabBar —— YES 时这个玻璃层参与「滚动收起底栏」判定。
 *
 * 幂等：重复调用只会更新已有实例，不会叠加。
 */
+ (void)syncGlassOnView:(UIView *)host
                fromTop:(BOOL)fromTop
              toggleKey:(NSString *)toggleKey
                blurKey:(NSString *)blurKey
                fillKey:(nullable NSString *)fillKey
           drivesTabBar:(BOOL)drivesTabBar;

@end

NS_ASSUME_NONNULL_END