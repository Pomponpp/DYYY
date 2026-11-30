#import "DYYYUtils.h"
#import <AVFoundation/AVFoundation.h>
#import <ImageIO/ImageIO.h>
#import <MobileCoreServices/UTCoreTypes.h>
#import <UIKit/UIKit.h>
#import <fcntl.h>
#import <unistd.h>
#import <math.h>
#import <os/lock.h>
#import <os/log.h>
#import <stdatomic.h>
#import <stdarg.h>
#import <unistd.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "AwemeHeaders.h"
#import "DYYYToast.h"
#import "DYYYConstants.h"

@class YYImageDecoder;
@class YYImageFrame;

@interface YYImageFrame : NSObject
@property(nonatomic, strong) UIImage *image;
@property(nonatomic) CGFloat duration;
@end

@interface YYImageDecoder : NSObject
@property(nonatomic, readonly) NSUInteger frameCount;
+ (instancetype)decoderWithData:(NSData *)data scale:(CGFloat)scale;
- (YYImageFrame *)frameAtIndex:(NSUInteger)index decodeForDisplay:(BOOL)decodeForDisplay;
@end

static const void *kLabelColorStateKey = &kLabelColorStateKey;
static const NSTimeInterval kDYYYUtilsDefaultFrameDelay = 0.1f;

void DYYYNSLog(NSString *format, ...) {
    if (format.length == 0) {
        return;
    }

    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);

    if (message.length == 0) {
        return;
    }

    static os_log_t dyyyLogger = nil;
    static dispatch_once_t loggerOnceToken;
    dispatch_once(&loggerOnceToken, ^{
      dyyyLogger = os_log_create("com.dyyy.tweak", "runtime");
    });
    os_log_with_type(dyyyLogger, OS_LOG_TYPE_DEFAULT, "%{public}@", message);

    const char *stderrMessage = message.UTF8String;
    if (stderrMessage) {
        fprintf(stderr, "%s\n", stderrMessage);
        fflush(stderr);
    }

    // 统一经 DYYYDiagnostics 串行写入（带时间戳、4MB 轮转），供设置页导出。
    NSString *line = [NSString stringWithFormat:@"[%@][pid:%d] %@\n", [NSDate date], getpid(), message];
    [DYYYDiagnostics appendRuntimeLogLine:line];
}

static inline CGFloat DYYYUtilsNormalizedDelay(CGFloat delay) {
    if (!isfinite(delay) || delay < 0.01f) {
        return kDYYYUtilsDefaultFrameDelay;
    }
    return delay;
}

@interface DYYYLabelColorState : NSObject
@property(nonatomic, copy) NSString *textSignature;
@property(nonatomic, copy) NSString *colorKey;
@property(nonatomic, copy) NSString *fontName;
@property(nonatomic, assign) CGFloat fontSize;
@end

@implementation DYYYLabelColorState
@end

static inline BOOL DYYYStringsEqual(NSString *lhs, NSString *rhs) {
    if (lhs == rhs) {
        return YES;
    }
    return [lhs isEqualToString:rhs];
}

static NSString *DYYYNormalizedColorKey(NSString *colorHexString) {
    if (colorHexString.length == 0) {
        return nil;
    }
    NSCharacterSet *whitespace = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSString *trimmed = [colorHexString stringByTrimmingCharactersInSet:whitespace];
    if (trimmed.length == 0) {
        return nil;
    }
    return trimmed.lowercaseString;
}

static BOOL DYYYColorKeyIsDynamic(NSString *normalizedKey) {
    if (normalizedKey.length == 0) {
        return NO;
    }
    NSString *key = [normalizedKey hasPrefix:@"#"] ? [normalizedKey substringFromIndex:1] : normalizedKey;
    return [key isEqualToString:@"random"] || [key isEqualToString:@"random_gradient"] || [key isEqualToString:@"rainbow_rotating"];
}

static YYImageDecoder *DYYYUtilsCreateYYDecoderWithData(NSData *data, CGFloat scale) {
    if (!data || data.length == 0) {
        return nil;
    }

    Class decoderClass = NSClassFromString(@"YYImageDecoder");
    if (!decoderClass || ![decoderClass respondsToSelector:@selector(decoderWithData:scale:)]) {
        return nil;
    }

    CGFloat resolvedScale = scale > 0 ? scale : 1.0f;
    id decoderInstance = [(id)decoderClass decoderWithData:data scale:resolvedScale];
    if (![decoderInstance isKindOfClass:decoderClass]) {
        return nil;
    }

    return (YYImageDecoder *)decoderInstance;
}

static CGFloat DYYYUtilsTotalDurationFromYYDecoder(YYImageDecoder *decoder) {
    if (!decoder || decoder.frameCount == 0) {
        return 0;
    }

    CGFloat totalDuration = 0;
    NSUInteger frameCount = decoder.frameCount;
    for (NSUInteger i = 0; i < frameCount; i++) {
        YYImageFrame *frame = [decoder frameAtIndex:i decodeForDisplay:NO];
        if (!frame) {
            continue;
        }
        CGFloat frameDuration = frame.duration > 0 ? frame.duration : kDYYYUtilsDefaultFrameDelay;
        totalDuration += frameDuration;
    }

    return totalDuration;
}

static uint32_t DYYYUtilsReadUInt32BigEndian(const uint8_t *bytes) {
    return ((uint32_t)bytes[0] << 24) | ((uint32_t)bytes[1] << 16) | ((uint32_t)bytes[2] << 8) | (uint32_t)bytes[3];
}

static uint64_t DYYYUtilsReadUInt64BigEndian(const uint8_t *bytes) {
    uint64_t value = 0;
    for (NSUInteger i = 0; i < 8; i++) {
        value = (value << 8) | (uint64_t)bytes[i];
    }
    return value;
}

static NSTimeInterval DYYYUtilsParseMVHDDuration(const uint8_t *bytes, NSUInteger length) {
    NSUInteger position = 0;
    while (position + 8 <= length) {
        uint64_t rawSize = DYYYUtilsReadUInt32BigEndian(bytes + position);
        NSUInteger header = 8;

        if (rawSize == 1) {
            if (position + 16 > length) {
                break;
            }
            rawSize = DYYYUtilsReadUInt64BigEndian(bytes + position + 8);
            header = 16;
        } else if (rawSize == 0) {
            rawSize = length - position;
        }

        if (rawSize < header || position + rawSize > length) {
            break;
        }

        const uint8_t *typePtr = bytes + position + 4;
        if (typePtr[0] == 'm' && typePtr[1] == 'v' && typePtr[2] == 'h' && typePtr[3] == 'd') {
            const uint8_t *payload = bytes + position + header;
            NSUInteger payloadLength = (NSUInteger)rawSize - header;
            if (payloadLength < 20) {
                break;
            }

            uint8_t version = payload[0];
            if (version == 0) {
                uint32_t timescale = DYYYUtilsReadUInt32BigEndian(payload + 12);
                uint32_t duration = DYYYUtilsReadUInt32BigEndian(payload + 16);
                if (timescale > 0) {
                    return (NSTimeInterval)duration / (NSTimeInterval)timescale;
                }
            } else if (version == 1) {
                if (payloadLength < 32) {
                    break;
                }
                uint32_t timescale = DYYYUtilsReadUInt32BigEndian(payload + 20);
                uint64_t duration = DYYYUtilsReadUInt64BigEndian(payload + 24);
                if (timescale > 0) {
                    return (NSTimeInterval)duration / (NSTimeInterval)timescale;
                }
            }
        }

        position += (NSUInteger)rawSize;
    }

    return 0;
}

static NSTimeInterval DYYYUtilsParseHEIFDuration(const uint8_t *bytes, NSUInteger length) {
    NSUInteger position = 0;
    while (position + 8 <= length) {
        uint64_t rawSize = DYYYUtilsReadUInt32BigEndian(bytes + position);
        NSUInteger header = 8;

        if (rawSize == 1) {
            if (position + 16 > length) {
                break;
            }
            rawSize = DYYYUtilsReadUInt64BigEndian(bytes + position + 8);
            header = 16;
        } else if (rawSize == 0) {
            rawSize = length - position;
        }

        if (rawSize < header || position + rawSize > length) {
            break;
        }

        const uint8_t *typePtr = bytes + position + 4;
        if (typePtr[0] == 'm' && typePtr[1] == 'o' && typePtr[2] == 'o' && typePtr[3] == 'v') {
            NSTimeInterval duration = DYYYUtilsParseMVHDDuration(bytes + position + header, (NSUInteger)rawSize - header);
            if (duration > 0) {
                return duration;
            }
        }

        position += (NSUInteger)rawSize;
    }

    return 0;
}

static NSTimeInterval DYYYUtilsHEIFDurationFromData(NSData *data) {
    if (!data || data.length < 16) {
        return 0;
    }
    const uint8_t *bytes = (const uint8_t *)data.bytes;
    return DYYYUtilsParseHEIFDuration(bytes, data.length);
}

static NSURL *DYYYUtilsTemporaryGIFURLForSourceURL(NSURL *sourceURL) {
    NSString *baseName = sourceURL.lastPathComponent.stringByDeletingPathExtension;
    if (baseName.length == 0) {
        baseName = @"image";
    }
    NSString *fileName = [NSString stringWithFormat:@"%@_%@.gif", baseName, [[NSUUID UUID] UUIDString]];
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:fileName];
    return [NSURL fileURLWithPath:path];
}

static BOOL DYYYUtilsWriteGIFUsingYYDecoder(YYImageDecoder *decoder, NSURL *gifURL, NSTimeInterval fallbackTotalDuration) {
    if (!decoder || decoder.frameCount == 0) {
        return NO;
    }

    NSUInteger frameCount = (NSUInteger)decoder.frameCount;
    CGFloat fallbackFrameDuration = 0;
    if (fallbackTotalDuration > 0 && frameCount > 0) {
        fallbackFrameDuration = fallbackTotalDuration / frameCount;
    }
    CGImageDestinationRef dest = CGImageDestinationCreateWithURL((__bridge CFURLRef)gifURL, kUTTypeGIF, frameCount, NULL);
    if (!dest) {
        return NO;
    }

    NSDictionary *gifProperties = @{(__bridge NSString *)kCGImagePropertyGIFDictionary : @{(__bridge NSString *)kCGImagePropertyGIFLoopCount : @0}};
    CGImageDestinationSetProperties(dest, (__bridge CFDictionaryRef)gifProperties);

    BOOL hasFrame = NO;
    for (NSUInteger i = 0; i < frameCount; i++) {
        YYImageFrame *frame = [decoder frameAtIndex:i decodeForDisplay:YES];
        UIImage *image = frame.image;
        CGImageRef imageRef = image.CGImage;
        if (!imageRef) {
            continue;
        }

        CGFloat frameDuration = frame.duration;
        if ((!isfinite(frameDuration) || frameDuration <= 0) && fallbackFrameDuration > 0) {
            frameDuration = fallbackFrameDuration;
        }
        CGFloat delay = DYYYUtilsNormalizedDelay(frameDuration);
        NSDictionary *frameProps = @{(__bridge NSString *)kCGImagePropertyGIFDictionary : @{(__bridge NSString *)kCGImagePropertyGIFDelayTime : @(delay)}};
        CGImageDestinationAddImage(dest, imageRef, (__bridge CFDictionaryRef)frameProps);
        hasFrame = YES;
    }

    BOOL success = hasFrame ? CGImageDestinationFinalize(dest) : NO;
    CFRelease(dest);
    return success;
}

static BOOL DYYYUtilsConvertAnimatedDataWithYYDecoder(NSData *data, NSURL *gifURL, CGFloat scale) {
    YYImageDecoder *decoder = DYYYUtilsCreateYYDecoderWithData(data, scale);
    if (!decoder) {
        return NO;
    }
    return DYYYUtilsWriteGIFUsingYYDecoder(decoder, gifURL, 0);
}

static BOOL DYYYUtilsWriteStaticImageToGIF(UIImage *image, NSURL *gifURL) {
    CGImageRef imageRef = image.CGImage;
    if (!imageRef) {
        return NO;
    }

    CGImageDestinationRef dest = CGImageDestinationCreateWithURL((__bridge CFURLRef)gifURL, kUTTypeGIF, 1, NULL);
    if (!dest) {
        return NO;
    }

    NSDictionary *gifProperties = @{(__bridge NSString *)kCGImagePropertyGIFDictionary : @{(__bridge NSString *)kCGImagePropertyGIFLoopCount : @0}};
    CGImageDestinationSetProperties(dest, (__bridge CFDictionaryRef)gifProperties);

    NSDictionary *frameProperties = @{(__bridge NSString *)kCGImagePropertyGIFDictionary : @{(__bridge NSString *)kCGImagePropertyGIFDelayTime : @(kDYYYUtilsDefaultFrameDelay)}};
    CGImageDestinationAddImage(dest, imageRef, (__bridge CFDictionaryRef)frameProperties);

    BOOL success = CGImageDestinationFinalize(dest);
    CFRelease(dest);
    return success;
}

@interface UIView (DYYYScheduleLabelLegacyCall)
// 定义在 DYYY.xm 的 UIView (DYYYProgressLabelLegacy) 里，这里只做编译期声明。
- (void)dyyy_updateScheduleLabelsLegacyWithCurrentTime:(CGFloat)currentTime
                                         totalDuration:(CGFloat)totalDuration
                                                 model:(id)model;
@end

@interface DYYYUtils ()
+ (NSString *)fallbackLocationFromIPAttribution:(AWEAwemeModel *)model;
+ (NSString *)displayLocationForGeoNamesError:(NSError *)error model:(AWEAwemeModel *)model;
+ (id)dyyy_safeValueForKey:(NSString *)key fromObject:(id)object;
+ (BOOL)dyyy_objectContainsMeaningfulAdPayload:(id)object;
@end

@implementation DYYYUtils

static const void *kCurrentIPRequestCityCodeKey = &kCurrentIPRequestCityCodeKey;

#pragma mark - Public Model Filtering Utilities (公共模型过滤工具)

