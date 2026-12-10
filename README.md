<p align="center">
  <img src="Screenshots/DYYY_poster.png" alt="DYYY Poster" />
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Platform-iOS%2014.0%2B-black?style=flat&labelColor=black" />
  <img src="https://img.shields.io/badge/App-%E6%8A%96%E9%9F%B3%2041.5.0-black?style=flat&labelColor=black" />
</p>

# DYYY

适用于调整抖音 UI 的 Tweak，仅适配 **抖音 41.5.0**，不做旧版维护。  
> 仅供学习交流，禁止用于任何商业用途，请在下载后 24 小时内自行删除。

本地 UI 修订在抖音 40.7.0 上的局部回归结果、构建命令及限制见 [布局回归记录](tests/README.md)。

## 目录
- [功能亮点](#功能亮点)
- [接手后新增](#接手后新增)
- [接手后维护](#接手后维护)
- [使用方式](#使用方式)
- [贡献者](#贡献者)
- [远程配置](#远程配置)
- [解析下载接口](#解析下载接口)
- [构建与打包](#构建与打包)
- [许可证](#许可证)

## 功能亮点
- 支持远程 JSON 批量下发配置
- 解析多种下载接口字段（视频、图片、音频、封面）
- 登录兼容与登录后自动关闭；可禁用作品浏览记录上传
- 查看评论时暂停视频，支持快捷倍速按钮定时收边
- 倍速与清屏按钮支持位置记忆、坐标设置、四边固定贴边及位置复位
- 隐藏推荐应用下载、消息星光商城、我的页头像加号与 AI 创作、评论收藏及直播伴侣提示
- 推荐流朋友视频过滤
- 显示完整互动数，保存媒体时可附带作者、链接、文案和发布时间

## 接手后新增

以下能力由 [Pomponpp](https://github.com/Pomponpp) 接手后从零实现，原版不具备：

- **完整诊断系统**：扳手浮窗一键导出诊断包，含视图树（真实类名 / frame / 约束 / 图层）、截图、崩溃记录、hook 健康度与兼容审计；导出前可关闭分项排查，用来二分定位问题
- **浮窗透明度可调**：20–100% 实时生效，设置持久保存
- **诊断卡片透明度可调**：0–100% 实时生效
- **长按扳手复位**：界面偶发被灰蒙版盖住、只剩扳手能点时，长按扳手 2 秒即可恢复，不必重启
- **全屏整套重构**：首页 / 详情 / 清屏 / 图文四类页面换成统一的全屏协调器，几何规则抽成可单测的纯函数，七个布局入口同源；不再是逐个视图写 frame 的补丁式做法
- **六种文字颜色模式**：属地、进度条时间、弹幕三处各有独立选择器（固定颜色 / 随机纯色 / 随机渐变 / 固定彩虹 / 自定义渐变 / 旋转彩虹），随机类每次刷新重新随机；颜色值支持 `#RRGGBB` 与八位 `#AARRGGBB`
- **隐藏顶栏红点**：按诊断包定位到 `AWEHPTopTabItemBadgeContentView`，整体隐藏

## 接手后维护

以下功能原版已具备，在 41.3 上失效后重新适配或修复：

| 功能 | 修复内容 |
|---|---|
| 详情页行高 | 表按 926 滚、cell 按 843 排造成的错位与进度条跳动 |
| 保存他人头像 | 41.3 下载权限入口变更后的适配 |
| 评论区毛玻璃 | 适配 + 清理用户名/时间一行的实色底（黑底） |
| 通知栏毛玻璃 | 原挂载点失效，改挂内容容器 |
| 隐私记录拦截 | 网络层改为请求过滤器机制后的重新适配 |
| 头像隐藏 / 头像加号 / 朋友日常 / 推荐下载 | 各入口类的 41.3 适配 |
| 诊断包导出 | Swift demangler 断言崩溃、导出后界面被灰蒙版盖住（根因是扳手被全屏 backdrop 压住，长按复位收不到事件，已修） |

## 使用方式
- 打开抖音后 **双指长按** 进入设置
- 或在 **抖音设置** 中找到 DYYY 入口

## 贡献者

<table>
  <tr>
    <td align="center"><a href="https://github.com/huami1314"><img src="https://github.com/huami1314.png?size=120" width="100px;" height="100px;" alt="huami1314"/></a><br /><sub><b>huami1314</b></sub></td>
    <td align="center"><a href="https://github.com/Wtrwx"><img src="https://github.com/Wtrwx.png?size=120" width="100px;" height="100px;" alt="Wtrwx"/></a><br /><sub><b>Wtrwx</b></sub></td>
    <td align="center"><a href="https://github.com/lihebgyee"><img src="https://github.com/lihebgyee.png?size=120" width="100px;" height="100px;" alt="lihebgyee"/></a><br /><sub><b>lihebgyee</b></sub></td>
    <td align="center"><a href="https://github.com/wahha2003"><img src="https://github.com/wahha2003.png?size=120" width="100px;" height="100px;" alt="wahha2003"/></a><br /><sub><b>wahha2003</b></sub></td>
    <td align="center"><a href="https://github.com/Nathalie-Annis"><img src="https://github.com/Nathalie-Annis.png?size=120" width="100px;" height="100px;" alt="Nathalie-Annis"/></a><br /><sub><b>Nathalie-Annis</b></sub></td>
  </tr>
  <tr>
    <td align="center"><a href="https://github.com/PaTTeeL"><img src="https://github.com/PaTTeeL.png?size=120" width="100px;" height="100px;" alt="PaTTeeL"/></a><br /><sub><b>PaTTeeL</b></sub></td>
    <td align="center"><a href="https://github.com/lihyee"><img src="https://github.com/lihyee.png?size=120" width="100px;" height="100px;" alt="lihyee"/></a><br /><sub><b>lihyee</b></sub></td>
    <td align="center"><a href="https://github.com/wwg135"><img src="https://github.com/wwg135.png?size=120" width="100px;" height="100px;" alt="wwg135"/></a><br /><sub><b>wwg135</b></sub></td>
    <td align="center"><a href="https://github.com/CW-1024"><img src="https://github.com/CW-1024.png?size=120" width="100px;" height="100px;" alt="CW-1024"/></a><br /><sub><b>CW-1024</b></sub></td>
    <td align="center"><a href="https://github.com/Wangin1996"><img src="https://github.com/Wangin1996.png?size=120" width="100px;" height="100px;" alt="Wangin1996"/></a><br /><sub><b>Wangin1996</b></sub></td>
  </tr>
  <tr>
    <td align="center"><a href="https://github.com/Patickhuang"><img src="https://github.com/Patickhuang.png?size=120" width="100px;" height="100px;" alt="Patickhuang"/></a><br /><sub><b>Patickhuang</b></sub></td>
    <td align="center"><a href="https://github.com/zhaoyuedong"><img src="https://github.com/zhaoyuedong.png?size=120" width="100px;" height="100px;" alt="zhaoyuedong"/></a><br /><sub><b>zhaoyuedong</b></sub></td>
    <td align="center"><a href="https://github.com/Huangbai233"><img src="https://github.com/Huangbai233.png?size=120" width="100px;" height="100px;" alt="Huangbai233"/></a><br /><sub><b>Huangbai233</b></sub></td>
    <td align="center"><a href="https://github.com/fries0710"><img src="https://github.com/fries0710.png?size=120" width="100px;" height="100px;" alt="fries0710"/></a><br /><sub><b>fries0710</b></sub></td>
    <td align="center"><a href="https://github.com/msm8976"><img src="https://github.com/msm8976.png?size=120" width="100px;" height="100px;" alt="msm8976"/></a><br /><sub><b>msm8976</b></sub></td>
  </tr>
  <tr>
    <td align="center"><a href="https://github.com/xiangfeidexiaohuo"><img src="https://github.com/xiangfeidexiaohuo.png?size=120" width="100px;" height="100px;" alt="xiangfeidexiaohuo"/></a><br /><sub><b>xiangfeidexiaohuo</b></sub></td>
    <td align="center"><a href="https://github.com/Mieing"><img src="https://github.com/Mieing.png?size=120" width="100px;" height="100px;" alt="Mieing"/></a><br /><sub><b>Mieing</b></sub></td>
    <td align="center"><a href="https://github.com/invalidunit"><img src="https://github.com/invalidunit.png?size=120" width="100px;" height="100px;" alt="invalidunit"/></a><br /><sub><b>invalidunit</b></sub></td>
    <td align="center"><a href="https://github.com/ways0210"><img src="https://github.com/ways0210.png?size=120" width="100px;" height="100px;" alt="ways0210"/></a><br /><sub><b>ways0210</b></sub></td>
    <td align="center"><a href="https://github.com/woqunimaxr"><img src="https://github.com/woqunimaxr.png?size=120" width="100px;" height="100px;" alt="woqunimaxr"/></a><br /><sub><b>woqunimaxr</b></sub></td>
  </tr>
  <tr>
    <td align="center"><a href="https://github.com/Sini921"><img src="https://github.com/Sini921.png?size=120" width="100px;" height="100px;" alt="Sini921"/></a><br /><sub><b>Sini921</b></sub></td>
    <td align="center"><a href="https://github.com/cbjn"><img src="https://github.com/cbjn.png?size=120" width="100px;" height="100px;" alt="cbjn"/></a><br /><sub><b>cbjn</b></sub></td>
    <td align="center"><a href="https://github.com/huami1214"><img src="https://github.com/huami1214.png?size=120" width="100px;" height="100px;" alt="huami1214"/></a><br /><sub><b>huami1214</b></sub></td>
    <td align="center"><a href="https://github.com/wangliang12138"><img src="https://github.com/wangliang12138.png?size=120" width="100px;" height="100px;" alt="wangliang12138"/></a><br /><sub><b>wangliang12138</b></sub></td>
    <td align="center"><a href="https://github.com/jiuwei95"><img src="https://github.com/jiuwei95.png?size=120" width="100px;" height="100px;" alt="jiuwei95"/></a><br /><sub><b>jiuwei95</b></sub></td>
  </tr>
  <tr>
    <td align="center"><a href="https://github.com/plplpmmmmh"><img src="https://github.com/plplpmmmmh.png?size=120" width="100px;" height="100px;" alt="plplpmmmmh"/></a><br /><sub><b>plplpmmmmh</b></sub></td>
    <td align="center"><a href="https://github.com/zooah212"><img src="https://github.com/zooah212.png?size=120" width="100px;" height="100px;" alt="zooah212"/></a><br /><sub><b>zooah212</b></sub></td>
    <td align="center"><a href="https://github.com/HierarchThurs"><img src="https://github.com/HierarchThurs.png?size=120" width="100px;" height="100px;" alt="HierarchThurs"/></a><br /><sub><b>HierarchThurs</b></sub></td>
    <td align="center"><a href="https://github.com/Pomponpp"><img src="https://github.com/Pomponpp.png?size=120" width="100px;" height="100px;" alt="Pomponpp"/></a><br /><sub><b>Pomponpp</b></sub></td>
  </tr>
</table>

## 远程配置

DYYY 可以通过远程 JSON 文件批量应用设置。默认下载地址在 `DYYYConstants.h` 中的 `DYYY_REMOTE_CONFIG_URL`。配置文件示例：

```json
{
    "mode": "DYYY_MODE_PATCH",
    "data": {
        "ExampleKey": true
    }
}
```

`mode` 字段可选，支持 `DYYY_MODE_PATCH` 和 `DYYY_MODE_REPLACE`，若省略则默认为补丁模式 (`DYYY_MODE_PATCH`)。

## 解析下载接口

### 示例1：多清晰度视频（含音频和封面）
```json
{
  "code": 200,
  "msg": "success",
  "data": {
    "video_list": [
      {"url": "https://video.com/hd.mp4", "level": "高清"},
      {"url": "https://video.com/sd.mp4", "level": "标清"}
    ],
    "cover": "https://image.com/cover.jpg",
    "music": "https://audio.com/bgm.mp3",
    "images": [
      "https://image.com/extra1.jpg",
      "https://image.com/extra2.jpg"
    ]
  }
}
```

### 示例2：单个视频资源（含封面）
```json
{
  "code": 200,
  "msg": "success",
  "data": {
    "video_url": "https://video.com/main.mp4",
    "cover": "https://image.com/thumbnail.jpg",
    "music_url": "https://audio.com/soundtrack.mp3"
  }
}
```

### 示例3：纯图片资源
```json
{
  "code": 200,
  "msg": "success",
  "data": {
    "images": [
      "https://image.com/photo1.jpg",
      "https://image.com/photo2.jpg"
    ],
    "pics": "https://image.com/cover.png",
    "img": [
      "https://image.com/additional.jpg"
    ]
  }
}
```

### 示例4：混合资源（视频+图片）
```json
{
  "code": 200,
  "msg": "success",
  "data": {
    "url": "https://video.com/short.mp4",
    "videos": [
      "https://video.com/extra.mp4"
    ],
    "cover": "https://image.com/poster.jpg",
    "images": [
      "https://image.com/screenshot1.png",
      "https://image.com/screenshot2.png"
    ]
  }
}
```

### 字段说明
| 字段名       | 类型       | 说明                               |
| ------------ | ---------- | ---------------------------------- |
| `video_list` | 对象数组   | 多清晰度选项，含`url`和`level`字段 |
| `videos`     | 字符串数组 | 多个视频资源的URL集合              |
| `video_url`  | 字符串     | 单个视频资源URL（优先使用字段）    |
| `video`      | 字符串     | 单个视频资源URL（备用字段）        |
| `url`        | 字符串     | 通用资源URL（视频优先）            |
| `cover`      | 字符串     | 封面图URL（主字段）                |
| `pics`       | 字符串     | 封面图URL（备用字段）              |
| `music`      | 字符串     | 背景音乐URL（主字段）              |
| `music_url`  | 字符串     | 背景音乐URL（备用字段）            |
| `images`     | 字符串数组 | 附加图片资源集合                   |
| `img`        | 字符串数组 | 附加图片资源集合（备用字段）       |

## 构建与打包

- 本地验证：

```bash
make clean package
```

- 安装到设备（需要配置 `THEOS_DEVICE_IP`）：

```bash
make package INSTALL=1
```

- 切换不同包方案（示例 rootless）：

```bash
make package SCHEME=rootless
```

- CI/无人值守：

```bash
GITHUB_ACTIONS=true make package
```

## 许可证

详见 `LICENSE`。

## 来源说明

全屏几何机制与诊断子系统的部分行为，来自对同类实现的测试与对照。

**测试对象**：全屏的四条机制（表高唯一写入通道 / 入口同源 / 行高只回答 / 容器钉满），以及诊断侧的视图树采集与类结构导出。这些是与抖音私有布局博弈试错出来的结果，从头实现等于重新踩坑。

**DYYY 做了什么**：把四条机制扩展到作品页、他人主页并收窄作用域；接入自有运行流水与状态指纹；新增 compat 三件套（audit / class-list / target-methods）用于抖音改版后的差异定位。

完整说明见 [CREDITS.md](CREDITS.md)。

## Star 趋势

<p align="center">
    <a href="https://star-history.com/#Wtrwx/DYYY">
        <img src="https://api.star-history.com/svg?repos=Wtrwx/DYYY&type=Date" width="75%" alt="Star History"></a>
</p>
