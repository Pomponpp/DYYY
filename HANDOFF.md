# DYYY 交接文档（HANDOFF）

> 生成：2026-11-30　交接基线：`b51cf09`（构建 `#493`）
> 用途：任何人（包括三个月后的自己）接手时，先读这一份，再看代码。

---

## 0. 30 秒速览

| 项 | 值 |
|---|---|
| 项目性质 | iOS 越狱插件（Tweak），Logos / Objective-C，Theos 编译 |
| 作用对象 | 抖音（Aweme）UI 与行为定制 |
| 目标版本 | **抖音 41.3.0** |
| 测试机型 | iPhone 13 Pro Max（iPhone14,3），**iOS 16.1**（20B79） |
| 产物 | `DYYY.dylib`（主）+ `com.huami.dyyy_2.2-9_*.deb` |
| 注入方式 | **App Store 官方抖音 + TrollStore 注入插件**（不改包名、不重签） |
| 代码规模 | 58 个源文件 / 43,236 行 / 334 个 `%hook` |
| 包版本 | `2.2-9` |
| 当前状态 | 功能可用；全屏已重构；诊断子系统完整 |

**iOS 26+ 不在范围内**（上游为它写的代码已删除）。**证书类构建无法测试**。

---

## 1. 编译与发布：本机不能编译，全靠 CI

**这是接手后第一个会卡住的地方。**

| 项 | 事实 |
|---|---|
| 本机（Windows） | **没有 Theos，无法本地编译** |
| 唯一编译途径 | GitHub Actions `build.yml`（`macos-latest`） |
| 本地能做的验证 | 括号配平、`bash -n`、Logos 块配平、路径引用检查 |
| 编译真实结果 | **只能看 CI**，本地"看起来没问题"不等于能过 |

### 1.1 推送必须带代理

```bash
GIT_TERMINAL_PROMPT=0 git -c credential.helper= -c http.proxy=http://127.0.0.1:7897 \
  push "https://<TOKEN>@github.com/Pomponpp/DYYY.git" main
```

### 1.2 自动发布永远被跳过

`publish-release.yml` 有 `RELEASE_MIN_INTERVAL_SECONDS=43200`（12 小时冷却），
**每次自动触发都显示 `skipped`**。必须手动派发：

```bash
curl -X POST -H "Authorization: Bearer <TOKEN>" \
  "https://api.github.com/repos/Pomponpp/DYYY/actions/workflows/publish-release.yml/dispatches" \
  -d '{"ref":"main","inputs":{"source_run_id":"<build deb 的 run id>","artifact_name":"","skip_cooldown":"true"}}'
```

**关键：`source_run_id` 必须是 `build deb` 那个 job 的 run id，不是 `publish release` 的。**
取法：

```bash
curl -s -H "Authorization: Bearer <TOKEN>" \
  "https://api.github.com/repos/Pomponpp/DYYY/actions/runs?per_page=4"
# 找 name == "build deb" 且 head_sha 匹配的那条
```

### 1.3 只改文档不触发构建

`build.yml` 的 `on.push.paths` **不含 `*.md`**。改文档不会跑 CI，这是预期行为。

### 1.4 构建配置

```
TARGET = iphone:clang:latest:14.0
ARCHS  = arm64 arm64e
```

三套打包方案（rootful / rootless / roothide）**共享同一个 dylib**，只是安装路径不同。

---

## 2. 代码结构（已按功能分目录）

