import Foundation

/// 26종 공식 플래그십 모듈의 10개국어(한·영·일·중간·중번·스·독·프·포·이) 메타데이터 및 스토어 한 줄 카피 카탈로그.
public enum L10nModuleCatalogExtra {
    private struct LocalizedModulePack {
        let name: String
        let subtitle: String
        let category: String
        let tagline: String
    }

    public static func meta(for id: String, lang: ResolvedLanguage) -> LocalizedModuleMeta? {
        guard let p = pack(for: id, lang: lang) else { return nil }
        return LocalizedModuleMeta(name: p.name, subtitle: p.subtitle, category: p.category)
    }

    public static func tagline(for id: String, lang: ResolvedLanguage) -> String? {
        if let p = pack(for: id, lang: lang) {
            return p.tagline
        }
        return nil
    }

    private static func pack(for id: String, lang: ResolvedLanguage) -> LocalizedModulePack? {
        switch lang {
        case .ko: return koTaglines[id]
        case .en: return enTaglines[id]
        case .ja: return jaModules[id]
        case .zhHans: return zhHansModules[id]
        case .zhHant: return zhHantModules[id]
        case .es: return esModules[id]
        case .de: return deModules[id]
        case .fr: return frModules[id]
        case .ptBR: return ptBRModules[id]
        case .it: return itModules[id]
        }
    }

    private static let koTaglines: [String: LocalizedModulePack] = [
        FlagshipCatalog.mxMouseID: .init(name: "MX 마우스 프로", subtitle: "", category: "하드웨어", tagline: "Logi Options+ 없이 MX 마우스 완벽 제어"),
        FlagshipCatalog.clipboardID: .init(name: "클립보드 프로", subtitle: "", category: "생산성", tagline: "복사한 글·이미지·색상 즉시 찾기"),
        FlagshipCatalog.statsID: .init(name: "시스템 모니터 프로", subtitle: "", category: "시스템", tagline: "CPU·메모리·온도·전력을 한눈에"),
        FlagshipCatalog.cleanerID: .init(name: "Mac 클리너·디스크 맵", subtitle: "", category: "시스템", tagline: "용량 잡아먹는 폴더 한눈에 비우기"),
        FlagshipCatalog.captureID: .init(name: "캡처·Vision OCR", subtitle: "", category: "미디어", tagline: "화면 캡처·글자 추출·자동 압축"),
        FlagshipCatalog.shelfID: .init(name: "파일 선반·노치 허브", subtitle: "", category: "생산성", tagline: "노치 미디어 허브 · 드래그 파일 보관"),
        FlagshipCatalog.displayID: .init(name: "디스플레이 DDC", subtitle: "", category: "하드웨어", tagline: "외장 모니터 밝기·RGB·HDR·공장 초기화"),
        FlagshipCatalog.audioID: .init(name: "오디오 믹서 프로", subtitle: "", category: "오디오", tagline: "앱별 볼륨 조절 · 10밴드 이퀄라이저"),
        FlagshipCatalog.powerID: .init(name: "배터리·전력 프로", subtitle: "", category: "하드웨어", tagline: "80% 충전 제한 · 화면 꺼짐 방지"),
        FlagshipCatalog.windowID: .init(name: "윈도우·스위처", subtitle: "", category: "창 관리", tagline: "창 드래그 스냅 · 실시간 앱 전환"),
        FlagshipCatalog.meetingID: .init(name: "캘린더·미팅·집중", subtitle: "", category: "협업", tagline: "화상회의 원클릭 참가 · 집중 타이머"),
        FlagshipCatalog.inputID: .init(name: "한영·마우스 정밀", subtitle: "", category: "입력", tagline: "앱별 한영 자동 전환 · 커서 옆 표시"),
        FlagshipCatalog.devportsID: .init(name: "로컬 포트·Docker", subtitle: "", category: "개발자", tagline: "실행 중인 로컬 서버·Docker 즉시 관리"),
        FlagshipCatalog.autoFolderID: .init(name: "오토 폴더 · 리네임", subtitle: "", category: "생산성", tagline: "다운로드 자동 분류 · 정규식 일괄 리네임"),
        FlagshipCatalog.expanderID: .init(name: "텍스트 확장 · 스니펫", subtitle: "", category: "생산성", tagline: "짧은 키워드로 자주 쓰는 문구 즉시 입력"),
        FlagshipCatalog.soulverID: .init(name: "자연어 계산 노트", subtitle: "", category: "생산성", tagline: "글처럼 쓰는 자연어 계산 · 단위 · 환율 노트"),
        FlagshipCatalog.presenterID: .init(name: "집중 디밍 · 발표", subtitle: "", category: "미디어", tagline: "배경 집중 디밍 · 단축키 HUD · 화면 판서"),
        FlagshipCatalog.wellnessID: .init(name: "미러 · 눈 휴식 · 타건음", subtitle: "", category: "협업", tagline: "즉석 웹캠 거울 · 눈 휴식 · 기계식 타건음"),
        FlagshipCatalog.timeTrackID: .init(name: "자동 타임 트래커", subtitle: "", category: "생산성", tagline: "로컬 자동 시간 추적 · 오늘의 집중 점수"),
        FlagshipCatalog.netGuardID: .init(name: "네트워크 · 보안 가드", subtitle: "", category: "보안", tagline: "외부 연결 감시 · 시작 프로그램 · Wi-Fi 진단"),
        FlagshipCatalog.linkRouterID: .init(name: "스마트 링크 라우터", subtitle: "", category: "생산성", tagline: "도메인별 브라우저 분기 · 트래커 자동 세탁"),
        FlagshipCatalog.pdfStudioID: .init(name: "PDF 프로 스튜디오", subtitle: "", category: "미디어", tagline: "PDF 병합·분할·초경량 압축·암호화"),
        FlagshipCatalog.mediaConvID: .init(name: "미디어 · 아카이브 · 트윅", subtitle: "", category: "미디어", tagline: "이미지·MP4 변환 · 클린 ZIP · Mac 고급 트윅"),
        FlagshipCatalog.popActionsID: .init(name: "선택 텍스트 팝업 액션", subtitle: "", category: "생산성", tagline: "텍스트 드래그 시 커서 위 즉시 팝업 액션"),
        FlagshipCatalog.voiceNoteID: .init(name: "온디바이스 음성 · 자막", subtitle: "", category: "미디어", tagline: "온디바이스 음성 받아쓰기 · SRT/VTT 자막"),
        FlagshipCatalog.dialogJumpID: .init(name: "대화상자 빠른 폴더 점프", subtitle: "", category: "생산성", tagline: "열기·저장 대화상자 ⌘1~⌘9 빠른 폴더 점프")
    ]

