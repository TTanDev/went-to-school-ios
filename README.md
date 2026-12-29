<div align="center">

<img src="WentToSchool/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="上了个学 App Icon" width="112" height="112" style="border-radius: 24px;" />

# 上了个学 · WentToSchool (iOS)

**专为广西制造工程职业技术学院打造的纯原生校园课表与趣智校园第三方客户端**

直连教务自动更新课表 · 桌面课表小组件 · 成绩与考试查询 · 无广告集成「洗刷刷」趣智校园第三方客户端，零第三方依赖。

[![Platform](https://img.shields.io/badge/Platform-iOS%2017%2B-111111?style=flat-square&logo=apple)](https://developer.apple.com/ios/)
[![Swift](https://img.shields.io/badge/Swift-5.0-F05138?style=flat-square&logo=swift&logoColor=white)](https://www.swift.org/)
[![SwiftUI](https://img.shields.io/badge/UI-SwiftUI-0A84FF?style=flat-square)](https://developer.apple.com/xcode/swiftui/)
[![GitHub Release](https://img.shields.io/github/v/release/TTanDev/went-to-school-ios?style=flat-square&label=GitHub&color=2EA043)](https://github.com/TTanDev/went-to-school-ios/releases/latest)
[![Gitee 镜像](https://img.shields.io/badge/Gitee-国内镜像-C71D23?style=flat-square&logo=gitee&logoColor=white)](https://gitee.com/TTan-Dev/went-to-school-ios)
[![Android 版](https://img.shields.io/badge/Android%20版-went--to--school--android-3DDC84?style=flat-square&logo=android&logoColor=white)](https://github.com/TTanDev/went-to-school-android)

[为什么做它](#-为什么做它) · [核心功能](#-核心功能) · [架构与源码地图](#-架构与源码地图) · [隐私与数据存储](#-隐私与数据存储) · [安装与构建](#-安装与构建) · [常见问题](#-常见问题) · [致谢与声明](#-致谢与声明)

</div>

> <img src="assets/android.svg" width="16" height="16" alt="Android" align="absmiddle" /> **正在使用 Android 手机？** 本项目同时提供原生 Kotlin Android 版本：[**GitHub**](https://github.com/TTanDev/went-to-school-android) · [**Gitee（国内镜像）**](https://gitee.com/TTan-Dev/went-to-school-android)
>
> 🚀 **国内访问慢？** 本仓库同步托管于 Gitee：[**`TTan-Dev/went-to-school-ios`**](https://gitee.com/TTan-Dev/went-to-school-ios)

---

## 🎯 为什么做它

**上了个学** 聚焦在校每天用得最多的两件事——**看课表**与**洗热水澡**，专门针对 **广西制造工程职业技术学院** 的日常痛点打造：

| 痛点 | 上了个学的解法 |
| :--- | :--- |
| **官方 App 查课表难用，且没有桌面小组件** | 打开即达周视图课表，内置本校作息时间；自带原生 2×2 / 4×2 桌面课程表小组件，支持多种显示模式与 23:00 预告明日课程 |
| **第三方课表 App 无法自动更新课表** | 纯 Swift 直连本校青果教务（`jwxt.gxzzzy.cn`），支持一键同步与启动静默刷新，自动对比调课增删变化，告别手动反复导入；同一登录态顺带支持查成绩与考试安排 |
| **趣智校园官方 App 广告多、体验繁琐** | 集成趣智校园第三方客户端「洗刷刷」（基于开源淋浴客户端），全程无广告、零第三方依赖，支持按需蓝牙扫描、双通道开阀、消费趋势、桌面小组件与灵动岛实时计时 |

---

## ✨ 核心功能

### 📅 课表（核心）
- **周视图网格**：打开 App 直达课表，支持横向分页切周、顶部胶囊快速跳周、今日列高亮与课程详情抽屉。
- **课程自定义**：在「我的 → 详细设置 → 外观与个性化 → 课表」可修改课名备注、按不同教室分别设置备注、自定义课程颜色，课表与桌面小组件同步生效。
- **自动更新与变更对比**：对比已读基线，逐条列出新增/减少的课程时段；支持开启启动静默刷新。
- **第一周周一校准**：按学年学期自动推算开学周一，也支持日历手动校准与一键恢复自动识别。
- **桌面课程表小组件**：提供 2×2 与 4×2 两种尺寸（小号支持「智能切换 / 下一节 / 今日全部」三种模式），23:00 后自动预告明日课程；支持自定义背景图片与文字颜色，首次添加提供引导。

### 🚿 洗刷刷 · 趣智校园第三方客户端（生活页）
- **清爽无广告**：整合开源淋浴客户端能力，直连趣智校园接口，在「生活」页直接查看账户余额、消费趋势（近 7 天 / 本月，柱形图 / 折线图切换）及正在用水时的恢复横幅。
- **使用设备（二级页）**：按需蓝牙扫描（单纯看课表绝不初始化蓝牙，进入设备页或手动刷新时扫描 5 秒并自动停止），支持收藏常用设备、扫码绑定、云端/蓝牙双通道开阀与订单恢复。
- **消费账单（二级页）**：查看近期消费明细、账单详情与未支付账单补扣；用水期间结合近 30 天有效账单实时展示预估扣费。
- **小组件与灵动岛**：提供洗刷刷桌面小组件、用水状态通知、锁屏实时活动与灵动岛计时。

### 🎓 学业成绩 & 📝 考试安排（生活 → 学业服务）
- **学业成绩**：一次拉取「入学以来」全部学期有效成绩并本地缓存，直接采信教务「合计」行官方口径（GPA、加权平均、已获学分），支持按学期、课程类别、不及格、排序与关键词筛选。
- **考试安排**：三级联动自动获取已发布考试的学期与轮次，待考课程置顶显示「今天 / 明天 / N 天后」倒计时，自动去重三段考场地点并妥善处理脱敏座位号。

### ⚡ 宿舍电费（生活 → 宿舍电费）
- **登录查询**：直连学校缴费一卡通，输入宿舍号即可查询宿舍剩余电量，支持打开时静默刷新。
- **免登录公共查询**：不想登录一卡通时，可在「缴费一卡通 → 免登录」里直接查询剩余电量（该模式仅支持手动刷新）。
- **电量变化提示**：每次查询成功后与上一次结果对比，在电量右下方显示本次的变化量。
- **近 7 天电量趋势**：可展开查看近 7 天电量变化折线图。

### 👤 账号与设置
- **双账号独立管理**：教务系统与趣智校园账号互不阻塞，均在「我的」页独立登录/退出；教务登录支持记住密码。
- **我的页全局搜索**：搜索栏覆盖整个「我的」页，支持历史记录、模糊匹配、蓝色高亮与结果自动滚动跳转。
- **学生等级卡与头像抠图**：按教务信息生成 Lv1–Lv3 3D 金属学生等级卡，支持陀螺仪倾斜与学期进度；可自定义静态/动图头像，并用内置 MobileSAM 模型在机内完成智能抠图。
- **生日与节日祝福**：生日当天与 8 个节日弹出专属祝福卡片。
- **快递取件快捷指令**：提供分步图文教程，将「快递取件-上了个学App」快捷指令添加到桌面。
- **关于与隐私**：「关于上了个学」内提供功能介绍、隐私说明与「为 App 点颗星」。
- **详细设置与精简日志**：外观主题、通知灵动岛、小组件设置收纳进「详细设置」二级页；运行日志仅保留关键链路与异常记录，支持脱敏导出（`.wtslog` / `.txt` / 剪贴板）。

---

## 🗺️ 架构与源码地图

```mermaid
flowchart LR
    App["WentToSchoolApp\n(MainRootView · 3 Tabs)"]
    App --> T1["Tab 1 · 课表\nTimetableView"]
    App --> T2["Tab 2 · 生活\nLifeView"]
    App --> T3["Tab 3 · 我的\nMineView + DetailedSettings"]

    T2 --> Wash["洗刷刷（趣智校园第三方）\nShowerDevicesView / ShowerBillsView"]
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
| `WentToSchool/Shower/` | 趣智校园第三方客户端业务层（按需 `BLEScanner`、`ShowerFlow`、云端/蓝牙控制、账单结算、脱敏日志 `AppLog`、原生账号弹窗） |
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

1. 前往 [**GitHub Releases**](https://github.com/TTanDev/went-to-school-ios/releases/latest) 下载最新的 `WentToSchool-x.x.x.ipa`（未签名 Release 包）。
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

- 校园洗浴模块「洗刷刷」（趣智校园第三方客户端）源于并致谢开源项目 [**`yehu-imei/linyu`**](https://github.com/yehu-imei/linyu) 与 [**`yehu-imei/linyu-ios`**](https://github.com/yehu-imei/linyu-ios)（MIT License），衷心感谢上游作者的开源贡献。
- 登录星环粒子动画参考开源项目 [**`ngocdevv/icloud-sign-in-animation`**](https://github.com/ngocdevv/icloud-sign-in-animation)（MIT License）。
- Android 原生版本：[**GitHub**](https://github.com/TTanDev/went-to-school-android) · [**Gitee（国内镜像）**](https://gitee.com/TTan-Dev/went-to-school-android)。
- 内置的「免登录公共查询」使用的是作者自费自建、面向全体同学公开使用的无门槛查询端点，查询额度由全校共享。请不要恶意攻击或高频刷取接口——手下留情，让同学们的生活更便利。
- 本项目为学生自用第三方客户端，与广西制造工程职业技术学院官方及趣智校园官方无任何隶属关系。

<div align="right">

[⬆ 回到顶部](#上了个学--wenttoschool-ios)

</div>