```
DYYY/
├── AwemeHeaders.h          ← 抖音类声明（唯一的大头文件）
├── DYYYConstants.h / DYYYShared.h / DYYYTargets.h / _header_categories.h
│
├── Core/         7 个    工具层：DYYYUtils / DYYYManager / DYYYConfigCache
│                          DYYYDownloadScheduler / AWMSafeDispatchTimer
│                          CityManager / DYYYClassRegistry
├── Features/    16 个    功能协调器
│   ├── Fullscreen/        全屏协调器 + 几何纯函数 + 全屏 hooks
│   ├── Comment/           评论区（毛玻璃、播放协调、行高策略）
│   ├── Privacy/           隐私记录上传拦截
│   ├── Login/             登录相关
│   ├── Hide/              消息页 / 我的页隐藏
│   └── Runtime/           运行时 hook 安装器
├── UI/          13 个    自定义视图（面板、浮窗、按钮等）
├── Settings/     6 个    两套设置页 + 设置辅助类
├── Hooks/       11 个    Logos 入口，主体是 DYYY.xm
└── Diagnostics/  5 个    诊断子系统（Core / Capture / Export / Compat / Overlay）
```

### 2.1 `#import` 靠 Makefile 的 `-I` 生效

```makefile
DYYY_CFLAGS = ... -ICore -IFeatures -IFeatures/Fullscreen -IFeatures/Comment \
              -IFeatures/Privacy -IFeatures/Login -IFeatures/Hide -IFeatures/Runtime \
              -IUI -ISettings -IHooks -IDiagnostics
```

**所有 `#import "DYYYUtils.h"` 这类写法在子目录里照样有效，不要改成相对路径。**

**新增含头文件的目录时，必须同时往 `DYYY_CFLAGS` 补 `-I`**，否则报
`'XXX.h' file not found`（#478 就是这么挂的）。

---

## 3. 操作纪律（每一条都是血换来的）

| # | 纪律 | 出处 |
|---|---|---|
| **1** | **改代码前必须等明确发话**（「动手」「改」）。用户只反馈现象时，只做分析，不动文件 | 用户多次强调 |
| **2** | **改完只做自检并报告，停下等「推」**。分析、验证、导包都不等于推送授权 | 用户明确要求 |
| **3** | **不装工具、不改环境**（含 pip install）。先说明用途，等点头 | 用户原话「让你装了吗」 |
| **4** | **代码/注释/文档里不出现其他插件名**，统一写「测试对象」「行为对照」 | 项目约定 |
| **5** | **提到设置项时，只用 DYYY 设置里能搜到的名字**，不许拿代码 key 当名字问用户 | 用户原话「讲人话」 |
| **6** | **不要猜**。不确定就去读代码、查诊断包、量数据 | 用户原话「不懂就问 别猜」 |
| **7** | **一次只推进一步**，不要一次铺开整条流程 | USER.md 里的偏好 |

---

## 4. 两个设置入口，必须同时改

**这是最高频的错误来源（PITFALLS §23）。**

| 入口 | 文件 | 结构 |
|---|---|---|
| **抖音设置 → DYYY** | `Settings/DYYYSettings.xm` | 按分类数组构造 section，每项是 `@{@"identifier":..., @"title":..., @"cellType":...}` |
| **双指长按 → 设置** | `Settings/DYYYSettingViewController.m` | `sectionTitles` 数组 9 项 + `settingSections` 9 个 `@[` 分组，**索引一一对应** |

**新增一个设置项，至少要动两个文件 + 一处依赖表：**

1. `DYYYSettings.xm` — 加条目（**注意属于哪个分组数组，分支也要写在同一组的循环里**，PITFALLS §29）
2. `DYYYSettingViewController.m` — `itemWithTitle:key:type:` 加一行（**注意分组索引，插入会错位后面所有组**）
3. `DYYYSettingsHelper.m` — `dependencies` / `conditionalDependencies` 里挂好联动

**同一个 key 可能被多处读取，改之前全仓搜一遍：**

```bash
grep -rn "DYYYYourKey" --include="*.m" --include="*.xm" .
```

---

## 5. 编译期硬约束（改代码时必须守）

