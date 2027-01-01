<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/banner-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/banner-light.svg" />
  <img src="docs/assets/banner-dark.svg" alt="Modiv — 26種ネイティブ macOS フラッグシッププラットフォーム" width="100%" />
</picture>

<br />

**[English](README.md)** &nbsp;|&nbsp; **[한국어](README.ko.md)** &nbsp;|&nbsp; **日本語** &nbsp;|&nbsp; **[简体中文](README.zh-CN.md)**

<br />

[![GitHub Stars](https://img.shields.io/github/stars/ezBuilder/modiv?style=for-the-badge&color=F59E0B&label=GitHub%20Star)](https://github.com/ezBuilder/modiv/stargazers)
[![Latest Release](https://img.shields.io/github/v/release/ezBuilder/modiv?style=for-the-badge&color=2563EB&label=Release)](https://github.com/ezBuilder/modiv/releases/latest)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-0EA5E9?style=for-the-badge)](LICENSE)
[![macOS](https://img.shields.io/badge/macOS-14.0%2B_Apple_Silicon_%2F_Intel-0F172A?style=for-the-badge)](https://github.com/ezBuilder/modiv/releases)
[![Swift & Rust](https://img.shields.io/badge/Swift_5.10_+_Rust-1D4ED8?style=for-the-badge)](Package.swift)
[![Languages](https://img.shields.io/badge/多言語対応-10言語-334155?style=for-the-badge)](#10言語ネイティブ対応)
[![Sponsors](https://img.shields.io/badge/支援-GitHub_Sponsors-DB2777?style=for-the-badge)](https://github.com/sponsors/ezBuilder)

<br />

[最新 DMG をダウンロード](https://github.com/ezBuilder/modiv/releases/latest) &nbsp;&middot;&nbsp;
[GitHub で Star する](https://github.com/ezBuilder/modiv) &nbsp;&middot;&nbsp;
[26種フラッグシップ](#26種ネイティブフラッグシップスタジオ) &nbsp;&middot;&nbsp;
[権限とプライバシー](docs/PERMISSIONS.md) &nbsp;&middot;&nbsp;
[新規モジュール申請](https://github.com/ezBuilder/modiv/issues/new?template=module-request.yml) &nbsp;&middot;&nbsp;
[バグ報告](https://github.com/ezBuilder/modiv/issues/new?template=bug-report.yml)

<br />

> **Modiv が有料アプリの節約やメモリ削減に役立ったら、右上の `Star` を 1 クリックしてください — 1秒で GPL-3.0 完全無料オープンソースの継続開発を応援できます。**

<br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/hero-home-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/hero-home-light.png" />
  <img src="docs/assets/hero-home-dark.png" alt="Modiv Bento ダッシュボード" width="100%" />
</picture>

</div>

---

## 30秒かんたんインストール (開発知識不要)

1. **ダウンロード**: **[最新リリースページ](https://github.com/ezBuilder/modiv/releases/latest)** の **Assets** から **`Modiv-1.0.2-arm64.dmg`** をダウンロードしてください *(`Source code (zip)` や `.sha256` ではありません)*。
2. **インストール**: ダウンロードした `.dmg` をダブルクリックし、**Modiv** を **アプリケーション (`Applications`)** フォルダへドラッグします。
3. **起動**: アプリケーションから **Modiv** を開き、必要な権限を許可します。アプリの自動インストールは署名と復旧の検証が完了するまで無効です。[更新と復旧](docs/RECOVERY.md)を参照してください。

> **初回起動時の案内**: インストールするリリースの署名を確認してください。開発ビルドは ad hoc 署名の場合があります。[権限の説明](docs/PERMISSIONS.md)を参照してください。

---

## なぜ Modiv なのか？

多くの Mac ユーザーはクリップボード履歴、ウィンドウ配置、外部モニター DDC、MX Master マウス調整、バッテリー制限、ディスク整理、アプリ別音量ミキサーのために **10〜20個の常駐アプリ**を導入しています。その結果、**年間 $1,227 以上**のコストと数 GB のメモリを消費し、削除しても `~/Library` に設定ファイルが残ります。

**Modiv** は人気の有料・オープンソース Mac ユーティリティ **36種**を、ソース検証可能な **100% 無料 GPL-3.0 Swift + Rust 単一ネイティブアプリ**に統合しました。

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/benchmark-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/benchmark-light.svg" />
  <img src="docs/assets/benchmark-dark.svg" alt="メモリ使用量比較 — Modiv vs 個別ユーティリティ" width="100%" />
</picture>
</div>

<br />

| 比較項目 | 個別アプリ 20〜36種導入 | **Modiv** |
| --- | ---: | ---: |
| **常駐プロセス** | 12〜20個以上 (Logi Options+ 単体 829 MB) | **選択式コアエンジン 1個** (画面を閉じても動作) |
| **実測メモリ (`phys_footprint`)** | 1.5 GB 〜 3.0 GB+ | **約 47 MB** |
| **モジュール削除後の残留** | `~/Library/Preferences` 等に散乱 | **測定範囲の削除結果を表示** ([復旧](docs/RECOVERY.md)) |
| **プライバシー** | アカウント必須・クラウド送信 | **アプリ・モジュール・コミュニティの自動確認は同意制** |
| **年間コスト** | **$1,227 / 年** | **$0 永久無料 (GNU GPL-3.0)** |
| **アップデートと検証** | バラバラな常駐アップデータ | **手動でリリース確認・自動インストール無効** |

---

## 公式キュレーションストア · お知らせ掲示板 · 更新

必要なスタジオだけを 1 クリック導入するか、**Mac 必須パック / 開発者パック / ハードウェアパック / クリエイターパック**を一括導入できます。モジュール削除後は、測定された残存項目と未完了の処理を確認できます。[バックアップと復旧](docs/RECOVERY.md)を参照してください。

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/store-26-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/store-26-light.png" />
  <img src="docs/assets/store-26-dark.png" alt="Modiv 公式 26種ストア" width="100%" />
</picture>
</div>

スクリーンショットは画面例であり、独立したセキュリティ検証を示すものではありません。

---

## フラッグシップハイライト

<table>
  <tr>
    <td width="50%">
      <img src="docs/assets/studio-mxmouse.png" alt="MX マウス Pro スタジオ" width="100%" />
      <p align="center"><strong>#13 MX マウス Pro (HID++ 2.0)</strong><br />Logi Options+ 不要で MX Master 3/3S のハードウェア DPI・MagSpeed SmartShift・低速 10x スクロールブースト・5方向親指ジェスチャーを制御</p>
    </td>
    <td width="50%">
      <img src="docs/assets/studio-display.png" alt="ディスプレイ DDC Pro スタジオ" width="100%" />
      <p align="center"><strong>#6 ディスプレイ DDC Pro (IOAVService)</strong><br />Apple Silicon 1:1 バス照合、実測 VCP 輝度・コントラスト同期、RGB・ColorSync ICC・HDR・回転・ミラーリング・工場出荷リセット</p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="docs/assets/studio-clipboard.png" alt="クリップボード Pro スタジオ" width="100%" />
      <p align="center"><strong>#1 クリップボード Pro (FTS5 · Vision OCR)</strong><br />マルチ UTI ピンボード、サブミリ秒 FTS5 検索、Pure Paste、UTM 自動除去、オンデバイス OCR、対応するパスワード管理アプリの除外。クリップボード履歴は明示的に有効にするまでオフです。</p>
    </td>
    <td width="50%">
      <img src="docs/assets/studio-stats.png" alt="システムモニター Pro スタジオ" width="100%" />
      <p align="center"><strong>#2 システムモニター Pro (Apple Silicon)</strong><br />P/E コア負荷マトリクス、IOReport 消費電力(W)、熱状態、ネットワーク・SSD 計測、マイク・カメラ監視</p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="docs/assets/studio-cleaner.png" alt="Mac クリーナー · 60fps Sunburst ディスクマップ" width="100%" />
      <p align="center"><strong>#3 Mac クリーナー · 60fps Sunburst マップ</strong><br />高速放射状ストレージ可視化、シンボリックリンク安全正規化、孤立 LaunchAgent・ヘルパー完全削除、Trash Sentinel</p>
    </td>
    <td width="50%">
      <img src="docs/assets/announcements-board.png" alt="お知らせ · チェンジログ掲示板" width="100%" />
      <p align="center"><strong>2ペインお知らせ · チェンジログ掲示板</strong><br />検索・カテゴリ絞り込み・ページネーション・長文リリースノート閲覧をアプリ内に標準搭載</p>
    </td>
  </tr>
</table>

---

## 26種ネイティブフラッグシップスタジオ

### 生産性 · ワークフロー
| # | フラッグシップスタジオ | 代替する商用・OSS アプリ | コアネイティブ技術 | 年間節約目安 |
| ---: | --- | --- | --- | ---: |
| 1 | **クリップボード Pro** (`modiv.clipboard`) | Paste, Pure Paste / Maccy | マルチ UTI ピンボード, SQLite FTS5, Vision OCR, ConcealedType 保護 | $30/年 |
| 5 | **ファイル棚 · ノッチハブ** (`modiv.shelf`) | Dropover, Yoink, Alcove, Bartender / BoringNotch, Ice | シェイク一時保管棚, ノッチメディア HUD, 安全 LAN 共有, メニューバー整理 | $48/年 |
| 9 | **ウィンドウスタジオ** (`modiv.window`) | Rectangle Pro / Rectangle, AeroSpace, AltTab, Loop | 画面端スナップ(240ms 遅延・上端 5pt 保護), 17種ショートカット, 無-SIP `AXUIElement` | $10/年 |
| 14 | **オートフォルダ · 一括リネーム** (`modiv.autofolder`) | Hazel, A Better Finder Rename / Transnomino | `DispatchSource` FSEvents, 正規表現・日付リネーム, 100% Undo | $70/年 |
| 15 | **テキスト拡張 Pro** (`modiv.expander`) | TextExpander, Typinator / Espanso | `GlobalEventTapHub`, 動的マクロ, Espanso YAML 読込 | $40/年 |
| 16 | **スマート計算ノート** (`modiv.soulver`) | Soulver 3, Calca / Numi | 自然言語数式, 変数, 単位変換, オフライン為替, 日付計算 | $35/年 |
| 19 | **自動タイムトラッカー** (`modiv.timetrack`) | Timing, Rize / ActivityWatch | ローカル 5秒計測, アイドル除外, 24時間タイムライン, 集中スコア | $108/年 |
| 21 | **スマートリンクルーター** (`modiv.linkrouter`) | OpenIn, Choosy / Velja, Finicky | ドメイン・正規表現ブラウザ振分, 30種以上トラッカー除去 | $22/年 |
| 24 | **選択テキストポップアップ** (`modiv.popactions`) | PopClip / Easydict | `AXUIElement` 選択バー, 即時計算, URL クリーン, 音声読上 | $24/年 |
| 26 | **ダイアログ高速ジャンプ** (`modiv.dialogjump`) | Default Folder X / Finder Favorites | 開く・保存ダイアログ検知, `⌘1〜⌘9` お気に入り, Finder ジャンプ | $40/年 |

### ハードウェア · オーディオ · 入力
| # | フラッグシップスタジオ | 代替する商用・OSS アプリ | コアネイティブ技術 | 年間節約目安 |
| ---: | --- | --- | --- | ---: |
| 6 | **ディスプレイ DDC Pro** (`modiv.display`) | BetterDisplay Pro / MonitorControl | 1:1 `IOAVService` 照合, 実測 VCP 同期, RGB/HDR/ICC, 回転, 工場リセット | $22/年 |
| 7 | **オーディオミキサー Pro** (`modiv.audio`) | SoundSource, ToothFairy / CoreAudio | macOS 14.2+ `ProcessTap` (Kext不要), 10バンド EQ, BT マイク保護 | $56/年 |
| 8 | **バッテリーガード Pro** (`modiv.power`) | AlDente Pro, Lungo / Amphetamine | リアルタイム電力フロー(W), 充電セーリング, 永続 `IOPMAssertion` スリープ防止 | $19/年 |
| 11 | **入力 · ポインタ Pro** (`modiv.input`) | BetterMouse / Mos, LinearMouse, Input Source Pro | アプリ・URL別 IME 切替, カーソル表示, 慣性スクロール | $8/年 |
| 13 | **MX マウス Pro** (`modiv.mxmouse`) | Logi Options+, SteerMouse / logiops | 直接 HID++ 2.0 ドライバ, 1:1 DPI/スクロール, MagSpeed, 低速 10x ブースト | $30/年 |

### メディア · 発表 · コラボレーション
| # | フラッグシップスタジオ | 代替する商用・OSS アプリ | コアネイティブ技術 | 年間節約目安 |
| ---: | --- | --- | --- | ---: |
| 4 | **キャプチャ · Vision OCR** (`modiv.capture`) | CleanShot X, TextSniper, Clop / Shottr, ImageOptim | `ScreenCaptureKit`, 注釈編集, オンデバイス OCR, 自動圧縮 | $61/年 |
| 10 | **カレンダー · 会議 · 集中** (`modiv.meeting`) | Dato, Session Pro, Endel / MeetingBar, Itsycal | 50種以上会議リンク, 1分前通知, 0 MB プロシージャル DSP 音源 | $108/年 |
| 17 | **プレゼンタースタジオ** (`modiv.presenter`) | HazeOver, Presentify, Keystroke Pro / KeyCastr | マルチディスプレイ暗転, キー表示 HUD, 画面描画, スポットライト | $45/年 |
| 18 | **ウェルネススタジオ** (`modiv.wellness`) | Hand Mirror, LookAway, Klack / Time Out | 0ms 消灯 `AVCaptureSession`, 20-20-20 休憩, 打鍵音 DSP | $26/年 |
| 22 | **PDF スタジオ Pro** (`modiv.pdfstudio`) | PDF Squeezer, PDF Expert / PDFgear | `PDFKit` 結合/分割/回転, 72〜200 DPI 圧縮, 透かし, OCR | $90/年 |
| 23 | **メディア変換 · クリーン ZIP** (`modiv.mediaconv`) | Permute, BetterZip, Supercharge / Keka, OnyX | `ImageIO`/`AVFoundation` MP4/M4A, クリーン ZIP, Zip-Slip 遮断 | $56/年 |
| 25 | **オフライン音声 · 字幕** (`modiv.voicenote`) | MacWhisper, Superwhisper / Whisper.cpp | オフライン `SFSpeechRecognizer`, リアルタイム文字起こし, SRT/VTT | $96/年 |

### システム · セキュリティ · 開発者
| # | フラッグシップスタジオ | 代替する商用・OSS アプリ | コアネイティブ技術 | 年間節約目安 |
| ---: | --- | --- | --- | ---: |
| 2 | **システムモニター Pro** (`modiv.stats`) | iStat Menus 7, TG Pro / Stats, macmon, OverSight | Mach 計測, P/E コア, IOReport 電力・熱, マイク・カメラ監視 | $22/年 |
| 3 | **Mac クリーナー · ディスクマップ** (`modiv.cleaner`) | CleanMyMac, DaisyDisk / Mole, Pearcleaner, Latest | 60fps Sunburst マップ, LaunchAgent/Helper 完全削除, Trash Sentinel | $50/年 |
| 12 | **ローカルポート · Docker ハブ** (`modiv.devports`) | PortKiller / Sloth, OrbStack, Homebrew Services | `libproc` ポート検査, Docker/OrbStack UDS, 自 UID 終了 | $15/年 |
| 20 | **ネットガード Pro** (`modiv.netguard`) | Little Snitch, WiFi Explorer / LuLu, KnockKnock | 外部通信ソケット監査, `SecStaticCode` 起動項目検証, CoreWLAN | $96/年 |

---

## 10言語ネイティブ対応

macOS のシステム言語を自動検出し、タイトルバーまたは設定から即座に切替できます:
**한국어** · **English** · **日本語** · **简体中文** · **繁體中文** · **Español** · **Deutsch** · **Français** · **Português (Brasil)** · **Italiano**

---

## インストール & ビルド方法

```bash
# 署名済み DMG の SHA-256 検証
shasum -a 256 -c Modiv-1.0.2-arm64.dmg.sha256

# ソースからテスト & ビルド
cargo test --manifest-path rust/Cargo.toml
swift test
bash scripts/build.sh
```

詳細ドキュメント: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) · [docs/PERMISSIONS.md](docs/PERMISSIONS.md) · [SECURITY.md](SECURITY.md) · [CHANGELOG.md](CHANGELOG.md)

---

## コミュニティ · Star 応援 · リクエスト

- **GitHub Star で応援**: 右上の **Star** をクリックすると、より多くの Mac ユーザーに届きます。
- **新規モジュール申請**: [Module Request フォーム](https://github.com/ezBuilder/modiv/issues/new?template=module-request.yml)
- **バグ報告**: [Bug Report フォーム](https://github.com/ezBuilder/modiv/issues/new?template=bug-report.yml)
- **貢献ガイド**: [CONTRIBUTING.md](CONTRIBUTING.md) · [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)
- **スポンサー支援**: [GitHub Sponsors](https://github.com/sponsors/ezBuilder)
- **お問い合わせ**: `builder.ez+modiv@gmail.com`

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
  <sub>GNU GPL-3.0 License &middot; Swift · SwiftUI · AppKit · CoreGraphics · IOKit · CoreAudio · Rust で構築された完全無料オープンソース macOS プラットフォーム</sub>
</div>
