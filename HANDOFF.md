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

## 12. 标注式模板 + 两级分类 + 分账（v3.5，2026-11-12）

本节取代第 11 节里的「正则可编辑」描述：模板不再让用户手写正则，而是**点选通知原文**。

**标注式模板（`lib/services/parse_template_store.dart` + `lib/screens/template_edit_screen.dart`）**
- `ParseTemplate` 字段：`id, label, package, sampleText, amountSpan, currencySpan, merchantSpan,
  category, subCategory, currency, paymentMethod`，另保留生成结果 `amountPattern, merchantPattern`。
- 数据模型：`TemplateToken{text,start,end}`、`TextSpanRange{start,end}`（含 `containsToken` /
  `isAdjacentTo` / `union`）、`GeneratedPatterns`。
- `tokenize(sample)`：正则 `[0-9][0-9,]*(?:\.[0-9]+)?|[A-Za-z_][A-Za-z0-9_]*|[^\sA-Za-z0-9_]`，
  把 `RM124.65` 切成 `RM` + `124.65`，`myTNB_App.` 的句点单独成 token。
- `generate(tpl)`：用「标注片段左邻词作锚 + 类型捕获组」生成正则。金额 →
  `锚\s*单位?\s*([0-9][0-9,]*\.?[0-9]*)`；商户 → `锚\s*([A-Za-z0-9][A-Za-z0-9 &'_\-./@]{0,40})`；
  币种符号映射 ISO（`Currencies.fromMarker`）。
- `TemplateEditScreen` 是**整页表单**不是对话框：示例原文多行输入 → 三个 ChoiceChip 切换标注模式
  （金额绿 / 币种蓝 / 商户橙）→ 点 token 设置 span（与其它字段重叠自动清除）→ 显示自动生成的正则
  （可手改，手改后 `_manualAmount/_manualMerchant` 生效，后续标注不再覆盖）→ 固定分类 + 子分类
  （子分类下方按分类给 ActionChip 建议）+ 固定币种 + 付款方式显示名。
- 入口有两个：设置页「解析模板」列表（`parse_templates_screen.dart`，FAB 新增）；编辑记录页
  在备注下方「用这条通知新建解析模板」（仅 `rawText` 非空时出现，会把原始通知文本预填）。

**两级分类**
- `Expense.category`（大类）+ `Expense.subCategory`（子分类），`categoryLabel` 显示为 `日常·电费`。
- `ExpenseCategory.all` 已把旧值 `生活` **改名 `日常`**，`safe()` 把历史数据 `生活` 映射为 `日常`；
  `subOptions` / `subsFor(category)` 给出每个大类的子分类建议（日常→电费/水费/网络/话费/房租/
  保险/日用品/物业；餐饮→早餐/午餐/晚餐/咖啡/外卖/聚餐；交通→油费/停车/公交地铁/打车/过路费/保养；
  购物→日用/服饰/数码/家居/美妆；娱乐→电影/订阅/游戏/旅游/运动；医疗→门诊/药房/体检/住院；
  教育→学费/书籍/课程/文具；转账→转给他人/还款/代付；其他→其他）。
- `MerchantClassifier.classifyFull(merchant, [hint])` 返回 `MerchantCategory{category, subCategory,
  label}`；本地知识库 `_knowledge` 的值是 `[大类, 子分类]` 列表；用户自定义映射存
  `"分类|子分类"`，`_parseOverride` 兼容旧的无 `|` 值；`classify()` 保留只返回大类的兼容 API。

**Split bill 分账**
- 模型 `SplitGroup{amount, people}`，`Expense.splits`（按 RM 存，JSON）。
- `Expense.personShares()`：有 splits 时每组按组内人数均分累加；无 splits 时按
  `payer + participants` 均分整单。派生 getter：`hasSplits / splitGroupsTotal / payerName /
  myShare / othersShare`。
- 编辑页 `add_expense_screen.dart`：`_splits` 列表 + 每组「金额(RM)」输入、实时「N 人 · 人均
  RM x.xx」、人员池（付款人 + 参与人）FilterChip 多选；保存前校验各组合计与账单金额差 >0.01 则
  拦截；下方实时显示「分账组合计 RM xx.xx（需与账单金额一致）」。
