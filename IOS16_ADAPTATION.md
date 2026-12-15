# Fish Pocket iOS 16.1 适配说明

> 基线：`imsai-sh/fish-pocket` 提交 `86a9a92`（原部署目标 iOS 17.0，README 要求 Xcode 27）。
> 本适配将 App / LiveActivity / ShareExtension 的编译与运行目标降到 **iOS 16.1**，产物面向 **TrollStore（巨魔）** 安装。
> **编译验证：未执行**（本机为 Windows + WSL，仅有 Theos clang/ldid，无 Xcode 与 Swift/SwiftUI iOS SDK；SwiftUI 工程只能在 macOS/Xcode 27 编译）。本文档中的「已改造」指源码级替换与静态残留扫描（`check_residual.py` 归零），不代表已经通过 Xcode 编译。

## 1. 关键决策

| 项 | 原值 | 适配后 | 说明 |
|---|---|---|---|
| `IPHONEOS_DEPLOYMENT_TARGET` | 17.0 | **16.1** | ActivityKit（Live Activity）要求 16.1；取 16.1 可覆盖绝大多数 iOS 16 设备（含 16.1.1）。如必须 16.0，还需给全部 ActivityKit 代码再加一层 16.1 可用性守卫。 |
| Bundle ID | `com.wsw.dsh-ios` | **`com.wsw.fishpocket.ios16`** | 与 App Store 版共存，TrollStore 安装不会替换原版。 |
| App Group | `group.com.wsw.dsh-ios` | **`group.com.wsw.fishpocket.ios16`** | 随 Bundle ID 更换，供 Widget / Live Activity 快照共享。 |
| URL Scheme | `fishpocket` + `dsh` | **`fishpocket16`**（`dsh://` 置空） | 避免抢占原版 App 的深链与旧快捷指令。 |
| 显示名 | Fish Pocket | **Fish Pocket 16** | 便于与 App Store 版区分。 |
| Watch App (DshWatch) | 内嵌，watchOS 10 | **从工程移除** | watchOS 10 需要 iOS 17 配对；iOS 16 无对应 Watch App。`Watch/` 源码保留但不参与构建。 |
| 最低工具链 | Xcode 27（README） | 不变 | 项目使用 `@Entry`、`onGeometryChange` 等 Xcode 16+ 宏/back-deploy API，需 Xcode 16 及以上；仍以 Xcode 27.2 为准。 |

## 2. 改造清单（源码级）

### 2.1 Observation（iOS 17 `@Observable`）→ Combine `ObservableObject`

`@Observable`（Observation 框架）是 iOS 17+ 运行时能力，无法 back-deploy，必须重写观察体系：

| 改动 | 数量 |
|---|---|
| `@Observable` 类声明改为 `ObservableObject`（82 个类，83 处） | 82 类 |
| 存储 `var` 补 `@Published`（原 `@ObservationIgnored` / `lazy` / 计算属性 / `let` 除外） | 470 行 |
| 删除 `import Observation` / `@ObservationIgnored` | 约 300 行 |
| `@Environment(Type.self)` → `@EnvironmentObject` | 271 行 |
| `.environment(obj)` → `.environmentObject(obj)` / `.dshAppEnvironment(obj)` | 13 处 |
| `@State` 持有模型 → `@StateObject` | 79 行 |
| View 顶层 `let/var model: Model` → `@ObservedObject` | 138 行 |
| `@Bindable` → `@ObservedObject`（顶层 5 处，局部 5 处改为 `let` + `dshBinding`） | 10 处 |
| `@State` 持有 **Optional** 模型 → `@OptionalObservedObject`（兼容包装器） | 13 行 |
| `withObservationTracking` → `Combine` 订阅（`dshWillChange`） | 8 处 |
| 子模型变化转发（AppModel 的 account / fishPocket / cordis / remote / sharedModel，SessionModel.composer，ComposerModel.voice，VoiceCall.levels，PluginStoreModel.market，BotSchedules.catalog） | 7 类 |

- `Shared/IOS16Compat.swift` 提供 `OptionalObservedObject` / `ObservedBox`（可空 `@StateObject` 容器）、`dshWillChange`、`dshForwardChildChanges`。
- iOS 17 的 `@Observable` 是属性级追踪；改为 `ObservableObject` 后会变为对象级 `objectWillChange`，刷新频率会更高（性能降级、行为一致）。子模型通过上述转发保证「只观察父模型」的视图也能更新。

