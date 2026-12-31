# Changelog (Developer)

## v1.8.0 (build 19) - 2026-12-31
- **历史课表**: 新增 `HistoryTimetable` 模型与 `JwxtClient.fetchHistoryTerms` / `fetchHistoryTimetable`（学期列表复用 `getDropLists` `Ms_COMMON_FBXNXQ`，按 `xn/xq` Base64 参数请求 `wsxk.xskcb10319.jsp`）；新增 `HistoryTimetableView`（生活 → 学业服务 → 历史课表），支持学期菜单、只读课表、左右滑周与课表式周次浮窗、当前周/选中周高亮、只读课程详情；历史学期与各学期课表通过 `Store` 新增 Key 持久缓存，登录期间保留，退出登录/重新登录清空，且不参与任何手动/静默刷新状态机；`CoursePalette` 新增按 `[ClassSlot]` 初始化。
- **查空教室**: 接入教务「公共查询 → 分教室查看空闲周次/节次」接口：`Ms_KBBP_FBXQLLJXAP` / `MsSchoolArea` / `MsSchoolArea_LF` / `MsSchoolArea_LF_JS` 下拉，POST `kbbp/dykb.fjsickkxzcjc_data.jsp`，`EmptyClassroomParser` 按 `background-color:red` 解析占用节次；`EmptyClassroomRoomNameParser` 适配标准房号、`—/ - 子号`、全角括号子号、括号备注及无数字场地名，剔除楼房与人数并按楼层 + 主房号 + 子号排序；`EmptyClassroomView` 提供校区/楼房选择（楼房默认「请选择楼房」）、`FloorRoomGridLayout` 楼层从高到低且楼层内从左下至右上自动换行、教室格子居中显示房号+房名、点击教室直接查询（无查询按钮、不默认选教室）、空数据 Toast、结果固定占位、周次自动定位当前周、左右滑周、悬浮 `WeekBubbleMenu`、当前周高亮与当天星期蓝字高亮（仅当前周）。
- **课程备注保存修复**: 修复详细设置课表页 `CourseCustomizationSheet` 点击完成后课名/教室备注需第二次打开并完成才生效的问题（移除 `pendingAliasSave` 与 `onDismiss` 延迟提交，改为完成时直接提交、下滑关闭 `onDisappear` 兜底，`didCommitAliases` 防重复提交）。
- **版本号**: 1.8.0 (build 19)。

## v1.7.1 (build 18) - 2026-12-30
- **课表网格点击与课程详情修复**: 修复 `TimetableView.dayColumn` 点击命中区域偏移导致部分格子点击无反应或打开其他课程的问题（列容器补齐完整高度、色块改用 `.position` 定位并提前设置 `contentShape`/手势）；`CourseDetailSheet` 改为接收自定义 `displayName` 与 `displayRoom`，导航标题与地点正确显示课名备注和教室备注；修复课程详情抽屉关闭后立即点击下一格偶发变全屏的问题（固定 `.medium` detent、移除 detent 状态重置、旧抽屉完全关闭后再通过 `pendingSelection` 呈现新抽屉）。
- **教务刷新与我的页卡片**: 「课表与教务」卡片改为始终显示，未同步时占位显示「本学期 / 上次更新：未同步」，未登录点击刷新直接打开教务登录；修复手动刷新结果 Alert 确认后变化详情抽屉被立即关闭的竞态（等待 Alert 收起后再呈现抽屉）；刷新中整行切换为「正在同步教务数据」/「正在后台更新」、整行 `.opacity(0.45)` 并禁用点击；移除手动刷新完成后的冗余顶部 Toast。
- **详细设置文案颜色修复**: `DetailedSettingsView`「第一周周一」左侧标题改回 `Color.primary`，仅图标保留强调色。

