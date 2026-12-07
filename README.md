<div align="center">

<img src="WentToSchool/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="上了个学 App Icon" width="112" height="112" style="border-radius: 24px;" />

# 上了个学 · WentToSchool (iOS)

**专为广西制造工程职业技术学院打造的纯原生 Swift iOS 校园客户端**

课表 · 学业成绩 · 考试安排 · 校园热水（洗刷刷）—— 零第三方依赖，一款应用搞定在校日常。

[![Platform](https://img.shields.io/badge/Platform-iOS%2017%2B-111111?style=flat-square&logo=apple)](https://developer.apple.com/ios/)
[![Swift](https://img.shields.io/badge/Swift-5.0-F05138?style=flat-square&logo=swift&logoColor=white)](https://www.swift.org/)
[![SwiftUI](https://img.shields.io/badge/UI-SwiftUI-0A84FF?style=flat-square)](https://developer.apple.com/xcode/swiftui/)
[![Release](https://img.shields.io/github/v/release/TTanDev/went-to-school-ios?style=flat-square&label=Version&color=2EA043)](https://github.com/TTanDev/went-to-school-ios/releases/latest)
[![Android 版](https://img.shields.io/badge/Android%20版-went--to--school--android-3DDC84?style=flat-square&logo=android&logoColor=white)](https://github.com/TTanDev/went-to-school-android)

[为什么做它](#-为什么做它) · [核心功能](#-核心功能) · [架构与源码地图](#-架构与源码地图) · [隐私与数据存储](#-隐私与数据存储) · [安装与构建](#-安装与构建) · [常见问题](#-常见问题) · [致谢与声明](#-致谢与声明)

</div>

> 🤖 **正在使用 Android 手机？** 本项目同时提供原生 Kotlin Android 版本：[**`TTanDev/went-to-school-android`**](https://github.com/TTanDev/went-to-school-android)

---

## 🎯 为什么做它

市面上的通用校园 App 往往广告繁杂、需要经过第三方服务器中转教务账号，或对本校教务与水控环境适配不到位。**上了个学** 专门针对 **广西制造工程职业技术学院** 的真实校园场景打造：

| 痛点 | 上了个学的解法 |
| :--- | :--- |
| 教务网页手机端难用、每次查课/查成绩/查考试都要重登 | 纯 Swift 直连本校青果教务（`jwxt.gxzzzy.cn`），一次登录态复用于**课表 + 成绩 + 考试安排** |
| 通用课表时间对不上、成绩绩点算不准 | 内置本校作息时间（40 分钟每节、大小课间自动对齐）；成绩严格采信教务官方「合计」行口径，兼容 GBK 与数字/等级双形态 |
| 查课表和洗澡要切两个 App，蓝牙后台乱扫耗电 | 将「洗刷刷」收纳进**生活**页大菜单，采用**按需蓝牙扫描**——单纯看课表绝不初始化蓝牙，仅进入「使用设备」或手动刷新时扫描 |
| 界面割裂、系统能力利用不足 | 全应用零第三方依赖，采用纯原生 SwiftUI、桌面小组件、锁屏实时活动与灵动岛统一交互 |

---

## ✨ 核心功能

### 📅 课表（首页）
- **周视图网格**：打开 App 直达课表，支持横向分页切周、顶部胶囊快速跳周、今日列高亮与课程详情抽屉。
- **变更对比与静默刷新**：对比已读基线，逐条列出新增/减少的课程时段；支持开启启动静默刷新。
- **第一周周一校准**：按学年学期自动推算开学周一，也支持日历手动校准与一键恢复自动识别。

### 🎓 学业成绩（生活 → 学业服务）
- **一次拉取全量缓存**：固定拉取「入学以来」全部学期有效成绩，离线可随时查看。
- **官方口径总览**：直接展示教务系统统计表「合计」行的平均学分绩点（GPA）、加权平均成绩、已获学分与修读课程数。
- **多维本地筛选**：支持按学期、课程类别（公共课 / 专业课 / 必修 / 选修）、仅看不及格筛选，支持排序、关键词搜索与 13 项完整课程详情。

### 📝 考试安排（生活 → 学业服务）
- **三级联动同步**：自动拉取已发布考试的学期列表（默认选中最新学期，支持切换历史学期）→ 遍历该学期全部考试轮次 → 解析考场明细。
- **待考置顶与倒计时**：合并所有轮次并按开考时间升序排列，待考课程置顶显示「今天 / 明天 / N 天后」倒计时，已结束课程自动归入下方分区。
- **细节打磨**：自动去重「校区·楼栋·房间」三段地点、处理 `**` 脱敏座位号为「未公布」、时间格式异常时保留原文不丢行，并缓存原始 HTML 便于排查改版。

### 🚿 洗刷刷（生活页大菜单）
- **聚合总览与消费趋势**：在「生活」页直接查看账户余额、消费趋势（近 7 天 / 本月，柱形图 / 折线图切换）及正在用水时的恢复横幅。
- **使用设备（二级页）**：进入页面时主动扫描附近蓝牙水表（5 秒自动停止并按信号强度排序），支持收藏常用设备、扫码绑定、云端/蓝牙双通道开阀与订单恢复。
- **消费账单（二级页）**：查看近期消费明细、账单详情与未支付账单补扣；用水期间结合近 30 天有效账单实时展示预估扣费。
- **通知与灵动岛**：支持用水状态通知、锁屏实时活动与灵动岛计时。

### 🧩 桌面小组件 & 👤 我的
- **合并小组件扩展（`WentToSchoolWidgets`）**：同时提供 **2×2 课程表小组件**（智能切换 / 下一节 / 今日全部，23:00 后自动预告明日课程）与 **洗刷刷小组件**。
- **双账号独立管理**：教务系统与趣智校园账号互不阻塞，均在「我的」页独立登录/退出；更换手机号与修改密码均采用纯原生 `Form` 弹窗。
- **详细设置与精简日志**：外观主题、通知灵动岛、小组件设置收纳进「详细设置」二级页；运行日志仅保留关键链路与异常记录，支持脱敏导出（`.wtslog` / `.txt` / 剪贴板）。

---

## 🗺️ 架构与源码地图

```mermaid
flowchart LR
    App["WentToSchoolApp\n(MainRootView · 3 Tabs)"]
    App --> T1["Tab 1 · 课表\nTimetableView"]
    App --> T2["Tab 2 · 生活\nLifeView"]
    App --> T3["Tab 3 · 我的\nMineView + DetailedSettings"]

    T2 --> Wash["洗刷刷\nShowerDevicesView / ShowerBillsView"]
    T2 --> Grades["学业成绩\nGradesView"]
    T2 --> Exams["考试安排\nExamsView"]

    T1 & Grades & Exams --> Academic["Academic 层\nJwxtClient (共享会话)\nJwxtParser / GradesParser / ExamsParser"]
    Wash --> Shower["Shower 层\nBLEScanner (按需扫描) · ShowerFlow\nApiClient · AppDataStore"]

    Academic -. Keychain .-> Widgets["WentToSchoolWidgets\n课程表小组件 + 洗刷刷小组件 + 灵动岛"]
    Shower -. App Group .-> Widgets
```

| 目录 | 职责 |
| :--- | :--- |
| `WentToSchool/App/` | 应用入口 `WentToSchoolApp` 与根容器 `MainRootView`（统一主题、全屏用水覆盖层、小组件/通知路由） |
| `WentToSchool/Academic/` | 本校教务直连客户端 `JwxtClient`（DES+MD5 认证与共享 Cookie 会话）、课表/成绩/考试三大独立解析器及 `AppModel` |
| `WentToSchool/Shower/` | 趣智校园业务层（按需 `BLEScanner`、`ShowerFlow`、云端/蓝牙控制、账单结算、脱敏日志 `AppLog`、原生账号弹窗） |
| `WentToSchool/Views/` | 纯原生 SwiftUI 页面：`TimetableView`、`LifeView`、`GradesView`、`ExamsView`、`ShowerDevicesView`、`ShowerBillsView`、`MineView` |
| `WentToSchool/Shared/` | 主 App 与小组件扩展共享的模型（作息表、课表快照、洗刷刷快照、灵动岛 `ActivityAttributes`） |
| `WidgetExtension/` | 合并后的 `WidgetBundle`（课程表小组件 + 洗刷刷小组件 + 洗澡灵动岛） |
| `Tests/` | 脱离模拟器的纯 Swift 解析器单元测试（成绩解析器 + 考试安排解析器） |

---

## 🔒 隐私与数据存储

| 数据类型 | 存储位置 | 说明 |
| :--- | :--- | :--- |
| 教务系统学号/密码、趣智校园凭证 | **iOS Keychain** | 仅保存在本机钥匙串，直连教务/趣智官方接口，不经过任何第三方中转 |
| 课表、学业成绩、考试安排、偏好设置 | **UserDefaults** | 本地缓存，退出教务账号时自动清空 |
| 课表小组件快照 | **共享 Keychain Access Group** | 主 App 写入、小组件扩展只读 |
| 洗刷刷小组件快照与状态 | **App Group 共享容器** | `group.com.hualala.wenttoschool` |
| 运行日志 | **沙盒 Documents** | 自动脱敏手机号、Token、签名与密码，上限 8 MB 滚动裁剪 |

---

## 📥 安装与构建

### 方式一：下载 Release IPA 自签安装

1. 前往 [**Releases**](https://github.com/TTanDev/went-to-school-ios/releases/latest) 下载最新的 `WentToSchool-x.x.x.ipa`（未签名 Release 包）。
2. 使用 SideStore / AltStore / Sideloadly / Xcode 等工具完成签名与安装。
3. 如需使用桌面小组件与灵动岛，请确保同时为主 App 与 `WentToSchoolWidgets` 扩展正确签名并保留共享权限。

### 方式二：从源码编译（Xcode 16+ / iOS 17+）

工程使用 [XcodeGen](project.yml) 管理，零第三方依赖：

```bash
git clone https://github.com/TTanDev/went-to-school-ios.git
cd went-to-school-ios
brew install xcodegen
xcodegen generate
open WentToSchool.xcodeproj
```

在 Xcode 中为 `WentToSchool` 与 `WentToSchoolWidgets` 选择你的 Apple Developer Team，连接 iPhone 即可真机运行。

<details>
<summary>运行本地解析器单元测试（无需启动模拟器）</summary>

```bash
# 学业成绩解析器单测
swiftc -parse-as-library \
  WentToSchool/Academic/GradeModels.swift \
  WentToSchool/Academic/JwxtGradesParser.swift \
  Tests/GradesParserTests.swift \
  -o /tmp/grades_parser_test && /tmp/grades_parser_test

# 考试安排解析器单测
swiftc -parse-as-library \
  WentToSchool/Academic/GradeModels.swift \
  WentToSchool/Academic/JwxtGradesParser.swift \
  WentToSchool/Academic/ExamModels.swift \
  WentToSchool/Academic/JwxtExamsParser.swift \
  Tests/ExamsParserTests.swift \
  -o /tmp/exams_parser_test && /tmp/exams_parser_test
```

</details>

---

## ❓ 常见问题

<details>
<summary><strong>为什么考试安排里看不到当前学期？</strong></summary>

教务系统的学期下拉接口只返回**已经发布过考试安排**的学期。若本学期尚未排考，应用会自动展示最近一个已发布的学期，不会自行拼造无效学期码。

</details>

<details>
<summary><strong>为什么考试座位号显示「未公布」？</strong></summary>

本校教务系统在接口层已将座位号统一脱敏为 `**`，无法还原，应用会如实展示为「未公布」。

</details>

<details>
<summary><strong>蓝牙水表怎么连接？会不会后台一直开蓝牙耗电？</strong></summary>

不会。App 启动及查看课表/成绩时完全不初始化蓝牙；只有进入「生活 → 洗刷刷 → 使用设备」时才会主动扫描 5 秒并自动停止。首次开启蓝牙水表时，云端返回离线后在弹窗中点击「蓝牙开启」，后续该设备会自动记忆并直连蓝牙。

</details>

---

## 🙏 致谢与声明

- 校园洗浴模块「洗刷刷」的实现参考并致谢开源项目 [**`yehu-imei/linyu`**](https://github.com/yehu-imei/linyu) 与 [**`yehu-imei/linyu-ios`**](https://github.com/yehu-imei/linyu-ios)（MIT License），衷心感谢上游作者的开源贡献。
- Android 原生版本：[**`TTanDev/went-to-school-android`**](https://github.com/TTanDev/went-to-school-android)。
- 本项目为学生自用第三方客户端，与广西制造工程职业技术学院官方及趣智校园官方无任何隶属关系。

<div align="right">

[⬆ 回到顶部](#上了个学--wenttoschool-ios)

</div>