    private static let enTaglines: [String: LocalizedModulePack] = [
        FlagshipCatalog.mxMouseID: .init(name: "MX Mouse Pro", subtitle: "", category: "Hardware", tagline: "Full MX Master hardware control without bloat"),
        FlagshipCatalog.clipboardID: .init(name: "Clipboard Pro", subtitle: "", category: "Productivity", tagline: "Search copied text, images & colors instantly"),
        FlagshipCatalog.statsID: .init(name: "Stats Pro", subtitle: "", category: "System", tagline: "CPU, memory, thermals & power at a glance"),
        FlagshipCatalog.cleanerID: .init(name: "Deep Cleaner", subtitle: "", category: "System", tagline: "Visualize & reclaim wasted disk space fast"),
        FlagshipCatalog.captureID: .init(name: "Capture & OCR", subtitle: "", category: "Media", tagline: "Capture, annotate, OCR & auto-compress"),
        FlagshipCatalog.shelfID: .init(name: "Notch & Shelf", subtitle: "", category: "Productivity", tagline: "Notch media hub & shake-to-stash file shelf"),
        FlagshipCatalog.displayID: .init(name: "Display DDC Pro", subtitle: "", category: "Hardware", tagline: "True DDC sync, RGB, HDR, rotation & reset"),
        FlagshipCatalog.audioID: .init(name: "Audio Mixer Pro", subtitle: "", category: "Audio", tagline: "Per-app volume mixer & 10-band equalizer"),
        FlagshipCatalog.powerID: .init(name: "Battery Guard", subtitle: "", category: "Hardware", tagline: "80% charge limit & smart Keep Awake"),
        FlagshipCatalog.windowID: .init(name: "Window Studio", subtitle: "", category: "Windows", tagline: "Drag-to-edge snap & live app switcher"),
        FlagshipCatalog.meetingID: .init(name: "Calendar & Focus", subtitle: "", category: "Collaboration", tagline: "One-click meeting join & deep focus timer"),
        FlagshipCatalog.inputID: .init(name: "Input Precision", subtitle: "", category: "Input", tagline: "Auto-switch input language per app & caret"),
        FlagshipCatalog.devportsID: .init(name: "DevOps Hub", subtitle: "", category: "Developer", tagline: "Inspect local dev ports & Docker containers"),
        FlagshipCatalog.autoFolderID: .init(name: "Auto Folder", subtitle: "", category: "Productivity", tagline: "Auto-organize folders & batch rename files"),
        FlagshipCatalog.expanderID: .init(name: "Text Expander", subtitle: "", category: "Productivity", tagline: "Expand short triggers into rich snippets"),
        FlagshipCatalog.soulverID: .init(name: "Smart Calc Note", subtitle: "", category: "Productivity", tagline: "Natural-language math, units & FX notepad"),
        FlagshipCatalog.presenterID: .init(name: "Presenter Studio", subtitle: "", category: "Media", tagline: "Focus dimming, shortcut HUD & screen draw"),
        FlagshipCatalog.wellnessID: .init(name: "Wellness Studio", subtitle: "", category: "Collaboration", tagline: "Instant mirror, eye breaks & key sounds"),
        FlagshipCatalog.timeTrackID: .init(name: "Time Tracker", subtitle: "", category: "Productivity", tagline: "Automatic time tracker & focus score"),
        FlagshipCatalog.netGuardID: .init(name: "NetGuard Pro", subtitle: "", category: "Security", tagline: "Outbound sockets, startup audit & Wi-Fi SNR"),
        FlagshipCatalog.linkRouterID: .init(name: "Link Router", subtitle: "", category: "Productivity", tagline: "Route links by domain & strip 30+ trackers"),
        FlagshipCatalog.pdfStudioID: .init(name: "PDF Studio", subtitle: "", category: "Media", tagline: "Merge, split, squeeze & protect PDFs locally"),
        FlagshipCatalog.mediaConvID: .init(name: "Media & Archive", subtitle: "", category: "Media", tagline: "Convert media, clean ZIP & Mac tweaks"),
        FlagshipCatalog.popActionsID: .init(name: "Pop Actions", subtitle: "", category: "Productivity", tagline: "Floating action bar on any text selection"),
        FlagshipCatalog.voiceNoteID: .init(name: "VoiceNote & Subtitles", subtitle: "", category: "Media", tagline: "On-device dictation & SRT/VTT subtitles"),
        FlagshipCatalog.dialogJumpID: .init(name: "Dialog Quick Jump", subtitle: "", category: "Productivity", tagline: "Quick-jump favorites in Open/Save dialogs")
    ]

    private static let jaModules: [String: LocalizedModulePack] = [
        FlagshipCatalog.mxMouseID: .init(name: "MX マウス Pro", subtitle: "MX Master 3/3S HID++ 2.0 DPI · MagSpeed · ジェスチャー", category: "ハードウェア", tagline: "Logi Options+なしでMXマウスを完全制御"),
        FlagshipCatalog.clipboardID: .init(name: "クリップボード Pro", subtitle: "マルチUTIピンボード · FTS5高速検索 · Vision OCR · Pure Paste", category: "生産性", tagline: "コピーした文字・画像・色を瞬時に検索"),
        FlagshipCatalog.statsID: .init(name: "システムモニター Pro", subtitle: "P/Eコア · 電力(W)・温度 · ネットワーク・SSD · プライバシー監視", category: "システム", tagline: "CPU・メモリ・温度・消費電力を一目で確認"),
        FlagshipCatalog.cleanerID: .init(name: "Mac クリーナー", subtitle: "Sunburstディスクマップ · ゴミ箱監視 · 開発キャッシュ整理", category: "システム", tagline: "容量を圧迫するフォルダを可視化して整理"),
        FlagshipCatalog.captureID: .init(name: "キャプチャ・OCR", subtitle: "ScreenCaptureKit注釈 · 0.3秒OCR · スポイト · 自動圧縮", category: "メディア", tagline: "画面キャプチャ・文字抽出・自動最適化"),
        FlagshipCatalog.shelfID: .init(name: "ファイル棚・ノッチ", subtitle: "シェイク収納棚 · ノッチメディアHUD · LAN共有 · メニューバー", category: "生産性", tagline: "ノッチハブ＆ドラッグ一時保管棚"),
        FlagshipCatalog.displayID: .init(name: "ディスプレイ DDC Pro", subtitle: "外部モニター輝度実測同期 · RGB・HDR・回転・工場リセット · HiDPI", category: "ハードウェア", tagline: "外部モニターの輝度・RGB・入力・初期化を直接制御"),
        FlagshipCatalog.audioID: .init(name: "オーディオミキサー Pro", subtitle: "アプリ別音量 · 10バンドEQ · AirPodsマイク保護", category: "オーディオ", tagline: "アプリ別音量ミキサー＆10バンドEQ"),
        FlagshipCatalog.powerID: .init(name: "バッテリーガード", subtitle: "電力フロー(W) · 充電上限80% · スリープ防止", category: "ハードウェア", tagline: "80%充電制限とスマートなスリープ防止"),
        FlagshipCatalog.windowID: .init(name: "ウィンドウスタジオ", subtitle: "画面端ドラッグスナップ · 17種ショートカット · AltTab切替", category: "ウィンドウ", tagline: "ドラッグで画面分割＆ライブウィンドウ切替"),
        FlagshipCatalog.meetingID: .init(name: "カレンダー・集中", subtitle: "50種会議リンク1クリック参加 · ポモドーロ · 環境音DSP", category: "コラボ", tagline: "オンライン会議ワンクリック参加＆集中タイマー"),
        FlagshipCatalog.inputID: .init(name: "入力・ポインタ Pro", subtitle: "アプリ別IME自動切替 · カーソル表示 · 慣性スクロール", category: "入力", tagline: "アプリごとの入力ソース自動切替＆スクロール調整"),
        FlagshipCatalog.devportsID: .init(name: "ローカルポート・Docker", subtitle: "libprocポート監視 · Git情報 · Docker/OrbStack · Homebrew", category: "開発者", tagline: "ローカル開発サーバーとDockerを即座に管理"),
        FlagshipCatalog.autoFolderID: .init(name: "オートフォルダ・一括改名", subtitle: "FSEvents自動仕分け · 正規表現リネーム · ワンクリック復元", category: "生産性", tagline: "フォルダ自動整理と正規表現一括リネーム"),
        FlagshipCatalog.expanderID: .init(name: "テキスト拡張・スニペット", subtitle: "キーワード即時展開 · 動的マクロ · Espanso YAML対応", category: "生産性", tagline: "短いキーワードで定型文を瞬時に入力"),
        FlagshipCatalog.soulverID: .init(name: "スマート計算ノート", subtitle: "自然言語計算 · 変数 · 単位変換 · オフライン為替", category: "生産性", tagline: "文章のように書ける計算・単位・為替メモ"),
        FlagshipCatalog.presenterID: .init(name: "プレゼンタースタジオ", subtitle: "背景ディミング · キー入力HUD · 画面手書き · スポットライト", category: "メディア", tagline: "集中ディミング・キー表示・画面描画"),
        FlagshipCatalog.wellnessID: .init(name: "ウェルネススタジオ", subtitle: "即席カメラミラー · 20-20-20目休め · メカニカル打鍵音", category: "コラボ", tagline: "瞬時ミラー・目の休憩通知・打鍵音DSP"),
        FlagshipCatalog.timeTrackID: .init(name: "自動タイムトラッカー", subtitle: "時間計測 · アイドル除外 · 集中スコア", category: "生産性", tagline: "自動作業時間記録と集中スコア"),
        FlagshipCatalog.netGuardID: .init(name: "ネットガード Pro", subtitle: "外部ソケット監視 · 起動項目署名監査 · Wi-Fi SNR診断", category: "セキュリティ", tagline: "外部通信監視・自動起動監査・Wi-Fi診断"),
        FlagshipCatalog.linkRouterID: .init(name: "スマートリンクルーター", subtitle: "ドメイン別ブラウザ振り分け · 30種以上のトラッカー除去", category: "生産性", tagline: "URLをブラウザ自動振り分け＆追跡パラメータ除去"),
        FlagshipCatalog.pdfStudioID: .init(name: "PDF スタジオ Pro", subtitle: "オンデバイス結合・分割・DPI圧縮・透かし・AES暗号化", category: "メディア", tagline: "PDFの結合・分割・軽量圧縮・暗号化をローカル処理"),
        FlagshipCatalog.mediaConvID: .init(name: "メディア・圧縮アーカイブ", subtitle: "画像/MP4変換 · EXIF削除 · クリーンZIP · Mac高速設定", category: "メディア", tagline: "メディア変換・クリーンZIP・Macカスタマイズ"),
        FlagshipCatalog.popActionsID: .init(name: "ポップアップアクション", subtitle: "テキスト選択ツールバー · 即時計算 · URL清掃 · 読み上げ", category: "生産性", tagline: "文字選択時にカーソル上へ即座にアクション表示"),
        FlagshipCatalog.voiceNoteID: .init(name: "音声文字起こし・字幕", subtitle: "オフライン音声入力 · 音声ファイル転写 · SRT/VTT出力", category: "メディア", tagline: "オンデバイス音声入力とSRT/VTT字幕生成"),
        FlagshipCatalog.dialogJumpID: .init(name: "ダイアログ高速ジャンプ", subtitle: "開く/保存ダイアログ検知 · ⌘1~⌘9お気に入り移動", category: "生産性", tagline: "開く・保存画面で⌘1~⌘9による高速フォルダ移動")
    ]

