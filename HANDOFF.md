# 交接文档 HANDOFF — 开销记录 Expense Tracker（Flutter Android）

> 用途：把本 Flutter 项目的开发续接给另一个 AI agent 时，把下面内容原样粘给它即可开工。
> 最后更新：2026-11-05

## 0. 一句话项目是什么
安卓开销记录 App：当用户在 Touch 'n Go / Boost 等付款 App 付款后弹出**系统通知**时，自动读取
金额、商户、付款方式并写入本地账本（无需手动输入）。含手动记账、统计图表、CSV 导出、
商户自动归类、多币种、定位、付款人/参与人分账。

## 1. 项目位置与运行环境（本机已就绪）
- 项目根目录：`C:\Users\zheng.yu.gan\Doubao\chats\2026-10-28\new-chat\expense_tracker`
- Flutter SDK：`C:\flutter`（3.47.8 / Dart 3.13.7）；命令入口 `C:\flutter\bin\flutter.bat`
- Android SDK：`C:\Users\zheng.yu.gan\AppData\Local\Android\Sdk`；adb 在其 `platform-tools\adb.exe`
- 模拟器：AVD `Medium_Phone_API_36.1`，设备 `emulator-5554`（在线）
- 本机 VS Code 已装 Flutter 插件

### 构建两条铁律（踩过坑，务必遵守）
1. 每次 `flutter build` 前必须先设：
   ```powershell
   $env:JAVA_HOME = "C:\Program Files\Android\Android Studio\jbr"
   $env:Path = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' + [Environment]::GetEnvironmentVariable('Path','User')
   ```
   系统默认 java 是 26，不兼容 Gradle，必须用 Android Studio 自带 JBR（JDK 17）。
2. `android/app/build.gradle.kts` 的 `compileSdk` 已**手改为 36**（不要改回 `flutter.compileSdkVersion`）。
   - 不要尝试在根 `android/build.gradle.kts` 用 `afterEvaluate` 强制所有模块 compileSdk —— 会报
     `Cannot run Project.afterEvaluate when the project is already evaluated`。

## 2. 当前功能状态（全部已完成并编码）
- **自动抓取付款通知**：原生 `NotificationListenerService` + Flutter EventChannel/MethodChannel，
  正则解析金额（RM xx.xx）、商户、付款方式，自动去重入库。
- **商户自动归类**：`lib/services/merchant_classifier.dart`，本地知识库（约 90 条，如
  7-eleven→购物、starbucks→餐饮、tnb→生活）+ 用户自定义映射 + 关键词兜底 + 可选联网补充
  （默认关）。解析入口 `lib/services/expense_parser.dart` 的 `parseAsync`。
- **手动记账字段**：金额、币种（RM/USD/CNY/SGD/EUR/GBP/THB/JPY/AUD/INR）、汇率（外币时手动填，
  按 1 外币=? RM 折算入库）、商户、分类、付款方式（Touch n Go/Boost/现金/银行卡/信用卡/转账/其他）、
  地点（可实时定位取经纬度坐标）、付款人、参与人（分账模式，人均=金额/(1+参与人数)）、日期时间、备注。
- **统计**：本月分类占比饼图、近 6 月柱状图、本月每日趋势折线图（fl_chart）。
- **导出 CSV**：含 currency/payment_method/location/payer/participants 列。
- **设置页**：默认付款人/默认币种、联网自动归类开关、商户归类规则管理（增删自定义映射）、
  通知使用权入口。
- 数据仅存本机 SQLite，不上传。

## 3. 数据库（sqflite）
- `lib/db/database_helper.dart` 版本 **v2**，`onUpgrade` 为 v1→v2 加 9 列：
  payment_method / location / location_lat / location_lng / payer / participants(JSON) /
  currency / currency_amount / fx_rate。旧数据迁移后默认值：payment_method='其他'、location=''、
  participants='[]'、currency='RM'。

## 4. 已验证（模拟器 emulator-5554 实机截图确认）
- 自动抓取 + 商户识别 + 归类：发 Boost 模拟通知 → 新记录「7-Eleven · 购物 · Boost · RM 8.90」，
  月总更新为 RM 35.30。
- 数据库 v1→v2 迁移后旧数据保留（RM 26.40 三笔）。
- 添加/编辑页新字段全部渲染（币种、智能归类、付款方式、地点、付款人、参与人）。
- 覆盖安装后通知使用权授权保留（ENL 值含
  `com.yugan.expense_tracker/com.yugan.expense_tracker.PaymentListenerService`）。

