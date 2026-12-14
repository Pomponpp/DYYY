# DYYY 待办

> 本文件**只放待办**。历史改动见 [HANDOFF.md](HANDOFF.md)，踩坑与结论见 [docs/PITFALLS.md](docs/PITFALLS.md)。

---

## 一、待验证（已改完，等实际使用确认）

| # | 功能 | 改了什么 | 怎么验 |
|---|---|---|---|
| 1 | **通知栏毛玻璃** | 原挂载点失效，改挂 `AWEInnerNotificationContainerView` 的 `layoutSubviews` | 开开关，等一条站内通知，看有没有模糊材质与圆角 |
| 2 | **隐私记录拦截** | 网络层改成请求过滤器机制，改挂 `addRequestFilterBlock:` + `tm_net_dropRequest` | 开开关，过几天看抖音「访客记录」还留不留痕 |
| 3 | **推荐下载** | 挂载点从 `addFeedMusicView` 改成 `musicView` | 刷到直播间或听视频模式，看推荐下载入口还在不在 |
| 4 | **头像三层隐藏** | 补 `UserProfileContainerView` + 两个 Element 层 | 开「隐藏头像及周边」，看直播环、关注气泡有没有残留 |
| 5 | **评论区毛玻璃黑底** | 补 label 层的 `opaque` 与背景色处理 | 开「评论区毛玻璃」，看用户名/时间那行还是不是黑底 |
| 6 | **通知圆角** | 跟随容器层 | 调「通知圆角半径」，看通知条圆角变不变 |

---

## 二、待办（已明确，等排期）

| # | 项 | 说明 |
|---|---|---|
| 1 | **时间线录制** | 100ms 采样互动层高度 / 进度条 y / 表高 / 底栏位置，抓「拖动瞬间」的变化。当前无活跃拖动类 bug，做了用不上 |
| 2 | **标签过滤导出** | 导出前选关注标签，日志从 990 行缩到几十行。当前分步排查开关已能二分定位，价值下降 |
| 3 | **拆分巨石 `DYYY.xm`** | 已拆出 9 个 `DYYYHooks*.xm`，主体仍然很大 |
| 4 | **「隐藏分享提示」在 41.4 失效** | 抖音 41.4 删除了 `AWEPlayInteractionStrongifyShareContentView` 整族 UI。开关点了没反应，不崩。待观察是否有替代类 |
| 5 | **自动播放** | 已结案：抖音 41.4 灰度切 KMP 导致旁路，41.5 已回退，代码无需改动。排查方法见下 |
| 6 | **证书 / 注入检测绕过** | 见下方详述 |
| 7 | **全屏 / 底栏透明解耦** | 已定位未动手。见下方 §7 |
| 8 | **全屏压在画面上的两条栏清背景** | 现状逐类点名隐藏，漏网就出毛玻璃。需先抓「出问题那一刻」的诊断包。见下方 §8 |

### 4 · 「隐藏分享提示」在 41.4 失效

抖音 41.4 把整族分享提示 UI 删掉了，不是改名：

| 类 | 41.3 | 41.4 |
|---|---|---|
| `AWEPlayInteractionStrongifyShareContentView` | 61 个方法 | 删除 |
| `...ShareContentViewV3` / `...ShareVideoToIMElement(V3)` | 有 | 删除 |
| `AWEQuickShare*V3` 共 10 个类 | 有 | 删除 |

用方法指纹法确认过（原类独有的 `initWithShareModels:shareViewType:awemeModel:` 等
在 41.4 全库都搜不到）。

**当前处理：hook 保留不动**，`%hook` 不存在的类不会崩，只是不生效。
以后若在 41.4 找到替代类再重新挂。

### 5 · 自动播放失效（已结案）

**现象**：视频播完不自动翻下一条，所有页面都失效。

**结论：抖音侧灰度切换导致，DYYY 原有代码没有 bug，无需重构。**

抖音在 41.4 把连播判断切到了 KMP 实现，41.5 又切回老的 ObjC 路径。
DYYY 的 `%group AutoPlay` 五个钩子一直是对的，只是 41.4 期间整条链路被旁路。

#### 快速排查（下次遇到先看这一条）

日志里看 `isFeedIPhoneAutoPlayEnabled` 的 `kmp服务=` 字段：

```
kmp服务=AWEFeedKMPImpl.AWEFeedKMPModuleServiceImpl   → 抖音切了 KMP，老钩子被旁路
kmp服务=(未提供)                                      → 走老路径，钩子生效
```

配套看 `ABTest.feedAutoPlayKmp` 与 `shouldEnableKMPAutoPlay` 的返回值：
为 1 即 KMP 接管，为 0 即走老路径。

#### 两版实测对照

