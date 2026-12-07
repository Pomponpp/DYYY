# DYYY 踩坑登记（PITFALLS）

> 每条都对应一次真实的构建失败、真机崩溃或功能全灭。
> 改代码前扫一眼，能省掉一整天的排查。

---

## 1. `%hook` 不吃宏 —— 类名集中化只能用"生成"或"常量"

**做法（错误）**

```objc
#define DYYY_T_FeedTableView AWEFeedTableView
%hook DYYY_T_FeedTableView      // ← 展开成 %hook DYYY_T_FeedTableView 字面量
```

**后果**：Logos 预处理器对 `%hook` 后跟的 token 不做宏展开，直接当作类名字符串。
一次全项目批量替换 321 处 → **739 个 hook 全部挂空，所有功能消失，启动不报错**。

**正确做法**

- 类名集中只能放在 **字符串常量 / 函数返回值**（如 `DYYYClassNamed(@"...")`、`DYYYResolveSwiftClass()`）
- `%hook` 目标类必须写字面量
- 想减少重复，用代码生成脚本产出 `.xm`，而不是宏

**自检手段**：装包后看日志里 `hook 生效数`；如果远小于期望值，就是这一类问题。

---

## 2. 全局副作用必须限定作用域

**案例**：HDR 亮度限制用"亮度突变检测"判断 HDR 视频，结果**普通视频也被压暗，全站亮度异常**。

**规则**：任何"改系统状态""改全局视图""截全局手势"的逻辑，必须满足至少一条：

- 绑到具体实例（播放器对象 / 页面控制器）
- 用页面类型白名单
- 有独立开关且默认关闭

---

## 3. 诊断导出连崩 4 版的三个真因

| 版本 | 崩溃点 | 根因 |
|---|---|---|
| #36 | `presentViewController` | 从一个正在转场的 VC 上 present |
| #37 | 后台线程写文件 | `writeToFile` 在非主线程 + 后台时机 |
| #38 | `closeFile` 后继续写 | 文件句柄提前关闭 |
| #39 | 重试逻辑自锁 | 重试时重复 present |

**收敛做法（最终形态）**

```
采集（主线程同步取快照）
  → 序列化到 NSData（内存）
  → 写 App 容器 tmp（后台串行队列）
  → 主线程异步回调弹分享
```

**禁止**：主线程 `dispatch_sync`、在 viewDidDisappear 之后 present、文件句柄跨线程共用。

---

## 4. 大范围删除必须"外层 → 内层"

**案例**：清理 887 行 HDR 死代码。第一版先删被调用的工具函数，留下 40+ 处悬空调用 → 编译全炸。

**规则**

1. 先列出函数的所有调用点（`grep -c`）
2. 只删"调用点为 0"的最外层
3. 删完立刻重新统计，再进下一层
4. 每批编译验证，不攒到最后

---

## 5. 主线程回调里不要 `dispatch_sync(main_queue)`

**案例**：设置页点"导出诊断包" → 直接卡死。点击回调本身在主线程，`dispatch_sync` 等自己 → 死锁。

**规则**：主线程上下文里用 `dispatch_async`，或直接执行。

---

## 6. 全屏：禁止逐帧改写 view 的 frame

**现象**：画面定格、弹幕照滚、点暂停再播放才恢复。

**根因**：外部每帧写媒体容器 frame → 打断 Metal 渲染管线 → 渲染停摆但 UI 层还在跑。

**规则**

- 不要在 `layoutSubviews` 里"事后修正" frame
- 要在**抖音写入的那一刻**顶回去（hook `setFrame:`，判断目标值再改）
- 一次性设定 + 不重复写

---

## 7. 全屏：不碰 `baseTableViewBottomInset`

**现象**：滑动时"拔河"——上一下视频被两股力扯。

**根因**：我们让行高 = 全窗口高，抖音内部缓存仍认为 = 窗口 − 底栏，两者每帧交替写（实测 46 次/秒）。

**规则**

- inset 不动（抖音原生 843 就让它 843）
- 行高查询**只回答、不主动改**
- 视觉补偿放在媒体容器层，不放在表/行高层

---

## 8. GitHub macOS runner 15 分钟硬上限

**现象**：构建跑到 15:01 被取消，**且被杀的 job 不留任何日志**（连 steps 都是空的）。

**规则**

- 单 job 控制在 15 分钟内
- 双架构（arm64 + arm64e）× 多 scheme 会超
- 缓存要覆盖 theos 安装步骤，否则光是装工具链就 7 分钟

---

## 9. Swift 类的 Logos 类名解析

**现象**：`%hook SomeModule.SomeClass` 编译过、运行时静默不生效。

**规则**

- Swift 类在运行时注册名是 mangled（`_TtC14AWEIMShareImpl...`）
- 准备"点号名 → mangled 名"双回退解析
- 解析失败要写日志，不要静默跳过

---

