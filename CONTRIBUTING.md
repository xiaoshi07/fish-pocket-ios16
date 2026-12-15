# 参与贡献

欢迎提 issue 和 PR，中文或英文都可以。

**提 issue 用模板**：[新建 issue](https://github.com/imsai-sh/fish-pocket/issues/new/choose) 时按类型选「问题报告」「功能建议」「商用授权和改造版说明」，都不是的选「其他」，照表单填。问题报告要写清 App 版本和 build 号、设备型号、系统版本、复现步骤，最好附上截图；我们要先复现才能定位。信息不全的 issue 会请你补充，补齐后再处理。怎么用、在哪设置这类问题，先到 README 里的交流群或 Discord 社区问。

**每个 PR 都要关联一个 issue**，PR 描述里用 `Fixes #<编号>` 关联，合并后它会自动关闭。什么时候可以动手写代码，按改动的类型分：

- **功能性的改动，先讨论、后动手。**新功能、改现有功能的行为或交互、改界面布局和流程、加依赖或第三方代码，都先用「功能建议」开 issue，写清楚要解决的问题、使用场景和打算怎么做，等维护者在 issue 里明确同意后再写代码。没经过讨论就提的功能 PR，我们会先关掉，请你回到 issue 里讨论；方向定下来后再重新打开或另提。
- **bug 修复这类改动，可以直接提 issue 和 PR。**修崩溃、报错、显示不对，改错别字、文档和翻译，这类不改变功能设计的，开好 issue 写清问题和复现步骤，就可以同时提 PR，不用等讨论。

拿不准算哪一类的，按功能性的改动处理，先开 issue 问。

## 开始之前

构建和运行见 [README](README.md#快速开始)，代码怎么分层、一块功能在哪些目录，先看 [架构说明](docs/architecture.md)。需要 macOS 和 Xcode 27 或更高版本，版本要求和 README「快速开始」一致。

## 提 PR 前必须做完

**编译和测试由你在自己的 Mac 上做完再提交，不能交给维护者。** 仓库的编译检查不一定在每个 PR 上跑，跑了也只看能不能编译，不跑测试、不看界面，代替不了你自己的验证。没在本机编译、测试过的 PR 我们不会审，会请你补测后再提。

1. **本机编译通过。** 运行 `scripts/run-sim.sh`，它会准备依赖、组装引擎、用 Xcode 编译并装到模拟器上。没有 Mac 或 Xcode、编译不了，就先不要提 PR，可以在 issue 里描述问题和思路。
2. **改了界面，在模拟器上实际跑过、看过。** 走一遍你改的流程，浅色和深色都看一眼；改的是 iPad 或 iPhone Duo 的布局，就在对应的模拟器上看。默认设备是 `iPhone 17 Pro`，用 `SIM_DEVICE` 换别的。模拟器能创建进程而真机不能，涉及进程的改动要确认走的是模拟层，不能只看模拟器结果。
3. **动了 `engine/`，引擎测试全绿。** 首次运行要先构建 git addon，动了图片处理（`native/image`、`sharp` 替身）的再构建 image addon，否则对应的测试会报不存在或被跳过：

   ```bash
   scripts/build-git-addon.sh
   ```

   ```bash
   scripts/build-image-addon.sh
   ```

   ```bash
   (cd engine && npm ci && npm test)
   ```

   `npm test` 就是 `node --test test/*.test.mjs`，在宿主机的 Node 24 上运行，git 测试会用系统的 git 对照输出。

4. **动了有单测的 Swift 代码，跑单测。** `app/UnitTests` 里的测试和它们用到的源文件列在 `scripts/test-swift-units.sh` 里，改到其中的文件就运行：

   ```bash
   scripts/test-swift-units.sh
   ```

5. **改了界面文案，翻译全覆盖。** 照下面「界面语言」一节补齐各语言的译文，再运行：

   ```bash
   node scripts/strings-coverage.mjs
   ```

6. **PR 描述里写清楚测了什么。** 在哪台设备或模拟器、哪个系统版本上，验证了哪些流程，跑了哪些命令、结果如何；没测的也写明。改了界面的附上截图（改前改后各一张更好）。

PR 模板里有同样的勾选清单，提交时逐项勾上。

## 调试

- 引擎日志在 App 容器的 `Library/Application Support/dsh-ios/root/home/dsh/.ios/engine.log`。
- Debug 构建里，把导出 `default` 函数的 `*.mjs` 放进容器的 `Library/Application Support/dsh-ios/root/home/dsh/.ios/debug/`，引擎会执行它并写出 `*.mjs.out`。
- Debug 构建可以用 `-dshOpen drawer|workbench|approval|timeline|settings|plugins|store|schedules|signin|support` 直接打开页面。

## 约定

- **不改引擎文件：** 执行层只通过 cordis 服务替换（`ctx.subprocess`、`ctx.sandbox`）和 Node 层模拟适配，不改 `node_modules` 里的文件。
- **钉死依赖：** 依赖版本写死在 `engine/package.json`、`scripts/build-nodejs-mobile.sh` 和 `scripts/fetch-python.sh` 里；下载下来的包都带 sha256 校验，Node 的配方按提交号取，它生成的源码树有哈希校验。
- **git 输出和真 git 一致：** 改 `engine/runtime/git` 时，在 `engine/test/git/*.json` 里加场景，用宿主机 git 对照。
- **同步环境说明：** 执行层能用的命令有变化时，同步改 `engine/skills/ios-environment/SKILL.md`，Agent 靠它判断能做什么。
- **只移植能力：** 对齐官方 Web UI 时移植的是能力，不是网页的样子，交互按 iOS 习惯设计。取舍见 `docs/webui/parity.md`。

## 界面语言

原生界面用中文写，翻译放在 String Catalog [`app/Shared/Localizable.xcstrings`](app/Shared/Localizable.xcstrings) 里，源语言是 `zh-Hans`。目前有简体中文、繁体中文、英文、西班牙语、日语和韩语，跟随系统语言，也可以在 App 设置页的「语言」里单独选，重启 App 后生效。它和系统「设置 → Fish Pocket → 语言」写的是同一个设置，系统那一项只在系统语言列表里有两种以上语言时才出现。都不匹配时显示英文。

- **写界面文字：** 代码里直接写中文。`Text("设置")`、`Button("取消")` 这类 SwiftUI 字面量会自动进 Catalog；先存成 `String` 再显示的文字要写成 `String(localized: "…")`，不然不会被翻译。
- **只翻界面：** 日志、注释和发给 Agent 的提示词不翻译。
- **专业名词跟官方走：** 插件、审批、计划模式、子智能体这类名词，以及和官方 Web UI 意思相同的句子，优先用官方 Web UI 的译法。官方词典在 `@deepseek-ai/dsh-client-ui-*` 各包的 `lib/client.js` 里（MIT），已有 zh、en、ja、es、fr、de、ru、pt 八种，没有韩语；韩语的术语以 App 里已有的译法为准，保持前后一致。
- **繁体中文按台湾用词写（`zh-Hant`）：** 香港、澳门的系统也会退回到它。直接翻译，不要用 OpenCC 这类简繁转换工具或机器翻译生成初稿，它们一词多义时常选错。系统 App 和 iOS 功能用 Apple 台湾版的名字（行事曆、聯絡人、捷徑、小工具、鎖定畫面、主畫面、動態島），产品名词照已有译法（智能体 → AI 代理，插件 → 外掛，会话 → 對話，群聊 → 群組，私聊 → 私訊，审批 → 核准，定时任务 → 排程任務，头像 → 大頭貼）。
- **引擎给的文字不用翻：** 插件说明、配置项描述这类 `{en, zh, …}` 文字按界面语言取（`AppLanguage`），没有对应语言时用英文。
- **定时任务的规则描述**（「每天 9:00」这类）是从官方 `dsh-client-ui-schedule` 移植的词典，在 `app/DshIOS/Views/ScheduleCron.swift` 的 `ScheduleText` 里，不在 Catalog 中。

**加一种语言：**

1. 在 `app/project.yml` 的 `CFBundleLocalizations` 里加上语言代码（如 `fr`），再运行 `xcodegen generate`；在 `AppLanguage.choices` 里加上它和它自己语言里的名字（如 `("fr", "Français")`），设置页的「语言」菜单才会有这一项。
2. 在 `Localizable.xcstrings` 和 `app/DshIOS/InfoPlist.xcstrings` 里给每条字符串加这个语言的译文，`state` 写 `translated`。Catalog 是 JSON，没有 Xcode 也能编辑。
3. 在 `ScheduleText` 里照 `en`、`es` 加一张这个语言的表，内容取官方 `dsh-client-ui-schedule` 里同名的词条（官方没有的语言自己翻，如 `ko`、`zhHant`），并在 `table` 里按语言代码选用它。
4. 运行 `node scripts/strings-coverage.mjs fr` 查漏翻的字符串。

在 Xcode 里构建后，新写的界面文字会自动出现在 Catalog 里。不用 Xcode 时，在 Mac 上可以运行 `scripts/sync-strings.sh` 同步。

只改翻译的 PR 也一样：提交前照「提 PR 前必须做完」在本机编译，在模拟器上切到改过的语言看一眼，文字没有截断或溢出。

## 许可证

提交贡献即表示你同意以 MIT 协议授权你的贡献，并确认你有权这样做。项目整体按 [LICENSE](LICENSE) 发布，也就是 MIT 加几条附加限制，你的贡献会随项目一起分发，包括作者对外给出的商用授权。

- **不要拷贝 AGPL 或 GPL 代码**，比如 DSH Go。需要参考时只看思路和协议，自己实现。
- **libgit2 只能原样链接**，不改它的源码。需要的行为放在 `native/git` 或构建参数里。
- 引入新依赖或第三方代码时，同步更新 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

## 隐私

提交前请确认没有带上密钥、token、个人邮箱、本机绝对路径、内网地址或设备标识。日志和截图也一样。