## v1.7.0 (build 17) - 2026-12-29
- **课程外观自定义**: 新增 `CourseCustomization` / `CourseCustomizationStore`（按原始课名持久化颜色、课名备注、按原教室分别设置的 `roomAliases`，兼容旧版单教室 `roomName` 迁移）；新增「我的 → 详细设置 → 外观与个性化 → 课表」`CourseAppearanceView` 与分页半屏弹窗 `CourseCustomizationSheet`（原生 segmented「备注 / 颜色」，底部「圆盘调色器 / 格子调色器」，HSV 圆盘与 7×7 网格；弹窗高度随内容与教室数量自适应，内容超出可用高度时启用内部滚动）。课表 `TimetableView` 与桌面小组件快照同步应用自定义颜色、课名与教室备注，浅色自定义配色自动切换深色文字。
- **我的页统一注册表与全页搜索**: 将详细设置、账号管理、学生等级卡、小组件、帮助、联系与关于等页面/行抽象为 `DetailedSettingsRegistry`、`MinePageRegistry`、`AccountRegistry`、`LevelCardRegistry`、`WidgetRegistry`、`HelpRegistry`、`ContactRegistry`、`AboutRegistry`，搜索索引 `MineSearchRegistry` 由注册表统一生成并覆盖整个「我的」页；页面标题、图标、路由与搜索锚点复用同一数据源。
- **快递取件快捷指令**: 新增 `ExpressPickupShortcutPage`（4 步分页图文教程，使用 `ShortcutGuideStep1`~`ShortcutGuideStep4` 资源）与设置页入口；移除拼多多取件小组件（`WtsPddParcel`）及相关 `WtsWidgetKind` 定义、样式与小组件配置。
- **洗刷刷余额登录后立即刷新**: 修复旧版遗留问题：初次登录或被挤下线重新登录后，生活页洗刷刷卡片余额不会立即刷新，需进入设备页或下拉刷新才会更新；`startShowerServices(refreshBalancesImmediately:)` 在登录/重登分支立即拉取最新钱包余额并刷新账单，冷启动保持统一静默刷新节流。
- **弹窗交互修复**: 修复旧版半屏弹窗关闭后立即重新打开偶发变全屏的问题（`CourseAppearanceTarget` / `WidgetEditorTarget` / 成绩 / 考试 / 刷新差异 / 电量等弹窗使用唯一标识并重置 detent）；修复旧版许多半屏弹窗行点击空白区域无效的问题，相关行统一扩展全宽 `contentShape` 与可点击区域。
- **刷新提示与日志确认**: 成绩、考试、账单、设备重扫、宿舍电费、生活页下拉刷新等补充统一 Toast 提示；运行日志「清空」改为先弹二次确认 Alert，避免误删。

## v1.6.3 (build 16) - 2026-12-26
- **节日提醒（8 个节日）**: 新增 `Shared/FestivalCalendar.swift`（2024–2060 日期表：春节/元宵/端午/中秋取自系统中国历且闰月不计入，清明/冬至按太阳视黄经 15°/270° 的交节时刻落在北京时间哪一天，已用高精度星历逐年复核）与 `Views/GreetingPrompt.swift`（`GreetingPromptCenter` 统一状态机 + `GreetingCardModal` 通用弹窗）。节日无需登录、按「节日 + 自然年」弹出即记已读；生日祝福逻辑原样保留（学号 + 自然年、关闭时记已读、2/29 补 2/28）；同一天同时命中时生日优先，关闭后再判定一次。节日卡按 9:16 全幅 312×555，文案一句一行并保留「— 上了个学 App」落款；8 张底图压缩为 JPEG（935×1665，合计约 3 MB）。
- **抠图模型随包内置并量化**: MobileSAM CoreML 模型（`mobile_sam_encoder.mlmodelc` / `mobile_sam_decoder.mlmodelc` / `mobile_sam_prompt_encoder_weights.json`）内置于 `WentToSchool/Resources/MobileSAM/`；移除 OSS + GitHub 下载流程、纯 Swift ZIP 解压器与下载阶段视图，设置页「清除本地抠图模型」入口一并移除；`MobileSAMModel.removeLegacyDownloadedModel()` 在 App 启动时清理旧版从云端拉取的 `Application Support/MobileSAM` 与 staging 残留目录。
- **CoreML 模型 int8 量化**: 用 coremltools `linear_quantize_weights` 对 encoder / decoder 做 int8 per_channel 对称量化（编译后 13.9+10.2 MB → 7.0+5.1 MB，共省约 12 MB）；macOS CPU 校验 encoder cos 0.9993、全链路 mask IoU 0.9973–0.9998。6-bit 调色板量化因 `per_grouped_channel` 需 iOS 18（当前部署目标 iOS 17）且 `per_tensor` 精度明显下降（cos 0.957、IoU 0.970）而放弃。