### 2.2 SwiftUI iOS 17+ API 替换

| 原 API | 适配方式 |
|---|---|
| `Animation.snappy/smooth/bouncy`（iOS 17） | 替换为 iOS 16 的 `.spring(response:dampingFraction:)` / `.easeInOut(duration:)` |
| `withAnimation(.spring(.drawer))` / `Spring` 类型 | 改为 `.spring(response:0.35, dampingFraction:1)`，删除 `private extension Spring` |
| `.toolbarTitleDisplayMode(.inline)` | `.navigationBarTitleDisplayMode(.inline)` |
| `.topBarTrailing` / `.topBarLeading`（17） | `.navigationBarTrailing` / `.navigationBarLeading` |
| `.symbolEffect(...)` / `.contentTransition(.symbolEffect(...))` | 删除（iOS 16 无对应动画） |
| `.hoverEffect(.highlight)` / `contentShape(.hoverEffect, ...)` | 删除 / 改为普通 `contentShape` |
| `.scrollBounceBehavior(...)`（16.4+） | `.dshScrollBounceBehavior(...)`：iOS 16.4+ 走系统，16.0–16.3 无操作 |
| `.contentMargins(.horizontal, 20, for: .scrollContent)` | `.padding(.horizontal, 20)` |
| `.containerBackground(..., for: .widget)`（17） | Widget 内改为 `.background(...)`；`containerBackground(for: .widget) { Color.clear }` 删除 |
| `.defaultScrollAnchor(...)`（17） | 删除（初始滚动位置回退系统默认；时间线等仍由现有 `scrollTo` 逻辑驱动） |
| `.containerRelativeFrame(.vertical)`（17） | 2 处：ConversationView 在 `#available(iOS 17)` 下保留、iOS 16 用 `UIScreen.main.bounds.height` 近似；FishPocketViews 用 `frame(minHeight: screen*0.55)` 近似 |
| `.onChange(of:) { old, new in }`（17 双参） | **135 处**去掉 `_` 参数改为单参；**13 处**使用旧值/新值的改为 `.dshOnChange(of:)`（Combine/`onChange` 兼容）；**20 处** `initial: true` 改为 `.dshOnChangeInitial(of:)` |
| `ContentUnavailableView`（17） | 在 `Shared/IOS16Compat.swift` 用同名兼容视图遮蔽（支持 title/systemImage/description、Label+description+actions、`search(text:)`） |
| `.scrollClipDisabled()`（17） | `.dshScrollClipDisabled()`：iOS 17+ 走系统，16 无操作 |
| `.presentationCornerRadius` / `.presentationBackground` / `.presentationBackgroundInteraction` / `.presentationCompactAdaptation(.popover)`（16.4+） | 改为 `dshPresentation*` 包装：16.4+ 生效，iOS 16.0–16.3 无操作 |
| `.phaseAnimator`（17） | BotLookPreview 改为 `popped` 状态 + `onChange(shape/color)` 触发 pop 的 animate 实现 |
| `.navigationDestination(item:)`（17） | `.dshNavigationDestination(item:destination:)`（内部用 `isPresented:` 实现，iOS 16 API） |
| `.searchable(..., isPresented:)`（17） | 3 处直接去掉 `isPresented`；FilesView 的 helper 增加 iOS 17 分支，iOS 16 用常显搜索栏 |
| `.scrollIndicatorsFlash(onAppear:)`（17） | `.dshScrollIndicatorsFlash(onAppear:)`：iOS 17+ 生效 |
| `.toolbar(removing: .sidebarToggle)`（17） | `SidebarToggle` 加 `#available(iOS 17)`，iOS 16 保留系统按钮 |
| `navigationDestination(item:)` 6 处 | 同 `dshNavigationDestination` |
| `@Entry` 宏（iOS 18 宏，Xcode 16+） | **保留**：宏展开为 `EnvironmentKey` 兼容代码，不依赖 iOS 18 运行时 |
| `onGeometryChange(for:of:action:)`（文档标注 iOS 16.0+） | **保留**（52 处，back-deployed 到 iOS 16） |
| `Tab(value:)` / `.tabViewStyle(.sidebarAdaptable)` / `.toolbar(removing:)` / `.inspector` / `.glassEffect` / `.scrollEdgeEffectStyle` | 原代码已在 `@available(iOS 18/26)` / `#available` 守卫内，保留 |
| `onScrollGeometryChange`（18） | 原代码均在 `if #available(iOS 18)` 内并有 iOS 16 回退分支，保留 |