## 10. 版本历史靠 API 直推会制造"假未提交"

**现象**：`git status` 显示上百个未提交改动，但 `git diff origin/main` 全是 0 差异。

**根因**：发布脚本用 GitHub API 直接创建 blob/tree/commit，本地 git 索引从未更新。

**规则**

- 发布走标准 `commit → push`
- 接手时先 `git fetch && git diff origin/main --stat` 判断工作区是否只是远程的影子

---

## 11. 运行时读类名：必须三级下探，不能用 `class_getName`

**现象**：诊断包导出直接 `abort()`，崩溃在
`objc_class::demangledName` → `copyGenericClassObjCName` → `swift::Demangle::failAssert`。
另有表现：视图树里 25% 的类名读到乱码、17% 读到不可读字节。

**根因两层**

1. `class_getName` / `NSStringFromClass` / `class_getSuperclass` 都会触发
   `installMangledNameForLazilyNamedClass`，进而进入 Swift demangler 的断言并 `abort()`。
   **这是 C++ 层的终止，`@try/@catch` 抓不住。**
2. 早先只做了两级下探：`class_rw_t + 24` 被当成 name，实际那是 `baseProperties`。
   少了 `class_rw_ext_t` 这一层，读到的就是垃圾。

**正确路径（iOS 16 / objc4 实测）**

```
class_t
  isa(0) superclass(8) cache(16~31) bits(32)
    bits & ~0x7  → class_rw_t *
      class_rw_t: ro_or_rw_ext 在 +8
        bit0 == 1  → 真身是 class_rw_ext_t *
                       class_rw_ext_t + 0 = class_ro_t *
        bit0 == 0  → 直接是 class_ro_t *
          class_ro_t + 24 = name（C 字符串）
```

**规则**

- 只允许直接读内存取类名，禁止任何 ObjC/Swift 的取名 API
- 读到名字后做严格校验：长度 1~64、首字符是字母或下划线、全部字节落在 `0x21~0x7e`、指针在用户空间
- 校验不过就显示 `(lazy in <祖先类>)` 这类占位，**不要退回 `NSStringFromClass`**

---

## 12. 不要拿 Unicode 符号当图标

**现象**：设置浮窗的 `⚙` 透明度怎么调都"没反应"。

**根因**：真机上 `U+2699` 落到彩色符号字形，颜色由系统决定。
截图取色实测是 `RGB(169,173,173)` 的偏青灰，不是白色。
`NSForegroundColorAttributeName` 完全失效，`alpha` 只让整体轻微变淡。

**规则**

- 图标用 SF Symbol + `imageWithRenderingMode:AlwaysTemplate` + `tintColor`
- 透明度直接落在 `view.alpha`（100% 生效的通道），不要指望字形的前景色
- `alpha <= 0.01` 的视图不接收触摸，可调透明度的控件要留安全下限

---

## 13. `opaque` 配透明底 = 渲染成黑块

**现象**：评论区开了毛玻璃，用户名 / 时间那一行仍然是黑底。

**根因**：这些 label 自带实色 `backgroundColor` **且** `opaque = YES`。
只把 `backgroundColor` 改成 clear，`opaque` 还在，图层就会渲染成黑块。

**规则**

三项一起接才稳，只在 `layoutSubviews` 里清一次会被 ListKit 复用重绘写回：

```objc
- (void)setBackgroundColor:(UIColor *)color {
    %orig(color);
    if (开毛玻璃 && color && CGColorGetAlpha(color.CGColor) > 0.01) {
        %orig([UIColor clearColor]);
        self.opaque = NO;
    }
}
- (void)setOpaque:(BOOL)opaque {
    %orig(开毛玻璃 ? NO : opaque);
}
- (void)layoutSubviews { %orig; /* 复查一遍 */ }
```

---

## 14. 类型编码里的 `@?` 拿不到 block 签名

**现象**：`addRequestFilterBlock:` 的类型编码是 `v24@0:8@?16`，
只知道"收一个 block"，无法写拦截逻辑。

**根因**：`@?` 只表示参数是 block，block 自己的参数表不在方法类型编码里。

**解法**：block 的完整签名在它自己的 descriptor 里，只读不执行：

```objc
struct BlockLayout { void *isa; int32_t flags; int32_t reserved; void *invoke; struct Descriptor *descriptor; };
struct Descriptor { unsigned long reserved, size; void *copy, *dispose; const char *signature; };
// flags 的 1<<30 位 = BLOCK_HAS_SIGNATURE
```

实测输出：

```
addRequestFilterBlock:   v16@?0@"TTHttpRequest"8
addResponseFilterBlock:  v40@?0@"TTHttpRequest"8@"TTHttpResponse"16@24@"NSError"32
```

---

## 15. 头文件里 `@end` 提前 = 孤儿方法

**现象**：编译报 `missing context for method declaration` 和
`'@end' must appear in an Objective-C context`。