    private static let zhHansModules: [String: LocalizedModulePack] = [
        FlagshipCatalog.mxMouseID: .init(name: "MX 鼠标 Pro", subtitle: "MX Master 3/3S HID++ 2.0 硬件 DPI · MagSpeed · 拇指手势", category: "硬件", tagline: "告别 Logi Options+，原厂级 MX 鼠标控制"),
        FlagshipCatalog.clipboardID: .init(name: "剪贴板 Pro", subtitle: "多格式固定板 · FTS5 毫秒检索 · Vision OCR · 纯文本粘贴", category: "效率", tagline: "毫秒检索复制的文本、图片与色值"),
        FlagshipCatalog.statsID: .init(name: "系统监控 Pro", subtitle: "大小核负载 · 功耗(W)与温度 · 网络/SSD · 麦克风摄像头保护", category: "系统", tagline: "一眼掌握 CPU、内存、温度与实时功耗"),
        FlagshipCatalog.cleanerID: .init(name: "Mac 清理与磁盘图", subtitle: "旭日图磁盘分析 · 废纸篓监控 · 开发者缓存深度清理", category: "系统", tagline: "可视化定位大文件并彻底释放磁盘空间"),
        FlagshipCatalog.captureID: .init(name: "截图与 Vision OCR", subtitle: "ScreenCaptureKit 标注 · 0.3秒 OCR · 取色器 · 自动压缩", category: "媒体", tagline: "专业截图标注、文字识别与自动压缩"),
        FlagshipCatalog.shelfID: .init(name: "文件暂存架 · 刘海", subtitle: "摇晃暂存文件 · 刘海媒体控制 · 局域网传输 · 菜单栏整理", category: "效率", tagline: "灵动刘海控制与拖拽文件暂存架"),
        FlagshipCatalog.displayID: .init(name: "显示器 DDC Pro", subtitle: "外接屏硬件同步 · RGB/HDR/色温 · 旋转镜像 · 恢复出厂", category: "硬件", tagline: "外接显示器真硬件亮度、RGB、HDR 与复位"),
        FlagshipCatalog.audioID: .init(name: "音频混音 Pro", subtitle: "分应用 ProcessTap 音量 · 10段均衡器 · AirPods 麦克风锁定", category: "音频", tagline: "分应用音量控制与 10 段专业均衡器"),
        FlagshipCatalog.powerID: .init(name: "电池保护 Pro", subtitle: "实时功率流(W) · 80% 充电上限 · 智能防休眠", category: "硬件", tagline: "80% 充电保护与持久化防休眠"),
        FlagshipCatalog.windowID: .init(name: "窗口分屏 Pro", subtitle: "边缘拖拽分屏 · 17组快捷键 · AltTab 实时缩略图切换", category: "窗口", tagline: "拖拽边缘丝滑分屏与窗口预览切换"),
        FlagshipCatalog.meetingID: .init(name: "日历 · 会议 · 专注", subtitle: "50+ 会议一键入会 · 番茄钟 · 零占用白噪音合成", category: "协作", tagline: "一键加入视频会议与深度专注计时"),
        FlagshipCatalog.inputID: .init(name: "输入法与滚轮精调", subtitle: "按应用/网址自动切换中英文 · 光标提示 · 丝滑惯性滚动", category: "输入", tagline: "分应用自动切输入法与鼠标滚轮优化"),
        FlagshipCatalog.devportsID: .init(name: "本地端口与 Docker", subtitle: "libproc 端口管理 · Git 上下文 · Docker/OrbStack · Brew", category: "开发", tagline: "实时管理本地开发端口与 Docker 容器"),
        FlagshipCatalog.autoFolderID: .init(name: "自动整理与重命名", subtitle: "FSEvents 自动分类 · 正则批量改名 · 一键撤销", category: "效率", tagline: "下载目录自动分类与正则批量重命名"),
        FlagshipCatalog.expanderID: .init(name: "文本扩展与片段", subtitle: "短词即时展开 · 动态变量宏 · Espanso YAML 兼容", category: "效率", tagline: "输入简短触发词秒速展开常用短语"),
        FlagshipCatalog.soulverID: .init(name: "自然语言计算本", subtitle: "变量计算 · 百分比 · 单位换算 · 离线汇率与日期", category: "效率", tagline: "像写笔记一样进行自然语言与汇率计算"),
        FlagshipCatalog.presenterID: .init(name: "演示与专注调暗", subtitle: "背景调暗 · 按键 HUD · 屏幕画笔 · 聚光灯", category: "媒体", tagline: "窗口专注调暗、按键显示与屏幕标注"),
        FlagshipCatalog.wellnessID: .init(name: "护眼 · 镜像 · 机械音", subtitle: "瞬时摄像头镜子 · 20-20-20 护眼提醒 · 机械键盘音效", category: "协作", tagline: "快速照镜子、定时护眼提醒与机械按键音"),
        FlagshipCatalog.timeTrackID: .init(name: "自动时间追踪", subtitle: "时间统计 · 空闲剔除 · 专注评分与 CSV 导出", category: "效率", tagline: "本地自动记录使用时长与每日专注分"),
        FlagshipCatalog.netGuardID: .init(name: "网络与安全卫士", subtitle: "外连套接字监控 · 启动项签名审计 · Wi-Fi 信号诊断", category: "安全", tagline: "监控外发连接、自启签名与 Wi-Fi 质量"),
        FlagshipCatalog.linkRouterID: .init(name: "智能链接路由", subtitle: "按域名分流浏览器 · 自动清除 30+ 追踪参数", category: "效率", tagline: "按域名自动选择浏览器并清理跟踪参数"),
        FlagshipCatalog.pdfStudioID: .init(name: "PDF 专业工坊", subtitle: "本地合并拆分 · DPI 轻量压缩 · 水印与 AES 加密", category: "媒体", tagline: "离线 PDF 合并、拆分、压缩与加密"),
        FlagshipCatalog.mediaConvID: .init(name: "媒体转换与归档", subtitle: "图片/MP4 转换 · 抹除 EXIF · 纯净 ZIP · 系统调优", category: "媒体", tagline: "格式转换、纯净压缩包与 Mac 效率增强"),
        FlagshipCatalog.popActionsID: .init(name: "划词快捷弹窗", subtitle: "选中文本即刻弹出操作栏 · 计算 · 链接清洗 · 朗读", category: "效率", tagline: "划选文本即在光标上方弹出快捷工具条"),
        FlagshipCatalog.voiceNoteID: .init(name: "本地语音与字幕", subtitle: "离线语音听写 · 音频转文字 · SRT/VTT 字幕导出", category: "媒体", tagline: "端侧离线语音输入与字幕文件生成"),
        FlagshipCatalog.dialogJumpID: .init(name: "对话框快速跳转", subtitle: "识别打开/保存框 · ⌘1~⌘9 收藏目录一键直达", category: "效率", tagline: "打开与保存弹窗中用 ⌘1~⌘9 极速切目录")
    ]