+ (id)dyyy_safeValueForKey:(NSString *)key fromObject:(id)object {
    if (!object || key.length == 0) {
        return nil;
    }

    @try {
        return [object valueForKey:key];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

+ (BOOL)dyyy_objectContainsMeaningfulAdPayload:(id)object {
    if (!object || object == [NSNull null]) {
        return NO;
    }
    if ([object isKindOfClass:[NSString class]]) {
        NSString *value = [(NSString *)object stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        return value.length > 0 &&
               ![value isEqualToString:@"{}"] &&
               ![value isEqualToString:@"[]"] &&
               ![value isEqualToString:@"null"];
    }
    if ([object isKindOfClass:[NSData class]]) {
        return [(NSData *)object length] > 0;
    }
    if ([object isKindOfClass:[NSDictionary class]] || [object isKindOfClass:[NSArray class]]) {
        return [object count] > 0;
    }
    if ([object isKindOfClass:[NSNumber class]]) {
        return [(NSNumber *)object boolValue];
    }
    return NO;
}

+ (BOOL)isAdvertisementAwemeModel:(id)model {
    Class awemeModelClass = NSClassFromString(@"AWEAwemeModel");
    if (!model || !awemeModelClass || ![model isKindOfClass:awemeModelClass]) {
        return NO;
    }

    // 仅信任抖音模型自身明确的广告布尔判定，避免把常驻的广告能力占位对象误当成广告。
    for (NSString *selectorName in @[ @"checkIsAd", @"isHardAdModel", @"isHardAd", @"isAds" ]) {
        SEL selector = NSSelectorFromString(selectorName);
        if ([model respondsToSelector:selector]) {
            BOOL (*sendBool)(id, SEL) = (BOOL (*)(id, SEL))objc_msgSend;
            if (sendBool(model, selector)) {
                return YES;
            }
        }
    }

    return NO;
}

+ (BOOL)isAdvertisementContainerModel:(id)model {
    if ([self isAdvertisementAwemeModel:model]) {
        return YES;
    }

    Class searchModelClass = NSClassFromString(@"AWEGeneralSearchModel");
    if (!searchModelClass || ![model isKindOfClass:searchModelClass]) {
        return NO;
    }

    // 搜索模型中的模块、卡片名和卡片类型在正常作品中也可能作为能力占位常驻，不能单独作为广告证据。
    id dynamicPatch = [self dyyy_safeValueForKey:@"commonDynamicPatchModel" fromObject:model];
    id isAdValue = [self dyyy_safeValueForKey:@"is_ad" fromObject:dynamicPatch];
    if ([isAdValue respondsToSelector:@selector(boolValue)] && [isAdValue boolValue]) {
        return YES;
    }

    for (NSString *selectorName in @[ @"aweme", @"awemeInVideoFeed" ]) {
        SEL selector = NSSelectorFromString(selectorName);
        if (![model respondsToSelector:selector]) {
            continue;
        }
        id (*sendObject)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
        if ([self isAdvertisementAwemeModel:sendObject(model, selector)]) {
            return YES;
        }
    }

    return NO;
}

+ (NSArray *)arrayByRemovingAdvertisements:(id)array {
    if (![[NSUserDefaults standardUserDefaults] boolForKey:@"DYYYNoAds"] || ![array isKindOfClass:[NSArray class]]) {
        return array;
    }

    NSArray *source = (NSArray *)array;
    NSMutableArray *filtered = [NSMutableArray arrayWithCapacity:source.count];
    for (id model in source) {
        if (![self isAdvertisementContainerModel:model]) {
            [filtered addObject:model];
        }
    }

    if (filtered.count == source.count) {
        return array;
    }
    return [array isKindOfClass:[NSMutableArray class]] ? filtered : [filtered copy];
}

+ (BOOL)isAdvertisementRawData:(id)rawData {
    if (![rawData isKindOfClass:[NSDictionary class]]) {
        return NO;
    }

    NSDictionary *dictionary = (NSDictionary *)rawData;
    for (NSString *flagKey in @[ @"is_ads", @"is_ad" ]) {
        id value = dictionary[flagKey];
        if ([value respondsToSelector:@selector(boolValue)] && [value boolValue]) {
            return YES;
        }
    }

    // 仅检查名称本身就代表广告原始载荷的字段；普通作品也可能带有通用 ad_info 能力配置。
    for (NSString *payloadKey in @[ @"aweme_raw_ad", @"raw_ad_data" ]) {
        if ([self dyyy_objectContainsMeaningfulAdPayload:dictionary[payloadKey]]) {
            return YES;
        }
    }

    for (NSString *containerKey in @[ @"aweme", @"aweme_info", @"item", @"common_dynamic_patch_model" ]) {
        if ([self isAdvertisementRawData:dictionary[containerKey]]) {
            return YES;
        }
    }

    return NO;
}

static NSString *DYYYJSONStringFromObject(id object) {
    if (!object) {
        return nil;
    }
    if (![NSJSONSerialization isValidJSONObject:object]) {
        return nil;
    }

    NSError *error = nil;
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:object options:0 error:&error];
    if (error || jsonData.length == 0) {
        return nil;
    }

    return [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding];
}

static NSString *DYYYDisplayLocationFromGeoNamesInfo(NSDictionary *locationInfo) {
    if (![locationInfo isKindOfClass:[NSDictionary class]]) {
        return nil;
    }

    NSString *countryName = locationInfo[@"countryName"];
    NSString *adminName1 = locationInfo[@"adminName1"];
    NSString *localName = locationInfo[@"name"];

    if (![countryName isKindOfClass:[NSString class]]) {
        countryName = nil;
    }
    if (![adminName1 isKindOfClass:[NSString class]]) {
        adminName1 = nil;
    }
    if (![localName isKindOfClass:[NSString class]]) {
        localName = nil;
    }

    if (countryName.length > 0) {
        if (adminName1.length > 0 && localName.length > 0 && ![countryName isEqualToString:localName]) {
            if ([adminName1 isEqualToString:localName]) {
                return [NSString stringWithFormat:@"%@ %@", countryName, localName];
            }
            return [NSString stringWithFormat:@"%@ %@ %@", countryName, adminName1, localName];
        }
        if (localName.length > 0 && ![countryName isEqualToString:localName]) {
            return [NSString stringWithFormat:@"%@ %@", countryName, localName];
        }
        if (adminName1.length > 0 && ![countryName isEqualToString:adminName1]) {
            return [NSString stringWithFormat:@"%@ %@", countryName, adminName1];
        }
        return countryName;
    }

    if (localName.length > 0) {
        return localName;
    }
    if (adminName1.length > 0) {
        return adminName1;
    }

    return nil;
}

// 作品发布时间：createTime 秒级时间戳 →「yyyy-MM-dd HH:mm:ss」，按设备时区。
// 兼容毫秒（13 位）；无效值返回 nil，由调用方决定是否显示。
static NSString *DYYYFormattedPublishTime(AWEAwemeModel *model) {
    if (!model) {
        return nil;
    }
    NSNumber *raw = nil;
    @try {
        raw = model.createTime;
    } @catch (__unused NSException *exception) {
        return nil;
    }
    if (![raw isKindOfClass:NSNumber.class]) {
        return nil;
    }
    NSTimeInterval seconds = raw.doubleValue;
    if (seconds <= 0) {
        return nil;
    }
    if (seconds > 1e12) {   // 毫秒
        seconds /= 1000.0;
    }
    static NSDateFormatter *formatter = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
      formatter = [[NSDateFormatter alloc] init];
      formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss";
      formatter.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
    });
    NSString *text = nil;
    @synchronized (formatter) {   // NSDateFormatter 非线程安全
        text = [formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:seconds]];
    }
    return text.length > 0 ? text : nil;
}

// 整行接管：由「发布时间」和「地区」两段拼成，中间两个空格。
//
// 旧实现是「在原文字后面追加 IP属地：xxx」，现在改成完全替换整行——
// 原生那个「3天前」的相对时间会被日期时间取代。
// 任一段为空就不占位；两段都空则不动 label。
static void DYYYApplyDisplayLocationToLabel(UILabel *label, NSString *displayTime, NSString *displayLocation,
                                            NSString *colorHexString, NSString *colorSeed) {
    if (!label) {
        return;
    }

    NSString *cleanTime = [displayTime ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *cleanLocation = [displayLocation ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

    NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithCapacity:2];
    if (cleanTime.length > 0) {
        [parts addObject:cleanTime];
    }
    if (cleanLocation.length > 0) {
        [parts addObject:cleanLocation];
    }
    if (parts.count == 0) {
        return;
    }

    NSString *newText = [parts componentsJoinedByString:@"  "];
    if (![label.text isEqualToString:newText]) {
        label.text = newText;
    }

    [DYYYUtils applyColorSettingsToLabel:label colorHexString:colorHexString];
}

+ (void)processAndApplyIPLocationToLabel:(UILabel *)label forModel:(AWEAwemeModel *)model withLabelColor:(NSString *)colorHexString {
    NSString *cityCode = model.cityCode;

    // 整行接管后不再依赖原始文字，这里也不再保留 label.text 副本。
    // 时间在这里算一次，异步回调闭包捕获同一个值，保证同一条作品时间显示稳定。
    NSString *displayTime = DYYYFormattedPublishTime(model);

    // 不传种子：随机类颜色按设计「每次刷新重新随机」，这才是随机的本意。
    NSString *colorSeed = nil;

    if (cityCode.length == 0) {
        // 没有城市码时只显示时间和兜底属地，避免整行空白。
        NSString *fallbackOnly = [self fallbackLocationFromIPAttribution:model];
        if (displayTime.length > 0 || fallbackOnly.length > 0) {
            DYYYApplyDisplayLocationToLabel(label, displayTime, fallbackOnly, colorHexString, colorSeed);
        }
        return;
    }

    objc_setAssociatedObject(label, kCurrentIPRequestCityCodeKey, cityCode, OBJC_ASSOCIATION_COPY_NONATOMIC);

    NSString *cityName = [CityManager.sharedInstance getCityNameWithCode:cityCode];

    if (!cityName || cityName.length == 0) {
        NSString *cacheKey = cityCode;
        static NSCache *geoNamesCache = nil;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
          geoNamesCache = [[NSCache alloc] init];
          geoNamesCache.name = @"com.dyyy.geonames.cache";
          geoNamesCache.countLimit = 1000;
        });

        // 1 & 2. 查内存和磁盘缓存
        NSDictionary *cachedData = [geoNamesCache objectForKey:cacheKey];
        if (!cachedData) {
            NSString *cachesDir = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES) firstObject];
            NSString *geoNamesCacheDir = [cachesDir stringByAppendingPathComponent:@"DYYYGeoNamesCache"];
            NSFileManager *fileManager = [NSFileManager defaultManager];
            if (![fileManager fileExistsAtPath:geoNamesCacheDir]) {
                [fileManager createDirectoryAtPath:geoNamesCacheDir withIntermediateDirectories:YES attributes:nil error:nil];
            }
            NSString *cacheFilePath = [geoNamesCacheDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.plist", cacheKey]];
            if ([fileManager fileExistsAtPath:cacheFilePath]) {
                cachedData = [NSDictionary dictionaryWithContentsOfFile:cacheFilePath];
                if (cachedData) {
                    [geoNamesCache setObject:cachedData forKey:cacheKey];
                }
            }
        }

        // 3. 处理缓存数据或发起网络请求
        if (cachedData) {
            NSString *displayLocation = DYYYDisplayLocationFromGeoNamesInfo(cachedData) ?: @"未知";

            if (displayLocation.length == 0 || [displayLocation isEqualToString:@"未知"]) {
                NSString *fallbackLocation = [DYYYUtils fallbackLocationFromIPAttribution:model];
                if (fallbackLocation.length > 0) {
                    displayLocation = fallbackLocation;
                }
            }

            dispatch_async(dispatch_get_main_queue(), ^{
              NSString *currentRequestCode = objc_getAssociatedObject(label, kCurrentIPRequestCityCodeKey);
              if (![currentRequestCode isEqualToString:cityCode]) {
                  return;
              }

              DYYYApplyDisplayLocationToLabel(label, displayTime, displayLocation, colorHexString, colorSeed);
            });
        } else {
            [CityManager fetchLocationWithGeonameId:cityCode
                                  completionHandler:^(NSDictionary *locationInfo, NSError *error) {
                                    __block NSString *displayLocation = @"未知";

                                    if (error) {
                                        if ([error.domain isEqualToString:DYYYGeonamesErrorDomain]) {
                                            displayLocation = [DYYYUtils displayLocationForGeoNamesError:error model:model];
                                        } else {
                                            NSLog(@"[DYYY] GeoNames fetch failed: %@", error.localizedDescription);
                                            NSString *fallbackLocation = [DYYYUtils fallbackLocationFromIPAttribution:model];
                                            if (fallbackLocation.length > 0) {
                                                displayLocation = fallbackLocation;
                                            }
                                        }
                                    } else if (locationInfo) {
                                        BOOL shouldCacheLocation = NO;

                                        NSString *resolvedLocation = DYYYDisplayLocationFromGeoNamesInfo(locationInfo);
                                        if (resolvedLocation.length > 0) {
                                            displayLocation = resolvedLocation;
                                            shouldCacheLocation = YES;
                                        }

                                        if (displayLocation.length == 0 || [displayLocation isEqualToString:@"未知"]) {
                                            NSString *fallbackLocation = [DYYYUtils fallbackLocationFromIPAttribution:model];
                                            if (fallbackLocation.length > 0) {
                                                displayLocation = fallbackLocation;
                                            }
                                            shouldCacheLocation = NO;
                                        }

                                        if (shouldCacheLocation && ![displayLocation isEqualToString:@"未知"]) {
                                            [geoNamesCache setObject:locationInfo forKey:cacheKey];
                                            NSString *cachesDir = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES) firstObject];
                                            NSString *geoNamesCacheDir = [cachesDir stringByAppendingPathComponent:@"DYYYGeoNamesCache"];
                                            NSString *cacheFilePath = [geoNamesCacheDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.plist", cacheKey]];
                                            [locationInfo writeToFile:cacheFilePath atomically:YES];
                                        }
                                    }

                                    dispatch_async(dispatch_get_main_queue(), ^{
                                      NSString *currentRequestCode = objc_getAssociatedObject(label, kCurrentIPRequestCityCodeKey);
                                      if (![currentRequestCode isEqualToString:cityCode]) {
                                          return;
                                      }

                                      DYYYApplyDisplayLocationToLabel(label, displayTime, displayLocation, colorHexString, colorSeed);
                                    });
                                  }];
        }
    }

    else {
        // cityCodeMap 里存的**已经是「省 市」组合**（330100 → 「浙江 杭州」，
        // 120000 → 「天津」），所以直接用它，绝不能再拼一次 provinceName ——
        // 那会拼成「浙江 浙江 杭州」。
        // 旧实现是在原生文字后面追加，需要 provinceName 补上下文；
        // 整行接管后只保留 cityName 即可。
        NSString *regionText = cityName;
        DYYYApplyDisplayLocationToLabel(label, displayTime, regionText, colorHexString, colorSeed);
    }
}