- **图片资源压缩**: 8 张节日底图重压 JPEG q80（3.17 MB → 约 1.1 MB）、生日底图 q80（0.38 MB → 33 KB）、AppLogo 1024 PNG 改为 512 JPEG（1.04 MB → 30 KB），`Assets.car` 6.6 MB → 约 3.4 MB，Release IPA 约 20.4 MB → 约 17 MB。
- **抠图页支持跳过**: 裁选后在「智能抠图」右侧新增「跳过」按钮，点击弹出原生 SwiftUI `.alert` 二次确认（「跳过抠图直接应用的效果会很差，是否确认跳过」），确认后直接应用裁选原图（单图 PNG / 动图 GIF）；模型加载或处理中底部按钮降透明度变暗提示。

## v1.6.2 (build 15) - 2026-12-23
- **3D Student Level Card & Custom Avatar Cutout**:
  - Added JWXT `STU_BaseInfoAction.do?hidOption=InitData&menucode_current=` GBK/XML parser for `<bdtime>` (enrollment date), `<xb>` (gender), and `<csrq>` (birthday).
  - Added 3D metallic `StudentLevelCardView` (Lv1 Silver / Lv2 Light Gold / Lv3 Deep Gold) in `MineView` (`Section header` to avoid `List` cell clipping) with `CMMotionManager` gyroscope 3D tilt, dynamic metallic sheen, semester week progress bar, and standalone 3D gender-matched avatars.
  - Added Level-3 `StudentLevelCardSettingsView` (`我的 → 详细设置 → 外观与个性化 → 学生等级卡`) with visibility toggle, live 3D preview, custom static/animated GIF avatar hot-swap (`StudentCardAvatarStore` + `ImageIO` animated `UIImageView`), confirmation dialogs for reset/model-clear, freeform corner/edge drag cropper (`FreeformCropCanvas`), alpha-channel inspection, and on-device **MobileSAM CoreML** (`MobileSAMCutout.swift`, pure-Swift `Compression` ZIP extractor, OSS + GitHub fallback download, smart one-tap cutout + expandable fine-tune point prompts + frame-by-frame transparent GIF synthesis).
- **Birthday Greeting Surprise Modal**: Added `BirthdayGreetingModal` + `BirthdayPromptCenter` with custom generated card background (`BirthdayCardBg`), per-`(studentNo, year)` read state, and automatic trigger on the student's birthday (including right after JWXT login).
- **Mine Settings Search**: Added single-capsule horizontally expanding search bar (`mineHeaderBar`) in `MineView` with pre-mounted opaque overlay, staggered keyboard timing, history with move-to-top, fuzzy + exact blue character highlighting, 1.5s center-scroll highlight, and auto-expanding disclosure sections.
- **About, History & Privacy**: Added「功能介绍」(GitHub Releases history capped at current version),「为 App 点颗星」, formal 4-section「隐私说明」, and converted Ecard「查询方式」to a standard pushed Level-3 view.
- **Dark & Tinted App Icons**: Added `AppIcon-Dark.png` and `AppIcon-Tinted.png` to `AppIcon.appiconset/Contents.json`.
- **Upstream `yehu-imei/linyu` (`v3.2.2`) Port**: Synced cloud water-meter stability fixes (`ShowerFlow` / `Quzhi` error handling and Bluetooth rate-order guards).
- **Navigation Fix**: Fixed interactive pop back-button left-shift on Level-2 pages by keeping standard navigation bar layout.

