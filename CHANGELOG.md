# Changelog (Developer)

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