    private static let zhHantModules: [String: LocalizedModulePack] = [
        FlagshipCatalog.mxMouseID: .init(name: "MX 滑鼠 Pro", subtitle: "MX Master 3/3S HID++ 2.0 硬體 DPI · MagSpeed · 拇指手勢", category: "硬體", tagline: "取代 Logi Options+，完整硬體級 MX 滑鼠控制"),
        FlagshipCatalog.clipboardID: .init(name: "剪貼簿 Pro", subtitle: "多格式釘選板 · FTS5 即時搜尋 · Vision OCR · 純文字貼上", category: "效率", tagline: "即時搜尋複製過的文字、圖片與色票"),
        FlagshipCatalog.statsID: .init(name: "系統監控 Pro", subtitle: "大小核負載 · 功耗(W)與溫度 · 網路/SSD · 麥克風攝影機防護", category: "系統", tagline: "一眼掌握 CPU、記憶體、溫度與耗電"),
        FlagshipCatalog.cleanerID: .init(name: "Mac 清理與磁碟圖", subtitle: "放射狀磁碟地圖 · 垃圾桶監控 · 開發者快取深度清理", category: "系統", tagline: "視覺化找出大型資料夾並快速釋放空間"),
        FlagshipCatalog.captureID: .init(name: "截圖與 Vision OCR", subtitle: "ScreenCaptureKit 標註 · 0.3秒 OCR · 取色器 · 自動壓縮", category: "媒體", tagline: "螢幕截圖標註、文字辨識與自動壓縮"),
        FlagshipCatalog.shelfID: .init(name: "檔案暫存架 · 瀏海", subtitle: "搖晃暫存檔案 · 瀏海媒體控制 · 區域網路分享 · 選單列整理", category: "效率", tagline: "瀏海媒體中控與拖曳檔案暫存架"),
        FlagshipCatalog.displayID: .init(name: "顯示器 DDC Pro", subtitle: "外接螢幕硬體同步 · RGB/HDR/色溫 · 旋轉鏡像 · 恢復原廠", category: "硬體", tagline: "外接顯示器實測亮度、RGB、HDR 與原廠重設"),
        FlagshipCatalog.audioID: .init(name: "音訊混音 Pro", subtitle: "分 App ProcessTap 音量 · 10段等化器 · AirPods 麥克風鎖定", category: "音訊", tagline: "分 App 音量混音器與 10 段等化器"),
        FlagshipCatalog.powerID: .init(name: "電池防護 Pro", subtitle: "即時功率流(W) · 80% 充電上限 · 智慧防休眠", category: "硬體", tagline: "80% 充電上限與長駐防休眠"),
        FlagshipCatalog.windowID: .init(name: "視窗分割 Pro", subtitle: "邊緣拖曳分割 · 17組快速鍵 · AltTab 即時縮圖切換", category: "視窗", tagline: "拖曳螢幕邊緣分割與即時視窗切換"),
        FlagshipCatalog.meetingID: .init(name: "行事曆 · 會議 · 專注", subtitle: "50+ 視訊會議一鍵加入 · 番茄鐘 · 零佔用白噪音", category: "協作", tagline: "一鍵加入視訊會議與深度專注計時器"),
        FlagshipCatalog.inputID: .init(name: "輸入法與滾輪精調", subtitle: "依 App/網址自動切換輸入法 · 游標提示 · 慣性捲動", category: "輸入", tagline: "分 App 自動切換輸入法與滑鼠捲動精調"),
        FlagshipCatalog.devportsID: .init(name: "本機埠與 Docker", subtitle: "libproc 連接埠管理 · Git 資訊 · Docker/OrbStack · Brew", category: "開發", tagline: "即時檢視本機開發埠與 Docker 容器"),
        FlagshipCatalog.autoFolderID: .init(name: "自動分類與改名", subtitle: "FSEvents 自動歸檔 · 正規式批次更名 · 一鍵還原", category: "效率", tagline: "下載資料夾自動分類與正規式批次改名"),
        FlagshipCatalog.expanderID: .init(name: "文字擴展與片段", subtitle: "短詞即時展開 · 動態變數巨集 · Espanso YAML 相容", category: "效率", tagline: "輸入簡短關鍵字立即展開常用片語"),
        FlagshipCatalog.soulverID: .init(name: "自然語言計算筆記", subtitle: "變數運算 · 百分比 · 單位換算 · 離線匯率與日期", category: "效率", tagline: "如寫筆記般進行自然語言與匯率運算"),
        FlagshipCatalog.presenterID: .init(name: "簡報與專注調暗", subtitle: "背景調暗 · 按鍵 HUD · 螢幕畫筆 · 聚光燈", category: "媒體", tagline: "專注背景調暗、按鍵顯示與螢幕畫筆"),
        FlagshipCatalog.wellnessID: .init(name: "護眼 · 鏡像 · 機械音", subtitle: "即時攝影機鏡子 · 20-20-20 護眼 · 機械鍵盤音效", category: "協作", tagline: "快速鏡像、護眼休息與機械按鍵音"),
        FlagshipCatalog.timeTrackID: .init(name: "自動時間追蹤", subtitle: "時間統計 · 閒置排除 · 專注分數與 CSV 匯出", category: "效率", tagline: "本機自動追蹤工時與每日專注評分"),
        FlagshipCatalog.netGuardID: .init(name: "網路與安全衛士", subtitle: "外連監控 · 啟動項簽章稽核 · Wi-Fi 訊號診斷", category: "安全", tagline: "監控外連連線、開機簽章與 Wi-Fi 診斷"),
        FlagshipCatalog.linkRouterID: .init(name: "智慧連結路由", subtitle: "依網域分流瀏覽器 · 自動清除 30+ 追蹤參數", category: "效率", tagline: "依網域自動指定瀏覽器並清除追蹤碼"),
        FlagshipCatalog.pdfStudioID: .init(name: "PDF 專業工坊", subtitle: "本機合併分割 · DPI 輕量壓縮 · 浮水印與 AES 加密", category: "媒體", tagline: "離線 PDF 合併、分割、壓縮與加密"),
        FlagshipCatalog.mediaConvID: .init(name: "媒體轉換與封存", subtitle: "圖片/MP4 轉換 · 清除 EXIF · 純淨 ZIP · Mac 調校", category: "媒體", tagline: "格式轉換、純淨壓縮檔與 Mac 系統調校"),
        FlagshipCatalog.popActionsID: .init(name: "選字快捷彈窗", subtitle: "選取文字即時工具列 · 計算 · 網址清潔 · 朗讀", category: "效率", tagline: "選取文字立即在游標上方顯示快捷動作"),
        FlagshipCatalog.voiceNoteID: .init(name: "本機語音與字幕", subtitle: "離線語音聽寫 · 音訊轉文字 · SRT/VTT 字幕匯出", category: "媒體", tagline: "裝置端離線語音輸入與字幕檔匯出"),
        FlagshipCatalog.dialogJumpID: .init(name: "對話框快速跳轉", subtitle: "偵測開啟/儲存框 · ⌘1~⌘9 最愛資料夾一鍵直達", category: "效率", tagline: "開啟與儲存視窗中以 ⌘1~⌘9 快速切換資料夾")
    ]