| 探针 | 41.4（失效） | 41.5（正常） |
|---|---|---|
| `ABTest.feedAutoPlayKmp` | 1 | **0** |
| `shouldEnableKMPAutoPlay` | 1 | **0** |
| `isFeedIPhoneAutoPlayEnabled` | 1，`kmp服务=AWEFeedKMPImpl...` | 1，`kmp服务=(未提供)` |
| `autoPlayEnable` | 未出现（被旁路） | **1，被调用** |
| `autoPlayEnableWithReferString` | 未出现 | **1，被调用** |
| `isAutoPlayOpen` | 从未被调用 | **被调用** |

#### 排查过程中已排除的假设（避免重复走弯路）

- 钩点选错 —— 两个插件钩同一对方法、都返回 YES、都失效，排除
- `%orig` 调用导致 —— 不调 `%orig` 的行为对照同样失效，排除
- `main_switch` 被关 —— 41.5 实测 `main_switch = 1`，且 41.4 期间该配置根本没被读取
- `disable_scene` 场景黑名单 —— 41.5 的配置只有 6 个键，不含 `disable_scene`
- `AWEFeedAutoPlayController` 是执行入口 —— 8 处执行链探针全部未触发，证明 KMP 接管后
  执行完全在 KMP 内部，不走抖音老的 ObjC 执行链
- `AWEKMPFeedAutoPlayControlService.isEnabled = 0` 是根因 —— 该值恒为 0 且 setter 从未被调用，
  是抖音内部算出的初始值；直接覆盖会连带影响后台播放、画中画等能力，未采用

#### 诊断探针已清理

定位完成后，`%group DYYYAutoPlayProbeGroup`（6 个 hook 块、20 个方法）
与全部静态辅助函数已删除，`ExpectedHookCount` 从 747 改回 738。
后续若需复现排查，按上面的「快速排查」看 `kmp服务=` 字段即可，不必重新挂探针。

### 6 · 证书 / 注入检测绕过

**现象**：用证书重签的抖音会提示「版本太旧」，无法登录。TrollStore 装官方包不受影响。

**已定位**（41.3 二进制实测）：

```
ASSStaticInfoCollectorZZZX（40 方法）      静态信息采集
  ├─ getCodeSignInfo                        读签名信息（TeamIdentifier / mobileprovision）
  ├─ checkJB                                越狱检测
  ├─ collectAllStaticData                   总入口
  ├─ generateStaticInfo:                    打包上报
  └─ getCurrentStaticInfoHash               防篡改哈希
同族还有 25 个 ASS 前缀类（DynamicInfoCollector / PublicIPInfoCollector / NetworkCoordinator …）
```

`SecTask` / `TeamIdentifier` / `codesign` / `embedded.mobileprovision` / `entitlements`
都出现在二进制字符串里；但没有 `SecStaticCode` / `SecCodeCopy` / `provisioning` 引用，
说明不做本地代码签名校验——判定很可能在**服务端**。

**卡在哪**：

| 缺什么 | 怎么拿 |
|---|---|
| `getCodeSignInfo` 的实际返回结构 | 需要证书版设备跑只读探针 |
| 官方签名的 TeamIdentifier | 从官方 IPA 的 `embedded.mobileprovision` 提取 |

**推进条件**：找到用证书版且遇到「版本太旧」的用户，装只读探针版导一次诊断包。
探针只打印返回类型（走三级下探取类名，不用 `class_getName`），不改任何行为。

**另需注意**：抖音也会扫 dyld 镜像（`_dyld_image_count` 有 4 处引用）。
证书版若同时注入 dylib，是两个问题叠加，只解决签名可能不够。

---

### 7 · 全屏 / 底栏透明耦合（已定位，未动手）

`Features/Fullscreen/DYYYFullscreenCoordinator.m` 两处把两个开关用 `||` 并在一起：

```objc
// 429 行 layoutBottomInput:（管评论输入栏、底部输入栏底色）
BOOL enabled = DYYYGetBool(@"DYYYHideBottomBg") || DYYYGetBool(@"DYYYEnableFullScreen");

// 599 行 layoutRootTabBar:（管根底栏透明）
BOOL enabled = DYYYGetBool(@"DYYYHideBottomBg") || (DYYYGetBool(@"DYYYEnableFullScreen") && playback);
```

后果：只有全屏一起开底栏才透明，「只透底栏、不开全屏」和「只开全屏、底栏保持不透明」这两种组合做不到。

**改法**：两处都只认 `DYYYHideBottomBg`。

**改之前要确认**：全屏靠底栏让位算高度的链路（`bottomOccupiedHeightForView:`）不读这两个开关，
拆开不影响布局计算 —— 已核对过，是有把握的。

**要验**：全屏开/关 × 透明开/关 四种组合下的输入栏与底栏底色，以及评论区弹出时的表现。