**根因**：`@interface` 先写了 `@end`，后面的方法声明掉到了框外，
末尾又多出一个悬空的 `@end`。

**规则**

- 改头文件时先确认方法都在 `@interface … @end` 之间
- 自检时统计 `@interface + @protocol` 与 `@end` 的数量，**别漏算 `@protocol`**
- 逐行栈追踪比数数量更可靠：遇到未闭合的会直接点名

---

## 16. 详情表不自己实现 `setFrame:`，继承基类

**现象**：在 `AWEAwemeDetailTableView` 上 hook `setFrame:` 收不到任何调用。

**根因**：详情表没有自己实现 `setFrame:`，用的是基类 `AWEFeedDataSafeTableView` 的实现。
Logos 对"类未实现的方法"做 hook 时，可能改到父类实现（波及所有子类），也可能根本没装到正确的类。

**规则**

- 出口拦截装在基类 `AWEFeedDataSafeTableView`，不要装子类
- 判断某个方法是不是本类实现的，先查二进制方法表，不要靠猜

---

## 17. 判定 hook 失效前，先排除假阳性

**现象**：离线扫描报告"45 个 hook 方法在二进制里不存在"，
但其中一大半功能实际是正常的。

**根因四类**

1. **`%new` 方法**：我们自己加的，本来就不在二进制里
2. **继承方法**：`layoutSubviews` / `setHidden:` 等在父类，本类方法表查不到
3. **分类方法**：实现写在 category 里，索引没合并
4. **Swift 类**：运行时是 mangled 名，用点号名查不到

**规则**

- 判定"失效"前，先沿继承链向上查，再查 category，再试 mangled 名
- 最可信的是运行时数字（hook 生效数 / 期望数），不是离线扫描
- 离线扫描只用来缩小范围，不能直接当修复清单

---

## 18. Logos 适配机制的四条硬规则

- **`#define` 宏不能用于 `%hook` / `%init`**。logos.pl 在 cpp 宏展开之前解析，
  会生成 `objc_getClass("DYYY_T_XXX")`，运行时查不到，整批 hook 挂空。
  动态类名唯一可行方式：`%group` + `%init(Group, Placeholder = runtimeClass)`。
- `%group` 与 `%init` **必须同文件**；`%init` 的占位符必须与紧随其后的 `%hook` 标识符完全一致。
- Swift 类在运行时注册为**点号形式**（`Module.Class`）；mangled（`_TtC…`）需解析后才能查。
  查找顺序：点号名 → 下划线名 → mangled。
- **hook 生效数不能靠方法名前缀猜**（不同 theos generator 格式不同）。
  正确做法：判断 `method_getImplementation` 是否落在本 dylib 的 `__TEXT` 段，
  并且必须收窄到目标类，否则会把自有方法算进去。

---

## 19. 全屏几何是冻结区

以下结论经过 #61–#77 共 17 版验证。**不要为了"优雅"重构这套机制。**

- 四条机制：表高唯一写入通道 / 七入口同源 / 行高只回答 / 容器钉满
- 详情表的写入全走基类 `AWEFeedDataSafeTableView.setFrame:`
- 行高查询点**不决定建行**（无条件答满视口无效）
- 落点计算与表撑高**不能同一入口抢跑**（二选一必错）
- 「点 A 弹 B」= 满视口落点体系 + 旧行高 cell 残留混在同 offset，对齐要在翻页入口做

---

## 20. 类名变更记录（41.0 → 41.1，41.3 需重新核对）

| 功能 | 41.0 类名 | 41.1 现状 |
|---|---|---|
| 文案容器 | `AWEPlayInteractionDescriptionScrollView` | 移除 → 用 `AWEPlayInteractionDescriptionLabel`（往上两层是容器） |
| 图文图片视图 | `BDMultiContentContainer.ImageContentView` | 只剩 mangled `_TtC23BDMultiContentContainer16ImageContentView` |
| 评论商品位 | `AWECommentPanelHeaderSwiftImpl…View` | 迁移到 `AWECommentCommerceSwiftImpl` 模块 |
| 长按菜单「分享给朋友」 | `AWEIMCommentShareTableViewCell` | `AWEIMShareImpl.ShareCommentHorizontalSectionViewModel` |
| 招财猫 | `AWELuckyCatBannerView` | 限时活动，未注册；新方案 `AITXBridgeUgLuckycatShowLottieAsBanner` |

> **41.3 已再次变动**（2026-11 月实测）：`AWEInnerNotificationWindow` 只剩窗口基础方法、
> `TTNetworkManager` 的 `requestFor*` 全部移除、`AWEFamiliarNavView` 的整栏结构变化。
> 上表只作历史参考，不要直接套用。

---

## 21. 其他零散但会踩的坑