    private static let esModules: [String: LocalizedModulePack] = [
        FlagshipCatalog.mxMouseID: .init(name: "MX Mouse Pro", subtitle: "MX Master 3/3S HID++ 2.0 DPI, MagSpeed y gestos sin Logi Options+", category: "Hardware", tagline: "Control total de MX Master sin bloatware"),
        FlagshipCatalog.clipboardID: .init(name: "Portapapeles Pro", subtitle: "Tableros multi-UTI, búsqueda FTS5, Vision OCR y Pure Paste", category: "Productividad", tagline: "Busca texto, imágenes y colores copiados al instante"),
        FlagshipCatalog.statsID: .init(name: "Monitor Pro", subtitle: "Núcleos P/E, energía (W), temperatura, red/SSD y privacidad", category: "Sistema", tagline: "CPU, memoria, temperatura y energía de un vistazo"),
        FlagshipCatalog.cleanerID: .init(name: "Limpiador Mac", subtitle: "Mapa de disco Sunburst, papelera Sentinel y caché de desarrollo", category: "Sistema", tagline: "Visualiza y recupera espacio en disco rápidamente"),
        FlagshipCatalog.captureID: .init(name: "Captura y OCR", subtitle: "Anotaciones ScreenCaptureKit, OCR en 0,3 s y compresión automática", category: "Multimedia", tagline: "Captura, anota, extrae texto y comprime"),
        FlagshipCatalog.shelfID: .init(name: "Estante y Notch", subtitle: "Estante por agitación, HUD multimedia en el Notch y envío LAN", category: "Productividad", tagline: "Centro multimedia en el Notch y estante de archivos"),
        FlagshipCatalog.displayID: .init(name: "Monitor DDC Pro", subtitle: "Brillo DDC real, RGB, HDR, perfiles ICC, rotación y reinicio de fábrica", category: "Hardware", tagline: "Brillo DDC real, RGB, HDR, rotación y reset"),
        FlagshipCatalog.audioID: .init(name: "Mezclador Audio Pro", subtitle: "Volumen por app ProcessTap, ecualizador de 10 bandas y bloqueo AirPods", category: "Audio", tagline: "Volumen por aplicación y ecualizador de 10 bandas"),
        FlagshipCatalog.powerID: .init(name: "Guardián Batería", subtitle: "Flujo de energía (W), límite de carga 80% y modo mantener activo", category: "Hardware", tagline: "Límite de carga al 80% y modo pantalla activa"),
        FlagshipCatalog.windowID: .init(name: "Gestor Ventanas", subtitle: "Ajuste al borde, 17 atajos, selector AltTab en vivo y espacios", category: "Ventanas", tagline: "Ajuste magnético de ventanas y selector en vivo"),
        FlagshipCatalog.meetingID: .init(name: "Calendario y Enfoque", subtitle: "50+ enlaces de reuniones, alertas y temporizador Pomodoro DSP", category: "Colaboración", tagline: "Únete a reuniones en 1 clic y temporizador de enfoque"),
        FlagshipCatalog.inputID: .init(name: "Entrada y Puntero", subtitle: "Cambio automático de idioma por app, indicador y desplazamiento suave", category: "Entrada", tagline: "Cambio automático de teclado por app y scroll suave"),
        FlagshipCatalog.devportsID: .init(name: "Puertos y Docker", subtitle: "Inspector libproc, contexto Git, Docker/OrbStack y Brew", category: "Desarrollo", tagline: "Gestiona puertos locales y contenedores Docker"),
        FlagshipCatalog.autoFolderID: .init(name: "Auto Carpetas", subtitle: "Organización FSEvents, renombrado regex masivo y deshacer en 1 clic", category: "Productividad", tagline: "Organiza descargas y renombra archivos en lote"),
        FlagshipCatalog.expanderID: .init(name: "Expansor de Texto", subtitle: "Atajos instantáneos, macros dinámicas y compatibilidad Espanso", category: "Productividad", tagline: "Expande abreviaturas en textos completos al instante"),
        FlagshipCatalog.soulverID: .init(name: "Notas de Cálculo", subtitle: "Matemáticas en lenguaje natural, unidades, divisas y fechas", category: "Productividad", tagline: "Calculadora natural con variables, unidades y divisas"),
        FlagshipCatalog.presenterID: .init(name: "Estudio Presentación", subtitle: "Atenuación de fondo, visor de teclas HUD y dibujo en pantalla", category: "Multimedia", tagline: "Atenúa distracciones, muestra teclas y dibuja"),
        FlagshipCatalog.wellnessID: .init(name: "Bienestar Studio", subtitle: "Espejo webcam instantáneo, descansos 20-20-20 y sonido mecánico", category: "Colaboración", tagline: "Espejo rápido, pausas visuales y sonidos de teclado"),
        FlagshipCatalog.timeTrackID: .init(name: "Control de Tiempo", subtitle: "Seguimiento de tiempo, corte de inactividad y puntuación de enfoque", category: "Productividad", tagline: "Registro automático local y puntuación de enfoque"),
        FlagshipCatalog.netGuardID: .init(name: "NetGuard Pro", subtitle: "Auditoría de sockets salientes, firmas de inicio y diagnóstico Wi-Fi", category: "Seguridad", tagline: "Monitorea conexiones, apps de inicio y señal Wi-Fi"),
        FlagshipCatalog.linkRouterID: .init(name: "Enrutador Enlaces", subtitle: "Abre enlaces según dominio y elimina más de 30 rastreadores", category: "Productividad", tagline: "Elige navegador por dominio y limpia URLs"),
        FlagshipCatalog.pdfStudioID: .init(name: "PDF Studio Pro", subtitle: "Unir, dividir, comprimir por DPI y cifrar PDF localmente", category: "Multimedia", tagline: "Une, divide, comprime y protege PDFs sin conexión"),
        FlagshipCatalog.mediaConvID: .init(name: "Medios y Archivos", subtitle: "Conversión imagen/MP4, limpieza EXIF, ZIP limpio y ajustes Mac", category: "Multimedia", tagline: "Convierte medios, crea ZIP limpios y ajusta macOS"),
        FlagshipCatalog.popActionsID: .init(name: "Acciones Pop", subtitle: "Barra flotante al seleccionar texto, cálculo rápido y limpieza URL", category: "Productividad", tagline: "Barra instantánea sobre cualquier texto seleccionado"),
        FlagshipCatalog.voiceNoteID: .init(name: "Voz y Subtítulos", subtitle: "Dictado offline, transcripción de audio y exportación SRT/VTT", category: "Multimedia", tagline: "Dictado local en el Mac y subtítulos SRT/VTT"),
        FlagshipCatalog.dialogJumpID: .init(name: "Salto en Diálogos", subtitle: "Favoritos ⌘1-⌘9 en cuadros Abrir/Guardar y salto a Finder", category: "Productividad", tagline: "Atajos ⌘1-⌘9 en ventanas de Abrir y Guardar")
    ]