### 2.3 UIKit / 系统框架 iOS 17+ API

| 原 API | 适配方式 |
|---|---|
| `AVAudioApplication.shared.recordPermission` / `requestRecordPermission()`（17） | `dshRecordPermission()` / `dshRequestRecordPermission()`：iOS 17+ 走原 API，iOS 16 走 `AVAudioSession` |
| `WKWebView.isInspectable`（16.4+） | 3 处加 `if #available(iOS 16.4, *)` |
| `registerForTraitChanges`（17） | MainView 的 `TabBarAppearanceFollower` 加 `if #available(iOS 17)`；iOS 16 跳过（外观跟随降级） |
| `EKEventStore.requestWriteOnlyAccessToEvents()`（17） | `dshRequestEventWriteAccess()`：iOS 16 用 `requestAccess(to: .event)` |
| `ActivityContent` / `AlertConfiguration` / `Activity.request(attributes:content:)` / `update(_ content)` / `end(_ content)`（16.2+） | 新增 `DshIOS/Core/ActivityCompat.swift`：iOS 16.1 用 `request(attributes:contentState:pushType:)` / `update(using:)` / `end(using:dismissalPolicy:)`；iOS 16.2+ 走原 API。`AlertConfiguration` 调用加 `#available(iOS 16.2)` |
| `Button(intent:)`（17） | Live Activity 的审批按钮、通话静音/挂断按钮：iOS 17+ 保留 App Intent 按钮；iOS 16 降级为提示文字（16.1 无交互按钮） |
| `AppIntentConfiguration` / `AppIntentTimelineProvider`（17） | MiniAppsWidget 标 `@available(iOS 17)`；新增 `MiniAppsStaticWidget`（`StaticConfiguration` + `TimelineProvider`）供 iOS 16；`WidgetBundle` 内 `#available(iOS 17.0)` 切换 |
| `WidgetConfigurationIntent`（17） | `Shared/MiniAppCatalog.swift` 的 `MiniAppsWidgetIntent` 标 `@available(iOS 17.0, *)` |
| ControlWidget（18） | 原代码全部已有 `@available(iOS 18.0, *)`，保留 |
| AlarmKit（26） | 原代码全部已有 `@available(iOS 26.0, *)`，保留 |
| Info.plist 日历/提醒权限键（17 改名） | `project.yml` 与 `app/DshIOS/Info.plist` 同时新增 `NSCalendarsUsageDescription`、`NSRemindersUsageDescription`（保留 FullAccess 键供 17+） |

## 3. 已知降级（视觉/交互）

1. `@Observable` 属性级刷新 → `ObservableObject` 对象级刷新：高频变化的模型（流式输出、输入框）会带动更多视图重算，性能略降。
2. `.symbolEffect` / `.contentTransition(.symbolEffect)` 动画移除。
3. `defaultScrollAnchor` 移除：时间线初始位置依赖已有滚动逻辑；个别页面初始滚动位置可能与原版不同。
4. `containerRelativeFrame` 用屏幕高度/近似高度替代：短内容时间线在 iPad / 分屏上的底部对齐可能不精确。
5. Live Activity 内 `Button(intent:)` 按钮在 iOS 16 仅显示提示文字（审批/静音/挂断需在 App 内操作）。
6. Mini Apps 小组件在 iOS 16 使用 `StaticConfiguration`：无法挑选显示哪些 App（显示最新 4 个），iOS 17+ 仍可配置。
7. `searchable(isPresented:)` 在 iOS 16 无法程序化打开/关闭搜索栏。
8. `.scrollClipDisabled()`、`presentationCornerRadius` 等 16.4+ 修饰符在 iOS 16.0–16.3 无效果。
9. `registerForTraitChanges` 在 iOS 16 不执行：TabBar 外观跟随深色模式切换可能延后到下一次刷新。
10. Watch App 不可用（iOS 16 配对的是 watchOS 9，iOS 17 的 watchOS 10 才有的 Watch App 被移除）。
11. `SidebarToggle` 的 `.toolbar(removing: .sidebarToggle)` 在 iOS 16 不生效：iPad 侧栏系统按钮保留。