- 扳手挂载**不能**放进 `DYYYSettingsGesture` group（那个 group 受开关守卫，开关关着就不挂）
- UIButton 点击必须 `addTarget:action:forControlEvents:`，手写 `touchesEnded` 不可靠
- 闪退排查优先级：`.ips` 崩溃报告 > 运行日志 > 截图
- `UIAlertController` 在场时 `topPresenter` 会拿到菜单自身 —— handler 里要先 dismiss 再动作
- 后台 dispatch block 里抛的异常，调用方 `@try` 包不住 —— 后台写入必须自己 `@try`
- 浮层窗口 `canBecomeKeyWindow` 返回 NO，所以不能靠它拿键盘焦点；
  系统 UI 一律从 App 侧的宿主控制器 present，不要从浮层控制器 present

---

## 22. `hook 生效 630/738` 这个差值的具体构成（41.3 实测）

诊断包的 `compat/hook-health.txt` 会显示「生效数 / 期望数」。差值来自 33 项
在二进制方法表里查不到的 hook 目标，但**其中 21 项是假阳性，真失效只有 12 项**。

先按下面三类排除，再决定要不要修——直接照着差值去「补 hook」会南辕北辙。

### 22.1 假阳性：`%new` 方法（15 项）

我们自己加的，本来就不在二进制里：

```
AWEAwemeModel                  contentFilter
AWEPlayInteractionViewController buttonTouchDown: / buttonTouchUp: / speedButtonTapped:
AWENormalModeTabBar            initializeOriginalTabBarHeight
AWEAwemePlayVideoViewController / AWEDPlayerFeedPlayerViewController /
AWEDPlayerViewController_Merge adjustPlaybackSpeed:（分别一份）
AWELeftSideBarModel            filterModuleItems:
AWEUserActionSheetView         applyBlurEffectAndWhiteText
AFDPrivacyHalfScreenViewController  updateDarkModeAppearance
AWEBaseListViewController      applyBlurEffectIfNeeded
AWEProfileMentionLabel         handleLongPress:
AWEPlayInteractionDescriptionLabel 三个手势方法
AWEURLModel                    getDYYYSrcURLDownload
AWEInnerNotificationWindow     applyBlurEffectToView: /
                               clearBackgroundRecursivelyInView: /
                               setLabelsColorWhiteInView: /
                               setupBlurEffectForNotificationView
```

> **注意**：`%new` 标记与 `-` 之间可能有空行，用正则判断时不能只匹配相邻两行。
> 其中 `AWEInnerNotificationWindow` 那 4 个方法名字很像 hook 目标，极易误判。

### 22.2 假阳性：继承 / 运行时证明 / 用户实测 / 已有新签名（6 项）

| 项 | 为何是假阳性 |
|---|---|
| `AppDelegate observeValueForKeyPath:ofObject:change:context:` | 继承自 NSObject |
| `AWEElementStackView arrangedSubviews` | 继承自 UIStackView |
| `AWENormalModeTabBar initializeOriginalTabBarHeight` | 日志里有 `Success!`，实际在生效 |
| `AWEPlayInteractionDescriptionLabel` 三个手势 | 用户实测「文案长按正常」 |
| `AWEUserServiceListener didFinishLogin:` | 已有 `didFinishLoginWithUid:` 接管 |
| `AWEFeedViewCell setModel:` | 41.3 已改用 `configWithModel:` |

### 22.3 真失效（12 项）

**能对应到 DYYY 开关的（5 项）**

| DYYY 开关 | 失效 hook |
|---|---|
| 启用双击打开菜单 / 启用双击打开评论 / 保存视频图片 | `AWEPlayInteractionViewController buttonTouchDown: buttonTouchUp: speedButtonTapped:` |
| 启用首页全屏 / 隐藏底部私信回复 | `AWEIMFeedVideoQuickReplayInputViewController tableView:heightForRowAtIndexPath:` |
| 启用屏蔽广告 | `AWEAwesomeSplashLiveCellAccessoryView ddExtraView` |
| 隐藏朋友日常按钮 | `AWEFeedUnfollowFamiliarFollowAndDislikeView showUnfollowFamiliarView` |
| 隐藏我的页发作品 | `AWEProfileTaskCardStyleListItemCell shouldShowPublishGuide` |

**没有直接开关的（3 项）**

| hook | 实际作用 |
|---|---|
| `AWEFeedContainerViewController aweme:currentIndexWillChange/DidChange` | 切视频时重挂清屏状态 |
| `AWENormalModeTabBarGeneralPlusButton setImage:forState:` | 底栏加号自定义图标（`tab_plus.png`） |
| `AWEIMCustomMenuComponent msg_showMenuForBubbleFrame...`（旧签名） | 新签名版本已接管 |

### 22.4 结论

**这 5 项对应开关的功能都实测正常**，说明有其他路径兜住，或差异小到察觉不到。
所以这个差值**不需要逐项修复**，把它当作「统计噪音」看待即可。

