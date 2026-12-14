# DYYY 交接文档（HANDOFF）

> 生成：2026-11-30　最后更新：2026-12-15　交接基线：`51c5c79`
> 用途：任何人（包括三个月后的自己）接手时，先读这一份，再看代码。
>
> **接手第一件事：读完 §0 和 §3（工作目录规范），再动任何文件。**
>
> **本次交接说明：接手方改用 Mac。§1 平台差异专章先看，其余章节点到的
> Windows 路径/命令都是历史记录，不要照抄。**

---

## 0. 30 秒速览

| 项 | 值 |
|---|---|
| 项目性质 | iOS 越狱插件（Tweak），Logos / Objective-C，Theos 编译 |
| 作用对象 | 抖音（Aweme）UI 与行为定制 |
| 目标版本 | **抖音 41.5.0**（只适配最新版，旧版不做维护） |
| 测试机型 | iPhone 13 Pro Max（iPhone14,3），**iOS 16.1**（20B79） |
| 产物 | `DYYY.dylib`（主）+ `com.huami.dyyy_2.2-9_*.deb` |
| 注入方式 | **App Store 官方抖音 + TrollStore 注入插件**（不改包名、不重签） |
| 代码规模 | 106 个源文件 / 43,575 行（含头文件）/ 345 个 `%hook` 块 |
| 包版本 | `2.2-9` |
| 当前状态 | 功能可用；全屏已重构；诊断子系统完整；自动播放排查已结案 |

**iOS 26+ 不在范围内**（上游为它写的代码已删除）。**证书类构建无法测试**。

**平台变更（2026-12-15）**：原维护环境是 Windows（无法本地编译，只能靠 CI），
本次移交到 **Mac**（可本地编译）。平台差异见 §1。

---

## 1. 编译与发布

### 1.0 平台差异（Mac 接手，先看这段）

**原维护环境是 Windows：没有 Theos，只能推 GitHub Actions 看结果。到 Mac 上这些前提都不成立。**

| 项 | Windows（历史） | **Mac（现在）** |
|---|---|---|
| 本地编译 | ❌ 没有 Theos | ✅ 装 Theos 后可本地编译 |
| 编译命令 | 无 | `make clean package`（或至少 `make package`） |
| 编译结果判断 | 只能看 CI | **本地先过，再推** |
| 装到设备 | 不可 | `make package INSTALL=1`（需 `THEOS_DEVICE_IP`） |
| 换打包方案 | 只能靠 CI 的 `SCHEME` | `make package SCHEME=rootless` / `roothide` |

**Mac 上要做的三件事：**

```bash
# 1. 装 Theos（roothide/theos 已被本项目验证可用）
git clone --recursive https://github.com/theos/theos.git ~/theos
export THEOS=~/theos

# 2. 拉仓库
git clone https://github.com/Pomponpp/DYYY.git ~/DYYY && cd ~/DYYY

# 3. 本地编译验证（先跑这一步，别急着推）
make clean package
```

**本地配置放 `Makefile.local`**（已在 `.gitignore` 里，不会进仓库）：

```makefile
THEOS_DEVICE_IP = 192.168.x.x
THEOS_DEVICE_PORT = 22
```

**Mac 特有注意点：**

| 项 | 说明 |
|---|---|
| 路径大小写 | Mac 默认大小写不敏感（APFS 可选），但 git 里文件名区分大小写。**改文件名后先 `git mv`，别用 Finder 改名** |
| 换了机器 | `tools/verify.py` 的默认语料路径是 `../../DYYY项目源文件/索引/idx415.json`，把分析产物按同样相对位置放即可 |
| HFS 换行 | 仓库是 LF，别让编辑器改成 CRLF |
| CI 仍可用 | 推 main 会自动跑 `build deb`；本机编译只是提前发现问题，不替代 CI |

**关于 CI 的一个近期变更：** `build.yml` 已改用 **`macos-26-intel`** 跑（commit `6b7b045`），
原因是 arm64 免费池容量不足。这条别改回去。

### 1.1 推送与代理

推送需要 GitHub token（`repo` 权限）。**Windows 上必须挂代理**：

```bash
GIT_TERMINAL_PROMPT=0 git -c credential.helper= -c http.proxy=http://127.0.0.1:7897 \
  push "https://<TOKEN>@github.com/Pomponpp/DYYY.git" main
```

