# Changelog (Developer)

## v1.5.0 (build 12) - 2026-12-14
- **Quzhi API Compatibility**: Updated `Session.authFields` / `AuthService` to `phoneSystem=ios` & `version=6.5.34` and added official iOS `User-Agent` header in `ApiClient.applyCommonHeaders`, resolving server rejection (`系统版本错误,请更新到最新版本`).
- **ShowerFlow Session & Diagnostics**:
  - Added `ShowerFlow.resetForCurrentSession()` called in `MainRootView.startShowerServices()` so `SessionWorkScope` is rebuilt after logout/kick-out re-login (fixes silent no-op when starting valve without restarting the app).
  - Switched `bluetoothRateOrder` decoding to `ApiClient.decodeShell`, logging exact `errorCode`/`displayMessage` and exposing server rejection messages (`errorKind = .serverRejected`).
  - Reduced `BleSession.connect` default timeout from 15s to 8s.
- **Instant Kick-Out Detection**: Trigger `Session.shared.kickOut` immediately in `ApiClient.decodeShell` on `errorCode == 8` / session-expired messages, and invoke `KickWatch.probeNow()` on foreground resume.
- **Electricity Public Gateway**: Switched `PublicElectricityClient.portListURL` from OSS `port.json` to gateway `https://cxwg.ttan.xin/port` with 15s `EndpointListCache` (bypassed on node fallback) and HTTP 2xx validation.
- **Widget Deep Links & Life Scroll Anchor**:
  - Added `wenttoschool-widget://timetable`, `wenttoschool-widget://life#electricity`, `wenttoschool-widget://shower-devices`, `wenttoschool-widget://shower-bills` handling in `WidgetBridge` & `MainRootView` (independent of Quzhi login state).
  - Wrapped `LifeView` `List` in `ScrollViewReader` with `.id("electricity")` for smooth animated anchor scrolling.
- **UI Polish**: Fixed `MineView`「课表与教务」first-row `Label` separator leading alignment via `.alignmentGuide(.listRowSeparatorLeading)`.