+ (NSString *)fallbackLocationFromIPAttribution:(AWEAwemeModel *)model {
    if (!model) {
        return nil;
    }

    NSString *rawAttribution = nil;
    @try {
        rawAttribution = model.ipAttribution;
    } @catch (NSException *exception) {
        return nil;
    }

    if (![rawAttribution isKindOfClass:[NSString class]]) {
        return nil;
    }

    NSString *trimmedValue = [rawAttribution stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmedValue.length == 0) {
        return nil;
    }

    NSArray<NSString *> *prefixes = @[ @"IP属地：", @"IP属地:", @"IP 属地：", @"IP 属地:" ];
    for (NSString *prefix in prefixes) {
        if ([trimmedValue hasPrefix:prefix]) {
            trimmedValue = [trimmedValue substringFromIndex:prefix.length];
            break;
        }
    }

    trimmedValue = [trimmedValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

    return trimmedValue.length > 0 ? trimmedValue : nil;
}

+ (NSString *)displayLocationForGeoNamesError:(NSError *)error model:(AWEAwemeModel *)model {
    NSString *fallbackLocation = [DYYYUtils fallbackLocationFromIPAttribution:model];
    if (fallbackLocation.length > 0) {
        return fallbackLocation;
    }

    NSDictionary *status = error.userInfo[DYYYGeonamesStatusUserInfoKey];
    if ([status isKindOfClass:[NSDictionary class]]) {
        NSString *statusJSON = DYYYJSONStringFromObject(@{ @"status" : status });
        if (statusJSON.length > 0) {
            return [NSString stringWithFormat:@"未知 %@", statusJSON];
        }
    }

    NSString *message = error.localizedDescription ?: @"";
    message = [message stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (message.length > 0) {
        return [NSString stringWithFormat:@"未知 %@", message];
    }

    return @"未知";
}

#pragma mark - Public UI Utilities (公共 UI/窗口/控制器 工具)

+ (UIWindow *)getActiveWindow {
    UIWindow *fallbackWindow = [UIApplication sharedApplication].keyWindow ?: [UIApplication sharedApplication].delegate.window ?: [UIApplication sharedApplication].windows.firstObject;

    if (@available(iOS 13.0, *)) {
        UIWindowScene *activeScene = nil, *inactiveScene = nil;
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if ([scene isKindOfClass:[UIWindowScene class]]) {
                UISceneActivationState state = scene.activationState;
                if (state == UISceneActivationStateForegroundActive) {
                    activeScene = (UIWindowScene *)scene;
                    break;
                } else if (state == UISceneActivationStateForegroundInactive) {
                    if (inactiveScene == nil) {
                        inactiveScene = (UIWindowScene *)scene;
                    }
                }
            }
        }

        UIWindowScene *targetScene = activeScene ?: inactiveScene;
        if (targetScene) {
            if (@available(iOS 15.0, *)) {
                return targetScene.keyWindow ?: targetScene.windows.firstObject ?: fallbackWindow;
            } else {
                UIWindow *firstVisibleWindow = nil;

                for (UIWindow *window in targetScene.windows) {
                    if (window.isKeyWindow) {
                        return window;
                    } else if (firstVisibleWindow == nil && !window.isHidden && window.rootViewController) {
                        firstVisibleWindow = window;
                    }
                }

                return firstVisibleWindow ?: targetScene.windows.firstObject ?: fallbackWindow;
            }
        }
    }

    return fallbackWindow;
}

+ (UIViewController *)topView {
    UIWindow *window = [self getActiveWindow];
    if (!window)
        return nil;

    UIViewController *topViewController = window.rootViewController;
    while (topViewController.presentedViewController) {
        topViewController = topViewController.presentedViewController;
    }
    return topViewController;
}

+ (UIViewController *)firstAvailableViewControllerFromView:(UIView *)view {
    UIResponder *responder = view;
    while ((responder = [responder nextResponder])) {
        if ([responder isKindOfClass:[UIViewController class]]) {
            return (UIViewController *)responder;
        }
    }
    return nil;
}

+ (UIViewController *)findViewControllerOfClass:(Class)targetClass inViewController:(UIViewController *)vc {
    if (!targetClass || !vc)
        return nil;

    if ([vc isKindOfClass:targetClass]) {
        return vc;
    }

    for (UIViewController *childVC in vc.childViewControllers) {
        UIViewController *found = [self findViewControllerOfClass:targetClass inViewController:childVC];
        if (found)
            return found;
    }

    return [self findViewControllerOfClass:targetClass inViewController:vc.presentedViewController];
}

+ (UIResponder *)findAncestorResponderOfClass:(Class)targetClass fromView:(UIView *)view {
    if (!view)
        return nil;
    UIResponder *responder = view.superview;
    while (responder) {
        if ([responder isKindOfClass:targetClass]) {
            return responder;
        }
        responder = [responder nextResponder];
    }
    return nil;
}

+ (NSArray<__kindof UIView *> *)findAllSubviewsOfClass:(Class)targetClass inContainer:(id)container {
    if (!targetClass || !container) {
        return @[];
    }

    UIView *startView = nil;
    if ([container isKindOfClass:[UIView class]]) {
        startView = (UIView *)container;
    } else if ([container isKindOfClass:[UIViewController class]]) {
        startView = ((UIViewController *)container).view;
    }

    NSMutableArray *resultViews = [NSMutableArray array];
    [self _traverseViewHierarchy:startView
                        forClass:targetClass
                      usingBlock:^BOOL(UIView *foundView) {
                        [resultViews addObject:foundView];
                        return NO;
                      }];

    return [resultViews copy];
}

+ (__kindof UIView *)findSubviewOfClass:(Class)targetClass inContainer:(id)container {
    if (!targetClass || !container) {
        return nil;
    }

    UIView *startView = nil;
    if ([container isKindOfClass:[UIView class]]) {
        startView = (UIView *)container;
    } else if ([container isKindOfClass:[UIViewController class]]) {
        startView = ((UIViewController *)container).view;
    }

    __block UIView *resultView = nil;
    [self _traverseViewHierarchy:startView
                        forClass:targetClass
                      usingBlock:^BOOL(UIView *foundView) {
                        resultView = foundView;
                        return YES;
                      }];

    return resultView;
}

+ (__kindof UIView *)nearestCommonSuperviewOfViews:(NSArray<UIView *> *)views {
    if (views.count == 0)
        return nil;
    if (views.count == 1)
        return views.firstObject.superview;

    UIView *commonSuperview = views.firstObject;
    for (UIView *view in views) {
        commonSuperview = [self _nearestCommonSuperviewOfView:commonSuperview andView:view];
        if (!commonSuperview) break;
    }

    return commonSuperview;
}

+ (BOOL)containsSubviewOfClass:(Class)targetClass inContainer:(id)container {
    return [self findSubviewOfClass:targetClass inContainer:container] != nil;
}

+ (void)applyBlurEffectToView:(UIView *)view transparency:(float)userTransparency blurViewTag:(NSInteger)tag {
    if (!view)
        return;

    view.backgroundColor = [UIColor clearColor];

    UIVisualEffectView *existingBlurView = nil;
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:[UIVisualEffectView class]] && subview.tag == tag) {
            existingBlurView = (UIVisualEffectView *)subview;
            break;
        }
    }

    BOOL isDarkMode = [DYYYUtils isDarkMode];
    UIBlurEffectStyle blurStyle = isDarkMode ? UIBlurEffectStyleDark : UIBlurEffectStyleLight;

    UIView *overlayView = nil;

    if (!existingBlurView) {
        UIBlurEffect *blurEffect = [UIBlurEffect effectWithStyle:blurStyle];
        UIVisualEffectView *blurEffectView = [[UIVisualEffectView alloc] initWithEffect:blurEffect];
        blurEffectView.frame = view.bounds;
        blurEffectView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        blurEffectView.alpha = userTransparency;
        blurEffectView.tag = tag;

        overlayView = [[UIView alloc] initWithFrame:view.bounds];
        overlayView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [blurEffectView.contentView addSubview:overlayView];

        [view insertSubview:blurEffectView atIndex:0];
    } else {
        UIBlurEffect *blurEffect = [UIBlurEffect effectWithStyle:blurStyle];
        [existingBlurView setEffect:blurEffect];
        existingBlurView.alpha = userTransparency;

        for (UIView *subview in existingBlurView.contentView.subviews) {
            if ([subview isKindOfClass:[UIView class]]) {
                overlayView = subview;
                break;
            }
        }
        if (!overlayView) {
            overlayView = [[UIView alloc] initWithFrame:existingBlurView.bounds];
            overlayView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [existingBlurView.contentView addSubview:overlayView];
        }
    }
    if (overlayView) {
        CGFloat alpha = isDarkMode ? 0.2 : 0.1;
        overlayView.backgroundColor = [UIColor colorWithWhite:(isDarkMode ? 0 : 1) alpha:alpha];
    }
}

+ (void)clearBackgroundRecursivelyInView:(UIView *)view {
    if (!view)
        return;

    BOOL shouldClear = YES;

    if ([view isKindOfClass:[UIVisualEffectView class]]) {
        shouldClear = NO;  // 不清除 UIVisualEffectView 本身的背景
    } else if (view.superview && [view.superview isKindOfClass:[UIVisualEffectView class]]) {
        shouldClear = NO;  // 不清除 UIVisualEffectView 的 contentView 的背景
    }

    if (shouldClear) {
        view.backgroundColor = [UIColor clearColor];
        view.opaque = NO;
    }

    for (UIView *subview in view.subviews) {
        [self clearBackgroundRecursivelyInView:subview];
    }
}

+ (void)whitenLabelsInView:(UIView *)view exceptTexts:(NSArray<NSString *> *)exceptTexts {
    if (!view)
        return;

    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:[UILabel class]]) {
            UILabel *label = (UILabel *)subview;
            NSString *text = label.text;
            if (text.length == 0 || ![exceptTexts containsObject:text]) {
                label.textColor = [UIColor whiteColor];
            }
        }
        [self whitenLabelsInView:subview exceptTexts:exceptTexts];
    }
}

+ (NSString *)blockSignature:(id)block {
    if (!block)
        return nil;

    // Block 的内存布局（libclosure 的公开结构）：
    //   isa | flags | reserved | invoke | descriptor
    // descriptor 尾部就是 C 字符串形式的完整 ObjC 类型编码，
    // 比如 "B24@?0@"NSURLRequest"8@"NSDictionary"16" 表示
    //   返回 BOOL，block 收两个参数：请求对象与字典。
    // 这里只读这个字符串，不调用 block、不改内存，任何不认识的形态都返回 nil。
    struct DYYYBlockLayout {
        void *isa;
        volatile int32_t flags;
        int32_t reserved;
        void *invoke;
        struct DYYYBlockDescriptor *descriptor;
    };
    struct DYYYBlockDescriptor {
        unsigned long reserved;
        unsigned long size;
        void *copy;
        void *dispose;
        const char *signature;
    };

    struct DYYYBlockLayout *layout = (__bridge struct DYYYBlockLayout *)block;

    // flags 里的 BLOCK_HAS_SIGNATURE = 1 << 30
    const int32_t kHasSignature = 1 << 30;
    if (!(layout->flags & kHasSignature))
        return nil;
    if (!layout->descriptor)
        return nil;

    const char *signature = layout->descriptor->signature;
    if (!signature)
        return nil;

    return [NSString stringWithUTF8String:signature];
}

+ (NSString *)urlStringFromValue:(id)value {
    if (!value)
        return nil;

    if ([value isKindOfClass:NSString.class])
        return (NSString *)value;

    if ([value isKindOfClass:NSURL.class])
        return [(NSURL *)value absoluteString];

    // 兜底：抖音自己的 URL 包装类型能描述成字符串，也认
    if ([value respondsToSelector:@selector(description)]) {
        NSString *desc = [value description];
        if ([desc isKindOfClass:NSString.class] && desc.length > 0)
            return desc;
    }

    return nil;
}

+ (void)showToast:(NSString *)text {
    Class toastClass = NSClassFromString(@"DUXToast");
    if (toastClass && [toastClass respondsToSelector:@selector(showText:)]) {
        [toastClass performSelector:@selector(showText:) withObject:text];
    }
}

+ (BOOL)usesDouyinLightBackground {
    Class themeManagerClass = NSClassFromString(@"AWEUIThemeManager");
    SEL isLightThemeSEL = NSSelectorFromString(@"isLightTheme");
    if (themeManagerClass && [themeManagerClass respondsToSelector:isLightThemeSEL]) {
        return ((BOOL (*)(id, SEL))objc_msgSend)(themeManagerClass, isLightThemeSEL);
    }

    id themeManager = nil;
    SEL sharedManagerSEL = NSSelectorFromString(@"sharedManager");
    SEL sharedInstanceSEL = NSSelectorFromString(@"sharedInstance");
    if (themeManagerClass && [themeManagerClass respondsToSelector:sharedManagerSEL]) {
        themeManager = [themeManagerClass performSelector:sharedManagerSEL];
    } else if (themeManagerClass && [themeManagerClass respondsToSelector:sharedInstanceSEL]) {
        themeManager = [themeManagerClass performSelector:sharedInstanceSEL];
    }

    if (themeManager) {
        if ([themeManager respondsToSelector:isLightThemeSEL]) {
            return ((BOOL (*)(id, SEL))objc_msgSend)(themeManager, isLightThemeSEL);
        }

        @try {
            id lightThemeValue = [themeManager valueForKey:@"isLightTheme"];
            if ([lightThemeValue respondsToSelector:@selector(boolValue)]) {
                return [lightThemeValue boolValue];
            }
        } @catch (NSException *exception) {
        }
    }

    if (@available(iOS 13.0, *)) {
        return [UIScreen mainScreen].traitCollection.userInterfaceStyle != UIUserInterfaceStyleDark;
    }

    return YES;
}

+ (BOOL)isDarkMode {
    if (![self usesDouyinLightBackground]) {
        return YES;
    }

    return NO;
}

#pragma mark - Public File Management (公共文件管理)

+ (NSURL *)uniqueTemporaryFileURLWithFileName:(NSString *)fileName {
    NSString *name = fileName.lastPathComponent;
    if (name.length == 0 || [name isEqualToString:@"/"] || [name isEqualToString:@"."] || [name isEqualToString:@".."]) name = @"media";
    NSString *uniqueName = [NSString stringWithFormat:@"DYYY_%@_%@", NSUUID.UUID.UUIDString, name];
    return [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:uniqueName]];
}

+ (NSString *)formattedSize:(unsigned long long)size {
    NSString *dataSizeString;
    if (size < 1024) {
        dataSizeString = [NSString stringWithFormat:@"%llu B", size];
    } else if (size < 1024 * 1024) {
        dataSizeString = [NSString stringWithFormat:@"%.2f KB", (double)size / 1024.0];
    } else if (size < 1024 * 1024 * 1024) {
        dataSizeString = [NSString stringWithFormat:@"%.2f MB", (double)size / (1024.0 * 1024.0)];
    } else {
        dataSizeString = [NSString stringWithFormat:@"%.2f GB", (double)size / (1024.0 * 1024.0 * 1024.0)];
    }
    return dataSizeString;
}

+ (unsigned long long)directorySizeAtPath:(NSString *)directoryPath {
    NSFileManager *fileManager = [NSFileManager defaultManager];
    unsigned long long totalSize = 0;

    NSURL *directoryURL = [NSURL fileURLWithPath:directoryPath];

    NSArray<NSURLResourceKey> *keys = @[ NSURLIsDirectoryKey, NSURLIsSymbolicLinkKey, NSURLFileSizeKey ];

    NSDirectoryEnumerator *enumerator = [fileManager enumeratorAtURL:directoryURL
                                          includingPropertiesForKeys:keys
                                                             options:NSDirectoryEnumerationSkipsHiddenFiles
                                                        errorHandler:^BOOL(NSURL *url, NSError *error) {
                                                          NSLog(@"Error enumerating %@: %@", url.path, error);
                                                          return YES;
                                                        }];

    for (NSURL *fileURL in enumerator) {
        NSError *resourceError;
        NSDictionary<NSURLResourceKey, id> *resourceValues = [fileURL resourceValuesForKeys:keys error:&resourceError];

        if (resourceError) {
            NSLog(@"Error getting resource values for %@: %@", fileURL.path, resourceError);
            continue;
        }

        NSNumber *isDirectory = resourceValues[NSURLIsDirectoryKey];
        NSNumber *isSymbolicLink = resourceValues[NSURLIsSymbolicLinkKey];
        if (isDirectory.boolValue || isSymbolicLink.boolValue) {
            continue;
        }

        NSNumber *fileSize = resourceValues[NSURLFileSizeKey];
        if (fileSize) {
            totalSize += fileSize.unsignedLongLongValue;
        } else {
            NSLog(@"Missing file size for %@", fileURL.path);
        }
    }
    return totalSize;
}

+ (void)removeAllContentsAtPath:(NSString *)directoryPath {
    NSFileManager *fileManager = [NSFileManager defaultManager];
    BOOL isDir = NO;

    if (![fileManager fileExistsAtPath:directoryPath isDirectory:&isDir] || !isDir) {
        NSLog(@"[CacheClean] Path is not a directory or does not exist: %@", directoryPath);
        return;
    }

    NSURL *directoryURL = [NSURL fileURLWithPath:directoryPath];

    NSDirectoryEnumerator *enumerator = [fileManager enumeratorAtURL:directoryURL
                                          includingPropertiesForKeys:@[ NSURLIsDirectoryKey, NSURLIsSymbolicLinkKey ]
                                                             options:NSDirectoryEnumerationSkipsHiddenFiles
                                                        errorHandler:^BOOL(NSURL *url, NSError *enumError) {
                                                          NSLog(@"[CacheClean] Error enumerating directory %@: %@", url, enumError);
                                                          return YES;
                                                        }];

    NSMutableArray<NSURL *> *itemsToDelete = [NSMutableArray array];
    for (NSURL *itemURL in enumerator) {
        NSNumber *isSymbolicLink;
        [itemURL getResourceValue:&isSymbolicLink forKey:NSURLIsSymbolicLinkKey error:nil];
        if ([isSymbolicLink boolValue]) {
            continue;
        }
        [itemsToDelete addObject:itemURL];
    }

    for (NSURL *itemURL in [itemsToDelete reverseObjectEnumerator]) {
        NSError *removeError = nil;
        if ([fileManager removeItemAtURL:itemURL error:&removeError]) {
            // NSLog(@"[CacheClean] Successfully removed: %@", itemURL.lastPathComponent);
        } else {
            NSLog(@"[CacheClean] Error removing %@: %@", itemURL.path, removeError);
        }
    }
}

// MARK: - Cache Utilities

+ (NSString *)cacheDirectory {
    NSString *tmpDir = NSTemporaryDirectory();
    if (!tmpDir) {
        tmpDir = @"/tmp";
    }
    NSString *cacheDir = [tmpDir stringByAppendingPathComponent:@"DYYY"];

    NSFileManager *fileManager = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if (![fileManager fileExistsAtPath:cacheDir isDirectory:&isDir] || !isDir) {
        [fileManager createDirectoryAtPath:cacheDir withIntermediateDirectories:YES attributes:nil error:nil];
    }

    return cacheDir;
}