**Mac 上一般直连即可**，代理地址 `127.0.0.1:7897` 是 Windows 当时的记录，Mac 上按实际代理配置改。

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

### 2.1 `#import` 靠 `-I` 生效

```makefile
DYYY_CFLAGS = ... -ICore -IFeatures -IFeatures/Fullscreen -IFeatures/Comment \
              -IFeatures/Privacy -IFeatures/Login -IFeatures/Hide -IFeatures/Runtime \
              -IUI -ISettings -IHooks -IDiagnostics
```

**所有 `#import "DYYYUtils.h"` 这类写法在子目录里照样有效，不要改成相对路径。**

**新增含头文件的目录时，必须同时往 `DYYY_CFLAGS` 补 `-I`**，否则报
`'XXX.h' file not found`（#478 就是这么挂的）。

---

## 3. 工作目录与产物归属（强制规范）

**目标：`F:\AIwendang\DYYY` 里只有源码。所有分析产物、临时文件、二进制都不许放在项目里。**

> **Mac 上**：把 `DYYY` 与 `DYYY项目源文件` 放在同一个父目录下（例如 `~/DYYY-work/`），
> 下面这些相对路径才有意义。`DYYY项目源文件` 是**手工拷贝过去的，不在 git 里**。

### 目录总览

```
F:\AIwendang\           ← Mac 上等价于 ~/DYYY-work/
├── DYYY\                      ← 唯一的项目仓库（git 管理）
│   ├── Core/ Features/ UI/ Settings/ Hooks/ Diagnostics/
│   ├── docs/
│   ├── tests/ tools/ scripts/
│   └── .git/                  ← 只有这里允许有 git
│
├── DYYY项目源文件\             ← 所有分析产物放这里（不入库、不是 git 仓库）
│   ├── 索引/                  抖音各版本类名索引
│   ├── 脚本/                  分析脚本
│   ├── 分析报告/              版本对比结论
│   └── fries/                 拆解出的第三方 dylib 样本
```

### `F:\AIwendang\DYYY项目源文件\` 是什么

**一句话：DYYY 的「离线分析仓库」，不参与编译，也不进 git。**

**用途只有一个：给抖音做版本对比、查类名、拆解样本时，往这里放产物。**

| 子目录 | 放什么 | 谁生成的 |
|---|---|---|
| **`索引/`** | `idx.json`（41.3）、`idx411.json`（41.1）、`idx414.json`（41.4）、`idx415.json`（41.5）等类名索引；`deps.json`、`classname_section.json` 等辅助索引 | `脚本/objcdump.py`、`脚本/build414.py` |
| **`脚本/`** | 从二进制 dump 类名的工具、版本对比脚本、脱壳检测脚本；`hooked_classes.txt`（325 个 hook 类名清单） | 历次分析时写的 |
| **`分析报告/`** | 版本对比结论、被删类的使用情况扫描 | 历次分析时写的 |
| **`fries/`** | 拆解第三方 dylib 得到的 `AWEME.dylib` 与 plist | 手工拆包 |

**索引 json 的用途**：不用解压 1 GB 的 `AwemeCore`，就能查「某个类在 41.5 还在不在」「某个方法名有没有变」。

**要用的时候这样查：**

```python
import json
# Windows（历史）：r'F:\AIwendang\DYYY项目源文件\索引\idx415.json'
idx = json.load(open('~/DYYY-work/DYYY项目源文件/索引/idx415.json', encoding='utf-8'))['classes']
print(len(idx))                          # 41.5：138590 个类
print(idx['AWENormalModeTabBar']['methods'][:5])
```

**用校验脚本时不用手动指定路径**：`tools/verify.py` 默认就去找
`../../DYYY项目源文件/索引/idx415.json`，只要两个目录是并排的就能直接跑。

### 硬性规则

