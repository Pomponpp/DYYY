#import <Photos/Photos.h>
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import "AwemeHeaders.h"
#import "CityManager.h"

NS_ASSUME_NONNULL_BEGIN

@class YYAnimatedImageView;
@class AVAssetTrack;
@class AVMetadataItem;

@interface DYYYUtils : NSObject

+ (NSString *)authorProfileURL:(AWEUserModel *)author;
+ (NSString *)compactAlbumURL:(NSString *)rawURL;
+ (NSString *)albumDescriptionForAwemeModel:(AWEAwemeModel *)awemeModel authorProfileURL:(NSString *)authorProfileURL workURL:(NSString *)workURL;
+ (NSURL *)temporaryImageURLByEmbeddingDescription:(NSString *)albumDescription intoImageAtURL:(NSURL *)imageURL;
+ (NSArray<AVMetadataItem *> *)metadataItemsByAppendingDescription:(NSString *)albumDescription toItems:(NSArray<AVMetadataItem *> *)items;
+ (void)writeDescription:(NSString *)albumDescription toVideoAtURL:(NSURL *)videoURL completion:(void (^)(NSURL *outputURL))completion;


#pragma mark - Public Model Filtering Utilities (公共模型过滤工具)

/** 使用抖音模型自身的广告判定及明确广告字段识别广告作品。 */
+ (BOOL)isAdvertisementAwemeModel:(id)model;

/** 识别作品模型或搜索结果包装模型中的广告。 */
+ (BOOL)isAdvertisementContainerModel:(id)model;

/** 从列表中移除广告模型；未启用屏蔽广告时原样返回。 */
+ (NSArray *)arrayByRemovingAdvertisements:(id)array;

/** 在作品模型字段尚未完成映射时，从原始响应中识别明确广告标记。 */
+ (BOOL)isAdvertisementRawData:(id)rawData;

/**
 * @brief 处理并更新UILabel以显示IP属地。
 * 该函数包含国内地址直接解析和国外地址API请求及缓存的完整逻辑。
 * 对于需要异步更新UI的情况（如API请求），该函数内部会处理dispatch到主线程。
 * @param label 需要更新的UILabel实例。
 * @param model 包含IP属地信息（如cityCode）的视频数据模型。
 * @param colorHexString 由于国外IP查询是异步的，颜色需要在此函数内部的回调中应用，以确保文本和颜色同步更新。
 */
+ (void)processAndApplyIPLocationToLabel:(UILabel *)label forModel:(AWEAwemeModel *)model withLabelColor:(NSString *)colorHexString;

#pragma mark - Public UI/Window/Controller Utilities (公共 UI/窗口/控制器 工具)

/**
 * 获取当前活动窗口
 */
+ (UIWindow *)getActiveWindow;

/**
 * 获取当前显示的顶层视图控制器
 * @return 顶层视图控制器
 */
+ (UIViewController *)topView;

/* 在视图控制器层级中查找指定类的控制器 */
+ (UIViewController *)firstAvailableViewControllerFromView:(UIView *)view;
+ (UIViewController *)findViewControllerOfClass:(Class)targetClass inViewController:(UIViewController *)vc;

+ (UIResponder *)findAncestorResponderOfClass:(Class)targetClass fromView:(UIView *)view;

/*
 * @brief 查找指定控制器/视图层级中所有属于特定类的视图。
 * @param targetClass 要查找的视图类。
 * @param container   要开始搜索的控制器或视图。
 * @return 包含所有匹配视图的数组，如果未找到则返回空数组。
 */
+ (NSArray<__kindof UIView *> *)findAllSubviewsOfClass:(Class)targetClass inContainer:(id)container;

/*
 * @brief 查找指定控制器/视图层级中首个属于特定类的视图。
 * @param targetClass 要查找的视图类。
 * @param container   要开始搜索的控制器或视图。
 * @return 第一个匹配的视图实例，如果未找到则返回 nil。
 */
+ (__kindof UIView *)findSubviewOfClass:(Class)targetClass inContainer:(id)container;

/*
 * @brief 计算视图组在其视图层级中最近的公共父视图。
 * @param views 包含多个 UIView 对象的数组。
 * @return 所有输入视图的最近公共父视图。如果数组为空或视图们没有公共父视图，则返回 nil。
 */
+ (__kindof UIView *)nearestCommonSuperviewOfViews:(NSArray<UIView *> *)views;

/*
 * @brief 查找指定控制器/视图层级中是否包含特定类的视图。
 * @param targetClass 要查找的视图类。
 * @param container   要开始搜索的控制器或视图。
 * @return 如果找到则返回 YES，否则返回 NO。
 */