+ (void)clearCacheDirectory {
    NSString *cacheDir = [self cacheDirectory];
    [self removeAllContentsAtPath:cacheDir];
}

+ (NSString *)cachePathForFilename:(NSString *)filename {
    return [[self cacheDirectory] stringByAppendingPathComponent:filename];
}

#pragma mark - Public Media Helper Methods (公共媒体工具方法)

+ (NSString *)detectFileFormat:(NSURL *)fileURL {
    NSData *fileData = [NSData dataWithContentsOfURL:fileURL options:NSDataReadingMappedIfSafe error:nil];
    if (!fileData || fileData.length < 12) {
        return @"unknown";
    }

    const unsigned char *bytes = [fileData bytes];

    if (bytes[0] == 'R' && bytes[1] == 'I' && bytes[2] == 'F' && bytes[3] == 'F' && bytes[8] == 'W' && bytes[9] == 'E' && bytes[10] == 'B' && bytes[11] == 'P') {
        return @"webp";
    }

    if (bytes[4] == 'f' && bytes[5] == 't' && bytes[6] == 'y' && bytes[7] == 'p') {
        if (fileData.length >= 16) {
            if (bytes[8] == 'h' && bytes[9] == 'e' && bytes[10] == 'i' && bytes[11] == 'c') {
                return @"heic";
            }
            if (bytes[8] == 'h' && bytes[9] == 'e' && bytes[10] == 'i' && bytes[11] == 'f') {
                return @"heif";
            }
            return @"heif";
        }
    }

    if (bytes[0] == 'G' && bytes[1] == 'I' && bytes[2] == 'F') {
        return @"gif";
    }

    if (bytes[0] == 0x89 && bytes[1] == 'P' && bytes[2] == 'N' && bytes[3] == 'G') {
        return @"png";
    }

    if (bytes[0] == 0xFF && bytes[1] == 0xD8) {
        return @"jpeg";
    }

    return @"unknown";
}

+ (NSString *)mediaTypeDescription:(MediaType)mediaType {
    switch (mediaType) {
        case MediaTypeVideo:
            return @"视频";
        case MediaTypeImage:
            return @"图片";
        case MediaTypeAudio:
            return @"音频";
        case MediaTypeHeic:
            return @"表情包";
        default:
            return @"文件";
    }
}

+ (UIImage *)resizeImage:(UIImage *)image toSize:(CGSize)size {
    if (!image || size.width <= 0 || size.height <= 0) {
        return image;
    }
    UIGraphicsBeginImageContextWithOptions(size, NO, 0.0);
    [image drawInRect:CGRectMake(0, 0, size.width, size.height)];
    UIImage *resizedImage = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return resizedImage ?: image;
}

+ (CGRect)rectForImageAspectFit:(CGSize)imageSize inSize:(CGSize)containerSize {
    if (imageSize.width <= 0 || imageSize.height <= 0 || containerSize.width <= 0 || containerSize.height <= 0) {
        return CGRectZero;
    }

    CGFloat hScale = containerSize.width / imageSize.width;
    CGFloat vScale = containerSize.height / imageSize.height;
    CGFloat scale = MIN(hScale, vScale);

    CGFloat newWidth = imageSize.width * scale;
    CGFloat newHeight = imageSize.height * scale;

    CGFloat x = (containerSize.width - newWidth) / 2.0;
    CGFloat y = (containerSize.height - newHeight) / 2.0;

    return CGRectMake(x, y, newWidth, newHeight);
}

+ (CGAffineTransform)transformForAssetTrack:(AVAssetTrack *)track targetSize:(CGSize)targetSize {
    if (!track || targetSize.width <= 0 || targetSize.height <= 0) {
        return CGAffineTransformIdentity;
    }

    CGSize trackSize = CGSizeApplyAffineTransform(track.naturalSize, track.preferredTransform);
    trackSize = CGSizeMake(fabs(trackSize.width), fabs(trackSize.height));
    if (trackSize.width <= 0 || trackSize.height <= 0) {
        return track.preferredTransform;
    }

    CGFloat xScale = targetSize.width / trackSize.width;
    CGFloat yScale = targetSize.height / trackSize.height;
    CGFloat scale = MIN(xScale, yScale);

    CGAffineTransform transform = track.preferredTransform;
    transform = CGAffineTransformConcat(transform, CGAffineTransformMakeScale(scale, scale));

    CGFloat xOffset = (targetSize.width - trackSize.width * scale) / 2.0;
    CGFloat yOffset = (targetSize.height - trackSize.height * scale) / 2.0;
    transform = CGAffineTransformConcat(transform, CGAffineTransformMakeTranslation(xOffset, yOffset));

    return transform;
}

+ (CGAffineTransform)transformForImage:(UIImage *)image targetSize:(CGSize)targetSize {
    if (!image || targetSize.width <= 0 || targetSize.height <= 0 || image.size.width <= 0 || image.size.height <= 0) {
        return CGAffineTransformIdentity;
    }

    CGSize imageSize = image.size;
    CGFloat xScale = targetSize.width / imageSize.width;
    CGFloat yScale = targetSize.height / imageSize.height;
    CGFloat scale = MIN(xScale, yScale);

    CGAffineTransform transform = CGAffineTransformIdentity;
    transform = CGAffineTransformScale(transform, scale, scale);

    CGFloat xOffset = (targetSize.width - imageSize.width * scale) / 2.0;
    CGFloat yOffset = (targetSize.height - imageSize.height * scale) / 2.0;
    transform = CGAffineTransformTranslate(transform, xOffset / scale, yOffset / scale);

    return transform;
}

+ (BOOL)isBDImageWithHeifURL:(UIImage *)image {
    if (!image) {
        return NO;
    }

    if ([NSStringFromClass([image class]) containsString:@"BDImage"]) {
        if ([image respondsToSelector:@selector(bd_webURL)]) {
            NSURL *webURL = [image performSelector:@selector(bd_webURL)];
            if (webURL) {
                NSString *urlString = webURL.absoluteString;
                return [urlString containsString:@".heif"] || [urlString containsString:@".heic"];
            }
        }
    }

    return NO;
}

+ (NSArray *)getImagesFromYYAnimatedImageView:(YYAnimatedImageView *)imageView {
    if (!imageView || !imageView.image) {
        return nil;
    }
    if ([imageView.image respondsToSelector:@selector(images)]) {
        return [imageView.image performSelector:@selector(images)];
    }
    return nil;
}

+ (CGFloat)getDurationFromYYAnimatedImageView:(YYAnimatedImageView *)imageView {
    if (!imageView || !imageView.image) {
        return 0;
    }

    UIImage *image = imageView.image;

    if (image.images.count > 0) {
        NSTimeInterval builtInDuration = image.duration;
        if (builtInDuration <= 0) {
            builtInDuration = image.images.count * kDYYYUtilsDefaultFrameDelay;
        }
        return builtInDuration;
    }

    SEL frameCountSEL = NSSelectorFromString(@"animatedImageFrameCount");
    SEL frameDurationSEL = NSSelectorFromString(@"animatedImageDurationAtIndex:");
    if ([image respondsToSelector:frameCountSEL] && [image respondsToSelector:frameDurationSEL]) {
        NSUInteger frameCount = ((NSUInteger(*)(id, SEL))objc_msgSend)(image, frameCountSEL);
        if (frameCount > 0) {
            CGFloat totalDuration = 0;
            for (NSUInteger i = 0; i < frameCount; i++) {
                CGFloat frameDuration = ((CGFloat(*)(id, SEL, NSUInteger))objc_msgSend)(image, frameDurationSEL, i);
                totalDuration += frameDuration > 0 ? frameDuration : kDYYYUtilsDefaultFrameDelay;
            }
            if (totalDuration > 0) {
                return totalDuration;
            }
        }
    }

    SEL dataSEL = NSSelectorFromString(@"animatedImageData");
    NSData *animatedData = nil;
    if ([image respondsToSelector:dataSEL]) {
        animatedData = ((NSData *(*)(id, SEL))objc_msgSend)(image, dataSEL);
    }
    if (animatedData.length > 0) {
        CGFloat scale = image.scale > 0 ? image.scale : 1.0f;
        YYImageDecoder *decoder = DYYYUtilsCreateYYDecoderWithData(animatedData, scale);
        CGFloat decoderDuration = DYYYUtilsTotalDurationFromYYDecoder(decoder);
        if (decoderDuration > 0) {
            return decoderDuration;
        }
    }

    if ([image respondsToSelector:@selector(duration)]) {
        NSTimeInterval duration = image.duration;
        if (duration > 0) {
            return duration;
        }
    }

    id durationValue = [image valueForKey:@"duration"];
    return [durationValue respondsToSelector:@selector(floatValue)] ? [durationValue floatValue] : 0;
}

+ (BOOL)framesFromAnimatedData:(NSData *)data
                         scale:(CGFloat)scale
                        images:(NSArray<UIImage *> *_Nullable *)images
                 totalDuration:(CGFloat *_Nullable)totalDuration {
    if (images) {
        *images = nil;
    }
    if (totalDuration) {
        *totalDuration = 0;
    }
    if (!data.length) {
        return NO;
    }

    CGFloat resolvedScale = scale > 0 ? scale : 1.0f;
    YYImageDecoder *decoder = DYYYUtilsCreateYYDecoderWithData(data, resolvedScale);
    if (!decoder || decoder.frameCount == 0) {
        return NO;
    }

    NSMutableArray<UIImage *> *decodedFrames = [NSMutableArray arrayWithCapacity:decoder.frameCount];
    CGFloat durationAccumulator = 0;
    for (NSUInteger i = 0; i < decoder.frameCount; i++) {
        YYImageFrame *frame = [decoder frameAtIndex:i decodeForDisplay:YES];
        if (!frame || !frame.image) {
            continue;
        }
        [decodedFrames addObject:frame.image];
        durationAccumulator += DYYYUtilsNormalizedDelay(frame.duration);
    }

    if (decodedFrames.count == 0) {
        return NO;
    }

    if (images) {
        *images = [decodedFrames copy];
    }
    if (totalDuration) {
        *totalDuration = durationAccumulator > 0 ? durationAccumulator : decodedFrames.count * kDYYYUtilsDefaultFrameDelay;
    }

    return YES;
}

+ (BOOL)createGIFWithImages:(NSArray *)images duration:(CGFloat)duration path:(NSString *)path progress:(void (^)(float progress))progressBlock {
    if (images.count == 0 || path.length == 0) {
        return NO;
    }

    CGFloat safeDuration = duration > 0 ? duration : (0.1f * images.count);
    float frameDuration = safeDuration / images.count;
    CGImageDestinationRef destination = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], kUTTypeGIF, images.count, NULL);
    if (!destination) {
        return NO;
    }

    NSDictionary *gifProperties = @{(__bridge NSString *)kCGImagePropertyGIFDictionary : @{(__bridge NSString *)kCGImagePropertyGIFLoopCount : @0}};
    CGImageDestinationSetProperties(destination, (__bridge CFDictionaryRef)gifProperties);

    for (NSUInteger i = 0; i < images.count; i++) {
        UIImage *image = images[i];
        NSDictionary *frameProperties = @{(__bridge NSString *)kCGImagePropertyGIFDictionary : @{(__bridge NSString *)kCGImagePropertyGIFDelayTime : @(frameDuration)}};
        CGImageDestinationAddImage(destination, image.CGImage, (__bridge CFDictionaryRef)frameProperties);
        if (progressBlock) {
            progressBlock((float)(i + 1) / images.count);
        }
    }

    BOOL success = CGImageDestinationFinalize(destination);
    CFRelease(destination);
    return success;
}

+ (void)saveGIFToPhotoLibrary:(NSString *)path completion:(void (^)(BOOL success, NSError *error))completion {
    NSURL *fileURL = [NSURL fileURLWithPath:path];
    [[PHPhotoLibrary sharedPhotoLibrary]
        performChanges:^{
          PHAssetCreationRequest *request = [PHAssetCreationRequest creationRequestForAsset];
          [request addResourceWithType:PHAssetResourceTypePhoto fileURL:fileURL options:nil];
        }
        completionHandler:^(BOOL success, NSError *_Nullable error) {
          dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) {
                completion(success, error);
            }
            NSError *removeError = nil;
            [[NSFileManager defaultManager] removeItemAtPath:path error:&removeError];
            if (removeError) {
                NSLog(@"删除临时GIF文件失败: %@", removeError);
            }
          });
        }];
}

+ (void)saveGifToPhotoLibrary:(NSURL *)gifURL completion:(void (^)(BOOL success))completion {
    [[PHPhotoLibrary sharedPhotoLibrary]
        performChanges:^{
          NSData *gifData = [NSData dataWithContentsOfURL:gifURL];
          PHAssetCreationRequest *request = [PHAssetCreationRequest creationRequestForAsset];
          PHAssetResourceCreationOptions *options = [[PHAssetResourceCreationOptions alloc] init];
          options.uniformTypeIdentifier = @"com.compuserve.gif";
          [request addResourceWithType:PHAssetResourceTypePhoto data:gifData options:options];
        }
        completionHandler:^(BOOL success, NSError *_Nullable error) {
          dispatch_async(dispatch_get_main_queue(), ^{
            if (!success) {
                [DYYYUtils showToast:@"保存失败"];
            }
            [[NSFileManager defaultManager] removeItemAtPath:gifURL.path error:nil];
            if (completion) {
                completion(success);
            }
          });
        }];
}

+ (BOOL)videoHasAudio:(NSURL *)videoURL {
    AVAsset *asset = [AVAsset assetWithURL:videoURL];
    NSArray *audioTracks = [asset tracksWithMediaType:AVMediaTypeAudio];
    return audioTracks.count > 0;
}

+ (void)downloadAudioAndMergeWithVideo:(NSURL *)videoURL
                              audioURL:(NSURL *)audioURL
                            completion:(void (^)(BOOL success, NSURL *mergedURL))completion {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
      NSData *audioData = [NSData dataWithContentsOfURL:audioURL];
      if (!audioData) {
          dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) {
                completion(NO, nil);
            }
          });
          return;
      }

      NSString *audioPath = [DYYYUtils cachePathForFilename:[NSString stringWithFormat:@"temp_%@", audioURL.lastPathComponent]];
      NSURL *audioFile = [NSURL fileURLWithPath:audioPath];
      if (![audioData writeToURL:audioFile atomically:YES]) {
          dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) {
                completion(NO, nil);
            }
          });
          return;
      }

      [self mergeVideo:videoURL
             withAudio:audioFile
            completion:^(BOOL success, NSURL *mergedURL) {
              [[NSFileManager defaultManager] removeItemAtURL:audioFile error:nil];
              dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) {
                    completion(success, mergedURL);
                }
              });
            }];
    });
}