| # | 规则 | 原因 |
|---|---|---|
| **1** | **项目根目录只放源码**。不许出现 `.zip` / `.ipa` / `.deb` / `.json`（索引）/ 分析脚本 | 目录干净，git status 不掺噪声 |
| **2** | **解压出来的二进制用完就删**。`AwemeCore` 一个 997 MB，绝不留 | 占空间，且随时能从 ipa 重新解压 |
| **3** | **分析产物一律放 `DYYY项目源文件/`**，不要散在上一层目录 | 用户明确要求过，看着乱 |
| **4** | **诊断包解压到临时目录，读完即删**。诊断包本身（`.zip`）由用户放在桌面 | 单包 7-12 MB，一次能攒几十个 |
| **5** | **`.analysis/` 已在 `.gitignore` 里**，本地分析第三方插件可以放那儿，但不入库 | 见 `.gitignore` |

### 从 ipa 取二进制的标准流程

```bash
# 1. 只解主二进制，不落整个 ipa（Mac 路径示例）
python3 -c "
import zipfile
src = '~/Desktop/抖音_41.x.0.ipa'
dst = '~/DYYY-work/DYYY项目源文件/tmp/AwemeCore'
name = 'Payload/Aweme.app/Frameworks/AwemeCore.framework/AwemeCore'
with zipfile.ZipFile(src) as z, z.open(name) as f, open(dst,'wb') as o:
    while True:
        c = f.read(8*1024*1024)
        if not c: break
        o.write(c)
"

# 2. 建索引（41.4 及以后需要 chained fixup 解码，用 build414.py）
#    注意：build414.py 里的 PROJ 常量在目录迁移后指向已失效的旧路径，
#    运行前需改成 <仓库绝对路径>/tools/objcdump.py
python3 DYYY项目源文件/脚本/build414.py DYYY项目源文件/tmp/AwemeCore DYYY项目源文件/索引/idx41x.json

# 3. 删掉二进制
rm -rf DYYY项目源文件/tmp
```

### 脱壳检测（下载 ipa 后第一步必做）

```bash
python3 DYYY项目源文件/脚本/check_crypt.py
```

- `cryptid=0` → 已脱壳，可以做类名分析
- `cryptid=1` → 仍加密，**索不出来任何类名**，必须换脱壳版

**测试插件不需要脱壳版**：TrollStore 注入是运行时行为，FairPlay 只保护磁盘上的二进制，官方正版完全正常。脱壳版只用于分析。

---

## 4. 操作纪律（每一条都是血换来的）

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

## 5. 两个设置入口，必须同时改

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

## 6. 编译期硬约束（改代码时必须守）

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

## 7. 版本与提交对应（近期）

| 构建 | commit | 内容 | 结果 |
|---|---|---|---|
| #482 | `0e937f1` | 目录归置完成后的稳定点 | ✅ |
| #483–#490 | — | 底栏玻璃功能（**已全部回滚**） | — |
| #491–#492 | — | 顶栏透明度改动（**已回滚**） | — |
| **#493** | **`b51cf09`** | **回滚 12 个提交，代码 = #482，仅补文档** | ✅ 稳定点 |
| — | `3d398a4` → `51c5c79` | 文档同步 41.4/41.5、自动播放探针加装与清理、CI 改 `macos-26-intel`、修 `tools/verify.py` | ✅ **当前 HEAD** |

**回滚方式**：`git revert --no-commit <由新到旧>` + `git diff 0e937f1` 验证为空（PITFALLS §34）。

**本段交接时的 HEAD**：`51c5c79`。之后若看到更新的 commit，以 `git log` 为准。

---

## 8. 当前状态：做了什么、没做什么

### 已完成且验证过

| 功能 | 说明 |
|---|---|
| **诊断系统** | 扳手浮窗一键导包：视图树（真实类名/frame/hidden/alpha）、截图、崩溃记录、hook 健康度、兼容审计；可关闭分项排查做二分 |
| **长按扳手复位** | 界面被灰蒙版盖住、只剩扳手能点时，长按 2 秒恢复，不必重启 |
| **全屏整套重构** | 首页 / 详情 / 清屏 / 图文四类页面统一协调器，几何规则抽成可单测纯函数 |
| **六种文字颜色模式** | 属地、进度条时间、弹幕三处各一套选择器；支持 `#RRGGBB` 与 `#AARRGGBB`；随机类每次刷新重新随机 |
| **隐藏顶栏红点** | 定位到 `AWEHPTopTabItemBadgeContentView` |
| **自动播放排查（已结案）** | 41.4 期间失效的原因是抖音灰度切到 KMP 实现，41.5 已回退。DYYY 的 `%group AutoPlay` 钩子一直正确，探针已全部清理 |