+ (BOOL)containsSubviewOfClass:(Class)targetClass inContainer:(id)container;

+ (void)applyBlurEffectToView:(UIView *)view transparency:(float)userTransparency blurViewTag:(NSInteger)tag;
+ (void)clearBackgroundRecursivelyInView:(UIView *)view;
/// 把视图树里所有 UILabel 的文字改成白色，跳过 exceptTexts 里列出的文案。
/// 用于暗色毛玻璃上保证文字可读（通知栏、评论面板等）。
+ (void)whitenLabelsInView:(UIView *)view exceptTexts:(NSArray<NSString *> *)exceptTexts;
/// 读取一个 block 的完整类型签名（来自 Block_descriptor->signature）。
/// 只读，不执行 block、不改变任何行为。拿不到时返回 nil。
/// 用途：运行时探测「只知道收一个 block、但不知道 block 自己参数表」的 API。
+ (NSString *)blockSignature:(id)block;
/// 从任意 id 里尽量取出 URL 字符串，不做类型假设（NSString / NSURL / 自定义包装都覆盖）。
/// 拿不到时返回 nil。用于「方法类型编码只写 @、实际类型未知」的场景。
+ (NSString *)urlStringFromValue:(id)value;

/**
 * 显示提示信息
 * @param text 要显示的文本
 */
+ (void)showToast:(NSString *)text;

/**
 * 检查当前是否为暗黑模式
 */
+ (BOOL)isDarkMode;

/**
 * 检查当前抖音背景设置是否为浅色
 */
+ (BOOL)usesDouyinLightBackground;

#pragma mark - Public File Management (公共文件管理)

/// 为一次下载创建独立文件名，避免相同 URL 路径的并发任务覆盖彼此。
+ (NSURL *)uniqueTemporaryFileURLWithFileName:(NSString *)fileName;

/**格式化大小
 * 将大小转换为易读的格式
 * @param size 文件大小（字节数）
 * @return 格式化后的字符串，例如 "1.5 MB"
 */
+ (NSString *)formattedSize:(unsigned long long)size;

/**
 * 递归统计目录大小
 */
+ (unsigned long long)directorySizeAtPath:(NSString *)directoryPath;
/**
 * 递归删除目录下所有内容
 */
+ (void)removeAllContentsAtPath:(NSString *)directoryPath;

/**
 * 返回插件缓存目录路径，默认为 tmp/DYYY
 */
+ (NSString *)cacheDirectory;

/**
 * 清理插件缓存目录
 */
+ (void)clearCacheDirectory;

/**
 * 在缓存目录下生成指定文件名的完整路径
 */
+ (NSString *)cachePathForFilename:(NSString *)filename;

#pragma mark - Public Media Helper Methods (公共媒体工具方法)

/**
 * 根据文件头判断媒体格式（webp/heic/heif/gif/png/jpeg）
 */
+ (NSString *)detectFileFormat:(NSURL *)fileURL;

/**
 * 媒体类型文案
 */
+ (NSString *)mediaTypeDescription:(MediaType)mediaType;

/**
 * 缩放图片到指定尺寸
 */
+ (UIImage *)resizeImage:(UIImage *)image toSize:(CGSize)size;

/**
 * 计算图片在容器内按比例居中的绘制区域
 */
+ (CGRect)rectForImageAspectFit:(CGSize)imageSize inSize:(CGSize)containerSize;

/**
 * 计算视频轨道在目标尺寸下的等比变换
 */
+ (CGAffineTransform)transformForAssetTrack:(AVAssetTrack *)track targetSize:(CGSize)targetSize;

/**
 * 计算图片在目标尺寸下的等比变换
 */
+ (CGAffineTransform)transformForImage:(UIImage *)image targetSize:(CGSize)targetSize;

/**
 * 判断图片是否为带 heif/heic URL 的 BDImage
 */
+ (BOOL)isBDImageWithHeifURL:(UIImage *)image;

/**
 * 从 YYAnimatedImageView 提取帧数组
 */
+ (NSArray *)getImagesFromYYAnimatedImageView:(YYAnimatedImageView *)imageView;

/**
 * 获取 YYAnimatedImageView 动图总时长
 */
+ (CGFloat)getDurationFromYYAnimatedImageView:(YYAnimatedImageView *)imageView;

/**
 * 使用 YYImage 解码动图数据，返回帧图像和总时长
 */
+ (BOOL)framesFromAnimatedData:(NSData *)data
                         scale:(CGFloat)scale
                        images:(NSArray<UIImage *> *_Nullable *)images
                 totalDuration:(CGFloat *_Nullable)totalDuration;