+ (void)mergeVideo:(NSURL *)videoURL
         withAudio:(NSURL *)audioURL
        completion:(void (^)(BOOL success, NSURL *mergedURL))completion {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
      AVURLAsset *videoAsset = [AVURLAsset URLAssetWithURL:videoURL options:nil];
      AVURLAsset *audioAsset = [AVURLAsset URLAssetWithURL:audioURL options:nil];
      AVAssetTrack *videoTrack = [[videoAsset tracksWithMediaType:AVMediaTypeVideo] firstObject];
      AVAssetTrack *audioTrack = [[audioAsset tracksWithMediaType:AVMediaTypeAudio] firstObject];
      if (!videoTrack || !audioTrack) {
          dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) {
                completion(NO, nil);
            }
          });
          return;
      }

      AVMutableComposition *composition = [AVMutableComposition composition];
      AVMutableCompositionTrack *compVideoTrack = [composition addMutableTrackWithMediaType:AVMediaTypeVideo preferredTrackID:kCMPersistentTrackID_Invalid];
      [compVideoTrack insertTimeRange:CMTimeRangeMake(kCMTimeZero, videoAsset.duration) ofTrack:videoTrack atTime:kCMTimeZero error:nil];

      AVMutableCompositionTrack *compAudioTrack = [composition addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:kCMPersistentTrackID_Invalid];
      [compAudioTrack insertTimeRange:CMTimeRangeMake(kCMTimeZero, videoAsset.duration) ofTrack:audioTrack atTime:kCMTimeZero error:nil];

      NSString *outputPath = [DYYYUtils cachePathForFilename:[NSString stringWithFormat:@"merged_%@", videoURL.lastPathComponent]];
      NSURL *outputURL = [NSURL fileURLWithPath:outputPath];
      if ([[NSFileManager defaultManager] fileExistsAtPath:outputPath]) {
          [[NSFileManager defaultManager] removeItemAtPath:outputPath error:nil];
      }

      AVAssetExportSession *exportSession = [[AVAssetExportSession alloc] initWithAsset:composition presetName:AVAssetExportPresetPassthrough];
      exportSession.outputURL = outputURL;
      exportSession.outputFileType = AVFileTypeMPEG4;
      [exportSession exportAsynchronouslyWithCompletionHandler:^{
        BOOL success = exportSession.status == AVAssetExportSessionStatusCompleted;
        if (!success) {
            NSLog(@"Merge export failed: %@", exportSession.error);
        } else {
            [[NSFileManager defaultManager] removeItemAtURL:videoURL error:nil];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
          if (completion) {
              completion(success, success ? outputURL : nil);
          }
        });
      }];
    });
}

+ (void)convertWebpToGifSafely:(NSURL *)webpURL completion:(void (^)(NSURL *gifURL, BOOL success))completion {
    if (!webpURL) {
        dispatch_async(dispatch_get_main_queue(), ^{
          if (completion) {
              completion(nil, NO);
          }
        });
        return;
    }

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
      NSData *webpData = [NSData dataWithContentsOfURL:webpURL options:NSDataReadingMappedIfSafe error:nil];
      if (!webpData) {
          dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) {
                completion(nil, NO);
            }
          });
          return;
      }

      NSURL *gifURL = DYYYUtilsTemporaryGIFURLForSourceURL(webpURL);
      [[NSFileManager defaultManager] removeItemAtURL:gifURL error:nil];

      BOOL success = DYYYUtilsConvertAnimatedDataWithYYDecoder(webpData, gifURL, 1.0f);
      if (!success) {
          UIImage *fallbackImage = [UIImage imageWithData:webpData];
          if (fallbackImage) {
              success = DYYYUtilsWriteStaticImageToGIF(fallbackImage, gifURL);
          }
      }

      if (!success) {
          [[NSFileManager defaultManager] removeItemAtURL:gifURL error:nil];
      }

      dispatch_async(dispatch_get_main_queue(), ^{
        if (completion) {
            completion(success ? gifURL : nil, success);
        }
      });
    });
}

+ (void)convertHeicToGif:(NSURL *)heicURL completion:(void (^)(NSURL *gifURL, BOOL success))completion {
    if (!heicURL) {
        dispatch_async(dispatch_get_main_queue(), ^{
          if (completion) {
              completion(nil, NO);
          }
        });
        return;
    }

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
      NSData *heicData = [NSData dataWithContentsOfURL:heicURL options:NSDataReadingMappedIfSafe error:nil];
      NSTimeInterval heifDuration = DYYYUtilsHEIFDurationFromData(heicData);
      NSURL *gifURL = DYYYUtilsTemporaryGIFURLForSourceURL(heicURL);
      [[NSFileManager defaultManager] removeItemAtURL:gifURL error:nil];

      BOOL success = NO;
      NSString *failureReason = nil;

      if (!heicData || heicData.length == 0) {
          failureReason = @"读取HEIC数据失败或数据为空";
      } else {
          YYImageDecoder *decoder = DYYYUtilsCreateYYDecoderWithData(heicData, 1.0f);
          if (!decoder) {
              failureReason = @"无法通过YYImageDecoder解析HEIC数据，可能是资源不是动图或SDK不可用";
          } else if (decoder.frameCount == 0) {
              failureReason = @"YYImageDecoder未解析到任何帧，HEIC资源可能不是动图";
          } else {
              success = DYYYUtilsWriteGIFUsingYYDecoder(decoder, gifURL, heifDuration);
              if (!success) {
                  failureReason = @"YYImageDecoder写入GIF失败，可能是图像数据损坏或磁盘空间不足";
              }
          }
      }

      if (!success) {
          [[NSFileManager defaultManager] removeItemAtURL:gifURL error:nil];
          if (failureReason.length > 0) {
              NSLog(@"[DYYY] convertHeicToGif失败: %@", failureReason);
          }
      }

      dispatch_async(dispatch_get_main_queue(), ^{
        if (completion) {
            completion(success ? gifURL : nil, success);
        }
      });
    });
}

#pragma mark - Public Color Scheme Methods (公共颜色方案方法)

static NSCache *_gradientColorCache;
static NSArray<UIColor *> *_baseRainbowColors;
static atomic_uint_fast64_t _rainbowRotationCounter = 0;
static os_unfair_lock _staticColorCreationLock = OS_UNFAIR_LOCK_INIT;

// +initialize 方法在类第一次被使用时调用，且只调用一次，是线程安全的
+ (void)initialize {
    if (self == [DYYYUtils class]) {
        _gradientColorCache = [[NSCache alloc] init];
        _gradientColorCache.name = @"DYYYGradientColorCache";
        // 可以自定义缓存限制，例如：
        // _gradientColorCache.countLimit = 100; // 最大缓存对象数量
        // _gradientColorCache.totalCostLimit = 10 * 1024 * 1024; // 最大缓存成本（例如10MB）

        _baseRainbowColors = @[
            [UIColor colorWithRed:1.0 green:0.0 blue:0.0 alpha:1.0],  // 红
            [UIColor colorWithRed:1.0 green:0.5 blue:0.0 alpha:1.0],  // 橙
            [UIColor colorWithRed:1.0 green:1.0 blue:0.0 alpha:1.0],  // 黄
            [UIColor colorWithRed:0.0 green:1.0 blue:0.0 alpha:1.0],  // 绿
            [UIColor colorWithRed:0.0 green:1.0 blue:1.0 alpha:1.0],  // 青
            [UIColor colorWithRed:0.0 green:0.0 blue:1.0 alpha:1.0],  // 蓝
            [UIColor colorWithRed:0.5 green:0.0 blue:0.5 alpha:1.0]   // 紫
        ];

        atomic_init(&_rainbowRotationCounter, 0);
    }
}

+ (void)applyTextColorRecursively:(UIColor *)color inView:(UIView *)view shouldExcludeViewBlock:(BOOL (^)(UIView *subview))excludeBlock {
    if (!view || !color)
        return;

    BOOL shouldExclude = NO;
    if (excludeBlock)
        shouldExclude = excludeBlock(view);

    if (!shouldExclude) {
        if ([view isKindOfClass:[UILabel class]]) {
            ((UILabel *)view).textColor = color;
        } else if ([view isKindOfClass:[UIButton class]]) {
            [(UIButton *)view setTitleColor:color forState:UIControlStateNormal];
        }
    }

    for (UIView *subview in view.subviews) {
        [self applyTextColorRecursively:color inView:subview shouldExcludeViewBlock:excludeBlock];
    }
}

+ (void)syncScheduleLabelsFromOwner:(id)owner
                        currentTime:(CGFloat)currentTime
                      totalDuration:(CGFloat)totalDuration {
    if (!DYYYGetBool(@"DYYYShowScheduleDisplay")) {
        return;
    }
    if (!owner) {
        return;
    }

    id progressSlider = nil;
    @try {
        progressSlider = [owner valueForKey:@"progressSlider"];
    } @catch (__unused NSException *exception) {
        return;
    }
    if (![progressSlider isKindOfClass:UIView.class]) {
        return;
    }

    // model 优先从控制器取，取不到再从 slider 取（不同页面挂的位置不一样）。
    id model = nil;
    @try {
        model = [owner valueForKey:@"model"];
    } @catch (__unused NSException *exception) {
        model = nil;
    }
    if (!model) {
        @try {
            model = [progressSlider valueForKey:@"model"];
        } @catch (__unused NSException *exception) {
            model = nil;
        }
    }

    [(UIView *)progressSlider dyyy_updateScheduleLabelsLegacyWithCurrentTime:currentTime
                                                              totalDuration:totalDuration
                                                                      model:model];
}

+ (void)applyColorSettingsToLabel:(UILabel *)label colorHexString:(NSString *)colorHexString {
    [self applyColorSettingsToLabel:label colorHexString:colorHexString seed:nil];
}