    private static let deModules: [String: LocalizedModulePack] = [
        FlagshipCatalog.mxMouseID: .init(name: "MX Maus Pro", subtitle: "MX Master 3/3S HID++ 2.0 DPI, MagSpeed & Gesten ohne Logi Options+", category: "Hardware", tagline: "Volle MX-Master-Steuerung ohne Bloatware"),
        FlagshipCatalog.clipboardID: .init(name: "Zwischenablage Pro", subtitle: "Multi-UTI-Boards, FTS5-Suche, Vision OCR & Pure Paste", category: "Produktivität", tagline: "Kopierte Texte, Bilder & Farben sofort finden"),
        FlagshipCatalog.statsID: .init(name: "Systemmonitor Pro", subtitle: "P/E-Kerne, Leistung (W), Temperatur, Netz/SSD & Datenschutz", category: "System", tagline: "CPU, RAM, Temperatur & Watt auf einen Blick"),
        FlagshipCatalog.cleanerID: .init(name: "Mac Cleaner", subtitle: "Sunburst-Speicherkarte, Papierkorb-Wächter & Entwickler-Caches", category: "System", tagline: "Speicherfresser visualisieren & sauber leeren"),
        FlagshipCatalog.captureID: .init(name: "Capture & OCR", subtitle: "ScreenCaptureKit-Anmerkungen, 0,3s-OCR & Auto-Komprimierung", category: "Medien", tagline: "Screenshots, Anmerkungen, OCR & Komprimierung"),
        FlagshipCatalog.shelfID: .init(name: "Notch & Ablage", subtitle: "Schüttel-Ablage, Notch-Medien-HUD, LAN-Transfer & Menüleiste", category: "Produktivität", tagline: "Notch-Steuerung & temporäre Dateiablage"),
        FlagshipCatalog.displayID: .init(name: "Display DDC Pro", subtitle: "Echter DDC-Sync, RGB, HDR, ICC-Profile, Drehung & Werkreset", category: "Hardware", tagline: "Echte DDC-Helligkeit, RGB, HDR & Werksreset"),
        FlagshipCatalog.audioID: .init(name: "Audio-Mixer Pro", subtitle: "App-Lautstärke (ProcessTap), 10-Band-EQ & AirPods-Mikro-Schutz", category: "Audio", tagline: "Lautstärke pro App & 10-Band-Equalizer"),
        FlagshipCatalog.powerID: .init(name: "Akku-Schutz Pro", subtitle: "Live-Stromfluss (W), 80%-Ladelimit & Wachhalten", category: "Hardware", tagline: "80%-Ladelimit & intelligentes Wachhalten"),
        FlagshipCatalog.windowID: .init(name: "Fenster-Studio", subtitle: "Rand-Snapping, 17 Kurzbefehle, Live-AltTab & Layouts", category: "Fenster", tagline: "Fenster am Rand einrasten & Live-Umschalter"),
        FlagshipCatalog.meetingID: .init(name: "Kalender & Fokus", subtitle: "50+ Meeting-Links, Erinnerungen, Pomodoro & DSP-Klänge", category: "Zusammenarbeit", tagline: "1-Klick-Meeting-Beitritt & Fokus-Timer"),
        FlagshipCatalog.inputID: .init(name: "Eingabe & Maus", subtitle: "Automatischer Tastaturwechsel pro App, Caret & sanftes Scrollen", category: "Eingabe", tagline: "Eingabesprache pro App & präzises Scrollen"),
        FlagshipCatalog.devportsID: .init(name: "Lokale Ports & Docker", subtitle: "libproc-Ports, Git-Kontext, Docker/OrbStack & Homebrew", category: "Entwicklung", tagline: "Lokale Dev-Ports & Docker-Container verwalten"),
        FlagshipCatalog.autoFolderID: .init(name: "Auto-Ordner", subtitle: "FSEvents-Sortierung, Regex-Umbenennung & 1-Klick-Undo", category: "Produktivität", tagline: "Ordner automatisch sortieren & stapelweise umbenennen"),
        FlagshipCatalog.expanderID: .init(name: "Textbausteine", subtitle: "Sofort-Kürzel, dynamische Makros & Espanso-YAML-Import", category: "Produktivität", tagline: "Kurze Kürzel sofort zu Textbausteinen erweitern"),
        FlagshipCatalog.soulverID: .init(name: "Smart-Rechennotiz", subtitle: "Natürliche Mathematik, Variablen, Einheiten & Währungen", category: "Produktivität", tagline: "Notizblock für Rechnungen, Einheiten & Kurse"),
        FlagshipCatalog.presenterID: .init(name: "Präsentation Studio", subtitle: "Fokus-Abdunklung, Tastatur-HUD & Bildschirmzeichnen", category: "Medien", tagline: "Hintergrund abdunkeln, Tasten zeigen & zeichnen"),
        FlagshipCatalog.wellnessID: .init(name: "Wellness Studio", subtitle: "Sofort-Kameraspiegel, 20-20-20-Pausen & Tastatur-Sound", category: "Zusammenarbeit", tagline: "Schneller Spiegel, Augenpausen & Tastenklang"),
        FlagshipCatalog.timeTrackID: .init(name: "Zeiterfassung", subtitle: "Zeiterfassung, Leerlauf-Filter & Fokus-Score", category: "Produktivität", tagline: "Automatische Zeiterfassung & Fokus-Bewertung"),
        FlagshipCatalog.netGuardID: .init(name: "NetGuard Pro", subtitle: "Ausgehende Sockets, Autostart-Signatur & WLAN-SNR", category: "Sicherheit", tagline: "Verbindungen, Autostarts & WLAN-Qualität prüfen"),
        FlagshipCatalog.linkRouterID: .init(name: "Link-Router", subtitle: "Browserwahl nach Domain & 30+ Tracking-Parameter entfernen", category: "Produktivität", tagline: "Links nach Domain routen & Tracker entfernen"),
        FlagshipCatalog.pdfStudioID: .init(name: "PDF Studio Pro", subtitle: "Zusammenführen, teilen, DPI-Komprimierung & AES-Schutz", category: "Medien", tagline: "PDFs lokal verbinden, teilen, verkleinern & schützen"),
        FlagshipCatalog.mediaConvID: .init(name: "Medien & Archiv", subtitle: "Bild/MP4-Konvertierung, EXIF-Entfernung & saubere ZIPs", category: "Medien", tagline: "Medien konvertieren, saubere ZIPs & Mac-Tweaks"),
        FlagshipCatalog.popActionsID: .init(name: "Pop-Aktionen", subtitle: "Auswahl-Leiste über Text, Schnellrechner & Link-Reinigung", category: "Produktivität", tagline: "Schwebende Aktionsleiste bei Textauswahl"),
        FlagshipCatalog.voiceNoteID: .init(name: "Sprache & Untertitel", subtitle: "Offline-Diktat, Transkription & SRT/VTT-Export", category: "Medien", tagline: "Lokales Diktieren & SRT/VTT-Untertitel"),
        FlagshipCatalog.dialogJumpID: .init(name: "Dialog-Schnellsprung", subtitle: "⌘1-⌘9 Favoriten in Öffnen/Speichern-Dialogen", category: "Produktivität", tagline: "Mit ⌘1-⌘9 blitzschnell in Ordner springen")
    ]

    private static let frModules: [String: LocalizedModulePack] = [
        FlagshipCatalog.mxMouseID: .init(name: "MX Souris Pro", subtitle: "MX Master 3/3S HID++ 2.0 DPI, MagSpeed et gestes sans Logi Options+", category: "Matériel", tagline: "Contrôle MX Master complet sans lourdeur"),
        FlagshipCatalog.clipboardID: .init(name: "Presse-papiers Pro", subtitle: "Tableaux multi-UTI, recherche FTS5, Vision OCR et Pure Paste", category: "Productivité", tagline: "Retrouvez textes, images et couleurs copiés instantanément"),
        FlagshipCatalog.statsID: .init(name: "Moniteur Pro", subtitle: "Cœurs P/E, puissance (W), thermiques, réseau/SSD et vie privée", category: "Système", tagline: "CPU, mémoire, température et puissance en un coup d'œil"),
        FlagshipCatalog.cleanerID: .init(name: "Nettoyeur Mac", subtitle: "Carte disque Sunburst, corbeille Sentinel et caches dev", category: "Système", tagline: "Visualisez et libérez l'espace disque rapidement"),
        FlagshipCatalog.captureID: .init(name: "Capture et OCR", subtitle: "Annotations ScreenCaptureKit, OCR 0,3 s et compression auto", category: "Médias", tagline: "Capture, annotations, OCR et compression auto"),
        FlagshipCatalog.shelfID: .init(name: "Notch et Étagère", subtitle: "Étagère par secousse, HUD média dans l'encoche et partage LAN", category: "Productivité", tagline: "Hub média dans le Notch et étagère de fichiers"),
        FlagshipCatalog.displayID: .init(name: "Écran DDC Pro", subtitle: "Synchro DDC réelle, RGB, HDR, profils ICC, rotation et reset usine", category: "Matériel", tagline: "Luminosité DDC réelle, RGB, HDR, rotation et reset"),
        FlagshipCatalog.audioID: .init(name: "Mixeur Audio Pro", subtitle: "Volume par app ProcessTap, égaliseur 10 bandes et verrou AirPods", category: "Audio", tagline: "Volume par application et égaliseur 10 bandes"),
        FlagshipCatalog.powerID: .init(name: "Garde Batterie", subtitle: "Flux d'énergie (W), limite de charge 80% et mode anti-veille", category: "Matériel", tagline: "Limite de charge à 80% et anti-veille intelligent"),
        FlagshipCatalog.windowID: .init(name: "Studio Fenêtres", subtitle: "Aimantation aux bords, 17 raccourcis et sélecteur AltTab en direct", category: "Fenêtres", tagline: "Disposition magnétique et sélecteur en direct"),
        FlagshipCatalog.meetingID: .init(name: "Calendrier et Focus", subtitle: "50+ liens de visioconférence, alertes et minuteur Pomodoro DSP", category: "Collaboration", tagline: "Rejoignez vos réunions en 1 clic et minuteur Focus"),
        FlagshipCatalog.inputID: .init(name: "Saisie et Pointeur", subtitle: "Changement auto de clavier par app, indicateur et défilement fluide", category: "Saisie", tagline: "Clavier automatique par app et défilement précis"),
        FlagshipCatalog.devportsID: .init(name: "Ports et Docker", subtitle: "Ports libproc, contexte Git, Docker/OrbStack et services Brew", category: "Développement", tagline: "Gérez ports locaux et conteneurs Docker"),
        FlagshipCatalog.autoFolderID: .init(name: "Dossiers Auto", subtitle: "Tri FSEvents, renommage regex en lot et annulation 1 clic", category: "Productivité", tagline: "Rangez vos dossiers et renommez en masse"),
        FlagshipCatalog.expanderID: .init(name: "Expanseur de Texte", subtitle: "Abréviations instantanées, macros dynamiques et Espanso YAML", category: "Productivité", tagline: "Développez vos raccourcis en extraits complets"),
        FlagshipCatalog.soulverID: .init(name: "Bloc-notes Calcul", subtitle: "Calcul en langage naturel, variables, unités et devises", category: "Productivité", tagline: "Calculatrice naturelle, unités et taux de change"),
        FlagshipCatalog.presenterID: .init(name: "Studio Présentation", subtitle: "Assombrissement d'arrière-plan, HUD touches et dessin à l'écran", category: "Médias", tagline: "Focus visuel, affichage des touches et annotations"),
        FlagshipCatalog.wellnessID: .init(name: "Studio Bien-être", subtitle: "Miroir webcam instantané, pauses 20-20-20 et son mécanique", category: "Collaboration", tagline: "Miroir rapide, pauses oculaires et sons mécaniques"),
        FlagshipCatalog.timeTrackID: .init(name: "Suivi du Temps", subtitle: "Suivi du temps, coupure d'inactivité et score de focus", category: "Productivité", tagline: "Suivi automatique et score de concentration"),
        FlagshipCatalog.netGuardID: .init(name: "NetGuard Pro", subtitle: "Sockets sortants, audit des lancements et diagnostic Wi-Fi", category: "Sécurité", tagline: "Surveillez connexions, démarrages et signal Wi-Fi"),
        FlagshipCatalog.linkRouterID: .init(name: "Routeur de Liens", subtitle: "Ouvre selon le domaine et supprime 30+ pisteurs d'URL", category: "Productivité", tagline: "Choisit le navigateur par domaine et nettoie les URLs"),
        FlagshipCatalog.pdfStudioID: .init(name: "PDF Studio Pro", subtitle: "Fusion, découpe, compression DPI et chiffrement AES local", category: "Médias", tagline: "Fusionnez, découpez, compressez et protégez vos PDF"),
        FlagshipCatalog.mediaConvID: .init(name: "Médias et Archives", subtitle: "Conversion image/MP4, suppression EXIF et ZIP propres", category: "Médias", tagline: "Convertissez vos médias et créez des ZIP propres"),
        FlagshipCatalog.popActionsID: .init(name: "Actions Pop", subtitle: "Barre flottante sur sélection de texte, calcul et nettoyage URL", category: "Productivité", tagline: "Barre d'actions instantanée sur toute sélection"),
        FlagshipCatalog.voiceNoteID: .init(name: "Voix et Sous-titres", subtitle: "Dictée hors ligne, transcription audio et export SRT/VTT", category: "Médias", tagline: "Dictée sur appareil et sous-titres SRT/VTT"),
        FlagshipCatalog.dialogJumpID: .init(name: "Accès Rapide Dialogues", subtitle: "Favoris ⌘1-⌘9 dans Ouvrir/Enregistrer et saut Finder", category: "Productivité", tagline: "Raccourcis ⌘1-⌘9 dans les boîtes Ouvrir/Enregistrer")
    ]