## v1.6.1 (build 14) - 2026-12-21
- **4×2 Medium Course Widget (`KcbMediumWidget`)**: Added `.systemMedium` timetable widget (`今日课表(中)`) in `CourseWidget.swift` & `WentToSchoolWidgets`, showing all courses of the day (up to 5) in equal-height frosted cards with 23:00 switch to tomorrow and centered `第 x/y 周` footer; renamed small course widget to `今日课表(小)` and persisted `totalWeeks` in `CourseWidgetSnapshot`.
- **Widget Customization & Style Store**: Added `WtsWidgetKind`, `WidgetCustomStyle`, `WidgetStyleStore`, and `WidgetCustomBackgroundView` in `CourseWidgetSnapshot.swift` backed by App Group `group.com.hualala.wenttoschool/WidgetStyles/`, supporting per-widget compressed JPEG custom backgrounds and hex text color overrides across all 6 widgets (`CourseWidget.swift`, `ElectricityWidget.swift`, `ShowerWidgets.swift`).
- **Widget Settings & Native `UIScrollView` Cropper**: Added `WidgetSettingsView` under「我的 → 详细设置 → 外观与个性化 → 小组件」with live `WidgetCenter.shared.getCurrentConfigurations` status, half-sheet editor (`WidgetStyleEditorView`) with smooth `.presentationDetents` expansion into a native `UIScrollView` focal-point zoom/drag cropper (`1:1` for 2×2, `2.12:1` for 4×2) and preset + system `ColorPicker` text color controls.
- **First-Time Widget Guide Sheet**: Added `WidgetGuideStore` & `WidgetGuideSheet` (`.presentationDetents([.medium])`, 3 privacy-safe placeholder cards, `去添加` deep-nav via `MineDestination`, `不再提示` permanent flag, 168-hour snooze cooldown on dismiss, and active-dialog/shower conflict guard in `MainRootView.swift`).
- **Navigation & Header Polish**: Restored `.navigationTitle("我的")` / `"生活"` with `.toolbar(.hidden, for: .navigationBar)` and tight `8pt` top `contentMargins` in `MineView.swift` & `LifeView.swift`, fixing long-press back-button route history showing the greeting string.

## v1.6.0 (build 13) - 2026-12-20
- **96-Particle Login Orbital Animation**: Ported deterministic 96-particle physics & repulsion engine (based on `ngocdevv/icloud-sign-in-animation`, MIT) via 120Hz `CADisplayLink` + Core Graphics in `JwxtLoginView.swift`, with 3.2s minimum duration, keyboard pre-dismiss (`160ms`), inward success shrink, and dedicated service badge themes across JWXT (`.academic`), Quzhi (`.quzhi`), and Ecard login query (`.ecard`).
- **JWXT Remember Password**: Added independent `jwxt_remembered_user` / `jwxt_remembered_pass` Keychain entries in `AcademicStore.swift` that persist across `logout()` and auto-fill `JwxtLoginView`.
- **Personalized Greeting Title**: Added `StudentGreeting.swift` (80+ Chinese compound surnames, ethnic dot-separated names, 5 exact time bands including `00:00–06:00 祝你有个好梦`), mapped directly to `MineView` `.navigationTitle` via `CompactLargeTitleConfigurator` (`22pt Bold`) with `12pt` top list margin.
- **Pinduoduo Parcel 2×2 Widget**: Added `PddParcelWidget` (`.systemSmall`) + `OpenPddParcelIntent` (`openAppWhenRun = true`) in `ShowerWidgets.swift` for dual left/right interactive relay to Pinduoduo ID code & parcel list, plus `pinduoduo` in `LSApplicationQueriesSchemes`.
- **About & Privacy Consolidation**: Renamed「版本」→「关于上了个学」, added dedicated `PrivacyNoticeView`, and removed inline Keychain/storage disclaimers from login views.
- **Codebase Hygiene**: Standardized comments across 41 Swift files and added `*.command` to `.gitignore`.

## v1.5.0 (build 12) - 2026-12-14
- **Quzhi API Compatibility**: Updated `Session.authFields` / `AuthService` to `phoneSystem=ios` & `version=6.5.34` and added official iOS `User-Agent` header in `ApiClient.applyCommonHeaders`, resolving server rejection (`系统版本错误,请更新到最新版本`).
- **ShowerFlow Session & Diagnostics**:
  - Added `ShowerFlow.resetForCurrentSession()` called in `MainRootView.startShowerServices()` so `SessionWorkScope` is rebuilt after logout/kick-out re-login.
  - Switched `bluetoothRateOrder` decoding to `ApiClient.decodeShell`, logging exact `errorCode`/`displayMessage` and exposing server rejection messages (`errorKind = .serverRejected`).
  - Reduced `BleSession.connect` default timeout from 15s to 8s.