+ (void)applyColorSettingsToLabel:(UILabel *)label
                   colorHexString:(NSString *)colorHexString
                            seed:(NSString *)seed {
    if (!label)
        return;

    NSAttributedString *existingAttributed = nil;
    if ([label.attributedText isKindOfClass:[NSAttributedString class]] && label.attributedText.length > 0) {
        existingAttributed = label.attributedText;
    }

    NSString *textSignature = existingAttributed.string;
    if (textSignature.length == 0) {
        NSString *fallbackText = label.text ?: @"";
        textSignature = fallbackText;
    }

    if (textSignature.length == 0) {
        label.attributedText = [[NSAttributedString alloc] initWithString:@""];
        return;
    }

    UIFont *font = label.font ?: [UIFont systemFontOfSize:[UIFont systemFontSize]];
    NSString *fontName = font.fontName ?: @"";
    CGFloat fontSize = font.pointSize;

    NSString *normalizedKey = DYYYNormalizedColorKey(colorHexString);
    BOOL allowCache = normalizedKey.length == 0 ? YES : !DYYYColorKeyIsDynamic(normalizedKey);

    DYYYLabelColorState *state = objc_getAssociatedObject(label, &kLabelColorStateKey);
    if (allowCache && state && DYYYStringsEqual(state.textSignature, textSignature) && DYYYStringsEqual(state.colorKey, normalizedKey ?: @"") &&
        DYYYStringsEqual(state.fontName, fontName) && fabs(state.fontSize - fontSize) <= 0.01) {
        return;
    }

    NSMutableAttributedString *attributedText = nil;
    if (existingAttributed) {
        attributedText = [[NSMutableAttributedString alloc] initWithAttributedString:existingAttributed];
    } else {
        attributedText = [[NSMutableAttributedString alloc] initWithString:textSignature];
    }

    NSRange fullRange = NSMakeRange(0, attributedText.length);
    [attributedText removeAttribute:NSForegroundColorAttributeName range:fullRange];
    [attributedText removeAttribute:NSStrokeColorAttributeName range:fullRange];
    [attributedText removeAttribute:NSStrokeWidthAttributeName range:fullRange];
    [attributedText removeAttribute:NSShadowAttributeName range:fullRange];

    if (![attributedText attribute:NSFontAttributeName atIndex:0 effectiveRange:nil] && font) {
        [attributedText addAttribute:NSFontAttributeName value:font range:fullRange];
    }

    if (!colorHexString || colorHexString.length == 0) {
        [attributedText addAttribute:NSForegroundColorAttributeName value:[UIColor whiteColor] range:fullRange];
    } else {
        CGSize maxTextSize = CGSizeMake(CGFLOAT_MAX, label.bounds.size.height);
        CGRect textRect =
            [attributedText boundingRectWithSize:maxTextSize options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading context:nil];
        CGFloat actualTextWidth = MAX(1.0, ceil(textRect.size.width));

        UIColor *finalTextColor = [self colorFromSchemeHexString:colorHexString targetWidth:actualTextWidth seed:[self colorSeedFromString:seed]];

        if (finalTextColor) {
            [attributedText addAttribute:NSForegroundColorAttributeName value:finalTextColor range:fullRange];
        } else {
            [attributedText addAttribute:NSForegroundColorAttributeName value:[UIColor whiteColor] range:fullRange];
        }
    }

    label.attributedText = attributedText;

    if (!state) {
        state = [[DYYYLabelColorState alloc] init];
        objc_setAssociatedObject(label, &kLabelColorStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    state.textSignature = [textSignature copy];
    state.colorKey = normalizedKey ?: @"";
    state.fontName = fontName;
    state.fontSize = fontSize;
}

+ (void)applyStrokeToLabel:(UILabel *)label strokeColor:(UIColor *)strokeColor strokeWidth:(CGFloat)strokeWidth {
    if (!label || label.attributedText.length == 0) {
        return;
    }
    NSMutableAttributedString *mutableAttributedText = [[NSMutableAttributedString alloc] initWithAttributedString:label.attributedText];
    NSRange fullRange = NSMakeRange(0, mutableAttributedText.length);

    // 先移除现有的描边属性，确保新的描边能完全生效
    [mutableAttributedText removeAttribute:NSStrokeColorAttributeName range:fullRange];
    [mutableAttributedText removeAttribute:NSStrokeWidthAttributeName range:fullRange];

    if (strokeColor && strokeWidth != 0) {  // 只有当描边颜色和宽度有效时才应用
        [mutableAttributedText addAttribute:NSStrokeColorAttributeName value:strokeColor range:fullRange];
        [mutableAttributedText addAttribute:NSStrokeWidthAttributeName value:@(strokeWidth) range:fullRange];
    }
    label.attributedText = mutableAttributedText;
}

+ (void)applyShadowToLabel:(UILabel *)label shadow:(NSShadow *)shadow {
    if (!label || label.attributedText.length == 0) {
        return;
    }
    NSMutableAttributedString *mutableAttributedText = [[NSMutableAttributedString alloc] initWithAttributedString:label.attributedText];
    NSRange fullRange = NSMakeRange(0, mutableAttributedText.length);

    // 先移除现有的阴影属性，确保新的阴影能完全生效
    [mutableAttributedText removeAttribute:NSShadowAttributeName range:fullRange];

    if (shadow) {  // 只有当阴影对象有效时才应用
        [mutableAttributedText addAttribute:NSShadowAttributeName value:shadow range:fullRange];
    }
    label.attributedText = mutableAttributedText;
}

+ (UIColor *)colorFromSchemeHexString:(NSString *)hexString targetWidth:(CGFloat)targetWidth {
    return [self colorFromSchemeHexString:hexString targetWidth:targetWidth seed:0];
}

+ (UIColor *)colorFromSchemeHexString:(NSString *)hexString
                          targetWidth:(CGFloat)targetWidth
                                 seed:(uint64_t)seed {
    if (!hexString || hexString.length == 0) {
        return [UIColor whiteColor];
    }

    NSString *trimmedHexString = [hexString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *lowercaseHexString = [trimmedHexString lowercaseString];

    // 1. 处理随机纯色（不缓存）
    if ([lowercaseHexString isEqualToString:@"random"] || [lowercaseHexString isEqualToString:@"#random"]) {
        return [self _randomColorWithSeed:seed];
    }
    // 2. 处理随机渐变（不缓存）
    if ([lowercaseHexString isEqualToString:@"random_gradient"] || [lowercaseHexString isEqualToString:@"#random_gradient"]) {
        // 三个色由 seed 依次派生，保证同一 seed 得到同一组渐变。
        NSArray<UIColor *> *randomGradientColors = nil;
        if (seed == 0) {
            randomGradientColors = @[ [self _randomColor], [self _randomColor], [self _randomColor] ];
        } else {
            randomGradientColors = @[
                [self _randomColorWithSeed:seed],
                [self _randomColorWithSeed:seed ^ 0x9E3779B97F4A7C15ULL],
                [self _randomColorWithSeed:seed ^ 0xC2B2AE3D27D4EB4FULL]
            ];
        }
        CGSize patternSize = CGSizeMake(MAX(1.0, ceil(targetWidth)), 1);
        UIImage *gradientImage = [self _imageWithGradientColors:randomGradientColors size:patternSize];
        if (gradientImage) {
            return [UIColor colorWithPatternImage:gradientImage];
        }
        return [UIColor whiteColor];  // Fallback
    }

    // 3. 处理旋转彩虹（缓存）
    CGFloat quantizedWidth = ceil(targetWidth);
    if ([lowercaseHexString isEqualToString:@"rainbow_rotating"] || [lowercaseHexString isEqualToString:@"#rainbow_rotating"]) {
        NSUInteger count = _baseRainbowColors.count;
        if (count == 0)
            return [UIColor whiteColor];

        // 有种子时用种子决定旋转起点（同一条作品固定），无种子时退回自增（每次不同）。
        uint_fast64_t currentRotationIndex = (seed != 0) ? (uint_fast64_t)(seed % count)
                                                          : (atomic_fetch_add(&_rainbowRotationCounter, 1) % count);

        NSString *cacheKey = [NSString stringWithFormat:@"%@_%.0f_idx_%llu", lowercaseHexString, quantizedWidth, currentRotationIndex];

        UIColor *cachedColor = [_gradientColorCache objectForKey:cacheKey];
        if (cachedColor) {
            return cachedColor;
        }

        NSArray<UIColor *> *rotatedColors = [self _rotatedRainbowColorsForIndex:currentRotationIndex];
        CGSize patternSize = CGSizeMake(MAX(1.0, quantizedWidth), 1);
        UIImage *gradientImage = [self _imageWithGradientColors:rotatedColors size:patternSize];

        if (gradientImage) {
            UIColor *finalColor = [UIColor colorWithPatternImage:gradientImage];
            if (finalColor)
                [_gradientColorCache setObject:finalColor forKey:cacheKey];
            return finalColor;
        }
        return [UIColor whiteColor];
    }

    // 4. 处理静态颜色（缓存）
    NSString *cacheKey = [NSString stringWithFormat:@"%@_%.0f", lowercaseHexString, quantizedWidth];

    UIColor *cachedColor = [_gradientColorCache objectForKey:cacheKey];
    if (cachedColor) {
        return cachedColor;
    }

    os_unfair_lock_lock(&_staticColorCreationLock);
    @try {
        cachedColor = [_gradientColorCache objectForKey:cacheKey];
        if (cachedColor)
            return cachedColor;

        UIColor *finalColor = nil;
        NSArray<UIColor *> *gradientColors = [self _staticGradientColorsForHexString:hexString];
        if (gradientColors && gradientColors.count > 0) {
            CGSize patternSize = CGSizeMake(MAX(1.0, quantizedWidth), 1);
            UIImage *gradientImage = [self _imageWithGradientColors:gradientColors size:patternSize];

            if (gradientImage) {
                finalColor = [UIColor colorWithPatternImage:gradientImage];
            }
        } else {
            UIColor *singleColor = [self _colorFromHexString:trimmedHexString];
            if (singleColor) {
                finalColor = singleColor;
            }
        }

        if (finalColor) {
            [_gradientColorCache setObject:finalColor forKey:cacheKey];
        }
        // 解析失败（例如填了非法十六进制）不要返回 nil——
        // 上层会把它写成 label.textColor = nil，视觉上变成系统默认黑，
        // 表现为「固定颜色模式下默认是黑色」。退回白色，与空串的处理保持一致。
        return finalColor ?: [UIColor whiteColor];
    } @finally {
        os_unfair_lock_unlock(&_staticColorCreationLock);
    }

    return [UIColor whiteColor];
}

+ (CALayer *)layerFromSchemeHexString:(NSString *)hexString frame:(CGRect)frame {
    if (!hexString || hexString.length == 0 || CGRectIsEmpty(frame)) {
        return nil;
    }

    NSString *trimmedHexString = [hexString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *lowercaseHexString = [trimmedHexString lowercaseString];

    // 处理动态颜色方案，直接生成 CALayer
    if ([lowercaseHexString isEqualToString:@"random"] || [lowercaseHexString isEqualToString:@"#random"]) {
        CALayer *layer = [CALayer layer];
        layer.frame = frame;
        layer.backgroundColor = [self _randomColor].CGColor;
        return layer;
    }
    if ([lowercaseHexString isEqualToString:@"rainbow_rotating"] || [lowercaseHexString isEqualToString:@"#rainbow_rotating"]) {
        CAGradientLayer *gradientLayer = [CAGradientLayer layer];
        gradientLayer.frame = frame;

        NSUInteger count = _baseRainbowColors.count;
        if (count == 0)
            return nil;
        uint_fast64_t currentRotationIndex = atomic_fetch_add(&_rainbowRotationCounter, 1) % count;     // 同样原子递增
        NSArray<UIColor *> *rotatedColors = [self _rotatedRainbowColorsForIndex:currentRotationIndex];  // 使用指定索引获取颜色数组

        NSMutableArray *cgColors = [NSMutableArray arrayWithCapacity:rotatedColors.count];
        for (UIColor *color in rotatedColors) {
            [cgColors addObject:(__bridge id)color.CGColor];
        }
        gradientLayer.colors = cgColors;
        gradientLayer.startPoint = CGPointMake(0.0, 0.5);
        gradientLayer.endPoint = CGPointMake(1.0, 0.5);
        return gradientLayer;
    }
    if ([lowercaseHexString isEqualToString:@"random_gradient"] || [lowercaseHexString isEqualToString:@"#random_gradient"]) {
        CAGradientLayer *gradientLayer = [CAGradientLayer layer];
        gradientLayer.frame = frame;

        NSMutableArray *cgColors = [NSMutableArray arrayWithCapacity:3];
        for (int i = 0; i < 3; i++) {
            [cgColors addObject:(__bridge id)[self _randomColor].CGColor];
        }
        gradientLayer.colors = cgColors;
        gradientLayer.startPoint = CGPointMake(0.0, 0.5);
        gradientLayer.endPoint = CGPointMake(1.0, 0.5);
        return gradientLayer;
    }

    // 解析静态渐变颜色数组
    NSArray<UIColor *> *gradientColors = [self _staticGradientColorsForHexString:hexString];
    if (gradientColors && gradientColors.count > 0) {
        CAGradientLayer *gradientLayer = [CAGradientLayer layer];
        gradientLayer.frame = frame;

        NSMutableArray *cgColors = [NSMutableArray arrayWithCapacity:gradientColors.count];
        for (UIColor *color in gradientColors) {
            [cgColors addObject:(__bridge id)color.CGColor];
        }
        gradientLayer.colors = cgColors;

        gradientLayer.startPoint = CGPointMake(0.0, 0.5);
        gradientLayer.endPoint = CGPointMake(1.0, 0.5);

        return gradientLayer;
    } else {  // 如果不是渐变，则尝试作为单色处理
        UIColor *singleColor = [self _colorFromHexString:trimmedHexString];
        if (singleColor) {
            CALayer *layer = [CALayer layer];
            layer.frame = frame;
            layer.backgroundColor = singleColor.CGColor;
            return layer;
        }
    }

    return nil;  // 无法解析的颜色方案
}

#pragma mark - Private Helper Methods (私有辅助方法)

/*
 * @brief 私有辅助方法：计算两个指定视图的最近公共父视图。
 * @param first 第一个视图。
 * @param second 第二个视图。
 * @return 两个视图的最近公共父视图，如果不存在则返回 nil。
 */
+ (__kindof UIView *)_nearestCommonSuperviewOfView:(UIView *)first andView:(UIView *)second {
    NSMutableSet *ancestors = [NSMutableSet set];
    UIView *view = first;
    while (view) {
        [ancestors addObject:view];
        view = view.superview;
    }

    view = second;
    while (view) {
        if ([ancestors containsObject:view]) {
            return view;
        }
        view = view.superview;
    }

    return nil;
}

/**
 * @brief 私有辅助方法：核心遍历引擎，使用 block 回调处理匹配的视图。
 * @param view 要遍历的根视图。
 * @param targetClass 要匹配的类。
 * @param block 找到匹配视图时执行的回调。返回 YES 可立即中止遍历。
 * @return 如果遍历被中止，则返回 YES。
 */
+ (BOOL)_traverseViewHierarchy:(UIView *)view forClass:(Class)targetClass usingBlock:(BOOL (^)(UIView *foundView))block {
    if (!view || !targetClass || !block) {
        return NO;
    }

    if ([view isKindOfClass:targetClass]) {
        if (block(view)) {
            return YES;
        }
    }

    for (UIView *subview in view.subviews) {
        if ([self _traverseViewHierarchy:subview forClass:targetClass usingBlock:block]) {
            return YES;
        }
    }

    return NO;
}

/**
 * @brief 私有辅助方法：解析单个十六进制颜色字符串。
 * @param hexString 十六进制颜色字符串，例如 "#FF0000", "FF0000", "#F00", "F00", "#AARRGGBB"
 * @return 解析出的 UIColor 对象。如果格式无效，返回 nil。
 */
+ (UIColor *)_colorFromHexString:(NSString *)hexString {
    NSString *colorString = [[hexString stringByReplacingOccurrencesOfString:@"#" withString:@""] uppercaseString];
    CGFloat alpha = 1.0;
    unsigned int hexValue = 0;
    NSScanner *scanner = [NSScanner scannerWithString:colorString];

    BOOL scanSuccess = NO;
    if (colorString.length == 8) {  // AARRGGBB
        if ([scanner scanHexInt:&hexValue]) {
            alpha = ((hexValue & 0xFF000000) >> 24) / 255.0;
            scanSuccess = YES;
        }
    } else if (colorString.length == 6) {  // RRGGBB
        if ([scanner scanHexInt:&hexValue]) {
            scanSuccess = YES;
        }
    } else if (colorString.length == 3) {  // RGB (简写)
        NSString *r = [colorString substringWithRange:NSMakeRange(0, 1)];
        NSString *g = [colorString substringWithRange:NSMakeRange(1, 1)];
        NSString *b = [colorString substringWithRange:NSMakeRange(2, 1)];
        NSString *expandedColorString = [NSString stringWithFormat:@"%@%@%@%@%@%@", r, r, g, g, b, b];
        NSScanner *expandedScanner = [NSScanner scannerWithString:expandedColorString];
        if ([expandedScanner scanHexInt:&hexValue]) {
            scanSuccess = YES;
        }
    }
    if (!scanSuccess) {
        return nil;  // 返回 nil 表示解析失败
    }
    CGFloat red = ((hexValue & 0x00FF0000) >> 16) / 255.0;
    CGFloat green = ((hexValue & 0x0000FF00) >> 8) / 255.0;
    CGFloat blue = (hexValue & 0x000000FF) / 255.0;

    return [UIColor colorWithRed:red green:green blue:blue alpha:alpha];
}

/**
 * @brief 私有辅助方法：生成一个随机颜色。
 * @return 随机生成的 UIColor 对象。
 */
+ (UIColor *)_randomColor {
    return [self _randomColorWithSeed:0];
}

// FNV-1a：把任意字符串折成稳定的 64 位种子。空串/nil → 0（表示无种子）。
+ (NSArray<NSString *> *)colorModeOptions {
    return @[ @"固定颜色", @"随机纯色", @"随机渐变", @"固定彩虹", @"自定义渐变", @"旋转彩虹" ];
}

+ (NSString *)colorSchemeForMode:(NSString *)mode
                       fixedValue:(NSString *)fixedValue
                    gradientValue:(NSString *)gradientValue {
    NSString *normalizedMode = [mode isKindOfClass:NSString.class] ? mode : nil;
    if (normalizedMode.length == 0) {
        normalizedMode = @"固定颜色";
    }

    if ([normalizedMode isEqualToString:@"随机纯色"]) {
        return @"random";
    }
    if ([normalizedMode isEqualToString:@"随机渐变"]) {
        return @"random_gradient";
    }
    if ([normalizedMode isEqualToString:@"固定彩虹"]) {
        return @"rainbow";
    }
    if ([normalizedMode isEqualToString:@"旋转彩虹"]) {
        return @"rainbow_rotating";
    }
    if ([normalizedMode isEqualToString:@"自定义渐变"]) {
        NSString *cleanGradient = [gradientValue isKindOfClass:NSString.class]
                                      ? [gradientValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
                                      : nil;
        // 解析层要求至少两个色，这里不做额外校验，交给它兜底。
        return cleanGradient.length > 0 ? cleanGradient : nil;
    }

    // 固定颜色（含未知模式）
    NSString *cleanFixed = [fixedValue isKindOfClass:NSString.class]
                               ? [fixedValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
                               : nil;
    return cleanFixed.length > 0 ? cleanFixed : nil;
}

+ (uint64_t)colorSeedFromString:(NSString *)string {
    if (![string isKindOfClass:NSString.class] || string.length == 0) {
        return 0;
    }
    uint64_t hash = 14695981039346656037ULL;
    NSUInteger length = string.length;
    for (NSUInteger i = 0; i < length; i++) {
        hash ^= (uint64_t)[string characterAtIndex:i];
        hash *= 1099511628211ULL;
    }
    return hash == 0 ? 1 : hash;
}

// seed == 0 → 保持原先的真随机（arc4random），供未传种子的调用点使用。
// seed != 0 → 用 LCG 从种子推出一组确定性的 RGB，同一个种子永远得到同一个颜色。
+ (UIColor *)_randomColorWithSeed:(uint64_t)seed {
    if (seed == 0) {
        return [UIColor colorWithRed:(CGFloat)arc4random_uniform(256) / 255.0
                               green:(CGFloat)arc4random_uniform(256) / 255.0
                                blue:(CGFloat)arc4random_uniform(256) / 255.0
                               alpha:1.0];
    }
    uint64_t state = seed;
    const uint64_t multiplier = 6364136223846793005ULL;
    const uint64_t increment = 1442695040888963407ULL;

    state = state * multiplier + increment;
    CGFloat red = (CGFloat)((state >> 33) & 0xFF) / 255.0;
    state = state * multiplier + increment;
    CGFloat green = (CGFloat)((state >> 33) & 0xFF) / 255.0;
    state = state * multiplier + increment;
    CGFloat blue = (CGFloat)((state >> 33) & 0xFF) / 255.0;

    // 太暗的颜色在深色视频上几乎看不见，抬一个下限。
    CGFloat brightness = (red + green + blue) / 3.0;
    if (brightness < 0.35) {
        CGFloat lift = 0.35 - brightness;
        red = MIN(1.0, red + lift);
        green = MIN(1.0, green + lift);
        blue = MIN(1.0, blue + lift);
    }
    return [UIColor colorWithRed:red green:green blue:blue alpha:1.0];
}

// 私有辅助方法：根据指定的起始索引获取旋转状态的彩虹颜色数组
+ (NSArray<UIColor *> *)_rotatedRainbowColorsForIndex:(uint_fast64_t)startIndex {
    NSUInteger count = _baseRainbowColors.count;
    if (count == 0)
        return @[];

    NSMutableArray<UIColor *> *rotatedColors = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) {
        [rotatedColors addObject:_baseRainbowColors[(startIndex + i) % count]];
    }
    return [rotatedColors copy];
}

/**
 * @brief 私有辅助方法：解析预定义或逗号分隔的渐变颜色字符串。
 * @param hexString 颜色方案字符串，例如 "rainbow" 或 "red,blue,#00FF00"
 * @return 颜色数组，如果不是静态渐变方案，返回 nil。
 */
+ (NSArray<UIColor *> *)_staticGradientColorsForHexString:(NSString *)hexString {
    NSString *trimmedHexString = [hexString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *lowercaseHexString = [trimmedHexString lowercaseString];

    if ([lowercaseHexString isEqualToString:@"rainbow"] || [lowercaseHexString isEqualToString:@"#rainbow"]) {
        return _baseRainbowColors;
    }

    if ([trimmedHexString containsString:@","]) {
        // 处理逗号分隔的多色渐变
        NSArray *hexComponents = [trimmedHexString componentsSeparatedByString:@","];
        NSMutableArray *gradientColors = [NSMutableArray array];
        for (NSString *hex in hexComponents) {
            UIColor *color = [self _colorFromHexString:hex];
            if (color)
                [gradientColors addObject:color];
        }
        if (gradientColors.count >= 2) {  // 渐变至少要有两种颜色
            return [gradientColors copy];
        }
    }

    return nil;
}

+ (UIImage *)_imageWithGradientColors:(NSArray<UIColor *> *)colors size:(CGSize)size {
    if (!colors || colors.count < 2 || size.width <= 0 || size.height <= 0) {
        return nil;
    }

    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];

    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *_Nonnull rendererContext) {
      CGContextRef context = rendererContext.CGContext;

      CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
      NSMutableArray *cgColors = [NSMutableArray array];
      for (UIColor *color in colors) {
          [cgColors addObject:(__bridge id)color.CGColor];
      }

      CGGradientRef gradient = CGGradientCreateWithColors(colorSpace, (CFArrayRef)cgColors, NULL);

      CGPoint startPoint = CGPointMake(0, 0);
      CGPoint endPoint = CGPointMake(size.width, 0);

      CGContextDrawLinearGradient(context, gradient, startPoint, endPoint, 0);

      CGGradientRelease(gradient);
      CGColorSpaceRelease(colorSpace);
    }];

    return image;
}

#pragma mark - Version Utilities

+ (NSComparisonResult)compareVersion:(NSString *)lhs toVersion:(NSString *)rhs {
    if (lhs.length == 0 && rhs.length == 0) {
        return NSOrderedSame;
    }
    if (lhs.length == 0) {
        return NSOrderedAscending;
    }
    if (rhs.length == 0) {
        return NSOrderedDescending;
    }

    NSArray<NSString *> *lhsComponents = [lhs componentsSeparatedByString:@"."];
    NSArray<NSString *> *rhsComponents = [rhs componentsSeparatedByString:@"."];
    NSUInteger maxCount = MAX(lhsComponents.count, rhsComponents.count);

    for (NSUInteger idx = 0; idx < maxCount; idx++) {
        NSInteger lhsValue = (idx < lhsComponents.count) ? lhsComponents[idx].integerValue : 0;
        NSInteger rhsValue = (idx < rhsComponents.count) ? rhsComponents[idx].integerValue : 0;

        if (lhsValue < rhsValue) {
            return NSOrderedAscending;
        }
        if (lhsValue > rhsValue) {
            return NSOrderedDescending;
        }
    }

    return NSOrderedSame;
}

#pragma mark - Debug Utilities (调试工具)

static NSString *DYYYSafeDescription(id _Nullable obj) {
    if (!obj) {
        return @"";
    }
    NSString *desc = nil;
    @try {
        desc = [obj description];
    } @catch (NSException *e) {
        return @"<desc-exception>";
    }
    if (desc.length > 200) {
        desc = [desc substringToIndex:200];
    }
    desc = [desc stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    desc = [desc stringByReplacingOccurrencesOfString:@"\r" withString:@" "];
    return desc;
}

static void DYYYAppendViewTree(UIView *view, NSMutableString *buffer, NSUInteger depth) {
    if (!view || !buffer) {
        return;
    }

    NSMutableString *indent = [NSMutableString string];
    for (NSUInteger i = 0; i < depth; i++) {
        [indent appendString:@"  "];
    }

    CGRect frame = view.frame;
    NSString *className = NSStringFromClass([view class]);
    NSString *accessibility = view.accessibilityLabel ?: @"";
    NSString *extra = @"";

    // 全屏诊断三要素：背景色（谁在涂黑底）、裁剪（谁把 926 裁成 843）、不透明
    NSString *bgDesc = @"(nil)";
    CGColorRef bg = view.backgroundColor.CGColor;
    if (bg) {
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if (CGColorGetNumberOfComponents(bg) >= 3 && CGColorSpaceGetModel(CGColorGetColorSpace(bg)) == kCGColorSpaceModelRGB) {
            CGFloat comps[4] = {0};
            size_t n = CGColorGetNumberOfComponents(bg) < 4 ? CGColorGetNumberOfComponents(bg) : 4;
            const CGFloat *raw = CGColorGetComponents(bg);
            for (size_t i = 0; i < n; i++) comps[i] = raw[i];
            r = comps[0]; g = comps[1]; b = comps[2]; a = comps[3];
            bgDesc = [NSString stringWithFormat:@"rgba(%.3f,%.3f,%.3f,%.2f)", r, g, b, a];
        } else {
            bgDesc = @"(非RGB)";
        }
    }
    extra = [NSString stringWithFormat:@" bg=%@ clip=%d opaque=%d",
             bgDesc, view.clipsToBounds, view.opaque];

    if ([view isKindOfClass:[UILabel class]]) {
        NSString *text = ((UILabel *)view).text ?: @"";
        extra = [NSString stringWithFormat:@" text=\"%@\"", DYYYSafeDescription(text)];
    } else if ([view isKindOfClass:[UIButton class]]) {
        NSString *title = [((UIButton *)view) titleForState:UIControlStateNormal] ?: @"";
        extra = [NSString stringWithFormat:@" title=\"%@\"", DYYYSafeDescription(title)];
    } else if ([view isKindOfClass:[UIImageView class]]) {
        UIImage *image = ((UIImageView *)view).image;
        if (image) {
            extra = [NSString stringWithFormat:@" image=%@x%@",
                     @(image.size.width), @(image.size.height)];
        }
    }

    [buffer appendFormat:@"%@<%@: %p> frame={%.1f,%.1f,%.1f,%.1f} alpha=%.2f hidden=%d uie=%d tag=%ld a11y=\"%@\"%@\n",
     indent,
     className,
     view,
     frame.origin.x, frame.origin.y, frame.size.width, frame.size.height,
     view.alpha,
     view.hidden,
     view.userInteractionEnabled,
     (long)view.tag,
     DYYYSafeDescription(accessibility),
     extra];

    for (UIView *subview in view.subviews) {
        DYYYAppendViewTree(subview, buffer, depth + 1);
    }
}

+ (void)dumpAllWindowsViewTreeToFile:(NSString *)filePath {
    if (filePath.length == 0) {
        return;
    }

    // 快照在主线程采集（UIView 属性只能在主线程读取）
    NSMutableString *buffer = [NSMutableString stringWithCapacity:64 * 1024];
    NSDate *now = [NSDate date];
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
    [buffer appendFormat:@"# DYYY view tree dump @ %@\n", [formatter stringFromDate:now]];

    NSArray<UIWindow *> *windows = [UIApplication sharedApplication].windows;
    [buffer appendFormat:@"# windows count = %lu\n\n", (unsigned long)windows.count];
    NSUInteger windowIndex = 0;
    for (UIWindow *window in windows) {
        [buffer appendFormat:@"==== Window[%lu] %@ keyWindow=%d level=%.1f hidden=%d alpha=%.2f ====\n",
         (unsigned long)windowIndex,
         NSStringFromClass([window class]),
         window.isKeyWindow,
         (double)window.windowLevel,
         window.hidden,
         window.alpha];
        DYYYAppendViewTree(window, buffer, 0);
        [buffer appendString:@"\n"];
        windowIndex++;
    }

    NSString *targetPath = filePath;

    // 后台线程写入，避免阻塞 UI
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        // #45：不用 Foundation writeToFile（内部 fsync/扩展属性路径有 C++
        // assert，第六份 .ips 实锤 SIGABRT 且 @try 接不住 C++ 异常）。
        // 改用纯 POSIX write：无异常路径，错误全走返回值。
        @try {
        NSString *parentDir = [targetPath stringByDeletingLastPathComponent];
        if (parentDir.length) [[NSFileManager defaultManager] createDirectoryAtPath:parentDir withIntermediateDirectories:YES attributes:nil error:nil];
        const char *cPath = targetPath.fileSystemRepresentation;
        int fd = open(cPath, O_WRONLY | O_CREAT | O_TRUNC, 0644);
        if (fd < 0) { NSLog(@"[DYYY] dump open fail errno=%d path=%@", errno, targetPath); return; }
        NSData *data = [buffer dataUsingEncoding:NSUTF8StringEncoding];
        const void *bytes = data.bytes;
        NSUInteger remaining = data.length, written = 0;
        while (remaining > 0) {
            ssize_t w = write(fd, (const char *)bytes + written, remaining);
            if (w <= 0) { if (errno == EINTR) continue; NSLog(@"[DYYY] dump write fail errno=%d", errno); close(fd); return; }
            written += w; remaining -= w;
        }
        fsync(fd);
        close(fd);
        NSLog(@"[DYYY] dump view tree to %@ size=%lu (posix)", targetPath, (unsigned long)data.length);
        } @catch (NSException *e) {
            NSLog(@"[DYYY] dump view tree exception: %@", e.name);
        }
    });
}


#pragma mark - 相册作品说明元数据

+ (NSString *)authorProfileURL:(AWEUserModel *)author {
    if (!author) {
        return nil;
    }

    if ([author respondsToSelector:@selector(secUserID)]) {
        NSString *secUserID = author.secUserID;
        if ([secUserID isKindOfClass:[NSString class]] && secUserID.length > 0) {
            return [NSString stringWithFormat:@"https://www.douyin.com/user/%@", secUserID];
        }
    }

    return nil;
}

+ (NSString *)compactAlbumURL:(NSString *)rawURL {
    if (![rawURL isKindOfClass:[NSString class]] || rawURL.length == 0) {
        return nil;
    }

    NSURLComponents *components = [NSURLComponents componentsWithString:rawURL];
    NSString *scheme = components.scheme.lowercaseString;
    NSString *host = components.host.lowercaseString;
    NSString *path = components.percentEncodedPath.length > 0 ? components.percentEncodedPath : components.path;
    if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) {
        return nil;
    }
    if (host.length == 0 || path.length == 0 || ![path hasPrefix:@"/"]) {
        return nil;
    }

    // 只保留协议、域名和路径，明确丢弃 query 与 fragment，避免把分享追踪参数写入相册。
    return [NSString stringWithFormat:@"%@://%@%@", scheme, host, path];
}

+ (NSString *)albumDescriptionForAwemeModel:(AWEAwemeModel *)awemeModel authorProfileURL:(NSString *)authorProfileURL workURL:(NSString *)workURL {
    if (!awemeModel) {
        return nil;
    }

    NSMutableArray<NSString *> *fields = [NSMutableArray array];
    AWEUserModel *author = awemeModel.author;
    NSString *nickname = author.nickname;
    if ([nickname isKindOfClass:[NSString class]] && nickname.length > 0) {
        [fields addObject:[NSString stringWithFormat:@"抖音作者：%@", nickname]];
    }

    NSString *displayID = nil;
    if ([author respondsToSelector:@selector(uniqueIDForShow)]) {
        displayID = [author uniqueIDForShow];
    }
    if (![displayID isKindOfClass:[NSString class]] || displayID.length == 0) {
        if ([author respondsToSelector:@selector(tiktokDisplayID)]) {
            displayID = [author tiktokDisplayID];
        }
    }
    if (![displayID isKindOfClass:[NSString class]] || displayID.length == 0) {
        displayID = author.shortID;
    }
    if ([displayID isKindOfClass:[NSString class]] && displayID.length > 0) {
        [fields addObject:[NSString stringWithFormat:@"作者 ID：%@", displayID]];
    }

    NSString *resolvedAuthorProfileURL = authorProfileURL.length > 0 ? authorProfileURL : [self authorProfileURL:author];
    if ([resolvedAuthorProfileURL isKindOfClass:[NSString class]] && resolvedAuthorProfileURL.length > 0) {
        [fields addObject:[NSString stringWithFormat:@"作者主页：%@", resolvedAuthorProfileURL]];
    }

    NSString *caption = nil;
    if ([awemeModel respondsToSelector:@selector(caption)]) {
        caption = awemeModel.caption;
    }
    if (![caption isKindOfClass:[NSString class]] || caption.length == 0) {
        caption = awemeModel.descriptionString;
    }
    if ([caption isKindOfClass:[NSString class]] && caption.length > 0) {
        [fields addObject:[NSString stringWithFormat:@"作品文案：%@", caption]];
    }

    NSString *resolvedWorkURL = [self compactAlbumURL:workURL.length > 0 ? workURL : awemeModel.shareURL];
    if ([resolvedWorkURL isKindOfClass:[NSString class]] && resolvedWorkURL.length > 0) {
        [fields addObject:[NSString stringWithFormat:@"作品链接：%@", resolvedWorkURL]];
    }

    NSNumber *createTime = awemeModel.createTime;
    if ([createTime isKindOfClass:[NSNumber class]] && createTime.doubleValue > 0) {
        static NSDateFormatter *formatter = nil;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
          formatter = [[NSDateFormatter alloc] init];
          formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss";
          formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        });
        NSDate *date = [NSDate dateWithTimeIntervalSince1970:createTime.doubleValue];
        [fields addObject:[NSString stringWithFormat:@"发布时间：%@", [formatter stringFromDate:date]]];
    }

    if (fields.count == 0) {
        return nil;
    }
    return [fields componentsJoinedByString:@"\n"];
}