    private static let ptBRModules: [String: LocalizedModulePack] = [
        FlagshipCatalog.mxMouseID: .init(name: "MX Mouse Pro", subtitle: "MX Master 3/3S HID++ 2.0 DPI, MagSpeed e gestos sem o Logi Options+", category: "Hardware", tagline: "Controle total do MX Master sem bloatware"),
        FlagshipCatalog.clipboardID: .init(name: "Área de Transferência Pro", subtitle: "Quadros multi-UTI, busca FTS5, Vision OCR e Pure Paste", category: "Produtividade", tagline: "Encontre na hora textos, imagens e cores copiados"),
        FlagshipCatalog.statsID: .init(name: "Monitor do Sistema Pro", subtitle: "Núcleos P/E, energia (W), temperatura, rede/SSD e privacidade", category: "Sistema", tagline: "CPU, memória, temperatura e energia em um relance"),
        FlagshipCatalog.cleanerID: .init(name: "Limpeza do Mac", subtitle: "Mapa de disco Sunburst, Sentinel da Lixeira, caches de dev e atualizações", category: "Sistema", tagline: "Visualize e recupere espaço em disco rapidamente"),
        FlagshipCatalog.captureID: .init(name: "Captura e OCR", subtitle: "Anotações com ScreenCaptureKit, Vision OCR e compressão automática", category: "Mídia", tagline: "Capture, anote, extraia texto e comprima"),
        FlagshipCatalog.shelfID: .init(name: "Notch e Prateleira", subtitle: "Prateleira ao agitar, HUD de mídia no notch, envio via LAN e barra de menus", category: "Produtividade", tagline: "Central de mídia no notch e prateleira de arquivos"),
        FlagshipCatalog.displayID: .init(name: "Monitor DDC Pro", subtitle: "Brilho DDC/CI real, RGB, HDR, ICC, restauração de fábrica e HiDPI", category: "Hardware", tagline: "Brilho DDC real, RGB, HDR, rotação e restauração"),
        FlagshipCatalog.audioID: .init(name: "Mixer de Áudio Pro", subtitle: "Volume por app com ProcessTap, equalizador de 10 bandas e trava do microfone AirPods", category: "Áudio", tagline: "Volume por app e equalizador de 10 bandas"),
        FlagshipCatalog.powerID: .init(name: "Guardião da Bateria", subtitle: "Fluxo de energia (W), limite de carga e bloqueio inteligente do repouso", category: "Hardware", tagline: "Limite de carga de 80% e bloqueio do repouso"),
        FlagshipCatalog.windowID: .init(name: "Gerenciador de Janelas", subtitle: "Encaixe nas bordas, 17 atalhos, alternador AltTab e layouts", category: "Janelas", tagline: "Encaixe janelas nas bordas e alterne apps ao vivo"),
        FlagshipCatalog.meetingID: .init(name: "Calendário e Foco", subtitle: "Mais de 50 serviços de reunião, alertas de 1 min, Pomodoro e sons DSP", category: "Colaboração", tagline: "Entre em reuniões com 1 clique e use o timer de foco"),
        FlagshipCatalog.inputID: .init(name: "Entrada e Ponteiro", subtitle: "Idioma do teclado por app/URL, indicador no cursor e rolagem com inércia", category: "Entrada", tagline: "Troca automática de teclado por app e rolagem precisa"),
        FlagshipCatalog.devportsID: .init(name: "Portas e Docker", subtitle: "Portas via libproc, contexto Git, Docker/OrbStack e serviços Brew", category: "Desenvolvimento", tagline: "Gerencie portas locais e contêineres Docker"),
        FlagshipCatalog.autoFolderID: .init(name: "Pastas Automáticas", subtitle: "Organização via FSEvents, renomeação em lote com regex e desfazer em 1 clique", category: "Produtividade", tagline: "Organize pastas e renomeie arquivos em lote"),
        FlagshipCatalog.expanderID: .init(name: "Expansor de Texto", subtitle: "Expansão instantânea, macros dinâmicas e compatibilidade com Espanso YAML", category: "Produtividade", tagline: "Transforme atalhos curtos em textos completos"),
        FlagshipCatalog.soulverID: .init(name: "Notas de Cálculo", subtitle: "Matemática em linguagem natural, variáveis, unidades, câmbio e datas", category: "Produtividade", tagline: "Cálculos em linguagem natural, unidades e câmbio"),
        FlagshipCatalog.presenterID: .init(name: "Estúdio de Apresentação", subtitle: "Escurecimento do fundo, HUD de atalhos e desenho na tela", category: "Mídia", tagline: "Reduza distrações, mostre atalhos e desenhe na tela"),
        FlagshipCatalog.wellnessID: .init(name: "Estúdio de Bem-estar", subtitle: "Espelho instantâneo na webcam, pausas 20-20-20 e som de teclado mecânico", category: "Colaboração", tagline: "Espelho rápido, pausas visuais e sons de teclado"),
        FlagshipCatalog.timeTrackID: .init(name: "Controle de Tempo", subtitle: "Registro de tempo, corte de inatividade, pontuação de foco e CSV", category: "Produtividade", tagline: "Registro automático e pontuação de foco"),
        FlagshipCatalog.netGuardID: .init(name: "NetGuard Pro", subtitle: "Conexões de saída, auditoria de assinaturas na inicialização e SNR do Wi-Fi", category: "Segurança", tagline: "Monitore conexões, itens de inicialização e Wi-Fi"),
        FlagshipCatalog.linkRouterID: .init(name: "Roteador de Links", subtitle: "Abre links conforme o domínio e remove mais de 30 rastreadores", category: "Produtividade", tagline: "Escolha o navegador por domínio e limpe URLs"),
        FlagshipCatalog.pdfStudioID: .init(name: "PDF Studio Pro", subtitle: "Una, divida, comprima por DPI e proteja com AES no próprio Mac", category: "Mídia", tagline: "Una, divida, comprima e proteja PDFs localmente"),
        FlagshipCatalog.mediaConvID: .init(name: "Mídia e Arquivos", subtitle: "Conversão de imagem/MP4, remoção de EXIF, ZIP limpo e ajustes do Mac", category: "Mídia", tagline: "Converta mídias, crie ZIPs limpos e ajuste o Mac"),
        FlagshipCatalog.popActionsID: .init(name: "Ações Pop", subtitle: "Barra flutuante na seleção de texto, cálculo rápido, limpeza de URL e TTS", category: "Produtividade", tagline: "Barra de ações em qualquer texto selecionado"),
        FlagshipCatalog.voiceNoteID: .init(name: "Voz e Legendas", subtitle: "Ditado offline, transcrição de áudio e exportação SRT/VTT", category: "Mídia", tagline: "Ditado no próprio Mac e legendas SRT/VTT"),
        FlagshipCatalog.dialogJumpID: .init(name: "Salto em Diálogos", subtitle: "Favoritos ⌘1-⌘9 em Abrir/Salvar e salto para o Finder", category: "Produtividade", tagline: "Acesse pastas favoritas ao abrir e salvar arquivos")
    ]