真正需要警惕的是差值**突然大幅变大**（比如从 108 跳到 200+），那才说明某个类整体
被改名或移除，值得查。

### 22.5 复算方法

```python
# 1. 从 .xm 提取 %hook 目标（多行签名必须拼接到 '{' 或 ';' 为止，否则只取到第一段）
# 2. 对照 .dyyy_compat/idx.json 的 classes[类]['methods'] + cmethods
# 3. 沿 super_in_file 链向上查；父类在库外时补 INHERITED 常见方法白名单
# 4. 排除 %new（注意 %new 与 - 之间可能有空行）
# 5. 剩下的才是候选；再人工排除 Swift 类、分类方法、已有新签名的旧方法
```

---

## 23. 改设置项前必须全仓搜 key：项目有两个设置入口

**症状**：同一个设置项在一处改名、加选项，另一处还是旧标题旧行为；或者改了实现却「点了没反应」。

**根因**：项目里有**两套设置界面**，各自维护一份条目列表：

| 入口 | 文件 | 交互 | 说明 |
|---|---|---|---|
| 抖音设置页 → DYYY | `DYYYSettings.xm` | `DYYYOptionsSelectionView` 选项面板 | 原生风格 |
| **双指长按 → 设置** | **`DYYYSettingViewController.m`** | 扁平列表 + `DYYYSettingItem` | **主要入口** |

**两套的条目、标题、交互方式都不共享**，且 `DYYYSettingsHelper.m` 里还有一份
`settingsDependencyConfig`（依赖/禁用关系）需要同步。

**新增或改名一个设置项必须同时动三处**：

1. `DYYYSettings.xm`：条目字典 + `cellTappedBlock` 分支
2. `DYYYSettingViewController.m`：`DYYYSettingItem` 条目 + `optionsForKey:` /
   `displayValueForKey:value:` / `defaultValueForKey:` 三个方法各加一组分支
3. `DYYYSettingsHelper.m`：`settingsDependencyConfig` 的 `dependencies`

**漏掉第 2 步的典型表现**：用户走双指长按进去，看到的还是旧标题、旧开关。

**排查命令**：

```sh
grep -rn "DYYY你的Key" --include="*.xm" --include="*.m" .
```

读取点不在上表三个文件里的，才是真正实现功能的逻辑。

---

## 24. 同一功能两套实现并存：以进度时长标签为例

**症状**：设置选「左端·下方」没反应，进度条左右各显示一个时间标签。

**根因**：`DYYY.xm` 与 `DYYYHooksFeed.xm` 各有一套完整的进度标签实现：

```
DYYY.xm          UIView (DYYYProgressLabelLegacy)  ← 被 updateProgressSlider 调，真实时间
DYYYHooksFeed.xm AWEFeedProgressSlider %new 方法   ← 被 setLimitUpperActionArea: 调，传 0/0
```

两套**都维护 tag 10001**，且后者条件判断基于旧 5 档字符串（`进度条左侧剩余` 等），
新值匹配不上 → `shouldShowLeftLabel` 和 `shouldShowRightLabel` 同时为真 → 左右各一个。

**处理**：删掉 `DYYYHooksFeed.xm` 那套，只保留 `DYYY.xm` 一套，并把它的防跳逻辑
（`[parentView layoutIfNeeded]`）合并过来。

**通用教训**：同一个 UI 元素（这里是一个 label）如果被两处 create/update，
就会互相覆盖或重复渲染。排查时要按**视图 tag / 类名**反查，不能只看设置 key。

---

## 25. 声明了但没实现的方法：点了就崩

**症状**：某个功能一点就闪退，崩溃栈是 `unrecognized selector sent to instance`。

**案例**：`DYYYManager.h` 声明了 `+ (void)batchDownloadResources:images:`，
`DYYYManager.m` 里有两处调用（`+ handleVideoData:` 里的「批量下载所有资源」按钮），
**但方法体在 `5ee3e57`「优化视频下载逻辑」时被删了，调用点没删。**

**排查方法**：对比 `.h` 声明的方法与 `.m` 的实现集合，差集就是潜在崩溃点。

```python
dh = 头文件里的方法集合
dm = 实现文件里的方法集合
dh - dm   # ← 声明了没实现
```

**注意**：`%new` 方法、`respondsToSelector` 动态调用会造成误报，需要人工确认。

---

## 26. 有设置项但没逻辑引用：死开关

**症状**：设置里的开关点了没任何效果。

**案例**：`DYYYHideTopBarBadge`（隐藏顶栏红点）在两套设置界面都有一项，
但全仓没有任何代码读取它 —— 功能从没实现过。

**排查方法**：提取所有 UI 里定义的 key，逐个检查逻辑文件（排除三个设置文件）
里是否有读取点。注意**排除误报**：

