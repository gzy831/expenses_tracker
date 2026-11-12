# 开销记录 Expense Tracker（Flutter Android）

自动记录日常开销的安卓应用。当你在任意付款 App（Touch 'n Go、Boost、GrabPay、银行 App、
Google Pay 等）里付款成功并弹出**系统通知**时，本应用会自动读取通知中的**金额、币种、商户、
付款方式**，写入本地开销账本，无需手动输入。

## 功能

- **自动抓取付款通知**：安卓 `NotificationListenerService` 监听你勾选的 App，自动入库并去重；
  付款人默认取设置里的「默认付款人」。
- **自己选择抓取哪些 App**：「设置 → 抓取哪些 App」列出本机所有可启动应用，搜索勾选即可，
  新增钱包/银行不用改代码。
- **标注式解析模板**：「设置 → 解析模板」粘贴一条真实通知，点选哪几个字是金额/币种/商户，
  App 自动生成匹配规则；还能给该 App 固定分类与子分类（如 myTNB → 日常·电费）。
  编辑记录时也能一键用这条通知新建模板。
- **两级分类**：大类 + 子分类（日常·电费、餐饮·咖啡、交通·油费…）。内置知识库自动归类
  （TNB→日常·电费、7-Eleven→购物·日用、Starbucks→餐饮·咖啡 等），可在
  「商户归类规则」自定义到子分类，也可开启联网补充归类（默认关）。
- **手动记账**：金额、币种、汇率、商户、两级分类、付款方式（含 GrabPay / Google Pay /
  Apple Pay）、地点（可实时定位）、付款人、参与人、日期时间、备注。
- **Split bill 分账**：一条账单可拆成多个分账组，例如 RM60 拆「RM40 我和 A 平分」+
  「RM20 B 和 C 平分」，各组独立选人，人均与合计数实时显示。
- **按人统计**：统计页显示本月总额、我承担金额、「本月按人分摊」条形图与两级分类明细。
- **多币种**：记录原币金额并手动填汇率，折算为 RM 统一汇总。
- **导出 CSV**：含分类、子分类、分账组与我承担金额等列。
- **隐私**：所有数据仅存本机 SQLite，不上传任何服务器。

## 技术栈

- Flutter 3.47 / Dart 3.13
- Android (Kotlin) `NotificationListenerService` + Flutter `EventChannel` / `MethodChannel`
- `sqflite`（存储）、`fl_chart`（图表）、`share_plus`（导出）、`shared_preferences`（设置与模板）、
  `intl`（格式化）、`geolocator`（定位）、`http`（联网归类）

## 构建与运行

前置：Flutter SDK、Android SDK（platform 36 + build-tools）、JDK 17
（`JAVA_HOME` 指向 JDK 17，例如 Android Studio 自带的 jbr）。

```bash
flutter pub get
flutter analyze                    # 期望 No issues found
flutter run                        # 连接真机/模拟器调试
flutter build apk --release        # 生成 release 安装包
```

APK 输出：`build/app/outputs/flutter-apk/app-release.apk`

> `android/app/build.gradle.kts` 的 `compileSdk` 固定为 `36`，不要改回
> `flutter.compileSdkVersion`（本机 SDK 版本不匹配会导致构建失败）。

## 首次使用（必须步骤）

1. 安装并打开 App，进入「设置」页。
2. 点「去开启通知使用权」，在系统设置里允许本 App 读取通知。
3. 「抓取哪些 App」里勾选你要自动记账的付款 App。
4. 某家银行/钱包的格式解析不准时，去「解析模板」粘贴该通知原文，标注金额与商户，保存即可。

> 若付款 App 未弹出系统通知，或通知里不含金额，则无法自动抓取，需手动添加。
> 为保持后台稳定，请在系统设置中为本 App **关闭电池优化**。

## 已知限制

- 安卓不允许读取其他 App 的付款页面，只能读系统通知。
- 通知使用权是敏感权限，Google Play 上架需在审核中说明用途。
- 模板与内置规则都基于通知文本，格式差异极大时以标注模板为准。

## 目录结构

```
lib/
  main.dart                            # 入口
  models/expense.dart                  # 数据模型 + 两级分类 + SplitGroup + 币种
  db/database_helper.dart              # SQLite schema v3 + 迁移
  db/expense_repository.dart           # 数据操作 + 状态通知
  services/expense_parser.dart         # 通知解析（模板优先 → 内置规则）
  services/parse_template_store.dart   # 标注式模板：切词 + 标注 → 生成正则
  services/merchant_classifier.dart    # 商户两级归类（知识库/自定义/可选联网）
  services/notification_listener.dart  # 原生通知桥接 + 抓取范围同步
  services/location_service.dart       # 实时定位
  services/settings_store.dart         # 设置（默认付款人/币种/归类映射）
  services/export_service.dart         # CSV 导出
  screens/                             # 列表/统计/设置/添加/模板/抓取 App
  widgets/category_style.dart          # 分类配色与按人配色
android/app/src/main/kotlin/com/yugan/expense_tracker/
  MainActivity.kt                      # Event/Method channel + 已安装 App 枚举
  PaymentListenerService.kt            # 通知监听 + 用户自选包名过滤
```

## 交给其他 agent 继续开发

见 [HANDOFF.md](HANDOFF.md)：包含架构说明、DB 迁移、已验证/未验证清单、构建命令与踩坑记录。
