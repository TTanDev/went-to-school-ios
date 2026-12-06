# 🎒 上了个学 · iOS

[![Platform](https://img.shields.io/badge/Platform-iOS%2017%2B-black.svg)](https://developer.apple.com/ios/)
[![Language](https://img.shields.io/badge/Language-Swift-orange.svg)](https://www.swift.org/)
[![UI](https://img.shields.io/badge/UI-SwiftUI-blue.svg)](https://developer.apple.com/xcode/swiftui/)
[![Version](https://img.shields.io/badge/Version-1.0.0-brightgreen.svg)](#)

专为**广西制造工程职业技术学院**同学打造的纯原生 Swift iOS 校园综合客户端。将「教务课表」「学业成绩」「校园热水（洗刷刷）」整合为一款轻量、无广告、开箱即用的原生应用。

> **上游致谢**：本项目中的校园洗浴模块「洗刷刷」二次开发并整合自上游开源仓库 [`yehu-imei/linyu-ios`](https://github.com/yehu-imei/linyu-ios)，在此基础上去除了本校不适用的功能与开发者模式，改为更贴合校园日常的「生活」聚合入口与惰性蓝牙扫描机制。

支持 iOS 17 及以上系统（含桌面小组件与灵动岛实时活动）。本项目零第三方依赖，全部功能仅基于 Apple 原生 SDK 实现。

---

## 🎯 项目特色

与通用型教务/校园软件不同，**上了个学**深度针对**广西制造工程职业技术学院**的实际使用环境定制：

- **直连本校教务系统**：逆向适配本校青果教务（`jwxt.gxzzzy.cn`）登录加密与会话机制，无需中转服务器，账号密码仅保存在本机钥匙串。
- **课表 + 成绩一次会话搞定**：课表抓取与入学以来全部学业成绩解析共用同一套教务会话，原生适配本校作息表（40 分钟每节、大小课间自动对齐）以及成绩页的 GBK 编码、数字/等级双形态成绩与官方「合计」绩点口径。
- **贴合本校宿舍水控习惯**：默认采用惰性蓝牙扫描（单纯查课表不唤醒蓝牙、不耗电），仅在进入「使用设备」或手动刷新时扫描附近水表；已移除本校不支持的支付宝小程序充值等冗余入口。
- **完全原生 SwiftUI**：统一三 Tab 架构（课表 / 生活 / 我的），全套表单、列表、小组件与灵动岛均为原生实现。

---

## ✨ 功能一览

### 📅 课表（首页）

- **周视图网格**：支持左右分页切换周次、顶部胶囊快速跳周、今日列高亮与课程详情抽屉。
- **变更对比与静默刷新**：手动刷新或开启启动静默刷新后，自动对比已读基线并逐条列出新增/减少的课程时段。
- **学期第一周校准**：按学年学期自动推算第一周周一，也支持日历手动校准与一键恢复自动识别。

### 🎓 学业成绩

- **全量同步**：一次请求拉取「入学以来」全部学期有效成绩并本地缓存。
- **官方口径总览**：直接读取教务系统统计表「合计」行的平均学分绩点（GPA）、加权平均成绩、已获学分与课程数，避免自行重算偏差。
- **本地筛选与检索**：支持按学期、课程类别（公共课 / 专业课 / 必修 / 选修）、仅看不及格筛选，支持按成绩/学分排序、关键词搜索与 13 项完整课程详情展示。

### 🚿 洗刷刷（生活页）

> 源自上游仓库 [`yehu-imei/linyu-ios`](https://github.com/yehu-imei/linyu-ios)

- **聚合卡片**：在「生活」页集中展示账户余额、消费趋势（近 7 天 / 本月，支持柱形图与折线图切换）及正在用水时的快捷恢复横幅。
- **使用设备（二级页）**：进入页面时主动扫描一次附近蓝牙水表（5 秒自动停止按信号强度排序），支持常用设备收藏、扫码绑定、云端/蓝牙双通道开阀与订单恢复。
- **消费账单（二级页）**：查看近期消费明细、账单详情与未支付账单补扣；依据近 30 天有效账单在用水期间展示预估费用。
- **通知与灵动岛**：支持用水状态通知与 iOS 灵动岛/锁屏实时活动。

### 🧩 桌面小组件

- **课程表小组件（2×2）**：支持「智能切换」「只显示下一节」「今日全部课程」三种模式，23:00 后自动预告明日课程。
- **洗刷刷小组件**：支持小型/中型组件查看常用设备、附近设备状态与近期账单。

### 👤 我的与详细设置

- **双账号独立管理**：教务系统账号与趣智校园账号互不阻塞，可分别登录/退出；趣智校园账号支持纯原生表单更换手机号与修改密码。
- **详细设置二级页**：集中收纳外观主题（跟随系统 / 浅色 / 深色）、消费趋势开关、洗浴背景装扮、通知与灵动岛开关以及小组件显示模式。
- **精简运行日志**：剔除开发者模式与冗余日志，仅保留关键业务与异常日志，支持搜索、筛选与导出（`.wtslog` / `.txt` / 剪贴板），所有敏感信息自动脱敏。

---

## 🛠️ 构建与开发

本项目使用 SwiftUI、CryptoKit、CoreBluetooth、WidgetKit 与 ActivityKit，零第三方依赖，工程由 [XcodeGen](project.yml) 管理：

```bash
brew install xcodegen
xcodegen generate
open WentToSchool.xcodeproj
```

在 Xcode 中为主 Target `WentToSchool` 与小组件扩展 `WentToSchoolWidgets` 配置好签名（Team / Provisioning Profile）后即可真机编译安装。

> 增删源文件后请重新执行 `xcodegen generate`。

### 本地解析器单测

```bash
swiftc -parse-as-library \
  WentToSchool/Academic/GradeModels.swift \
  WentToSchool/Academic/JwxtGradesParser.swift \
  Tests/GradesParserTests.swift \
  -o /tmp/grades_parser_test && /tmp/grades_parser_test
```

---

## 📄 说明与致谢

- 校园洗浴（洗刷刷）模块源自 [`yehu-imei/linyu-ios`](https://github.com/yehu-imei/linyu-ios)（MIT License），感谢上游作者的开源工作。
- 本项目为学生自用第三方客户端，与学校官方及趣智校园官方无隶属关系。
- 本机保存的教务与校园账号凭证均存储于 iOS Keychain，不会上传至任何第三方服务器。
