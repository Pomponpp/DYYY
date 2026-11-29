//
//  DYYYGlassPlate.h
//  液态玻璃层（低系统仿制）。
//
//  结构（自下而上）：
//    UIVisualEffectView  —— 可调强度的毛玻璃（UIViewPropertyAnimator 控制 fractionComplete）
//    fillView            —— 半透明底色，深浅色自适应
//    shadowView          —— Shadow.png 外阴影，横向可拉伸
//    rimView             —— Rim.png 边缘高光，横向可拉伸
//
//  思路参考 XHSNative（MIT，huami1314 / @5hux1n），按抖音的视图结构重新组织。
//  不接管触摸：userInteractionEnabled = NO，所有交互仍由宿主视图处理。
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface DYYYGlassPlate : UIView

/// fromTop = YES 时渐变自上而下（顶栏用），NO 时自下而上（底栏用）。
- (instancetype)initWithFrame:(CGRect)frame fromTop:(BOOL)fromTop NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(CGRect)frame NS_UNAVAILABLE;
- (instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

/// 0.0–1.0，控制毛玻璃强度。0 表示不加模糊，只留底色与描边。
@property (nonatomic, assign) CGFloat blurPercent;

/// 整体可见度，用于滚动淡入。0 完全透明。
@property (nonatomic, assign) CGFloat plateAlpha;

/// 圆角（默认 0，挂到有圆角的容器上时由调用方设置）。
@property (nonatomic, assign) CGFloat cornerRadius;

/// 设置变化后刷新配色/贴图比例。
- (void)refreshAppearance;

/**
 * 把玻璃层挂到宿主视图最底层，并按设置刷新。
 *
 * host      —— 顶栏或底栏视图
 * fromTop   —— YES 顶栏（自上而下渐隐）/ NO 底栏（自下而上渐隐）
 * toggleKey —— 开关的 NSUserDefaults key，关闭时玻璃层移除
 * blurKey   —— 模糊度（0–100）的 NSUserDefaults key
 *
 * 幂等：重复调用只会更新已有实例，不会叠加。
 */
+ (void)syncGlassOnView:(UIView *)host
                fromTop:(BOOL)fromTop
              toggleKey:(NSString *)toggleKey
                blurKey:(NSString *)blurKey;

@end

NS_ASSUME_NONNULL_END