**风险**：会改变用户能看到的效果，属于行为变更不是修 bug，所以算重构，改完要整域回归。

### 8 · 全屏下顶栏/底栏背景清理

**现象**：全屏时视频铺满，顶栏和底栏浮在画面上。这两条自己带的背景（底部背景条、模糊层、皮肤容器、顶部渐变压暗层）只要有一层没清掉，就会看到「类似毛玻璃」或「帧画面贴上去」的观感。

**现状**：靠几个单点 hook 逐个点名隐藏 —— `AWEAllScreenAdaptionStaticBlurView`、`AWENormalModeTabBarBlurView`，加进底栏子树遍历清理。漏网的类就出问题。

**为什么不能直接改**：需要知道「出问题那一瞬间」是哪一层被谁显示回来的。正常状态下的诊断包看不出问题（那几层本来就是隐藏的）。

**下一步**：等用户抓到「顶栏或底栏出现毛玻璃时」的诊断包，确认是哪一层、在哪一页，再定方案。在那之前不动手。

## 三、已放弃

| 项 | 放弃原因 |
|---|---|
| **导出后视频定格** | 由 `UIActivityViewController` 弹起导致 App 短暂失活、Metal 停止渲染但 AVPlayer 时钟继续。试过在分享前后调用抖音原生的暂停/恢复接口，但 `currentInteractionController` 不响应那些 selector，无效。临时规避：导出前关掉「弹分享面板」开关，导出后手动暂停再播放 |
| **通过 Files App 取出文件** | 抖音 `Info.plist` 既无 `UIFileSharingEnabled` 也无 `LSPPSupportsOpeningDocumentsInPlace`，Documents 在文件 App 里不可见，只能走分享面板 |

---

## 四、发布流程

### 当前工作流

```
build deb        : 只编 arm64、只产 packages/DYYY.dylib（不打包 deb）
publish release  : 自动发布，但受 12 小时冷却限制
```

**两个已知行为**

1. `publish-release.yml` 里有 `RELEASE_MIN_INTERVAL_SECONDS=43200`，
   当两次发布间隔不足 12 小时时，`Coordinate Release publication` 会 success 但
   `Publish GitHub Release` 被 **skipped** —— 看起来成功，实际没发。
2. 所以每次实际发布都需要手动 `workflow_dispatch` 并带 `skip_cooldown=true`。

### 正确发布步骤

```bash
# 1. 提交并推送
git push

# 2. 等 build deb 跑完，记下 run id
GET /repos/{owner}/{repo}/actions/runs?per_page=2
#    挑 name=="build deb" 且 conclusion=="success"

# 3. 用该 run id 手动触发发布，跳过冷却
POST /repos/{owner}/{repo}/actions/workflows/publish-release.yml/dispatches
  {"ref":"main","inputs":{"source_run_id":"<run_id>","artifact_name":"","skip_cooldown":"true"}}

# 4. 确认产物
GET /repos/{owner}/{repo}/releases/latest
```

**注意**

- tag 格式 `DYYY_2.2-9#NNN`，URL 里 `#` 要写成 `%23`
- 发布后 GitHub 上会保留历史 Release；本地清理旧版时只删 Release 不删 tag，
  源码与 commit 都还在，需要时从 tag 重新构建即可

---

## 五、诊断工具使用

**入口：设置 → 诊断工具，或屏幕上的扳手浮窗**

```
诊断模式      开 → 出现扳手 + 日志全开
              关 → 扳手消失 + 日志静默（热路径零开销）
兼容性报告    目标类命中数 + 未命中类名 + hook 生效数
              [复制完整清单] [重新检测]
导出日志      写文件到 DYYY/logs/
清空日志
```

**扳手浮窗**

- 单击 → 打开菜单面板（菜单项 + 分步排查开关 + 两个透明度滑块）
- 拖动 → 挪位置（位置会记住）
- **长按 2 秒 → 强制复位浮层**（界面被灰蒙版盖住时自救，不用重启）

**导出诊断包内容**

```
manifest.json              设备 / 版本 / 屏幕 / 页面标识
compat/audit.txt           兼容性报告
compat/class-list.txt      运行时类清单（抖音前缀过滤）
compat/target-methods.txt  目标类方法清单
page/view-tree.txt         完整视图树（类名 / frame / 约束 / 图层 / vc）
page/view-controllers.txt  VC 栈
probe/runtime.log          运行流水
crash/                     最多 5 个 .ips 崩溃报告
screenshot.png             全窗口合成截图
```

> 视图树是定位类名变更的**最强工具** —— 多个失效功能的根因都是靠它查出来的。
> 类名读取已改为直读运行时内存（三级下探），不会触发 Swift demangler 崩溃。