## 5. 尚未端到端验证（下次续接优先做）
- 参与人分账的录入与人均展示（表单已渲染，未实际录入验证）。
- 外币（如 CNY/USD）+ 汇率输入 → 折算 RM 入账。
- 实时定位按钮的权限弹窗与结果（模拟器 GPS 可用性未知，失败会 toast「无法获取位置」）。
- 设置页的「记账偏好 / 联网归类开关 / 商户归类规则管理」三个区块（代码已写，导航截图未拿到）。
- TNG 风格通知（Starbucks/餐饮）覆盖安装后未重发确认（早期验证过）。

## 6. 关键文件（lib/ 下）
```
main.dart
models/expense.dart                    # 数据模型 + ExpenseCategory + PaymentMethods + Currencies
db/database_helper.dart                # schema v2 + onUpgrade
db/expense_repository.dart
services/expense_parser.dart           # parseAsync：金额/商户/付款方式/分类
services/merchant_classifier.dart      # 商户自动归类（知识库/自定义/联网）
services/notification_listener.dart    # 原生通知桥接（用 parseAsync）
services/location_service.dart         # 实时定位（只取经纬度坐标）
services/settings_store.dart           # 设置 + 默认付款人/币种 + 归类映射 + 联网开关
services/export_service.dart           # CSV 导出
screens/{add_expense_screen, expense_list_screen, settings_screen}.dart
android/app/src/main/kotlin/com/yugan/expense_tracker/{MainActivity.kt, PaymentListenerService.kt}
android/app/src/main/AndroidManifest.xml   # 已加 ACCESS_COARSE/FINE_LOCATION
android/app/build.gradle.kts               # compileSdk=36
```
- pubspec 依赖：`sqflite`、`fl_chart`、`share_plus`、`shared_preferences`、`intl`、
  `geolocator: ^13.0.2`、`http: ^1.4.0`。
- **已移除**：`permission_handler`（compileSdk 37 与本机 SDK 目录不匹配）、`geocoding`
  （geocoding_android 编译 android-33 但依赖 exifinterface 1.4.1 需 compileSdk≥34 → 构建失败，
  故定位只存坐标，不做逆地理编码）。

## 7. 持续开发标准流程
1. 改代码 → `flutter analyze`（要求 No issues found）。
2. 构建：
   ```powershell
   $env:JAVA_HOME="C:\Program Files\Android\Android Studio\jbr"
   $env:Path=[Environment]::GetEnvironmentVariable('Path','Machine')+';'+[Environment]::GetEnvironmentVariable('Path','User')
   cd "C:\Users\zheng.yu.gan\Doubao\chats\2026-10-28\new-chat\expense_tracker"
   & "C:\flutter\bin\flutter.bat" build apk --release   # 约 10 分钟
   ```
3. 装入模拟器并验证：
   ```powershell
   $adb = "C:\Users\zheng.yu.gan\AppData\Local\Android\Sdk\platform-tools\adb.exe"
   & $adb -s emulator-5554 install -r "C:\Users\zheng.yu.gan\Doubao\chats\2026-10-28\new-chat\expense_tracker\build\app\outputs\flutter-apk\app-release.apk"
   & $adb -s emulator-5554 shell am start -n com.yugan.expense_tracker/.MainActivity
   & $adb -s emulator-5554 exec-out screencap -p > "$env:TEMP\shot.png"   # 截图核对
   ```
4. 发模拟付款通知（端到端验证自动抓取）：先用 `am start` 打开 expense_tracker 保活，再
   `am start -n "my.com.maybank.mae/com.touchngo.tngwallet.MainActivity"`，
   tap(540,77)=TNG、tap(540,232)=Boost、tap(540,434)=银行(MAE) 通知，切回 App 截图核对。
   模拟通知 App 工程在
   `C:\Users\zheng.yu.gan\Doubao\chats\2026-10-28\new-chat\payment_sim`
   （applicationId=my.com.maybank.mae（namespace 仍为 com.touchngo.tngwallet），
   通知 id 1001/1002/1003，channel "pay"）。
   **改包名后必须回到 App「抓取哪些 App」里勾选对应包名，否则通知会在原生层被过滤掉。**