### 已知未完成 / 待办

| 项 | 状态 |
|---|---|
| **底栏玻璃（仿 iOS 26）** | **已回滚作废**。当时的实现有致命缺陷：收起后按钮全部 `userInteractionEnabled=NO` 且坐标重合，底栏点不动 |
| **全屏去上下黑雾** | 做出来又被回滚掉了。根因已知：`AWEGradientView` 宽>300 且高>60 的两层（顶部 111pt / 底部 280pt），**且抖音会反复把 hidden 设回 NO，必须 hook `setHidden:` 才能压住** |
| **顶栏透明度** | 回到 #482 原实现（直接改容器 alpha）。**已知问题：容器变淡会连背景一起透出视频，看着像毛玻璃** |
| **主页作品格子属地** | 数据链路已探明（4 个组件类的 `configBottomView:`，父类 `AWEWEUserWorkCellBaseComponent.data`），未实施 |
| **拆分 DYYY.xm** | 主体仍然很大（约 1 万行） |
| **全屏 / 底栏透明解耦** | 已定位未动手：`DYYYFullscreenCoordinator.m` 两处 `DYYYHideBottomBg \|\| DYYYEnableFullScreen` 应改为只认 `DYYYHideBottomBg`。详见 TASKS.md |
| **全屏压在画面上的两条栏清背景** | 现状是逐类点名隐藏，漏网就出现毛玻璃。需先抓「出问题那一刻」的诊断包再定方案 |

### 抖音 41.5.0 兼容性（2026-12-10 核对）

**结论：自动播放相关类与方法全部保留，无需改动 hook 目标。**

用 `idx415.json`（138,590 个类）逐项核对：

| 类 | 41.5 方法数 | 关键方法 | 结果 |
|---|---|---|---|
| `AWEFeedIPhoneAutoPlayManager` | 54 | `settingDic` / `autoPlayEnable` / `isAutoPlayOpen` / `getFeedIphoneAutoPlayState` | 全在 |
| `AWEFeedModuleService` | 451 | `isFeedIPhoneAutoPlayEnabled` / `shouldEnableKMPAutoPlay` | 全在 |
| `AWEFeedKMPAutoPlayComponent` | 19 | `handleCompletionNotification:` / `containerDidLoad` | 全在 |
| `AWEKMPHostSettingsServiceImpl` | 5 | `getSettingsDictionaryJSONKey:isAB:default:` / `getSettingsStringKey:default:` | 全在 |
| `AWEFeedAutoPlayController` | 62 | `realFeedAutoPlayNextIfNeeded` / `shouldAutoPlayNextWithSupplementFilter:` | 全在 |
| `AWEKMPFeedAutoPlayControlService` | 0 | `isEnabled` / `setEnabledEnabled:` | 索引为空（Kotlin 类，运行时才暴露，与 41.4 一致） |

`AWEFeedModuleService` 从 448 → 451、`AWEFeedKMPAutoPlayComponent` 从 8 → 19，
是新增方法，不影响已有 hook。

**建索引注意**：`脚本/build414.py` 里的 `PROJ` 常量在目录迁移后指向失效旧路径，
运行前需改为「仓库绝对路径/tools/objcdump.py」，否则报 `FileNotFoundError`。

### 抖音 41.4.0 兼容性（2026-12 全量核对）

**结论：784 条 hook 全部有效，只有 1 条因目标被抖音删除而失效。**

| 维度 | 结果 |
|---|---|
| 我们 hook 的 325 个类 | 286 个仍存在，1 个被删，38 个是系统类/Swift 类（本来就不在索引里） |
| 784 条 hook 的方法 | **0 条「类还在但方法没了」** |
| 全库类增删 | 消失 355 个 / 新增 1191 个（集中在搜索改版、团购扩张、创作工具重构） |
| 12 个关键类的方法数 | 10 个完全一致，2 个只增加 1~2 个无关方法 |

**唯一失效项：**

```
AWEPlayInteractionStrongifyShareContentView   被删除
位置：Features/Fullscreen/DYYYHooksFullscreen.xm:322
功能：「隐藏分享提示」开关（DYYYHideShareContentView）
```