## 4. 构建与 TrollStore 安装

### 4.1 方式 A：GitHub Actions（无需 Mac）

1. 把本改造仓库推送到你自己的 GitHub 仓库。
2. Actions → **iOS 16.1 IPA (TrollStore)** → Run workflow（runner：`xcode-27`，与上游 `ios-build.yml` 相同）。
3. 完成后下载 artifact `FishPocket16-ios16.1-unsigned`（含 `FishPocket16-ios16.1-unsigned.ipa`）。
4. 把 IPA 传到 iPhone，在 TrollStore（巨魔）中打开并安装；TrollStore 会对包内二进制做 ldid 伪签名。
5. 本构建默认 `FISH_POCKET_API_URL=""`（Fish Pocket 账号服务隐藏、不需要 App Attest / Sign in with Apple 服务端验证）。

### 4.2 方式 B：macOS 本地构建（可带 ldid 预签）

```bash
# macOS + Xcode 27.2 + node 24 + xcodegen（cmake/uv 供 libgit2 构建）
brew install xcodegen ldid   # ldid 可选
bash scripts/build-ios16-ipa.sh
# 产物：build/FishPocket16-ios16.1-trollstore.ipa
```

脚本流程：预取 nodejs-mobile / Python / FFmpeg / libgit2 → `scripts/build-engine.sh` → `xcodegen generate` → `xcodebuild -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO` → 若存在 `ldid`：按 `DshIOS.entitlements`、`DshLiveActivity.entitlements`、`DshShare.entitlements` 伪签主二进制与扩展，并对 `Frameworks/*.framework` 做 ad-hoc 重签 → 打包 `Payload/` 为 IPA。若没有 `ldid`，产出未签名 IPA，由 TrollStore 安装时自签。

### 4.3 TrollStore 注意事项

- 独立 Bundle ID / App Group / Scheme 设计成可与 App Store 原版共存；TrollStore 安装不会覆盖原版。
- TrollStore 伪签名下，依赖 Apple 服务端校验的能力不可用：
  - **App Attest**（`DeviceProof` 内部已容错为不带证明的请求；默认关闭 Fish Pocket 账号服务后不会触发）
  - **Sign in with Apple**（原版 Fish Pocket 账号登录在伪签名下会失败；`FISH_POCKET_API_URL` 默认空时功能隐藏）
  - **WeatherKit**（`WeatherService` 需要官方签名 + App ID 配置，`weather.*` 能力会失败，但不影响 App 其他功能）
- HealthKit / HomeKit / EventKit / App Group 等本地权限在 TrollStore 伪签名下可用。
- 项目 Release 的 `preBuildScripts` 要求 `FISH_POCKET_CONTENT_PRODUCER` 非空（cn 版图片元数据署名）；构建脚本已传占位值 `FishPocket16`。
- `project.yml` 中 symlink / 路径依赖 `../native`、`../vendor` 等与上游一致，无改动。

## 5. 未验证项与首次编译时可能需要的微调

本环境无法运行 `swiftc`/`xcodebuild`，以下为需要首次在 macOS 编译时确认的点（按可能性排序）：