/**
 * 根据帧数组生成 GIF 文件
 */
+ (BOOL)createGIFWithImages:(NSArray *)images duration:(CGFloat)duration path:(NSString *)path progress:(void (^)(float progress))progressBlock;

/**
 * 保存 GIF 到相册并清理临时文件
 */
+ (void)saveGIFToPhotoLibrary:(NSString *)path completion:(void (^)(BOOL success, NSError *error))completion;

/**
 * 保存 GIF(URL) 到相册并删除源文件
 */
+ (void)saveGifToPhotoLibrary:(NSURL *)gifURL completion:(void (^)(BOOL success))completion;

/**
 * 判断视频是否包含音频轨道
 */
+ (BOOL)videoHasAudio:(NSURL *)videoURL;

/**
 * 下载音频并合并到视频
 */
+ (void)downloadAudioAndMergeWithVideo:(NSURL *)videoURL
                              audioURL:(NSURL *)audioURL
                            completion:(void (^)(BOOL success, NSURL *mergedURL))completion;

/**
 * 合并视频和音频
 */
+ (void)mergeVideo:(NSURL *)videoURL
         withAudio:(NSURL *)audioURL
        completion:(void (^)(BOOL success, NSURL *mergedURL))completion;

/**
 * 将 WebP 转换为 GIF
 */
+ (void)convertWebpToGifSafely:(NSURL *)webpURL completion:(void (^)(NSURL *gifURL, BOOL success))completion;

/**
 * 将 HEIC/HEIF 转换为 GIF
 */
+ (void)convertHeicToGif:(NSURL *)heicURL completion:(void (^)(NSURL *gifURL, BOOL success))completion;

#pragma mark - Public Color Scheme Methods (公共颜色方案方法)

/**
 * @brief 递归地将指定的文本颜色应用到视图及其所有子视图中的 UILabel 和 UIButton。
 *        可以通过 shouldExcludeViewBlock 提供自定义的排除逻辑。
 * @param color 要应用的文本颜色。
 * @param view 起始视图。
 * @param excludeBlock 一个 Block，用于判断是否应该排除某个视图。如果 Block 返回 YES，则该视图不会被应用颜色。可以为 nil。
 */
+ (void)applyTextColorRecursively:(UIColor *)color inView:(UIView *)view shouldExcludeViewBlock:(BOOL (^)(UIView *subview))excludeBlock;

/**
 * @brief 将指定的颜色字符串方案应用到 UILabel 上，实现像素级渐变。
 *        此方法通过修改 UILabel 的 attributedText 来实现颜色效果。
 * @param label 要应用颜色的 UILabel。
 * @param colorHexString 颜色方案字符串
 *        - "rainbow" 或 "#rainbow": 七色渐变彩虹固定方案（红橙黄绿青蓝紫）。
 *        - "rainbow_rotating" 或 "#rainbow_rotating": 七色渐变彩虹旋转方案（每次调用时旋转起始颜色）。
 *        - "random_gradient" 或 "#random_gradient": 随机三色渐变方案（每次调用时随机生成三种颜色）。
 *        - "random" 或 "#random": 返回一个随机单色（每次调用时随机生成颜色）。
 *        - "HEX1,HEX2,..." 或 "#HEX1,#HEX2,...": 返回一个多色渐变方案，支持任意数量的十六进制颜色。
 *        - "HEX" 或 "#HEX": 返回一个单色方案。
 */
/**
 * 进度时长标签的统一转发入口。
 *
 * 首页/详情/清屏等不同页面的进度控制器是不同类（AWEDProgressCoreContainer、
 * AWEPlayInteractionProgressController 等），但取 slider、取 model、把时间写进
 * 标签这套流程完全一致，原先两个类各抄了一份。
 *
 * owner 传页面自身的控制器实例；内部用 KVC 取 progressSlider 与 model，
 * 取不到就静默返回，不抛异常。
 */
+ (void)syncScheduleLabelsFromOwner:(id)owner
                        currentTime:(CGFloat)currentTime
                      totalDuration:(CGFloat)totalDuration;

/**
 * 同上，但带随机种子。
 *
 * 六种模式里「随机纯色 / 随机渐变 / 旋转彩虹」原本用 arc4random / 自增计数器，
 * 同一个元素每次刷新都换颜色，返回上一页再进来又变。传入 seed 后这三个模式
 * 变成确定性的：同一个 seed 永远得到同一组颜色。
 *
 * seed 一般传作品标识（AWEAwemeModel.identifier）；传 nil 或空串则保持原先的真随机行为。
 */
