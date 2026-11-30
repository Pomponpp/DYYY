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