| # | 规则 | 后果 |
|---|---|---|
| 1 | **`%new` 方法对编译器不可见**，同 `%hook` 块内调用要先写 `@interface Foo (CategoryName)` 声明 | `no visible @interface ... declares the selector` |
| 2 | **`%new` 方法体内 `%orig` 无效** | `warnings being treated as errors` |
| 3 | **`static` 函数不能写在 `%hook` 块内** | 编译报错 |
| 4 | **同一个类的同一个方法不能开两个 `%hook` 块** | 打乱 logos 调用链 |
| 5 | **`-Werror=implicit-function-declaration`** | 漏 `#import` 直接编译失败 |
| 6 | **`static` 函数不能被别的文件 `extern` 引用** | 链接失败 |
| 7 | **`@property` 自动合成 ivar，不要手写同名 ivar** | duplicate ivar；手写 getter/setter 时要补 `@synthesize` |

---

## 6. 版本与提交对应（近期）

| 构建 | commit | 内容 | 结果 |
|---|---|---|---|
| #482 | `0e937f1` | 目录归置完成后的稳定点 | ✅ |
| #483–#490 | — | 底栏玻璃功能（**已全部回滚**） | — |
| #491–#492 | — | 顶栏透明度改动（**已回滚**） | — |
| **#493** | **`b51cf09`** | **回滚 12 个提交，代码 = #482，仅补文档** | ✅ **当前** |

**回滚方式**：`git revert --no-commit <由新到旧>` + `git diff 0e937f1` 验证为空（PITFALLS §34）。

---

## 7. 当前状态：做了什么、没做什么

### 已完成且验证过

| 功能 | 说明 |
|---|---|
| **诊断系统** | 扳手浮窗一键导包：视图树（真实类名/frame/hidden/alpha）、截图、崩溃记录、hook 健康度、兼容审计；可关闭分项排查做二分 |
| **长按扳手复位** | 界面被灰蒙版盖住、只剩扳手能点时，长按 2 秒恢复，不必重启 |
| **全屏整套重构** | 首页 / 详情 / 清屏 / 图文四类页面统一协调器，几何规则抽成可单测纯函数 |
| **六种文字颜色模式** | 属地、进度条时间、弹幕三处各一套选择器；支持 `#RRGGBB` 与 `#AARRGGBB`；随机类每次刷新重新随机 |
| **隐藏顶栏红点** | 定位到 `AWEHPTopTabItemBadgeContentView` |

### 已知未完成 / 待办

| 项 | 状态 |
|---|---|
| **底栏玻璃（仿 iOS 26）** | **已回滚作废**。当时的实现有致命缺陷：收起后按钮全部 `userInteractionEnabled=NO` 且坐标重合，底栏点不动 |
| **全屏去上下黑雾** | 做出来又被回滚掉了。根因已知：`AWEGradientView` 宽>300 且高>60 的两层（顶部 111pt / 底部 280pt），**且抖音会反复把 hidden 设回 NO，必须 hook `setHidden:` 才能压住** |
| **顶栏透明度** | 回到 #482 原实现（直接改容器 alpha）。**已知问题：容器变淡会连背景一起透出视频，看着像毛玻璃** |
| **主页作品格子属地** | 数据链路已探明（4 个组件类的 `configBottomView:`，父类 `AWEWEUserWorkCellBaseComponent.data`），未实施 |
| **拆分 DYYY.xm** | 主体仍然很大（约 1 万行） |

---

## 8. 诊断包怎么读