+ (void)applyColorSettingsToLabel:(UILabel *)label
                   colorHexString:(NSString *)colorHexString
                            seed:(NSString *)seed;

/**
 * 由任意字符串生成稳定的 64 位种子（FNV-1a）。
 * 空串/ nil 返回 0，表示「无种子」。
 */
/**
 * 把「颜色模式 + 颜色值 + 渐变值」折算成 colorFromSchemeHexString: 认识的方案字符串。
 *
 * 六种模式与折算结果：
 *   固定颜色      → 固定颜色值（十六进制）
 *   随机纯色      → random
 *   随机渐变      → random_gradient
 *   固定彩虹      → rainbow
 *   自定义渐变    → 渐变值（形如 FF0000,00FF00,0000FF）
 *   旋转彩虹      → rainbow_rotating
 *
 * mode 为空或不认识时按「固定颜色」处理，固定颜色值为空时返回 nil（表示不改变颜色）。
 */
+ (NSString *)colorSchemeForMode:(NSString *)mode
                       fixedValue:(NSString *)fixedValue
                    gradientValue:(NSString *)gradientValue;

/// 六种模式的显示名，顺序即选择器顺序。
+ (NSArray<NSString *> *)colorModeOptions;

+ (uint64_t)colorSeedFromString:(NSString *)string;

+ (void)applyColorSettingsToLabel:(UILabel *)label colorHexString:(NSString *)colorHexString;
+ (void)applyStrokeToLabel:(UILabel *)label strokeColor:(UIColor *)strokeColor strokeWidth:(CGFloat)strokeWidth;
+ (void)applyShadowToLabel:(UILabel *)label shadow:(NSShadow *)shadow;

/**
 * @brief 根据十六进制字符串返回一个适合用于图案填充的 UIColor。
 *        此方法主要用于 UILabel.textColor 等需要 UIColor 对象的场景。
 * @param hexString 颜色方案字符串，用法见 applyColorSettingsToLabel
 * @param targetWidth UIImage 需要的宽度
 * @return 配置好的 UIColor 实例。如果无法解析，返回白色。
 *         - 对于单色或随机色，直接返回对应的 UIColor 对象。
 *         - 对于渐变色，它会渲染一个单像素高度和 targetWidth 宽度的 UIImage 用于图案填充。
 */
+ (UIColor *)colorFromSchemeHexString:(NSString *)hexString targetWidth:(CGFloat)targetWidth;

/**
 * @brief 根据十六进制字符串返回一个配置好的 CALayer (纯色或渐变)。
 *        此方法适用于将颜色方案作为 CALayer 的 mask 或直接作为子层。
 * @param hexString 颜色方案字符串，用法见 applyColorSettingsToLabel
 * @param frame CALayer 的 frame。
 * @return 配置好的 CALayer 实例。如果无法解析或 frame 无效，返回 nil。
 *         - 对于纯色或随机色，返回一个 `CALayer` 实例，其 `backgroundColor` 已设置。
 *         - 对于渐变色返回一个 `CAGradientLayer` 实例。
 *         - 如果无法解析或 `frame` 无效，返回 `nil`。
 */
+ (CALayer *)layerFromSchemeHexString:(NSString *)hexString frame:(CGRect)frame;

#pragma mark - Debug Utilities (调试工具)

/**
 * @brief 递归 dump 所有 UIWindow 的视图树到指定路径（后台线程写入）。
 *        输出包含类名、地址、frame、alpha、hidden、userInteractionEnabled、
 *        accessibilityLabel、tag 以及 UILabel.text 等字段，便于后续定位未知视图。
 * @param filePath 输出文件路径，如 @"/var/mobile/douyin_view_tree.txt"。在沙盒环境下会自动
 *                 fallback 到 Documents 目录。
 */
+ (void)dumpAllWindowsViewTreeToFile:(NSString *)filePath;

#pragma mark - Version Utilities

/**
 * 按照点分格式比较版本号，例如 36.5.0
 * @return lhs < rhs 返回 NSOrderedAscending，lhs > rhs 返回 NSOrderedDescending，相等返回 NSOrderedSame
 */
+ (NSComparisonResult)compareVersion:(NSString *)lhs toVersion:(NSString *)rhs;

@end

#pragma mark - External C Functions (外部 C 函数)