1. **Swift 编译器类型推断/并发告警**：`Shared/IOS16Compat.swift` 中 `@ViewBuilder` 条件分支、`dshOnChange` 泛型闭包推断、`DshNavDestinationItemModifier` 泛型 ViewModifier；`@MainActor` 类内 Combine `sink` 闭包调用 `objectWillChange.send()` 在 Swift 5 语言模式下通常只是警告。
2. **`@StateObject` 初始化**：3 个无初值的 `@StateObject`（`BotDetailView.schedules`、`BotRoomDetail.schedules`、`ImageGenProviderPage.draft`）已把 `_x = State(initialValue:)` 改为 `_x = StateObject(wrappedValue:)`；需确认无其他同类点。
3. **`@ObservedObject` 自定义 init**：已把 3 处 init 中的 `self.model = model` 改为 `_model = ObservedObject(wrappedValue: model)`；若还有其他间接赋值（条件分支/闭包中），按同样方式处理。
4. **`@OptionalObservedObject`**：自定义 `DynamicProperty` 内嵌 `@StateObject`；若特定 Swift 版本表现异常，可把 `OptionalObservedObject` 改为在视图里手动拆成「有/无模型」两个子视图。
5. **ActivityKit 16.1 旧 API**：`Activity.request(attributes:contentState:pushType:)`、`update(using:)`、`end(using:dismissalPolicy:)` 的精确参数标签以 Xcode 27 SDK 为准（已按 Apple 16.1 API 书写）。
6. **`onGeometryChange` / `@Entry`**：依赖 Xcode 16+ 的 back-deployment / 宏展开；Xcode 27.2 满足。若编译器仍提示 iOS 17+ 不可用，需为 52 处 `onGeometryChange` 加 `#available(iOS 17)` 回退（用 `GeometryReader + PreferenceKey`）。
7. **`dshOnChange(of:initial:)` 中 `initial: true` 语义**：首次 `onAppear` 时以 `(value, value)` 触发一次，与原 iOS 17 `initial: true` 语义一致（原闭包的首参在初始调用时等于当前值）。
8. **`ContentUnavailableView` 兼容视图**：同名遮蔽 SwiftUI 类型；若 Swift 报歧义，可把项目内类型重命名为 `DshContentUnavailableView` 并全局替换 43 处调用。
9. **LiveActivity/Share extension 的依赖**：`Shared/IOS16Compat.swift` 已加入 App / LiveActivity / Share 三个 target 的 sources（Share 是在 `project.yml` 显式添加的）；`Shared/IOS16Compat.swift` 引入了 `ActivityKit` 之外只有 `AVFoundation`/`EventKit`/`Combine`，扩展 target 均可用。
10. **`WidgetBundle` 的 `if #available ... else ...`**：已在 `DshLiveActivity.swift` 的 `WidgetBundle` builder 内使用 `if #available(iOS 17.0, *) { MiniAppsWidget() } else { MiniAppsStaticWidget() }`；如果该 SDK 的 `WidgetBundleBuilder` 不支持 `else` 分支，可把 `MiniAppsStaticWidget` 也改成允许 iOS 17（但需避免两个 widget 同 kind 冲突，改用不同 kind 并在 16 上只注册静态版）。

## 6. 新增/修改的关键文件

新增：
- `app/Shared/IOS16Compat.swift` — 兼容层（ContentUnavailableView、DshScrollBounceBehavior、OptionalObservedObject/ObservedBox、dshOnChange/dshOnChangeInitial、dshWillChange/dshForwardChildChanges、dshBinding、iOS 16.4/17 修饰符包装、dshNavigationDestination、dshRecordPermission、dshRequestEventWriteAccess 等）
- `app/DshIOS/Core/ActivityCompat.swift` — ActivityKit iOS 16.1 兼容包装
- `scripts/build-ios16-ipa.sh` — macOS 构建 + ldid 伪签 + IPA 打包脚本
- `.github/workflows/ios16-ipa.yml` — GitHub Actions macOS 构建 workflow（手动触发）
- `IOS16_ADAPTATION.md` — 本文档

修改（197 个文件）：
- `app/project.yml`（部署目标 16.1、Bundle ID / App Group / Scheme / 显示名、移除 Watch target、Share sources 增加兼容层、Info.plist 新增两枚旧权限键）
- `app/DshIOS/Info.plist`（同步 `NSCalendarsUsageDescription`、`NSRemindersUsageDescription`）
- `app/DshIOS/**`、`app/Shared/**`、`app/LiveActivity/**`、`app/ShareExtension/**` 下大量 Swift 源码（见第 2 节统计）

## 7. 验证状态

| 项目 | 状态 |
|---|---|
| 源码级 API 替换 + 残留静态扫描（括号/旧 API） | 已完成（`check_residual.py` 无未覆盖的未守卫 iOS 17+ API；括号告警为字符串插值导致的检查器误报，与原始文件一致） |
| `xcodegen generate` + `xcodebuild` 编译 | **未执行**（需 macOS + Xcode 27；本机 Windows/WSL 无 Swift 编译器、无 Xcode、无 SwiftUI iOS SDK） |
| 真机 / TrollStore 安装运行 | **未执行** |
| 单元测试 | **未执行** |