- 通过常量/宏读取（如 `kDYYYLoginBypassManagerEnabledKey`、`DYYY_SHOW_EXACT_INTERACTION_COUNTS_KEY`）
- Action 类型条目（`DYYYExportRuntimeLog` 这类点了执行操作，不读值）
- 设置页自身的入口判断（`DYYYEntrance`）

**处理**：要么补实现，要么把开关从两套设置界面都删掉。**不要留着不管**。

---

## 27. 本地检测脚本的局限（自己写检查时注意）

| 检测项 | 可靠性 | 说明 |
|---|---|---|
| 同类同方法重复 `%hook` | **高** | 跨文件同名方法才是真重复 |
| 同名 `%static` 函数 | **高** | 但 `__attribute__((constructor))` 的会被误判 |
| 同名 Category | **高** | — |
| `%new` 同名跨文件 | 中 | 不同类必须有各自的方法，不算重复 |
| UI key 无逻辑引用 | 中 | 常量/宏/Action/入口判断都会误报 |
| 声明无实现 | **高** | — |
| 未使用 import | **不可用** | 头文件导出的是宏不是文件名，误报率极高 |
| 死 ObjC 方法 | 低 | `respondsToSelector` / `performSelector` 动态调用判不准 |

**写检查脚本时，正则一定要处理多行方法签名（拼接到 `{` 或 `;`），
否则只取到第一段选择器，比对必然失败。**

---

## 28. 目录归置后 CI 完全不触发（两个陷阱，缺一不可）

把源码从根目录搬到 `Core/` `Features/` `UI/` `Settings/` `Hooks/` `Diagnostics/` 之后，
**改了源码却不出构建**。两处独立的路径判断都只认根目录：

### 28.1 workflow 的 on.push.paths

```yaml
paths:
  - '*.xm'      # 只匹配根目录
```

改成 `**/*.xm`。GitHub Actions 的 `**/` 可匹配零层，根目录文件仍计入。
`build.yml` 的 10 个后缀、`tests.yml` 的 3 个后缀都要改。

### 28.2 .github/scripts/build-relevance.sh（更隐蔽）

```bash
if [[ "$path" != */* ]]; then      # 要求路径不含斜杠
    case "$path" in *.xm|*.m|...) return 0;;
```

`changes` job 用它判断「这次改动和构建有关吗」。归置后所有源码路径都带斜杠，
**全部被判为无关 → `should_build=false` → build job 直接 skipped**。

诡异之处：**构建显示 success，但没有 artifact**，发布因找不到 artifact 而失败
（`Unable to resolve artifact name for run NNN`）。

**排查顺序**：改了源码不出构建 → 先看 `on.push.paths`，再看 `build-relevance.sh`；
出构建但没产物 → 看 `changes` job 的 `should_build` 输出。

---

## 29. 设置项的条目和它的 cellTappedBlock 必须同组

`DYYYSettings.xm` 里每个分类是一个数组（`appearanceSettings` / `videoSettings` / …），
各自有独立的 `for (NSDictionary *dict in xxxSettings)` 循环。

**条目在哪一组，覆盖逻辑就必须写在哪一组的循环里。**

案例：`DYYYDanmuColorMode` 条目在 `appearanceSettings`，
但它的 Picker 覆盖被写进了 `videoSettings` 的循环 —— 那个循环遍历不到它，
于是走 `cellType 26` 的默认处理，弹出来是文本输入框。

注意 `appearanceSettings` 的循环原本只有 `createSettingItem` + `addObject`，
没有 if-else 链，所以要就地加判断。

**验证方法**：改完在设置里点一下，看形状对不对（下拉 / 输入框 / 开关）。

---

## 30. 自己创建的 UILabel 默认是黑字，颜色应用不能加守卫

```objc
UILabel *label = [[UILabel alloc] init];   // textColor 默认 blackColor
label.text = @"12:34/56:78";               // 不设颜色 → 黑
```

正确做法是**无条件**调用颜色应用：

```objc
[DYYYUtils applyColorSettingsToLabel:label colorHexString:colorScheme seed:nil];
// colorScheme 为 nil 时内部走白色分支
```

错误做法：

```objc
if (colorScheme.length > 0) {              // 空值整段跳过
    [DYYYUtils applyColorSettingsToLabel:...];
}
```

结果：颜色值留空时标签保持 UILabel 默认黑，表现为「固定颜色模式默认是黑色」。

**规则**：`applyColorSettingsToLabel:` 自身已处理 nil / 空串（走白色），
**调用方不要再加长度守卫**。

---

## 31. 改布局坐标必须对照实机诊断包，不能凭公式推

给进度条时间标签做「上/下方 4 档」时，按「距进度条 3pt」重新算基准：

| 版本 | 上方档位 y | 标签底边 |
|---|---|---|
| 初版 | `MinY - 12.5` = 181.6 | 压住进度条 2.5pt |
| 改动后 | `MinY - labelHeight - 3` = 176.1 | 距进度条 3pt |