+ (NSURL *)temporaryImageURLByEmbeddingDescription:(NSString *)albumDescription intoImageAtURL:(NSURL *)imageURL {
    if (albumDescription.length == 0 || !imageURL) {
        return nil;
    }

    CGImageSourceRef source = CGImageSourceCreateWithURL((CFURLRef)imageURL, NULL);
    if (!source) {
        return nil;
    }

    CFStringRef sourceType = CGImageSourceGetType(source);
    NSString *outputName = [NSString stringWithFormat:@"dyyy_desc_%@.%@", [NSUUID UUID].UUIDString, imageURL.pathExtension.length > 0 ? imageURL.pathExtension : @"jpg"];
    NSURL *outputURL = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:outputName];

    CGImageDestinationRef destination = CGImageDestinationCreateWithURL((CFURLRef)outputURL, sourceType ?: kUTTypeJPEG, 1, NULL);
    if (!destination) {
        CFRelease(source);
        return nil;
    }

    NSDictionary *existingProperties = (__bridge_transfer NSDictionary *)CGImageSourceCopyPropertiesAtIndex(source, 0, NULL);
    NSMutableDictionary *properties = existingProperties ? [existingProperties mutableCopy] : [NSMutableDictionary dictionary];

    NSMutableDictionary *tiff = [properties[(NSString *)kCGImagePropertyTIFFDictionary] mutableCopy] ?: [NSMutableDictionary dictionary];
    tiff[(NSString *)kCGImagePropertyTIFFImageDescription] = albumDescription;
    properties[(NSString *)kCGImagePropertyTIFFDictionary] = tiff;

    NSMutableDictionary *iptc = [properties[(NSString *)kCGImagePropertyIPTCDictionary] mutableCopy] ?: [NSMutableDictionary dictionary];
    iptc[(NSString *)kCGImagePropertyIPTCCaptionAbstract] = albumDescription;
    properties[(NSString *)kCGImagePropertyIPTCDictionary] = iptc;

    NSMutableDictionary *exif = [properties[(NSString *)kCGImagePropertyExifDictionary] mutableCopy] ?: [NSMutableDictionary dictionary];
    exif[(NSString *)kCGImagePropertyExifUserComment] = albumDescription;
    properties[(NSString *)kCGImagePropertyExifDictionary] = exif;

    CGImageDestinationAddImageFromSource(destination, source, 0, (CFDictionaryRef)properties);
    BOOL finalized = CGImageDestinationFinalize(destination);

    CFRelease(destination);
    CFRelease(source);

    if (!finalized) {
        [[NSFileManager defaultManager] removeItemAtPath:outputURL.path error:nil];
        return nil;
    }
    return outputURL;
}

+ (NSArray<AVMetadataItem *> *)metadataItemsByAppendingDescription:(NSString *)albumDescription toItems:(NSArray<AVMetadataItem *> *)items {
    NSMutableArray<AVMetadataItem *> *result = items ? [items mutableCopy] : [NSMutableArray array];
    if (albumDescription.length == 0) {
        return result;
    }

    AVMutableMetadataItem *quickTimeItem = [AVMutableMetadataItem metadataItem];
    quickTimeItem.keySpace = AVMetadataKeySpaceQuickTimeMetadata;
    quickTimeItem.key = AVMetadataQuickTimeMetadataKeyDescription;
    quickTimeItem.value = albumDescription;
    [result addObject:quickTimeItem];

    AVMutableMetadataItem *commonItem = [AVMutableMetadataItem metadataItem];
    commonItem.keySpace = AVMetadataKeySpaceCommon;
    commonItem.key = AVMetadataCommonKeyDescription;
    commonItem.value = albumDescription;
    [result addObject:commonItem];

    return result;
}

