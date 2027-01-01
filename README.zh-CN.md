<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/banner-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/banner-light.svg" />
  <img src="docs/assets/banner-dark.svg" alt="Modiv — 26 款原生 macOS 旗舰工具平台" width="100%" />
</picture>

<br />

**[English](README.md)** &nbsp;|&nbsp; **[한국어](README.ko.md)** &nbsp;|&nbsp; **[日本語](README.ja.md)** &nbsp;|&nbsp; **简体中文**

<br />

[![GitHub Stars](https://img.shields.io/github/stars/ezBuilder/modiv?style=for-the-badge&color=F59E0B&label=GitHub%20Star)](https://github.com/ezBuilder/modiv/stargazers)
[![Latest Release](https://img.shields.io/github/v/release/ezBuilder/modiv?style=for-the-badge&color=2563EB&label=Release)](https://github.com/ezBuilder/modiv/releases/latest)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-0EA5E9?style=for-the-badge)](LICENSE)
[![macOS](https://img.shields.io/badge/macOS-14.0%2B_Apple_Silicon_%2F_Intel-0F172A?style=for-the-badge)](https://github.com/ezBuilder/modiv/releases)
[![Swift & Rust](https://img.shields.io/badge/Swift_5.10_+_Rust-1D4ED8?style=for-the-badge)](Package.swift)
[![Languages](https://img.shields.io/badge/多语言-支持_10_种语言-334155?style=for-the-badge)](#原生支持-10-种语言)
[![Sponsors](https://img.shields.io/badge/赞助-GitHub_Sponsors-DB2777?style=for-the-badge)](https://github.com/sponsors/ezBuilder)

<br />

[下载最新 DMG](https://github.com/ezBuilder/modiv/releases/latest) &nbsp;&middot;&nbsp;
[点亮 GitHub Star](https://github.com/ezBuilder/modiv) &nbsp;&middot;&nbsp;
[26 款旗舰模块](#26-款原生旗舰模块) &nbsp;&middot;&nbsp;
[权限与隐私透明](docs/PERMISSIONS.md) &nbsp;&middot;&nbsp;
[申请新模块](https://github.com/ezBuilder/modiv/issues/new?template=module-request.yml) &nbsp;&middot;&nbsp;
[报告 Bug](https://github.com/ezBuilder/modiv/issues/new?template=bug-report.yml)

<br />

> **如果 Modiv 帮你省下了一款付费应用或释放了宝贵内存，欢迎点击右上角 `Star` — 只需 1 秒，就能帮助更多 Mac 用户发现并支持 GPL-3.0 永久免费开源。**

<br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/hero-home-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/hero-home-light.png" />
  <img src="docs/assets/hero-home-dark.png" alt="Modiv Bento 仪表盘" width="100%" />
</picture>

</div>

---

## 30 秒快速安装指南 (无需任何开发基础)

1. **下载**: 打开 **[最新 Release 页面](https://github.com/ezBuilder/modiv/releases/latest)**，在下方 **Assets** 中点击下载 **`Modiv-1.0.2-arm64.dmg`** *(请勿下载 `Source code (zip)` 或 `.sha256`)*。
2. **安装**: 双击 `.dmg` 安装包，将 **Modiv** 图标拖入 **应用程序 (`Applications`)** 文件夹。
3. **启动**: 从应用程序打开 **Modiv**，并授予所需权限。应用自动安装在签名与恢复验证完成前处于禁用状态。请参阅[更新与恢复](docs/RECOVERY.md)。

> **首次打开提示**: 请检查所安装版本的签名。开发构建可能使用临时签名。请参阅[权限说明](docs/PERMISSIONS.md)。

---

## 为什么选择 Modiv？

大多数 Mac 效率用户会同时安装 **10~20 个常驻后台工具**（剪贴板、窗口分屏、外接显示器 DDC、MX Master 驱动、电池限充、磁盘清理、分应用混音），不仅每年花费 **超过 $1,227**，还会常驻浪费数 GB 内存并在 `~/Library` 残留无数配置文件。

**Modiv** 以 **GNU GPL-3.0 开源协议** 将 **36 款热门付费与开源工具** 整合进单个可审计的超轻量 **Swift + Rust** 原生应用。

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/benchmark-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/benchmark-light.svg" />
  <img src="docs/assets/benchmark-dark.svg" alt="内存占用对比 — Modiv 与独立工具栈" width="100%" />
</picture>
</div>

<br />

| 对比维度 | 20~36 款独立工具 | **Modiv** |
| --- | ---: | ---: |
| **常驻后台守护进程** | 12~20 个以上（仅 Logi Options+ 就占 829 MB） | **可选单一核心引擎**（关闭窗口后可继续运行） |
| **实测内存 (`phys_footprint`)** | 1.5 GB ~ 3.0 GB+ | **约 47 MB** |
| **卸载残留** | 散落在 `~/Library/Preferences` 与缓存目录 | **显示测量范围内的移除结果**（[恢复](docs/RECOVERY.md)） |
| **隐私与安全** | 强制账号或云端遥测 | **应用、模块和社区自动检查需要同意** |
| **年度成本** | **$1,227 / 年** | **$0 永久免费（GNU GPL-3.0）** |
| **更新与完整性** | 各软件分散后台更新器 | **手动检查版本，自动安装已禁用** |

---

## 官方精选商店 · 公告更新日志 · 更新

通过内置官方精选商店按需一键安装，或一键安装 **Mac 装机必备套装 / 开发者专业套装 / 外设桌面套装 / 创作者专注套装**，移除后可查看测得的剩余项目与未完成的清理工作。请参阅[备份与恢复](docs/RECOVERY.md)。

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/store-26-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/store-26-light.png" />
  <img src="docs/assets/store-26-dark.png" alt="Modiv 官方 26 款旗舰商店" width="100%" />
</picture>
</div>

截图仅用于展示界面，不能证明独立安全验证。

---

## 核心旗舰亮点

<table>
  <tr>
    <td width="50%">
      <img src="docs/assets/studio-mxmouse.png" alt="MX 鼠标 Pro 工坊" width="100%" />
      <p align="center"><strong>#13 MX 鼠标 Pro (HID++ 2.0)</strong><br />无需 Logi Options+，直连控制 MX Master 3/3S 硬件 DPI、MagSpeed SmartShift 同步、低速 10x 滚轮增强与 5 向拇指手势</p>
    </td>
    <td width="50%">
      <img src="docs/assets/studio-display.png" alt="显示器 DDC Pro 工坊" width="100%" />
      <p align="center"><strong>#6 显示器 DDC Pro (IOAVService)</strong><br />Apple Silicon 1:1 总线匹配、真实 VCP 亮度对比度同步、RGB 增益、ColorSync ICC、HDR 开关、旋转镜像与恢复出厂</p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="docs/assets/studio-clipboard.png" alt="剪贴板 Pro 工坊" width="100%" />
      <p align="center"><strong>#1 剪贴板 Pro (SQLite FTS5 · Vision OCR)</strong><br />多 UTI 钉板、亚毫秒级 FTS5 检索、Pure Paste、UTM 自动清理、本地 Vision OCR 及受支持的密码管理器过滤。剪贴板历史默认关闭，需明确启用。</p>
    </td>
    <td width="50%">
      <img src="docs/assets/studio-stats.png" alt="系统监控 Pro 工坊" width="100%" />
      <p align="center"><strong>#2 系统监控 Pro (Apple Silicon)</strong><br />性能/能效核心负载矩阵、IOReport 实时功耗(W)、热状态、网络与 SSD 监测及麦克风/摄像头隐私预警</p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="docs/assets/studio-cleaner.png" alt="Mac 清理与 60fps 旭日图" width="100%" />
      <p align="center"><strong>#3 Mac 清理 · 60fps 旭日磁盘图</strong><br />交互式放射状存储分析、符号链接安全规范化清理、孤立 LaunchAgent/后台助手彻底清除与废纸篓守护</p>
    </td>
    <td width="50%">
      <img src="docs/assets/announcements-board.png" alt="公告与更新日志面板" width="100%" />
      <p align="center"><strong>双栏分页公告与更新日志中心</strong><br />支持搜索、分类筛选、数字分页与完整长文更新日志阅读的内置公告板</p>
    </td>
  </tr>
</table>

---

## 26 款原生旗舰模块

### 效率与工作流
| # | 旗舰模块 | 替代的商业 / 开源软件 | 核心原生技术 | 预估年省 |
| ---: | --- | --- | --- | ---: |
| 1 | **剪贴板 Pro** (`modiv.clipboard`) | Paste, Pure Paste / Maccy | 多 UTI 钉板, SQLite FTS5, Vision OCR, ConcealedType 拦截 | $30/年 |
| 5 | **文件暂存架 · 刘海中心** (`modiv.shelf`) | Dropover, Yoink, Alcove, Bartender / BoringNotch, Ice | 晃动暂存架, 刘海媒体 HUD, 加固局域网快传, 菜单栏整理 | $48/年 |
| 9 | **窗口分屏 · 实时切换** (`modiv.window`) | Rectangle Pro / Rectangle, AeroSpace, AltTab, Loop | 边缘拖拽分屏(240ms 驻留防误触 · 顶部 5pt 保护), 17 组快捷键, 零 SIP `AXUIElement` | $10/年 |
| 14 | **自动整理 · 批量重命名** (`modiv.autofolder`) | Hazel, A Better Finder Rename / Transnomino | `DispatchSource` FSEvents, 正则/日期重命名, 100% 撤销 | $70/年 |
| 15 | **文本扩展 Pro** (`modiv.expander`) | TextExpander, Typinator / Espanso | `GlobalEventTapHub`, 动态宏, Espanso YAML 导入 | $40/年 |
| 16 | **自然语言计算本** (`modiv.soulver`) | Soulver 3, Calca / Numi | 自然语言公式, 变量, 单位换算, 离线汇率, 日期计算 | $35/年 |
| 19 | **自动时间追踪** (`modiv.timetrack`) | Timing, Rize / ActivityWatch | 本地 5 秒采样, 空闲截断, 24 小时时间线, 专注评分 | $108/年 |
| 21 | **智能链接路由** (`modiv.linkrouter`) | OpenIn, Choosy / Velja, Finicky | 域名/正则浏览器分流, 30+ 追踪参数自动清除 | $22/年 |
| 24 | **划词快捷弹窗** (`modiv.popactions`) | PopClip / Easydict | `AXUIElement` 选中工具条, 即时计算, 链接净化, 朗读 | $24/年 |
| 26 | **对话框快速跳转** (`modiv.dialogjump`) | Default Folder X / Finder Favorites | 打开/保存对话框识别, `⌘1~⌘9` 常用路径, Finder 跳转 | $40/年 |

### 硬件、音频与外设
| # | 旗舰模块 | 替代的商业 / 开源软件 | 核心原生技术 | 预估年省 |
| ---: | --- | --- | --- | ---: |
| 6 | **显示器 DDC Pro** (`modiv.display`) | BetterDisplay Pro / MonitorControl | 1:1 `IOAVService` 匹配, 真实 VCP 同步, RGB/HDR/ICC, 旋转, 恢复出厂 | $22/年 |
| 7 | **音频混音 Pro** (`modiv.audio`) | SoundSource, ToothFairy / CoreAudio | macOS 14.2+ 原生 `ProcessTap` (零内核扩展), 10 段 EQ, 蓝牙麦守护 | $56/年 |
| 8 | **电池保护 Pro** (`modiv.power`) | AlDente Pro, Lungo / Amphetamine | 实时功率流(W), 充放电巡航, 持久化 `IOPMAssertion` 防休眠 | $19/年 |
| 11 | **输入法与指针精调** (`modiv.input`) | BetterMouse / Mos, LinearMouse, Input Source Pro | 分应用/网址自动切输入法, 光标指示, 惯性滚轮 | $8/年 |
| 13 | **MX 鼠标 Pro** (`modiv.mxmouse`) | Logi Options+, SteerMouse / logiops | 直连 HID++ 2.0 驱动, 1:1 DPI/滚轮, MagSpeed, 低速 10x 增强, 手势 | $30/年 |

### 媒体、演示与协作
| # | 旗舰模块 | 替代的商业 / 开源软件 | 核心原生技术 | 预估年省 |
| ---: | --- | --- | --- | ---: |
| 4 | **截图 · Vision OCR · 压缩** (`modiv.capture`) | CleanShot X, TextSniper, Clop / Shottr, ImageOptim | `ScreenCaptureKit`, 标注, 本地 OCR, 自动压缩 | $61/年 |
| 10 | **日历 · 会议 · 专注** (`modiv.meeting`) | Dato, Session Pro, Endel / MeetingBar, Itsycal | 50+ 会议链接, 会前 1 分钟提醒, 0 MB 程序化 DSP 声景 | $108/年 |
| 17 | **演示调暗 · 按键回显** (`modiv.presenter`) | HazeOver, Presentify, Keystroke Pro / KeyCastr | 多屏调暗, 按键 HUD, 屏幕标注, 聚光灯 | $45/年 |
| 18 | **镜子 · 护眼 · 机械键音** (`modiv.wellness`) | Hand Mirror, LookAway, Klack / Time Out | 0ms 熄灯 `AVCaptureSession`, 20-20-20 护眼, 轴体 DSP | $26/年 |
| 22 | **PDF 专业工坊** (`modiv.pdfstudio`) | PDF Squeezer, PDF Expert / PDFgear | `PDFKit` 合并/拆分/旋转, 72~200 DPI 压缩, 水印, OCR | $90/年 |
| 23 | **媒体转换 · 纯净 ZIP** (`modiv.mediaconv`) | Permute, BetterZip, Supercharge / Keka, OnyX | `ImageIO`/`AVFoundation` MP4/M4A, 纯净 ZIP, Zip-Slip 防护 | $56/年 |
| 25 | **本地语音与字幕** (`modiv.voicenote`) | MacWhisper, Superwhisper / Whisper.cpp | 离线 `SFSpeechRecognizer`, 实时听写, SRT/VTT 导出 | $96/年 |

### 系统、安全与开发
| # | 旗舰模块 | 替代的商业 / 开源软件 | 核心原生技术 | 预估年省 |
| ---: | --- | --- | --- | ---: |
| 2 | **系统监控 Pro** (`modiv.stats`) | iStat Menus 7, TG Pro / Stats, macmon, OverSight | Mach 采样, 大小核负载, IOReport 功耗/热状态, 麦/摄隐私监控 | $22/年 |
| 3 | **Mac 清理与磁盘图** (`modiv.cleaner`) | CleanMyMac, DaisyDisk / Mole, Pearcleaner, Latest | 60fps 旭日图, 后台代理彻底清除, 废纸篓守护 | $50/年 |
| 12 | **本地端口 · Docker 中心** (`modiv.devports`) | PortKiller / Sloth, OrbStack, Homebrew Services | `libproc` 端口检测, Docker/OrbStack UDS, 本用户 UID 终止 | $15/年 |
| 20 | **网络与安全卫士** (`modiv.netguard`) | Little Snitch, WiFi Explorer / LuLu, KnockKnock | 出站连接审计, `SecStaticCode` 自启动校验, CoreWLAN | $96/年 |

---

## 原生支持 10 种语言

自动跟随 macOS 系统语言，并可在标题栏或设置中即时切换：
**한국어** · **English** · **日本語** · **简体中文** · **繁體中文** · **Español** · **Deutsch** · **Français** · **Português (Brasil)** · **Italiano**

---

## 安装与从源码构建

```bash
# 校验官方签名 DMG 的 SHA-256 摘要
shasum -a 256 -c Modiv-1.0.2-arm64.dmg.sha256

# 从源码测试与构建
cargo test --manifest-path rust/Cargo.toml
swift test
bash scripts/build.sh
```

更多技术文档：[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) · [docs/PERMISSIONS.md](docs/PERMISSIONS.md) · [SECURITY.md](SECURITY.md) · [CHANGELOG.md](CHANGELOG.md)

---

## 社区 · 点亮 Star · 申请新模块

- **点亮 GitHub Star**: 点击右上角 **Star** 是支持永久免费开源最直接的方式。
- **申请官方商店新模块**: [提交模块申请](https://github.com/ezBuilder/modiv/issues/new?template=module-request.yml)
- **反馈模块 Bug**: [提交 Bug 报告](https://github.com/ezBuilder/modiv/issues/new?template=bug-report.yml)
- **参与贡献**: [CONTRIBUTING.md](CONTRIBUTING.md) · [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)
- **赞助开发**: [GitHub Sponsors](https://github.com/sponsors/ezBuilder)
- **直接联系**: `builder.ez+modiv@gmail.com`

---

## Star History

<div align="center">
<a href="https://star-history.com/#ezBuilder/modiv&Date">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=ezBuilder/modiv&type=Date&theme=dark" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=ezBuilder/modiv&type=Date" />
   <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=ezBuilder/modiv&type=Date" width="100%" />
 </picture>
</a>
</div>

---

<div align="center">
  <sub>GNU GPL-3.0 License &middot; 基于 Swift · SwiftUI · AppKit · CoreGraphics · IOKit · CoreAudio · Rust 构建的免费开源 macOS 平台</sub>
</div>