- **Instant Kick-Out Detection**: Trigger `Session.shared.kickOut` immediately in `ApiClient.decodeShell` on `errorCode == 8` / session-expired messages, and invoke `KickWatch.probeNow()` on foreground resume.
- **Electricity Public Gateway**: Switched `PublicElectricityClient.portListURL` from OSS `port.json` to gateway `https://cxwg.ttan.xin/port` with 15s `EndpointListCache` (bypassed on node fallback) and HTTP 2xx validation.
- **Widget Deep Links & Life Scroll Anchor**:
  - Added `wenttoschool-widget://timetable`, `wenttoschool-widget://life#electricity`, `wenttoschool-widget://shower-devices`, `wenttoschool-widget://shower-bills` handling in `WidgetBridge` & `MainRootView`.
  - Wrapped `LifeView` `List` in `ScrollViewReader` with `.id("electricity")` for smooth animated anchor scrolling.
- **UI Polish**: Fixed `MineView`「课表与教务」first-row `Label` separator leading alignment via `.alignmentGuide(.listRowSeparatorLeading)`.

## v1.4.1 (build 11) - 2026-12-13
- **Widgets**: Added 2×2 `ElectricityWidget` (6-hour refresh schedule at 00/06/12/18 with race deduplication against app foreground refresh) and rewritten `ShowerCompactWidget` / `ShowerMultiWidget` (switching middle tab to balance, full floor+room bill display, and direct valve-start deep link).
- **7-Day Electricity Trend**: Removed history wipe on logout; persisted per-room electricity readings keyed by dorm room and added collapsible 7-day line chart in `LifeView`.
- **Spending Trend**: Moved Quzhi spending trend into a collapsible disclosure section in `LifeView` and filtered abnormal outliers from per-session average calculation.
- **Unified Toast & Logs**: Added shared `AppToastCenter` + `WtsToast` (`.drawingGroup()`, flat light/dark pill without blur shadow); simplified log export to direct `.wtslog` share sheet; fixed spurious `/settlement/campus/userInfo`「无效支付配置」warning.
- **Silent Refresh**: Enabled dorm electricity silent refresh by default in login mode.

## v1.4.0 (build 10) - 2026-12-12
- **Public Electricity Query**: Added login-free public electricity query mode in `EcardStore` / `EcardLoginView` with delta comparison against previous reading.
- **Unified Silent Refresh**: Consolidated foreground silent refresh settings for timetable, Quzhi balance, and dorm electricity; version page auto-refreshes latest release info on appear.
- **BLE Stability**: Fixed BLE valve-close cleanup, order recovery, and peripheral scan discovery.

## v1.3.2 (build 9) - 2026-12-10
- **Dorm Electricity Silent Refresh**: Connected dorm electricity query to the unified foreground silent refresh channel.

## v1.3.1 (build 8) - 2026-12-09
- **Electricity Card**: Displayed actual dorm room number on the Life electricity card.
- **Docs**: Added Gitee mirror links alongside GitHub in `README.md`.

## v1.3.0 (build 7) - 2026-12-08
- **Dormitory Electricity Query**: Added pure-code `EcardClient` / `EcardStore` / `EcardLoginView` for read-only dorm electricity balance lookup and in-app password reset WebView.
- **UI & Login**: Aligned timetable top header, removed redundant security settings, and added clickable `xiquer://` password reset hint in JWXT login.

## v1.2.0 (build 6) - 2026-12-08
- **Update Monitor**: Added `AppUpdateMonitor` foreground silent update check (15-minute throttle) with GitHub Releases notification and JWXT login hint.

## v1.1.3 (build 5) - 2026-12-07
- **Bills Cleanup**: Removed redundant spending trend card inside `ShowerBillsView` and updated `README.md`.

## v1.1.2 (build 4) - 2026-12-07
- **Balance Speed & Mine Layout**: Optimized Quzhi balance loading latency and reorganized `MineView` settings hierarchy.

## v1.1.1 (build 3) - 2026-12-07
- **UI Fixes**: Removed custom background option; polished toast icon, Live Activity return flow, Mine layout, and log viewer dark mode.

## v1.1.0 (build 2) - 2026-12-06
- **Exam Schedule**: Added exam schedule query (`JwxtClient` + `ExamsView`) and updated `README.md`.

## v1.0.0 (build 1) - 2026-12-06
- **Initial Release**: Launched「上了个学」iOS native app with JWXT timetable & grades sync, Course WidgetKit widget, Quzhi BLE/4G shower control, Live Activity / Dynamic Island, spending analytics, and local log viewer.
