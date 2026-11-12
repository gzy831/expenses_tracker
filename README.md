# 开销记录 Expense Tracker（Flutter Android）

自动记录日常开销的安卓应用。当你在 Touch 'n Go / Boost 等付款 App 里付款成功并弹出
系统通知时，本应用会自动读取通知中的**金额**与**商户**，写入本地开销账本，无需手动输入。

## 功能

- 自动抓取付款通知：通过安卓 `NotificationListenerService` 监听 Touch 'n Go / Boost
  的通知，用正则提取金额（RM xx.xx）、商户与付款方式，自动入库并去重。
- 商户自动归类：内置本地知识库（7-Eleven→购物、Starbucks→餐饮 等），可自定义增补
  映射，也可在设置里开启「联网补充归类」。
- 手动记账：金额、币种、汇率、商户、分类、付款方式、地点（可实时定位）、付款人、
  参与人（分账）、日期时间、备注，可增删改。
- 多币种：支持 RM / USD / CNY / SGD / EUR 等，记录原币金额并手动填汇率，自动折算为
  RM 统一汇总。
- 统计图表：本月分类占比（饼图）、近 6 个月开销（柱状图）、本月每日趋势（折线图）。
- 导出 CSV：一键把全部记录导出为 CSV 文件分享/备份。
- 隐私：所有数据仅存本机 SQLite，不上传任何服务器。

## 技术栈

- Flutter 3.47 / Dart 3.13
- Android (Kotlin) `NotificationListenerService` + Flutter `EventChannel` / `MethodChannel`
- `sqflite`（存储）、`fl_chart`（图表）、`share_plus`（导出）、`shared_preferences`（设置）、
  `intl`（格式化）、`geolocator`（定位）、`http`（联网归类）

## 环境要求（本机已配置）

- Flutter SDK（`C:\flutter`，已加入 PATH）
- Android SDK（`C:\Users\zheng.yu.gan\AppData\Local\Android\Sdk`）
- JDK 17（使用 Android Studio 自带 JBR：
  `C:\Program Files\Android\Android Studio\jbr`）
- VS Code + Flutter 插件

## 运行

```bash
cd expense_tracker
flutter pub get
flutter run              # 连接安卓设备/模拟器调试
flutter build apk --release   # 生成 release 安装包
```

APK 输出位置：`build\app\outputs\flutter-apk\app-release.apk`

## 首次使用（必须步骤）

1. 安装并打开 App，进入「设置」页。
2. 点「去开启通知使用权」，在系统设置里允许本 App 读取通知。
3. 用 Touch 'n Go / Boost 完成一笔付款，返回 App 查看是否自动记录。

> 若付款 App 未弹出系统通知，或通知内不包含金额，则无法自动抓取，需手动添加。
> 为保持后台稳定，请在系统设置中为本 App **关闭电池优化**。

## 如何支持更多付款 App

通知解析与支持列表都在代码里可改，无需碰原生层：

1. **包名过滤**：`lib/services/settings_store.dart` 的 `defaultPackages`，
   或 App 内「设置 → 支持自动抓取的 App」。
   （原生层 `android/.../PaymentListenerService.kt` 的 `supportedPackages` 也需同步加包名）
2. **金额/商户解析规则**：`lib/services/expense_parser.dart`。
   - 金额：`RM xx.xx` 正则。
   - 商户：优先匹配 `paid to / to / at XXX`（含 `to X via Boost`），否则回退用通知标题。
   - 付款方式：从通知文本/包名推断（Boost / Touch n Go / 转账 等）。
   - 分类：见 `lib/services/merchant_classifier.dart`（本地知识库 → 用户映射 → 关键词 → 可选联网）。

## 已知限制

- 安卓不允许直接读取其他 App 的付款页面，只能读系统通知；通知里不显示金额的付款
  无法自动抓取。
- 通知使用权是敏感权限，Google Play 上架需在审核中说明用途。
- 每个银行/钱包的通知文本模板不同，若解析不准，请微调 `expense_parser.dart`。

## 目录结构

```
lib/
  main.dart                    # 入口
  models/expense.dart          # 数据模型 + 分类
  db/database_helper.dart      # SQLite schema
  db/expense_repository.dart   # 数据操作 + 状态通知
  services/expense_parser.dart # 通知解析（金额/商户/付款方式/分类）
  services/merchant_classifier.dart # 商户自动归类（知识库/联网）
  services/location_service.dart # 实时定位
  services/notification_listener.dart # 原生通知桥接
  services/settings_store.dart # 设置
  services/export_service.dart # CSV 导出
  screens/                     # 首页/列表/统计/设置/添加
  widgets/category_style.dart  # 分类配色与图标
android/.../MainActivity.kt        # Event/Method channel
android/.../PaymentListenerService.kt # 通知监听
```