#ifdef __cplusplus
extern "C" {
#endif

/**
 * 清除分享URL中的查询参数
 * @param url 需要清理的URL字符串
 * @return 清理后的URL字符串
 */
NSString *_Nullable cleanShareURL(NSString *_Nullable url);

/**
 * 获取当前显示的顶层视图控制器
 * @return 顶层视图控制器
 */
UIViewController *_Nullable topView(void);

/** 在视图控制器层级中查找指定类的控制器 */
UIViewController *_Nullable findViewControllerOfClass(UIViewController *_Nullable rootVC, Class _Nullable targetClass);

/** 根据设置应用顶栏透明度 */
void applyTopBarTransparency(UIView *_Nullable topBar);

/**
 * 递归将任意对象转换为 JSON 可序列化对象
 */
id DYYYJSONSafeObject(id _Nullable obj);

/**
 * 从候选列表中按顺序取第一个非空 URL 字符串。
 *
 * 用于「保存质量优选」：抖音的媒体模型往往同时提供多个地址字段
 * （无水印版 / 下载专用 / 播放流 / 缩略图），按优先级排列候选取第一个可用值，
 * 全部为空时返回 nil，由调用方回退到原有逻辑。
 *
 * 每个候选可以是：
 *   · NSString                       —— 直接作为 URL
 *   · NSArray<NSString *>            —— 取第一个非空元素
 *   · 带 originURLList 方法的对象     —— AWEURLModel 等，取其列表首个非空元素
 *
 * @param candidates 候选数组，元素可为 nil（自动跳过）
 * @return 第一个可用 URL 字符串，或 nil
 */
NSString *_Nullable DYYYPreferredURLString(NSArray *_Nullable candidates);

/**
 * 图片专用优选：在 DYYYPreferredURLString 基础上过滤已知不可用格式。
 *
 * 过滤规则（实测得出）：
 *   · .image 后缀         —— vvic 原图封装格式，相册与常规解析器不识别
 *   · dy-water 域名       —— 服务端水印模板
 *   · -download-webp 后缀 —— webp 转码下载版，质量与原图不一致
 *
 * @param candidates 候选数组，语义同 DYYYPreferredURLString
 * @return 第一个通过过滤的 URL 字符串，或 nil（调用方需回退）
 */
NSString *_Nullable DYYYPreferredImageURLString(NSArray *_Nullable candidates);

/**
 * 从 AWEVideoModel 选「无水印 + 最高画质」的下载地址。
 *
 * 背景（41.1 实测）：
 *   · playAddr 是「播放流」：无水印，但抖音按播放场景压缩
 *   · downloadURL / endWatermarkDownloadURL / captionWatermarkDownloadURL
 *     都是「下载流」：画质高但带水印
 *   → 要无水印只能用 playAddr
 *
 * 选档策略：
 *   1. 宽高优先从 bitrateModels 的模型层取（playAddr 上可能没有）
 *   2. 排序：分辨率面积 ↓ → bitrate ↓ → gearName
 *   3. 跳过 isH265 == 2（bytevc2，相册无法解码）
 *
 * @param videoModel AWEVideoModel 实例（KVC 访问，不要求 header 声明）
 * @param outWidth   回传选中档位的宽度（像素）
 * @param outHeight  回传选中档位的高度（像素）
 * @param outBitrate 回传选中档位的码率
 * @param outGear    回传选中档位的 gearName（可能为 nil）
 * @return playAddr 的 URL 字符串；找不到可用档位时返回 nil
 */
NSString *_Nullable DYYYBestWatermarkFreeVideoURL(id _Nullable videoModel,
                                                  NSInteger *_Nullable outWidth,
                                                  NSInteger *_Nullable outHeight,
                                                  NSInteger *_Nullable outBitrate,
                                                  NSString *_Nullable *_Nullable outGear);

/**
 * 返回「无水印视频」的完整候选列表，按画质从高到低排序。
 *
 * 与 DYYYBestWatermarkFreeVideoURL 的区别：本函数【不排除 bytevc2】。
 * 41.1 实测发现，部分视频的 bitrateModels 只有一条且编码为 bytevc2，
 * 直接过滤会退回到 h264URL（通常只有 720p）。
 * 因此改为把 bytevc2 也纳入候选，由调用方按顺序尝试：
 *   能存进相册 → 用高画质
 *   存不进     → 自动降级到下一个候选
 *
 * 每个元素为 NSDictionary：
 *   url     NSString   播放地址
 *   w/h     NSNumber   宽高（可能为 0）
 *   bitrate NSNumber   码率
 *   codec   NSNumber   isH265 原值（0=H.264, 1=bytevc1, 2=bytevc2）
 *   gear    NSString   gearName（可能缺失）
 *
 * @return 候选数组，按 分辨率面积 ↓ → bitrate ↓ 排序；无可用项时返回空数组
 */
NSArray<NSDictionary *> *DYYYWatermarkFreeVideoCandidates(id _Nullable videoModel);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