- 列表页：副标题显示 `分账 2 组 · RM40.00 我/A各20.00 · RM20.00 B/C各10.00`；顶部卡片在总额下
  加一行「其中我承担 RM x · 他人 RM y」。
- 统计页：新增「本月按人分摊」卡片（`personColor(name)` 配色 + LinearProgressIndicator）与
  「分类明细（大类·子分类）」；「我」取 `SettingsStore.getDefaultPayer()`，未设置则为 `我`。

**自动抓取的付款人**
- `notification_listener.dart` 抓取时读 `SettingsStore.getDefaultPayer()` 作为 `payer`
 （设置页「记账偏好」里的默认付款人），空则留空（展示时回退「我」）。

**DB v3**
- `database_helper.dart` `_version = 3`；新增列 `sub_category TEXT DEFAULT ''`、
  `splits TEXT DEFAULT '[]'`；`onUpgrade` 的 `oldVersion < 3` 分支 ALTER 两列并
  `UPDATE expenses SET category='日常' WHERE category='生活'`。

**CSV 导出**
- 表头 `date,merchant,category,sub_category,amount,currency,payment_method,location,payer,
  participants,split_groups,my_share,note`；`split_groups` 格式 `金额:人+人|金额:人+人`。

**本轮验证结果（2026-11-12）**
- `flutter analyze` → `No issues found!`
- `flutter build apk --release` → 54.7MB，装入 emulator-5554，DB v3 迁移后 10 月旧数据
  （6 笔 RM 52.80）完好，7-Eleven 仍显示「购物」。
- 手动录入实测：商户 `myTNB` 点「智能归类」→ 分类 `日常` + 子分类 `电费`，并渲染出日常的
  子分类建议 chips（电费/水费/网络/话费/房租/保险/日用品/物业）。
- 分账实测：创建两个分账组，组 1 填 40 并勾选「我 + A」→ 显示 `2 人 · 人均 RM 20.00`；
  合计提示 `分账组合计 RM 60.00（需与账单金额一致）`。
- **未验证**：无（下列三项已在 2026-11-12 第二轮补齐）。

**第二轮验证（2026-11-12，emulator-5554，release APK 54.7MB）**
- 保存带分账的记录后，列表页显示 `分账 2 组 · RM40.00 我/A各20.00 · RM20.00…`，顶部卡片
  `其中我承担 RM 20.00 · 他人 RM 40.00`（组1 我+A 各 20，组2 B+C 各 10 → 我合计 20）。
- 统计页「本月按人分摊」渲染正确：我 20 / A 20 / B 10 / C 10，条形比例与配色正确；
  「分类明细（大类·子分类）」显示 `日常·电费 RM 60.00`。
- 标注式模板完整走通：示例 `You have paid RM124.65 for myTNB_App.` → 点选 `RM`（币种）、
  `124.65`（金额）、`myTNB_App`（商户）→ 生成 `paid\s*RM\s*([0-9][0-9,]*\.?[0-9]*)` 与
  `for\s*([A-Za-z0-9][A-Za-z0-9 &'_\-./@]{0,40})` → 固定分类 日常 / 子分类 电费 → 保存后
  卡片显示 `MyTNB Test · 日常·电费 · 金额 · 商户`。

**本轮修掉的两个真 bug（已提交 `592b3f7` / 后续 tokenize 修复）**
1. **统计页「我承担」恒为 0**：原实现取 `personTotals[默认付款人]`，而分账组里存的「我」是字面
   `我`（或与默认付款人 `gan` 不一致）→ 取不到。改为按每条记录 `e.myShare` 累加，与列表页口径
   完全一致；同时 `add_expense_screen` 新增 `_effectivePayer`（输入框为空时回退设置里的默认
   付款人，`_payerName` 用它），保证分账人员池里的「我」与落库的 payer 是同一个标识。