    private static let itModules: [String: LocalizedModulePack] = [
        FlagshipCatalog.mxMouseID: .init(name: "MX Mouse Pro", subtitle: "Controllo DPI, MagSpeed e gesti per MX Master 3/3S", category: "Hardware", tagline: "Controllo completo del mouse MX senza Logi Options+"),
        FlagshipCatalog.clipboardID: .init(name: "Appunti Pro", subtitle: "Cronologia multi-formato, ricerca FTS5, OCR Vision e Pure Paste", category: "Produttività", tagline: "Trova subito testi, immagini e colori copiati"),
        FlagshipCatalog.statsID: .init(name: "Monitor di sistema Pro", subtitle: "CPU, memoria, temperature, consumi, rete e SSD", category: "Sistema", tagline: "CPU, memoria, temperature e consumi a colpo d'occhio"),
        FlagshipCatalog.cleanerID: .init(name: "Pulizia Mac e mappa disco", subtitle: "Mappa visiva del disco, cestino e cache di sviluppo", category: "Sistema", tagline: "Visualizza e libera rapidamente lo spazio occupato"),
        FlagshipCatalog.captureID: .init(name: "Acquisizione e OCR", subtitle: "Acquisizione schermo, annotazioni, OCR Vision e compressione", category: "Media", tagline: "Acquisisci, annota, estrai testo e comprimi automaticamente"),
        FlagshipCatalog.shelfID: .init(name: "Mensola file e hub Notch", subtitle: "Mensola per file, hub multimediale Notch e condivisione LAN", category: "Produttività", tagline: "Hub multimediale nel Notch e mensola per trascinare file"),
        FlagshipCatalog.displayID: .init(name: "Display DDC Pro", subtitle: "Controllo luminosità, RGB, HDR, rotazione e ripristino", category: "Hardware", tagline: "Controlla luminosità, RGB e HDR del monitor esterno"),
        FlagshipCatalog.audioID: .init(name: "Mixer audio Pro", subtitle: "Volume per app, equalizzatore a 10 bande e protezione AirPods", category: "Audio", tagline: "Mixer del volume per app ed equalizzatore a 10 bande"),
        FlagshipCatalog.powerID: .init(name: "Batteria e alimentazione Pro", subtitle: "Limite di carica all'80% e mantenimento attivo", category: "Hardware", tagline: "Limite di carica all'80% e standby intelligente"),
        FlagshipCatalog.windowID: .init(name: "Gestione finestre", subtitle: "Affiancamento ai bordi, scorciatoie e cambio app in tempo reale", category: "Finestre", tagline: "Affianca le finestre trascinandole e cambia app al volo"),
        FlagshipCatalog.meetingID: .init(name: "Calendario, riunioni e concentrazione", subtitle: "Accesso alle riunioni con un clic e timer per concentrarsi", category: "Collaborazione", tagline: "Partecipa alle riunioni con un clic e usa il timer focus"),
        FlagshipCatalog.inputID: .init(name: "Input e precisione del mouse", subtitle: "Cambio automatico della lingua per app e scorrimento preciso", category: "Input", tagline: "Cambio automatico della lingua e indicatore del cursore"),
        FlagshipCatalog.devportsID: .init(name: "Porte locali e Docker", subtitle: "Gestione porte locali, contesto Git e container Docker", category: "Sviluppo", tagline: "Controlla subito server di sviluppo e container Docker"),
        FlagshipCatalog.autoFolderID: .init(name: "Cartelle automatiche e rinomina", subtitle: "Organizzazione automatica e rinomina in batch con espressioni regolari", category: "Produttività", tagline: "Organizza cartelle e rinomina file automaticamente"),
        FlagshipCatalog.expanderID: .init(name: "Espansione testo e snippet", subtitle: "Espandi abbreviazioni e macro dinamiche", category: "Produttività", tagline: "Espandi abbreviazioni in testi pronti da usare"),
        FlagshipCatalog.soulverID: .init(name: "Calcolatrice in linguaggio naturale", subtitle: "Calcoli, conversioni di unità e valute in forma di appunti", category: "Produttività", tagline: "Calcoli in linguaggio naturale, unità e valute"),
        FlagshipCatalog.presenterID: .init(name: "Presentazioni e concentrazione", subtitle: "Oscuramento dello sfondo, scorciatoie e annotazioni sullo schermo", category: "Media", tagline: "Oscura lo sfondo, mostra i tasti e disegna sullo schermo"),
        FlagshipCatalog.wellnessID: .init(name: "Benessere", subtitle: "Specchio webcam, pause per gli occhi e suoni di digitazione", category: "Collaborazione", tagline: "Specchio istantaneo, pause per gli occhi e suoni meccanici"),
        FlagshipCatalog.timeTrackID: .init(name: "Monitoraggio automatico del tempo", subtitle: "Tracciamento locale, esclusione inattività e punteggio focus", category: "Produttività", tagline: "Tracciamento automatico del tempo e punteggio di concentrazione"),
        FlagshipCatalog.netGuardID: .init(name: "Protezione rete e sicurezza", subtitle: "Connessioni in uscita, avvio automatico e diagnostica Wi-Fi", category: "Sicurezza", tagline: "Controlla connessioni, elementi di avvio e Wi-Fi"),
        FlagshipCatalog.linkRouterID: .init(name: "Router intelligente dei link", subtitle: "Instrada i link per dominio e rimuove i parametri di tracciamento", category: "Produttività", tagline: "Scegli il browser per dominio e rimuovi i tracker"),
        FlagshipCatalog.pdfStudioID: .init(name: "Studio PDF Pro", subtitle: "Unisci, dividi, comprimi e proteggi i PDF in locale", category: "Media", tagline: "Unisci, dividi, comprimi e proteggi i PDF sul dispositivo"),
        FlagshipCatalog.mediaConvID: .init(name: "Media e archivi", subtitle: "Converti immagini e video, crea ZIP puliti e ottimizza il Mac", category: "Media", tagline: "Converti file multimediali e crea archivi ZIP puliti"),
        FlagshipCatalog.popActionsID: .init(name: "Azioni rapide sul testo", subtitle: "Azioni rapide, calcoli e pulizia URL sul testo selezionato", category: "Produttività", tagline: "Barra di azioni istantanea su qualsiasi testo selezionato"),
        FlagshipCatalog.voiceNoteID: .init(name: "Voce e sottotitoli", subtitle: "Dettatura sul dispositivo e sottotitoli SRT/VTT", category: "Media", tagline: "Dettatura locale e sottotitoli SRT/VTT"),
        FlagshipCatalog.dialogJumpID: .init(name: "Salto rapido nelle finestre di dialogo", subtitle: "Scorciatoie ⌘1–⌘9 per le cartelle nei dialoghi Apri/Salva", category: "Produttività", tagline: "Salta rapidamente alle cartelle con ⌘1–⌘9")
    ]
}