## 8. 通知使用权（关键，勿用 settings put）
- 授权状态查：`settings get secure enabled_notification_listeners`。
- **不要**用 `settings put secure enabled_notification_listeners` 直接改（被系统重置或 NMS 不绑定）。
- 正确做法：走系统 UI —— 打开 `ACTION_NOTIFICATION_LISTENER_SETTINGS`，进 expense_tracker 详情页
  打开「Allow notification access」开关，点确认框「Allow」。授权后 NMS 才注册
  `PaymentListenerService`。
- **不要** `adb reboot`（曾被系统按高风险拦截）。

## 9. 已知限制 / 注意
- 只能读系统通知，读不到付款页面；通知里没金额的付款无法自动抓取。
- 通知使用权是敏感权限，上架 Google Play 需在审核说明用途。
- 不同钱包/银行通知文本差别大，解析不准时**优先在 App 内「解析模板」里为该 App 加正则**，
  不必改代码；只有内置规则本身要升级时才动 `expense_parser.dart`。
- 为保持后台稳定，建议用户为本 App 关闭电池优化。
- 本机 PowerShell 为 pwsh 7；Bash 被禁用，所有命令走 PowerShell 工具。

## 10. 下一步建议（供下一个 agent 参考）
1. 优先补齐第 5 节四个未端到端验证项（分账、外币汇率、定位、设置页）。
2. 如需更准确的归类，可扩充 `merchant_classifier.dart` 知识库，或默认开启联网归类。
3. 抓取范围已改为用户自选（见第 11 节），新增钱包/银行不再需要改代码；只有希望改
   `DEFAULT_PACKAGES` 兜底值时才动 `PaymentListenerService.kt` 与 `settings_store.dart`。
4. 可选优化：模板卡片目前不显示「付款方式显示名」，可在 `parse_templates_screen.dart` 补一行。

## 11. 多 App 抓取与解析模板（v3 新增）
不再硬编码 TNG / Boost，改为「用户在设置里勾选 + 正则模板可编辑」：

**原生层**
- `PaymentListenerService.capturePackages(context)`：从原生 SharedPreferences
  `capture_prefs/pkgs` 读取用户选中的包名集合（同进程内缓存），空则回退 `DEFAULT_PACKAGES`
  （仍是 TNG + Boost 两家）。`onNotificationPosted` 用它做过滤。
- `MainActivity` 的 `expense/state` 通道新增三个方法：
  `listLauncherApps`（PackageManager 枚举可启动 App，返回 `[{package,label}]`，后台线程查询）、
  `setCapturePackages`（写入原生 prefs + 刷新缓存）、`getCapturePackages`。
- `AndroidManifest.xml` 的 `<queries>` 增加 `ACTION_MAIN` + `CATEGORY_LAUNCHER`。
  **Android 11+ 缺这条会导致列表只剩自己，务必保留。**

**Dart 层**
- `services/parse_template_store.dart`（新）：`ParseTemplate{id,label,package,amountPattern,
  merchantPattern,paymentMethod}`，以 JSON 存在 SharedPreferences `parse_templates`；
  `findFor(pkg)` 先精确匹配包名，再回退通用模板（`package==''`）。
- `services/expense_parser.dart`：`parseAsync(title, text, {pkg})` 先套模板，模板缺失或正则
  非法时回退内置规则；金额识别扩到多币种（RM/MYR/SGD/USD/$/€/£…），无货币符号时只认两位
  小数的裸数字，避免把时间「04:16」当金额。
- `services/notification_listener.dart`：`start()` 先 `syncCapturePackages()` 把 Dart 侧选择
  推给原生；收到事件后仍做第二道校验；`parseAsync(..., pkg: pkg)` 传入包名。
- `screens/capture_apps_screen.dart`（新）：搜索 + 勾选已安装 App，「推荐付款类」按
  银行/钱包关键词一键勾选。
- `screens/parse_templates_screen.dart`（新）：模板增删改，适用 App 下拉只列已勾选的 App。

**已验证（模拟器 emulator-5554, release APK 54.5MB）**
- 枚举 23 个已安装 App 正常；
- 勾选 `my.com.maybank.mae`（原白名单之外）后，银行格式通知成功入库 RM 25.50；
- 为该 App 建模板（金额 `RM ([0-9.]+)`、商户 `to ([A-Z][A-Z ]*) on`、付款方式 `Maybank`）后，
  商户从 `TEH TARIK CORNER on 29-1...` 变为 `TEH TARIK CORNER`，付款方式由「转账」变「Maybank」。