2. **`tokenize` 把 `RM124.65` 切成 `RM124` / `.` / `65`**（字母 token 规则原为
   `[A-Za-z_][A-Za-z0-9_]*`，会把货币单位后的数字吞进同一个 token），导致无空格的
   `RM124.65` 这类真实通知无法标注金额。正则改为 `[A-Za-z_]+`，现在切成 `RM` + `124.65`。
   **回归注意**：`Maybank2u` 这类「字母+数字」商户名会被切成 `Maybank` / `2` / `u`，标注时
   只能选到 `Maybank`；如需支持，再引入白名单特例。

## 13. 云端 / 其他 agent 接手（GitHub）

- 仓库：`https://github.com/zhengyugan/expenses_tracker`（分支 `main`）。
- 只提交源码：`build/`（900MB+）、`.dart_tool/`、`.idea/`、`android/build/`、
  `android/local.properties` 均已在 `.gitignore` 排除，仓库总量约 0.35MB。
- 新环境拉起步骤：
  ```bash
  git clone https://github.com/zhengyugan/expenses_tracker.git
  cd expenses_tracker
  flutter pub get
  flutter analyze          # 期望 No issues found
  flutter build apk --release
  ```
- 构建前提（Linux/macOS 云端同样适用）：JDK 17（`JAVA_HOME` 指向 Android Studio 自带 jbr 或
  openjdk-17）、Android SDK（`ANDROID_HOME` + platform 36 + build-tools）、`compileSdk = 36`
  已在 `android/app/build.gradle.kts` 写死，不要改回 `flutter.compileSdkVersion`。
- 云端没有模拟器时，可用 `flutter test` / `flutter analyze` 保证质量，APK 产物通过 CI 或本地构建；
  端到端通知抓取验证必须在带 `NotificationListenerService` 授权的真机/模拟器上做。
- 改动通知解析逻辑前先读 `PaymentListenerService.kt` 与 `notification_listener.dart` 两层过滤，
  只改 Dart 侧会导致通知在原生层就被丢掉。

## 14. 按 App 过滤词 + 扫描当前通知先分类（v3.9ap / 79）

- 「扫描当前通知」不再把通知栏里的东西一股脑列出来：每条先用
  `NotificationTriage.inspect()` 走一遍和实时监听相同的判定（App 忽略规则/过滤词 →
  通用过滤词 OTP·promo → 能否取到金额），再分成 **可补录 / 无法识别 / 已过滤** 三个页签。
- 每个 App 的过滤词存在该 App 的 **ignore 模板**（`ignoreBodyKeywords`）里，
  `AppFilterStore` 负责读写：`setKeywords` / `addWord` / `removeWord`（删空即删规则）。
  因此从扫描页加的词，实时抓取、待确认通知也会立刻生效，只有一处数据源。
- 新增页面 `lib/screens/app_filters_screen.dart`（设置 → 按 App 过滤词；扫描页右上角
  `filter_alt` 图标也进入），按已勾选抓取的 App 逐个列出过滤词 chip，可增删。
- `CaptureImporter.import(..., force: true)` 允许对「已过滤」的通知强行补录（原来会被静默挡回 null）。
- 新测试 `test/notification_triage_test.dart` 9 条：可补录 / 无金额 / App 过滤词 / 通用过滤词 /
  模板未命中 / 过滤词的存取与去重 / 删空删规则 / 按 App 隔离。

## 15. 点词加过滤 + 扫描页按 App 看（v3.9aq / 80）

- 扫描页「加过滤词」改用 `showFilterWordPicker()`（`lib/widgets/filter_word_picker.dart`）：
  标题/正文的词逐个可点，多选后一次加入；与模板标注同一套 `ParseTemplateStore.tokenize`
  词边界，另留手动输入（中文词只能手输，因为 tokenize 只切拉丁词）。
- 候选词提取在 `AppFilterStore.candidates()`：剔除纯数字、标点、单字符和 RM/USD 等
  币种码（这些一旦成为过滤词会命中每一条通知）；已存在的过滤词不再重复显示。
- 扫描页新增「看哪个 App」chips：`全部` + 每个有通知的 App（带条数），可单选也可多选，
  页签计数与空态文案都跟随该选择；某个 App 的通知被录完会自动退出该选择。
- 测试新增 4 条（候选词过滤规则 2 条 + 选择器组件 2 条），合计 73 条全过。