上移 5.5pt 就顶进文案区（y≈140~180），视觉上与时间文字重叠。

用户反馈「原来的不重叠，改了才重叠」，说明初版那个 -12.5 是刻意压着进度条的，
不是随手写的。抬高看起来更「规范」，实际破坏了既有视觉平衡。

**教训**：布局常量改动前先用诊断包量出关联元素的实际坐标；
看似更合理的间距，可能正好撞进另一块内容；用户说「原来不这样」时，优先恢复原值。

---

## 32. 补功能前先查底层能力是否已存在

要给「颜色模式」补 6 种，以为要新写两种（固定彩虹 / 自定义渐变）。
查 `_staticGradientColorsForHexString:` 才发现：

```objc
if (hex == "rainbow")  return _baseRainbowColors;   // 固定彩虹，早就支持
if (hex 含逗号) { 解析 ≥2 色 → 返回 }               // 自定义渐变，早就支持
```

**六种模式的实际能力一直都在，缺的只是一个可见的选择器 UI。**

**教训**：改功能前先读解析层 / 工具层，看目标能力是否已实现、只是没暴露到 UI。

---

## 33. 改别人的工作代码前，先把整条链路读完，再动手

底栏玻璃那条线上一连三版都没修好「顶栏透明度无效」，根因是**没有先读完实现就动手**：

| 轮次 | 做了什么 | 应该先做 |
|---|---|---|
| 第 1 版 | 把「改容器 alpha」改成「改子视图 alpha」 | 先从诊断包确认目标控件的实际 alpha |
| 第 2 版 | 加 `layoutSubviews` 重新套 | 先确认函数是否真的执行到那一层 |
| 第 3 版 | 修 Mask 跳过问题 | 先把递归深度和层数逐层列出来 |

三轮改完，问题仍然是「文字那一支够不到」。

**检查清单**（改任何既有功能之前）：

1. **读完整实现**：不只改的那几行，要读函数整体 + 语义
2. **找全调用点**：`grep` 函数名，确认谁在什么时候调
3. **看运行时数据**：诊断包里目标控件的 alpha / frame / hidden 实际是什么
4. **逐层核算**：涉及递归、布局层级时，把层数和命中条件列成表核一遍
5. **一句人能听懂的话说清根因**，再动手

**只凭「看着像」就连改数版，把好功能改废，是这次最大的教训。**

---

## 34. 回滚用 revert，不用 reset

把一批改动整段撤掉时：

| 方式 | 后果 |
|---|---|
| `git reset --hard` | 提交从分支上消失，只能靠 reflog 找回 |
| **`git revert --no-commit <a> <b> ...`** | **历史保留；以后想单独取回其中某一项，revert 那个 revert 就行** |

**推荐写法：**

```bash
git revert --no-commit <新> <旧> ...   # 由新到旧排列
git commit -F message.txt
git diff <目标 commit> --stat          # 应为空，证明回到目标状态
```

**关键**：revert 后必须用 `git diff <目标commit>` 验证差异为空，
否则说明中间有提交没撤干净（或某次 revert 有冲突被跳过）。

---

## 35. 大型新功能先出最小可验证版本，别一次铺开

一次上了：4 个区域 × （开关 + 模糊度 + 填充度）+ 底栏布局（收起 / 图标 / 文字 / 互换）
+ 总开关 + 恢复默认 + 4 个挂点。全部完成后才发现底栏收起后点不动、观感也不对，只能整段回滚。

**正确节奏**：

1. 先做**一个区域**（底栏），只验证「玻璃能不能出来、能不能关」
2. 观感确认后，再接第二个区域
3. 交互（滚动淡入、收起）**单独一轮**，不和视觉改动混在一起
4. 菜单最后做，它只是把已验证的项摆到界面上

**一次改太多，出问题时无法定位是哪一部分导致的，回滚成本也成倍上升。**

---

## 36. 抖音 41.4 下架了「分享提示」整族 UI

**现象**：升级到 41.4 后，「隐藏分享提示」开关点了没反应，但其他功能都正常，日志也没有 hook 报错。

**根因**：抖音自己在 41.4 把这一族类删掉了，不是我们 hook 写错，也不是改名搬家。

| 类 | 41.3 | 41.4 |
|---|---|---|
| `AWEPlayInteractionStrongifyShareContentView` | 61 个方法 | **删除** |
| `AWEPlayInteractionStrongifyShareContentViewV3` | 32 个方法 | **删除** |
| `AWEPlayInteractionStrongifyShareVideoToIMElement` | 111 个方法 | **删除** |
| `AWEPlayInteractionStrongifyShareVideoToIMElementV3` | 28 个方法 | **删除** |
| `AWEQuickShare*V3` 共 10 个类 | 有 | **删除** |
| `AWEPlayInteractionStrongifyShareVideoToIMComponent` | 56 个方法 | 保留（只剩业务逻辑） |