**路径**：`C:\Users\Administrator\Desktop\DYDebug-*.zip`
**解压到**：`F:\AIwendang\.dyyy_compat\p<HHMMSS>\`

| 文件 | 内容 |
|---|---|
| `manifest.json` | 设备信息、**`buildCommit`（先确认是哪一版！）** |
| `page/view-tree.txt` | 视图树：类名 / frame / bounds / hidden / alpha / vc / 约束数 |
| `ui/screenshot.png` | 截图 —— **先看截图再下结论** |
| `compat/hook-health.txt` | hook 健康度（生效数 vs 期望数） |
| `probe/runtime.log` | 运行日志 |

### 读包纪律

1. **先看 `buildCommit`**，确认是不是当前版本（这次反复出错就是因为拿旧包当新包分析）
2. **先看截图**，确定用户指的是哪一块
3. **视图树按 hidden=0 过滤**，只看实际显示的层
4. **`vc=` 字段能定位层级归属**（是详情页还是推荐页）
5. **同名不同尺寸要分开看**：`AWEGradientView` 有 44×44（按钮，不能动）和 428×111/280（大面积，该隐藏）两种

### 已知的读包陷阱

| 陷阱 | 说明 |
|---|---|
| 视图树过滤掉了 `DYYYDiag` 前缀窗口 | 浮窗/蒙版问题在视图树里看不到 |
| 根窗口是 `AWEMaskWindow` | 抖音自己的，正常现象，不是蒙版 bug |
| **单靠截图亮度分析会误判** | 深色 UI 上看不出灰蒙版；要用 ASCII 亮度图定位具体是哪一块 |
| **单帧视图树抓不到偶发问题** | 偶发模糊是因为抖音会反复把 `hidden` 设回 NO，导出那一刻可能恰好是隐藏成功的样子 |
| 同名视图分散在多个页面 | 推荐页 / 详情页 / 直播页结构完全不同，不能混着看 |

---

## 9. 环境与工具

| 项 | 值 |
|---|---|
| 工作目录 | `F:\AIwendang\DYYY` |
| 诊断包解压目录 | `F:\AIwendang\.dyyy_compat\` |
| 行为对照项目（只读参考） | `F:\AIwendang\.dyyy_compat\xhs\` |
| 代理 | `http://127.0.0.1:7897` |
| GitHub 仓库 | `https://github.com/Pomponpp/DYYY` |
| Windows 陷阱 | **`CON` 是设备名**，`git push` 的凭据提示若被重定向到它会创建无法删除的伪文件。已加进 `.gitignore`；**必须显式 `git add <文件>`，不能用 `git add -A`** |

---

## 10. 本地能做的自检（CI 之前先跑一遍）

```bash
# 括号 / 字符串配平
python -c "
# 见 tools/ 或直接手写一个扫描器
"

# Logos 块配平：每个 %hook 必须有 %end，%group 同理
grep -c '^%hook ' Hooks/*.xm | awk -F: '{s+=$2} END{print \"hooks:\", s}'
grep -c '^%end' Hooks/*.xm   | awk -F: '{s+=$2} END{print \"ends:\", s}'

# shell 脚本语法
bash -n .github/scripts/*.sh

# 路径引用：新目录是否都已进 -I
grep -n 'DYYY_CFLAGS' Makefile
```

**这些全部通过只代表"可能编译过"，不代表真的能过。最终看 CI。**

---

## 11. 给别人接手时最该先知道的五句话

1. **本机不能编译**，任何改动都要推上去看 CI 结果
2. **改代码前等发话，改完等「推」**，不许自作主张
3. **两个设置入口必须同时改**，否则一半用户看不到新开关
4. **读诊断包先看 `buildCommit` 和截图**，别拿旧包当新包分析
5. **不确定就去查代码、量数据、问清楚**，不要连改几版试错 ——
   这正是上一次把好功能改废的原因（PITFALLS §33）

---

## 12. 详细踩坑记录

**`docs/PITFALLS.md`，35 条。**

最该先读的：

| # | 主题 |
|---|---|
| **23** | 改设置项前必须全仓搜 key：项目有两个设置入口 |
| **24** | 同一功能两套实现并存 |
| **25** | 声明了但没实现的方法：点了就崩 |
| **28** | 目录归置后 CI 完全不触发（`on.push.paths` + `build-relevance.sh`） |
| **29** | 设置项条目和它的 `cellTappedBlock` 必须同组 |
| **33** | **改别人的工作代码前，先把整条链路读完再动手** |
| **34** | **回滚用 revert 不用 reset** |
| **35** | **大型新功能先出最小可验证版本** |