+ (void)writeDescription:(NSString *)albumDescription toVideoAtURL:(NSURL *)videoURL completion:(void (^)(NSURL *outputURL))completion {
    void (^report)(NSURL *) = ^(NSURL *outputURL) {
        if (completion) {
            completion(outputURL);
        }
    };

    if (albumDescription.length == 0 || !videoURL) {
        report(nil);
        return;
    }

    AVURLAsset *sourceAsset = [AVURLAsset URLAssetWithURL:videoURL options:nil];
    AVAssetExportSession *export = [[AVAssetExportSession alloc] initWithAsset:sourceAsset presetName:AVAssetExportPresetPassthrough];
    if (!export || ![export.supportedFileTypes containsObject:AVFileTypeQuickTimeMovie]) {
        report(nil);
        return;
    }

    NSString *outputName = [NSString stringWithFormat:@"dyyy_desc_%@.mov", [NSUUID UUID].UUIDString];
    NSURL *outputURL = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:outputName];
    [[NSFileManager defaultManager] removeItemAtPath:outputURL.path error:nil];

    // 直通封装：只重写容器和元数据，不重新编码，画质与体积都不变。
    export.outputURL = outputURL;
    export.outputFileType = AVFileTypeQuickTimeMovie;
    export.metadata = [self metadataItemsByAppendingDescription:albumDescription toItems:sourceAsset.metadata];

    [export exportAsynchronouslyWithCompletionHandler:^{
      if (export.status == AVAssetExportSessionStatusCompleted) {
          report(outputURL);
          return;
      }
      [[NSFileManager defaultManager] removeItemAtPath:outputURL.path error:nil];
      report(nil);
    }];
}
@end

#pragma mark - External C Functions (外部 C 函数)

NSString *cleanShareURL(NSString *url) {
    if (!url || url.length == 0) {
        return url;
    }

    NSRange questionMarkRange = [url rangeOfString:@"?"];

    if (questionMarkRange.location != NSNotFound) {
        return [url substringToIndex:questionMarkRange.location];
    }

    return url;
}

UIViewController *topView(void) {
    return [DYYYUtils topView];
}

UIViewController *findViewControllerOfClass(UIViewController *vc, Class targetClass) {
    if (!vc || !targetClass)
        return nil;
    return [DYYYUtils findViewControllerOfClass:targetClass inViewController:vc];
}

// 「设置顶栏透明」只作用于顶栏上的文字、图标和可点控件，不碰容器和背景。
//
// 旧实现把 topBar.alpha 直接设成目标值，等于让整条顶栏（含背景）一起变淡，
// 视频从背景透出来，全屏时表现为上下两片挥之不去的雾。
// 现在改成：容器始终 alpha = 1.0，只把文字/图标/控件逐层设成目标值。
// 目标值为 0 就是完全消失（不再强行抬到 0.011）。
static BOOL DYYYIsTopBarForegroundView(UIView *view) {
    if (!view) return NO;
    Class labelClass = [UILabel class];
    Class imageClass = [UIImageView class];
    Class controlClass = [UIControl class];
    if ([view isKindOfClass:labelClass] || [view isKindOfClass:imageClass] || [view isKindOfClass:controlClass]) return YES;
    return NO;
}

static BOOL DYYYIsTopBarBackgroundView(UIView *view) {
    if (!view) return NO;
    NSString *className = NSStringFromClass([view class]);
    if ([className containsString:@"Background"]) return YES;
    if ([className containsString:@"Blur"]) return YES;
    if ([className containsString:@"Mask"] && ![view isKindOfClass:[UILabel class]]) return YES;
    if ([view isKindOfClass:[UIVisualEffectView class]]) return YES;
    return NO;
}

static void DYYYApplyTopBarForegroundAlpha(UIView *root, CGFloat alpha, NSUInteger depth) {
    if (!root || depth > 8) return;
    for (UIView *subview in root.subviews) {
        // 背景层本身不设 alpha，但要继续往下找：
        // AWEFeedMultiTabSegmentedMaskView 这类「名字像背景、实际是容器」的视图
        // 下面挂着频道文字的 UILabel，直接 continue 会把整棵子树跳过，
        // 表现为「设置改成 0.1 完全没反应」。
        if (!DYYYIsTopBarBackgroundView(subview) && DYYYIsTopBarForegroundView(subview)) {
            subview.alpha = alpha;
        }
        DYYYApplyTopBarForegroundAlpha(subview, alpha, depth + 1);
    }
}

void applyTopBarTransparency(UIView *topBar) {
    if (!topBar)
        return;
    if ([[NSUserDefaults standardUserDefaults] boolForKey:@"DYYYEnablePure"]) {
        return;
    }

    // 容器永远是 1.0：背景归全屏逻辑管，不归这个设置管。
    topBar.alpha = 1.0;

    NSString *transparentValue = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYTopBarTransparent"];
    if (!transparentValue || transparentValue.length == 0) {
        // 没设值就恢复成完全不透明，避免残留上次的淡出。
        DYYYApplyTopBarForegroundAlpha(topBar, 1.0, 0);
        return;
    }

    CGFloat alphaValue = [transparentValue floatValue];
    if (alphaValue < 0.0 || alphaValue > 1.0) return;

    // 0 就是完全消失，不做下限抬升。
    DYYYApplyTopBarForegroundAlpha(topBar, alphaValue, 0);
}

id DYYYJSONSafeObject(id obj) {
    if (!obj || obj == [NSNull null]) {
        return [NSNull null];
    }
    if ([obj isKindOfClass:[NSString class]] || [obj isKindOfClass:[NSNumber class]]) {
        return obj;
    }
    if ([obj isKindOfClass:[NSArray class]]) {
        NSMutableArray *array = [NSMutableArray array];
        for (id value in (NSArray *)obj) {
            id safeValue = DYYYJSONSafeObject(value);
            if (safeValue)
                [array addObject:safeValue];
        }
        return array;
    }
    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *dict = [NSMutableDictionary dictionary];
        for (id key in (NSDictionary *)obj) {
            id safeValue = DYYYJSONSafeObject([(NSDictionary *)obj objectForKey:key]);
            if (safeValue)
                dict[key] = safeValue;
        }
        return dict;
    }
    if ([obj isKindOfClass:[NSData class]]) {
        return [(NSData *)obj base64EncodedStringWithOptions:0];
    }
    if ([obj isKindOfClass:[NSDate class]]) {
        return @([(NSDate *)obj timeIntervalSince1970]);
    }
    return [obj description];
}

#pragma mark - 保存质量优选

// 把单个候选展开成 URL 字符串数组（不判断可用性）
static NSArray<NSString *> *DYYYURLStringsFromCandidate(id candidate) {
    if (!candidate || candidate == [NSNull null]) {
        return @[];
    }
    if ([candidate isKindOfClass:[NSString class]]) {
        NSString *s = (NSString *)candidate;
        return s.length > 0 ? @[ s ] : @[];
    }
    if ([candidate isKindOfClass:[NSArray class]]) {
        NSMutableArray<NSString *> *out = [NSMutableArray array];
        for (id item in (NSArray *)candidate) {
            if ([item isKindOfClass:[NSString class]] && [(NSString *)item length] > 0) {
                [out addObject:(NSString *)item];
            }
        }
        return out;
    }
    // AWEURLModel 等：取 originURLList
    if ([candidate respondsToSelector:@selector(originURLList)]) {
        @try {
            id list = [candidate originURLList];
            if ([list isKindOfClass:[NSArray class]]) {
                NSMutableArray<NSString *> *out = [NSMutableArray array];
                for (id item in (NSArray *)list) {
                    if ([item isKindOfClass:[NSString class]] && [(NSString *)item length] > 0) {
                        [out addObject:(NSString *)item];
                    }
                }
                return out;
            }
        } @catch (__unused NSException *e) {
        }
    }
    return @[];
}

NSString *DYYYPreferredURLString(NSArray *candidates) {
    for (id candidate in candidates) {
        for (NSString *url in DYYYURLStringsFromCandidate(candidate)) {
            return url;
        }
    }
    return nil;
}

// 图片格式是否可用（.image 封装 / 水印模板 / webp 转码版一律跳过）
static BOOL DYYYImageURLUsable(NSString *url) {
    if (url.length == 0) return NO;
    NSString *lower = url.lowercaseString;
    if ([lower hasSuffix:@".image"]) return NO;
    if ([lower containsString:@"dy-water"]) return NO;
    if ([lower containsString:@"-download-webp"]) return NO;
    return YES;
}

NSString *DYYYPreferredImageURLString(NSArray *candidates) {
    for (id candidate in candidates) {
        for (NSString *url in DYYYURLStringsFromCandidate(candidate)) {
            if (DYYYImageURLUsable(url)) {
                return url;
            }
        }
    }
    return nil;
}

#pragma mark - 视频无水印选档

NSArray<NSDictionary *> *DYYYWatermarkFreeVideoCandidates(id videoModel) {
    if (!videoModel) return @[];

    NSArray *models = nil;
    @try {
        models = [videoModel valueForKey:@"bitrateModels"];
    } @catch (__unused NSException *e) {
    }
    if (![models isKindOfClass:[NSArray class]] || models.count == 0) {
        NSLog(@"[DYYY][save] 选档失败：bitrateModels %@",
              models ? ([NSString stringWithFormat:@"count=%lu", (unsigned long)[(NSArray *)models count]]) : @"取不到");
        return @[];
    }
    NSLog(@"[DYYY][save] bitrateModels count=%lu", (unsigned long)[(NSArray *)models count]);

    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    for (id model in models) {
        @try {
            id playAddr = [model valueForKey:@"playAddr"];
            if (!playAddr) continue;

            NSArray *urls = nil;
            if ([playAddr respondsToSelector:@selector(originURLList)]) {
                urls = [playAddr originURLList];
            }
            if (![urls isKindOfClass:[NSArray class]] || urls.count == 0) continue;

            NSString *url = DYYYPreferredURLString(@[ playAddr ]);
            if (url.length == 0) continue;

            // 宽高：模型层优先，其次 playAddr
            NSNumber *w = [model valueForKey:@"width"];
            NSNumber *h = [model valueForKey:@"height"];
            if (![w isKindOfClass:[NSNumber class]] || ![h isKindOfClass:[NSNumber class]]) {
                id pw = [playAddr valueForKey:@"width"];
                id ph = [playAddr valueForKey:@"height"];
                if ([pw isKindOfClass:[NSNumber class]]) w = pw;
                if ([ph isKindOfClass:[NSNumber class]]) h = ph;
            }

            NSNumber *bitrate = [model valueForKey:@"bitrate"];
            NSNumber *codec = [model valueForKey:@"isH265"];
            NSString *gear = [model valueForKey:@"gearName"];

            // 宽高可能全为 0（41.1 实测：bitrateModels 里常见）。
            // gearName 形如 "720_1_2" / "adapt_lowest_720_2"，从中解析短边做排序兜底。
            NSInteger wv = [w isKindOfClass:[NSNumber class]] ? [w integerValue] : 0;
            NSInteger hv = [h isKindOfClass:[NSNumber class]] ? [h integerValue] : 0;
            if ((wv <= 0 || hv <= 0) && [gear isKindOfClass:[NSString class]]) {
                for (NSString *part in [gear componentsSeparatedByString:@"_"]) {
                    NSInteger v = [part integerValue];
                    if (v >= 360 && v <= 4320 && [part length] <= 4) {
                        // 只用短边估个方块面积，够排序用
                        wv = v;
                        hv = v;
                        break;
                    }
                }
            }

            NSMutableDictionary *entry = [NSMutableDictionary dictionary];
            entry[@"url"] = url;
            entry[@"w"] = @(wv);
            entry[@"h"] = @(hv);
            entry[@"bitrate"] = [bitrate isKindOfClass:[NSNumber class]] ? bitrate : @0;
            entry[@"codec"] = [codec isKindOfClass:[NSNumber class]] ? codec : @(-1);
            if ([gear isKindOfClass:[NSString class]]) entry[@"gear"] = gear;
            [out addObject:entry];
        } @catch (__unused NSException *e) {
        }
    }

    // h264URL 作为最后一档兜底。
    // 41.1 实测：部分视频的 bitrateModels 只有一条 bytevc2，而 bytevc2 写不进相册，
    // 若不让 h264URL 进候选，就会出现「一个都存不了」。
    @try {
        id h264 = [videoModel valueForKey:@"h264URL"];
        NSString *h264URLStr = h264 ? DYYYPreferredURLString(@[ h264 ]) : nil;
        if (h264URLStr.length > 0) {
            NSNumber *hw = [videoModel valueForKey:@"width"];
            NSNumber *hh = [videoModel valueForKey:@"height"];
            NSInteger hwv = [hw isKindOfClass:[NSNumber class]] ? [hw integerValue] : 0;
            NSInteger hhv = [hh isKindOfClass:[NSNumber class]] ? [hh integerValue] : 0;
            [out addObject:@{
                @"url": h264URLStr,
                @"w": @(hwv),
                @"h": @(hhv),
                @"bitrate": @0,
                @"codec": @0,          // H.264
                @"gear": @"h264_fallback"
            }];
        }
    } @catch (__unused NSException *e) {
    }

    // 排序：h264 兜底项永远排最后 → 分辨率面积 ↓ → bitrate ↓
    //
    // 注意 h264_fallback 的宽高取自 videoModel.width/height（名义值，常标 1080x1920），
    // 但实际文件往往只有 720p。若让它参与面积排序，会挤到最前面，
    // 导致真正的高画质档位（bytevc2）永远轮不到。
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        BOOL aFallback = [a[@"gear"] isEqualToString:@"h264_fallback"];
        BOOL bFallback = [b[@"gear"] isEqualToString:@"h264_fallback"];
        if (aFallback != bFallback) {
            return aFallback ? NSOrderedDescending : NSOrderedAscending;
        }
        long long areaA = [a[@"w"] longLongValue] * [a[@"h"] longLongValue];
        long long areaB = [b[@"w"] longLongValue] * [b[@"h"] longLongValue];
        if (areaA != areaB) return areaA > areaB ? NSOrderedAscending : NSOrderedDescending;
        NSInteger brA = [a[@"bitrate"] integerValue];
        NSInteger brB = [b[@"bitrate"] integerValue];
        if (brA != brB) return brA > brB ? NSOrderedAscending : NSOrderedDescending;
        return NSOrderedSame;
    }];

    for (NSUInteger i = 0; i < out.count; i++) {
        NSDictionary *c = out[i];
        NSLog(@"[DYYY][save] 候选%lu: %ldx%ld br=%ld codec=%@ gear=%@",
              (unsigned long)(i + 1),
              (long)[c[@"w"] integerValue], (long)[c[@"h"] integerValue],
              (long)[c[@"bitrate"] integerValue], c[@"codec"], c[@"gear"] ?: @"-");
    }
    return out;
}

// 兼容旧调用：返回候选列表里画质最高的一条
NSString *DYYYBestWatermarkFreeVideoURL(id videoModel,
                                        NSInteger *outWidth,
                                        NSInteger *outHeight,
                                        NSInteger *outBitrate,
                                        NSString **outGear) {
    if (outWidth) *outWidth = 0;
    if (outHeight) *outHeight = 0;
    if (outBitrate) *outBitrate = 0;
    if (outGear) *outGear = nil;

    NSArray<NSDictionary *> *candidates = DYYYWatermarkFreeVideoCandidates(videoModel);
    if (candidates.count == 0) return nil;

    NSDictionary *best = candidates.firstObject;
    if (outWidth) *outWidth = [best[@"w"] integerValue];
    if (outHeight) *outHeight = [best[@"h"] integerValue];
    if (outBitrate) *outBitrate = [best[@"bitrate"] integerValue];
    if (outGear) *outGear = best[@"gear"];
    return best[@"url"];
}