**抖音 41.4 把整族分享提示 UI 下架了**（含 `...ShareContentViewV3`、`...ShareVideoToIMElement(V3)`、`AWEQuickShare*V3` 共 10 个类），
用方法指纹法确认过不是改名：原类独有的 `initWithShareModels:shareViewType:awemeModel:` 等选择子在 41.4 全库都搜不到。

**处理：hook 保留不动。** `%hook` 不存在的类不会崩，只是不生效；删掉反而丢掉旧版本上的功能。

**核对脚本在 `DYYY项目源文件/脚本/`：**

| 脚本 | 用途 |
|---|---|
| `cmp414.py` | 类级别存活对比 |
| `check_hooks414.py` | 方法级核对（含签名解析） |
| `regress414.py` | 「41.3 能用、41.4 没了」差集 |
| `strict414.py` | 真失效清单（排除继承来的方法） |
| `extra414.py` | `NSClassFromString` 引用检查 |

---

## 9. 诊断包怎么读

**路径**：用户桌面 `DYDebug-*.zip`（Mac 上同理放桌面即可）
**解压到**：**临时目录，读完即删**（Windows 时期用过 `F:\AIwendang\.dyyy_compat\p<HHMMSS>\`，那个目录已不在项目里，不要重建）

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

## 10. 环境与工具

| 项 | 值 |
|---|---|
| **项目目录（只放源码）** | 仓库 clone 到哪都行；结构要求见 §3 |
| **分析产物目录** | `DYYY项目源文件/`，与仓库**并排**放（见 §3） |
| 诊断包原始文件 | 用户桌面 `DYDebug-*.zip` |
| 诊断包解压位置 | **临时目录，读完即删**，不要留在项目里 |
| GitHub 仓库 | `https://github.com/Pomponpp/DYYY` |
| **Windows 陷阱（历史）** | **`CON` 是设备名**，`git push` 的凭据提示若被重定向到它会创建无法删除的伪文件。已加进 `.gitignore`；Windows 上**必须显式 `git add <文件>`，不能用 `git add -A`**。Mac 上没有这个问题 |

**推送：** Mac 上正常配置好 git 凭据（Personal Access Token）即可，不需要特殊写法。
下面这种带代理的写法是 Windows 时期留下的，仅供参考：

```bash
git -c http.proxy=http://127.0.0.1:7897 push <url> main
```

---

## 11. 本地自检（推之前先跑一遍）

**本机装了 Theos 就直接编译：**

```bash
make clean package     # 编译 + 打 deb，产物在 packages/
```

**没装 Theos 或想先静态查一遍，跑校验脚本：**

```bash
python3 tools/verify.py          # 自动找 ../DYYY项目源文件/索引/idx415.json
python3 tools/verify.py --dump <诊断包解压目录>   # 用运行时语料，覆盖面更全
```

校验内容：`%hook/%group/%end` 配对、括号平衡、hook 类是否真实存在、
方法是否在目标类上、布局回调里写几何的卡死风险（#128 同型）。

**当前基线**（2026-12-15）：

| 模式 | 结果 |
|---|---|
| 索引语料（`idx415.json`） | FAIL=0 / WARN=366 / 校验 310 个 hook 类 |
| 运行时语料（诊断包） | FAIL=0 / WARN=221 / 141 处返回类型比对 |

WARN 大多是「抖音类不在语料里」这类覆盖缺口，不是错误。**看 FAIL 即可。**

**其它静态检查：**

```bash
bash -n .github/scripts/*.sh          # shell 语法
grep -n 'DYYY_CFLAGS' Makefile        # 新目录是否都进了 -I
```

---

## 12. 给别人接手时最该先知道的五句话

1. **Mac 上能本地编译**——改完先 `make clean package`，别直接推
2. **改代码前等发话，改完等「推」**，不许自作主张
3. **两个设置入口必须同时改**，否则一半用户看不到新开关
4. **读诊断包先看 `buildCommit` 和截图**，别拿旧包当新包分析
5. **不确定就去查代码、量数据、问清楚**，不要连改几版试错 ——
   这正是上一次把好功能改废的原因（PITFALLS §33）

---

## 13. 详细踩坑记录

**`docs/PITFALLS.md`，38 条。**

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
| **36** | 抖音 41.4 下架了「分享提示」整族 UI |
| **38** | 41.4 起指针改 chained fixups，静态解析器直接读会得到 0 个类 |