**如何确认是「删了」而不是「改名了」——方法指纹法：**

拿原类独有的方法选择子，在目标版本全库搜，只要一个都没有，就是真删除：

```
initWithShareModels:shareViewType:awemeModel:                        → 41.4 无
initWithShareModels:shareViewType:awemeModel:showIncentiveRedPack:  → 41.4 无
updateWithShareModels:shareViewType:awemeModel:                     → 41.4 无
setShowIncentiveRedPack:                                            → 41.4 无
```

**处理原则**：这类「目标被下架」的 hook **保留不动**最省事 ——
`%hook` 一个不存在的类不会崩，只是不生效；删掉反而会丢掉旧版本上的功能。

---

## 37. 版本对比脚本必须能解析无参方法

写自动化脚本核对我们 hook 的方法在新版本是否还存在时，容易踩这个坑：

```python
# 错误写法：只看带冒号的方法
parts = re.findall(r'([A-Za-z_]\w*)\s*:\s*\(', sig)
```

**方法签名是以返回类型开头的**，例如 `- (void)layoutSubviews {`，
去掉 `- ` 之后是 `(void)layoutSubviews`，开头是括号。上面那条正则匹配不到，
于是所有无参方法（`layoutSubviews`、`didMoveToWindow`、`awakeFromNib` 这类）
被**静默跳过**。

**实测影响**：同一份代码，修之前只扫出 336 条 hook，修之后扫出 785 条 —— **漏了一半**。
漏掉的那一半正好包含最常用的 `layoutSubviews` 系列，误判成「没有回归」的风险极高。

**正确写法**：先剥掉返回类型再解析。

```python
body = re.sub(r'^\s*\([^)]*\)\s*', '', sig)      # 去掉 (void) / (BOOL) 等
parts = re.findall(r'([A-Za-z_]\w*)\s*:\s*\(', body)
if parts:
    return ''.join(p + ':' for p in parts)
m = re.match(r'([A-Za-z_]\w*)', body)
return m.group(1) if m else None
```

**教训**：脚本报「无异常」时，先验证脚本本身的覆盖率，
否则「没找到问题」可能只是「没找」。

---

## 38. 41.4 起指针改 chained fixups，静态解析器直接读会得到 0 个类

**现象**：`tools/objcdump.py` 在 41.3 之前一切正常，换到 41.4 的 AwemeCore 后
**解析出 0 个类**，且不报错——脚本安静地返回空结果。

**根因**：41.4 的 AwemeCore 启用了 `LC_DYLD_CHAINED_FIXUPS`（`pointer_format=6`，
即 `ARM64E_OFFSET`）。`class_ro_t` 里的 `name`、`superclass`、`cache`、`baseMethods`
等指针字段不再存绝对地址，而是「bind 标志 + 目标偏移 + 链 next」的编码值。

直接 `struct.unpack('<Q', ...)` 读出来是这样：

```
0x9000002f62510b        ← 不是地址，拿去查字符串必然是空
```

**注意**：`__objc_classlist` 里的 class 指针**仍是普通绝对指针**（`0x100000000` 基址），
所以第一层能读通，坏在第二层 `class_ro_t`。这个「部分正常」会让人误判成布局算错。

**正确做法（`tools/objcdump.py` 已实现）**

```python
def u64(self, addr):
    raw = self.raw64(addr)
    if raw == 0:
        return 0
    # 普通绝对指针：低位落在某个段内
    if raw < 0x80000000000 and self.foff(raw) is not None:
        return raw
    # chained fixups：bind 位表示外部符号，返回 0
    if (raw >> 62) & 1 or (raw >> 63) & 1:
        return 0
    # rebase：按 ARM64E(43位) / PTR64(36位) / 32位 三档掩码试
    for mask in (0x7ffffffffff, 0xfffffffff, 0xffffffff):
        target = raw & mask
        if target and self.foff(target) is not None:
            return target
    return 0
```

**三个必须同时修的配套点**

| 位置 | 问题 | 后果 |
|---|---|---|
| `LC_SEGMENT_64` 的 section 起始偏移 | 用 `cmd_off + 72` 是对的，但**拿 body 偏移算时是 `body + 64`** | section 全读错，`__objc_classlist` 地址是垃圾 |
| 方法表 | 只解析实例方法，没走 metaclass | 纯类方法类（如只有 `+[...]` 的工具类）被误判成**空类 0 方法** |
| relative method list | `nameOffset` 指向的是 `__objc_selrefs` **槽位**，不是字符串 | 少解一层引用得到乱码 |

**验证方法**

```
41.4 实测正常值：122,957 个类 / 812,228 个 selector
```

如果类数是 0 或个位数，先怀疑 chained fixups 没处理。

**另需注意**：任务清单里说「方法数 215」这类数字，如果解析器漏了类方法，
统计一定偏小。核对时按 `实例方法 + 类方法 + 分类方法` 三段分别算。
