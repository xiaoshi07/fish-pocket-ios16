# Fish Pocket 开发说明

## 架构图

`docs/architecture.md` 是给合作开发者看的分层说明：总图（`docs/assets/architecture-*.svg`，README 也用）只画三层（App、DSH 引擎和插件、iOS 兼容层）和层间怎么连，每块的细节是下面的子图（`docs/assets/architecture/`）。子图和总图同一种画法，不用 Mermaid（用户嫌它丑）。

- 加了新的一块功能、新的层间连接，或者把东西从一层挪到另一层时，在同一个 PR 里更新对应的子图；总图只在层或层间连接变了时才动。
- 图都不手改 SVG：总图改 `docs/assets/architecture.mjs`，子图改 `docs/assets/architecture/details.mjs`（框的位置、文字、连线都在里面），跑 `node docs/assets/architecture.mjs` 重新生成（每张一个白底 SVG，不做深色版），自己看一眼渲染结果（文字有没有出框、线有没有交叉）再提交。
- 新的 Agent 可用命令或本机工具，按那份文档「内嵌 CLI 和本机桥」一节判断归在哪：命令自己跑完的是内嵌运行时，入口是命令或工具、实现落到 iOS 框架或 App 的是本机桥，两种都在底层。

## 大陆版和国际版

App Store 上有两个 App：大陆版（`com.wsw.dsh-ios`）和国际版「Fish Pocket Global」（`com.wsw.fishpocket.global`）。它们是同一个 App，代码和仓库是同一套，只是 Bundle ID 不同；功能也一样，只有大陆版能用的模型和生图服务少一些（见本节最后几条）。

- `app/project.yml` 把 App、灵动岛、分享扩展、手表四个 target 写成模板（`targetTemplates`），每个版本各生成一组。大陆版是 `DshIOS`、`DshLiveActivity`、`DshShare`、`DshWatch`，用工程级的设置，scheme `DshIOS`；国际版是同名加 `Global` 的一组，套设置组 `GlobalEdition`，scheme `DshIOSGlobal`。两组只差 `DSH_EDITION`（`cn` 或 `global`）、`DSH_BUNDLE_ID`（扩展、手表在它后面加后缀）、`DSH_APP_STORE_ID`、`DSH_DISPLAY_NAME`、`DSH_APP_ICON`、`DSH_LAUNCH_MARK`、`DSH_APP_GROUP`、`DSH_URL_SCHEME`、`DSH_LEGACY_URL_SCHEME`。
- 国际版在主屏幕上叫「Fish Pocket Global」，主图标是珊瑚色的大肥鱼（`AppIconGlobal`，手机和手表各一份，由 `docs/design/brand/make-icons.py` 生成），装在同一台手机上能和大陆版分开。启动画面、「正在启动引擎」那一页的标志也是本版本主图标的圆角版（`LaunchMark` / `LaunchMarkGlobal`，同一个脚本生成，`DSH_LAUNCH_MARK`）。换图标页里「大肥鱼」显示的是本版本的主图标；代码里要用主图标的图时用 `AppStoreApp.iconName` / `iconImage`，要用启动标志时用 `AppStoreApp.launchMark`，不要写死 `"AppIcon"`、`"LaunchMark"`。
- 国际版有自己的 App Group 和链接前缀 `fishpocketglobal`，不注册旧的 `dsh`（老用户的图标和快捷指令指向大陆版）。两个版本能装在同一台手机上，数据互不相通。
- **为什么是两组 target，不是一个 target 两套配置**：Xcode Cloud 按 App target 认 App，一个 target 只对应一个 App Store App，建工作流时只看 Release 配置的 Bundle ID。Xcode Cloud 上每个版本一条工作流，各选自己的 scheme。
- **改 target 的东西改模板**（源码目录、依赖、Info.plist、权限），两个版本一起变；只给一个版本的值，大陆版放工程级 `settings`，国际版放 `GlobalEdition`。`DshRoot`、`DshAec3` 两个版本共用一份。动了模板或工程级设置后，对比一下大陆版四个 target 改前改后的 `xcodebuild -showBuildSettings`，确认大陆版没被带着变。
- 代码要知道自己是哪个 App Store App 时（更新检查、评价和分享用的 App Store 页面、分享海报的二维码），用 `Core/AppStoreApp.swift`：它从构建设置读 Bundle ID 和 App Store ID，不读运行时的 Bundle ID，侧载的包会被重签成别的 ID。不要在代码里再写死哪个版本的 ID。分享海报的二维码按它现场生成，不是图片素材。
- **两个版本的 Fish Pocket 账号不互通**：每个版本连自己的 Fish Pocket 服务（构建时的 `FISH_POCKET_API_URL`，Xcode Cloud 上每个版本的工作流各填自己的地址），同一个 Apple ID 在两边是两个账号，余额、订阅各算各的。两边卖的积分包和订阅是同一套，App Store 的商品 ID 只属于一个 App，国际版用自己的商品 ID，服务按 `/v1/products` 请求头 `x-client-bundle`（签名的 Bundle ID）给它国际版的 ID。商品 ID 对照表和开关写在后端的 API 说明里。以后加积分包或订阅档位，两个 App 在 App Store Connect 上都要建。
- **发给 Fish Pocket 服务的每个请求都带 `x-client-bundle`**（签名的 Bundle ID，`FishPocketAPI.clientBundle`）：`FishPocketHTTP` 和语音中转的握手自动带上；引擎的 `fish-pocket` 线路从环境变量 `FISH_POCKET_CLIENT_BUNDLE` 读到它，对话和读模型列表时带上。后端靠它记下每个请求来自哪个 App，签发 runtime key 时也记下，引擎拿 key 发的请求（对话、生图）按 key 记的算。除了记录，后端只按它决定一件事：给这个版本哪些对话模型（见「模型选择」）。以后新加直连服务的请求，也要带上它。
- **大陆版只列中国大陆的服务，用户自己填地址的不限制。**版本看 `DSH_EDITION`（大陆版 `cn`，国际版 `global`），写进 Info.plist 的 `DshEdition`，由 `Core/Edition.swift` 读；没写的一律按大陆版。限制的只是 App 自己在原生界面上列出来的服务商：「其他模型服务」的目录里只留中国大陆厂商自己的服务（`Edition.mainlandModelProviders`；kimi-coding、xiaomi、ant-ling 是厂商只有一个地址的），DeepSeek、Fish Pocket 照常；生图只留 Seedream、DashScope、智谱，加上只连用户给的地址的 OpenAI 兼容渠道（中转站，Fish Pocket 账号也是其中一个）和 ComfyUI（`ImageGenProvider.inMainlandEdition`），ChatGPT、Grok、Google 的订阅登录不列；「全部设置」和插件详情页不列「其他模型服务」和生图这两张通用表单（`Edition.showsForm`），它们的选项里有所有服务商。自定义 API、中转站、公司内部的服务、改接口地址都是正常需求，不限制。`engine/test/edition.test.mjs` 读这两份名单，查每一家还在 pi-ai 目录和生图插件里、默认地址还在中国大陆。连接器列哪些由服务端按版本下发（见「连接器清单：服务端下发」），邮箱页的说明大陆版不提 Gmail。Fish Pocket 服务、语音、插件市场、远程控制、聊天软件不在这条规则里。国际版完全不受影响。
- **只管原生界面，网页版、第三方插件、Agent 配的不管，用户以前配好的也不动。**界面上不列就是全部限制：引擎不拦设置写入、网页路由和工具调用，也不在 skill、给模型的说明里写「不要用某某服务」去约束 Agent。升级上来的老用户以前配好的境外服务一律保留、照常能用（选模型的列表里照样有它们的模型，生图的默认还是原来那家），只是没了再配置的入口，所以也不用提示什么。替用户写的只有两处：一是生图插件自带的默认是 Google，默认没设过、也没存 Google 的 Key 时（新装就是这样），大陆版把默认设成 Seedream（`Edition.settleImageDefault`），设过的、在用 Google 的都不动；二是用自己的方舟 Key 生图时，图上的「AI 生成」水印大陆版一律加，设置页不给「不添加」，保存时总写「添加」，以前选了「不添加」的升级后改回一次（`Edition.settleImageWatermark`），之后网页版、Agent 再改的不管。生图设置页「默认使用」里，当前默认是境外服务时照样列着它，换走后才不列。
- **大陆版用自己的 Key 或地址，不要求登录、不送审，只在配置时说清楚**（`Views/OwnServiceNotice.swift`）：「其他模型服务」、DeepSeek API Key、自定义 API（中转站）、改接口地址，生图里用自己的 Key 或地址的渠道（含 OpenAI 兼容渠道和 ComfyUI），语音里火山引擎自己的 Key，配好就能直接用，不用登录 Fish Pocket 账号，内容也不经过 Fish Pocket 的服务器。原因：这些请求从手机直接发给用户自己选的服务商，回复由那家的模型生成，内容安全由那家负责；同类产品（TRAE 国内版、腾讯 WorkBuddy、OpenCat、Chatbox）也都是这样。以前有过一道引擎里的检查（没登录、没绑手机号就不发，每一轮送 Fish Pocket 服务审核），已经整个拿掉，别加回来。要做的是在配置时把这件事写清楚：
  - **说明页，每次都弹**（`OwnServiceNotice`）：每次开始配置任意一种自带 Key 时都弹出，点「我已了解，继续」才往下配，点「取消」就退回、不保存。不记「看过了」，打开配置页、点开始配置的按钮都会再问（用户要求每一次设置都提醒，尤其是「模型」页的添加提供商和自定义 API）；同一次操作里按钮刚问过、紧接着打开的配置页不再问第二遍（`justAccepted`）。老用户以前配好的照常能用、不拦。配置页加 `.ownServiceGate()`（取消时关掉这一页），开始配置的按钮先 `await OwnServiceNotice.confirm()`。
  - **配置页底部一行**（`OwnServiceFooter`）：上面这些配置页底部都有一行短说明；DeepSeek API Key 的弹框、「添加 DeepSeek API Key 开始使用」和网页搜索里的旧版 DeepSeek 搜索没有页底，写在它们自己的说明下面。
  - 说明页和那一行的文字是用户审定的，一字不改。现在接上的入口：模型设置的 DeepSeek API Key、首次使用的「添加 DeepSeek API Key 开始使用」、「模型」页的添加提供商和每个提供商的编辑页（含高级里的 API 地址）、自定义 API、生图的每个 API Key 渠道和 ComfyUI、语音输入 / 朗读 / 语音通话里选火山引擎自己的 Key、「全部设置」和插件详情页里模型服务的通用表单（`llm-` 开头的，DeepSeek 账号除外）、网页搜索选旧版 DeepSeek 搜索时。以后新加用户自己填 Key 或地址的模型、生图、语音服务入口，同样接上这两样。国际版两样都没有。
  - **换到不是 Fish Pocket 的连接方式、登录 DeepSeek 账号前，也每次说清楚**（`Views/LineNotice.swift`，和说明页同一种底部卡片 `NoticeCard`，文字另写，说明页的不动）：选模型的列表（`ModelSearchList` 的每个入口：新会话顶栏、标题菜单、「＋」面板、默认模型、Bot 的模型页）、新建 Bot 的模型、Bot 还没有模型时那张卡片，切过去的连接方式和当前的不同、又不是 Fish Pocket 时先弹「切换到「名字」」，同一种连接方式里换模型不弹，点「取消」就不换。登录 DeepSeek 账号前（`SignInSheet.start()`，各处的「登录 DeepSeek」都走它）先弹「使用你自己的模型服务」。两张都写：对话从这台设备直接发给服务商、不经过 Fish Pocket 的服务器，Fish Pocket 不做安全审核、内容安全自己负责，AI 的回复要注意甄别。以后新加能换到这类连接方式的入口，同样接上。
- **大陆版里用户自己填的内容都要登录 Fish Pocket 账号并过审核，和 AI 的对话除外**（`Views/FishPocketGate.swift`、`Core/NameCheck.swift`、`Core/AvatarCheck.swift`）。文字一律走 `/v1/texts/check`，**一次保存的几项放进同一个请求**（`{"scene":…,"items":[{kind,text}]}`，最多 16 项，回 `{ok, refused:[kind]}`），不逐项发；照片走 `/v1/avatars/check`（Bot 是 `bot`、群聊是 `group`、Mini App 的图标是 `miniapp`，图缩到 512 像素以内转 JPEG）。**每个审核请求都带 `scene`**，说明是在哪个功能里填的（`ReviewScene`：`bot_create`、`bot_profile`、`group_create`、`schedule_edit`、`pet_rename` 等），以后服务端可以按场景分别处理。查的有：Bot 和群聊的名字（`bot`、`group`），Bot 的「负责什么」、工作说明、新建时的第一件事（`bot_role`、`bot_instructions`、`bot_brief`），群公告、新建群聊的第一句话、群目标（`group_notice`、`group_brief`、`group_goal`），定时任务的名字和要做的事（`schedule_title`、`schedule_prompt`），团队设置里的能力（`capability`），语音消息「什么时候发」的规则（`voice_rule`，大陆版改成点「保存」再存），桌宠名、自定义音色名（`pet_name`、`voice_name`），以及 Bot 和群聊的照片（新建 Bot 时也能直接选照片），Mini App 的图标（Agent 画的，见 Mini Apps 一节的「图标」）。只在用户新建、修改的那一下查，已经存下的不回头补查（以前进 Bot 列表时会补查已有的群名、不能用的改回成员名，已经去掉）。不查的：会话改名（会话的标题是 AI 起的，AI 写的东西已经审过），文件夹、终端、自定义连接器的名字（太多、太细），和 AI 的对话（输入框、回答 Agent 的提问、Bot 卡片里的表单、记忆对话、Mini App 发给 Agent 的话，照原来的策略由服务端在对话时审），举报，API Key、令牌、密码、地址、端口、邮箱、手机号、验证码和邀请码、定时规则、搜索框、插件和模型的配置表单，监护人的称呼和手机号（只存在本机），密钥的「用途」，Bot 起草的邮件正文，桌宠导入的文件，内置形象，「移除照片，显示成员」。保存时没登录的先弹一张卡说为什么（`FishPocketGate.Reason`，Bot 和群聊的资料、名字、照片、其他内容各一句），点「登录」打开 Fish Pocket 登录页（`FishPocketPage`，登录完、要绑手机号的绑好后自己关），登录后再查，不登录存不了。弹出页里的提示要盖在弹出页上面，弹出页加 `.sheetNotices()`。新加用户能填的地方，按这条接上 `NameCheck.review`（自己显示原因）或 `NameCheck.approve`（没过时弹提示），`kind` 在 App 的 `NameCheck.Kind` 和服务端的名单里同时加，在 `ReviewScene` 里给它一个新的场景。只有明确回 `{"ok":false}` 才拦，别的回复、出错、3 秒超时都放行。一个账号短时间内要审的太多时，服务端回 `{"ok":false,"limited":true}` 而不是 429（429 会被放行，等于让故意把次数用完的人下一个直接不审），这不是对内容的结论：照片提示「操作太频繁，请稍后再试」，不记到本机；Mini App 图标接着等审核，下次再问；文字照没通过显示。查过的结果存在本机，但保存时每次都重新问服务端（服务端自己按内容缓存），服务端连不上时才用本机记下的结果：审核关着时放行过的内容，打开审核后再保存照样会被查。Agent 用 DS Bot 自己的工具（`create_bot`、`update_bot`、`create_group`、`update_group`）建 Bot 和群、改名字、文字和照片，不审、也不要求登录：Agent 写的东西在对话里已经审过（以前引擎里拦过一阵，已经整个拿掉，别加回来）。唯一的例外是 Agent 给 Mini App 画的图标（用户定的）：对话审核只看文字，SVG 里画的人像只是一串坐标，用户自己的 Key 聊天时对话本身也不审，而图标会显示在 Tab 栏这类 App 自己的界面上。网页版里改的也不管。国际版不查、不要求登录。
- **大陆版举报要登录**（`ContentReportButton`）：回复、Bot 私聊、群聊消息、图片、语音消息长按菜单里的「举报」，没登录时先走同一张卡和登录页，登录后接着打开举报页；`POST /v1/content-reports` 只带着账号发（`FishPocketAccount.sendSignedIn`），登录失效了报错，不匿名发。
- **模型提供商显示中文名**（`Edition.providerName`，紧挨 `mainlandModelProviders`）：中国大陆厂商的服务在「模型」页的添加列表、提供商列表和编辑页、选模型列表的卡片、插件详情页里都显示中文名（简体、繁体写中文，别的语言写英文或品牌名），「模型」页的两张列表里 id 用灰色小字标在名字下面。不在表里的照旧显示 pi-ai 给的名字。国际版用同一张表。`mainlandModelProviders` 加了新的一家，这里同时补上它的中文名和译文。
- **大陆版的「探索 → 其他」一直有一行「国际版」**（`GlobalEditionOffer.listed`），不看在哪个区的 App Store，打开 Fish Pocket Global 的 App Store 页面（`DSH_GLOBAL_APP_STORE_ID`，`Core/GlobalEditionOffer.swift`）；国际版没有这一行。Fish Pocket 登录页和绑定手机号页底部也有一行「非中国大陆用户，请访问国际版 Fish Pocket Global。」（`GlobalEditionNote`，两处同一个组件）。另有一张只弹一次的推荐页（`GlobalEditionSheet`，排在「新功能」后面），只给在中国大陆以外的 App Store 用大陆版的人（`Storefront`，不看设备地区），现在关着（`GlobalEditionOffer.announces`），打开后没看过的人弹一次。Debug 版用 `-dshStorefront USA` 当成在美国区，`-dshOpen globaledition` 直接打开推荐页。
- **以后新加能让用户选服务商的入口**（新的模型、生图、语音服务，插件升级带来的新服务商），先判断大陆版列不列：App 自己列出来的境外服务，界面上按 `Edition.isMainland` 不列；用户自己填地址的照常。升级 DSH、pi-ai 或 dsh-image-gen 后照这条过一遍，「全部设置」里新出现的表单也看一眼选项。

## 「新功能」弹窗：每次发版怎么更新内容

用户升级后第一次打开 App，会弹出一个「新功能」页面；设置 → 关于 → 新功能 也能再看。内容全部写在 `app/DshIOS/Core/WhatsNew.swift` 的 `releases` 里，弹出逻辑不用改。

### 加内容

`releases` 按从新到旧排列，新条目加在最前面。

- **新版本**：加一条 `Release(version: "1.2.0", features: [...])`。`version` 要和 `app/project.yml` 里的 `MARKETING_VERSION` 一致。App 还没到这个版本时条目不会显示，所以可以提前写。
- **同一版本的后续 build 又加了功能**（比如 TestFlight）：再加一条 `Release(version: "1.1.0", build: 20, features: [...])`。`build` 写第一个带这些内容的 build 号，`features` 里只写这次新增的。build 号由 Xcode Cloud 分配，提交时还不知道确切是几，写「目前最大的 build 号 + 1」就行：App 的 build 号大于等于它时条目就会显示。
- **只修 bug 的版本**：不加条目，也就不会弹。

每条 `Feature` 由三部分组成：一个 SF Symbol、一句标题、一行说明。只写用户能感知到的亮点，一次 3～5 条，不要写成修复列表。

### 文案翻译

标题和说明先写中文，然后：

1. 跑 `scripts/sync-strings.sh`，把新文案同步进 `app/Shared/Localizable.xcstrings`。
2. 给新词条补上 `en`、`es`、`ja`、`ko`、`zh-Hant` 翻译，照下面「界面翻译」一节的规则直接翻。
3. 跑 `node scripts/strings-coverage.mjs`，确认各语言都是全覆盖。

同步脚本有时会顺带改动其他旧词条，提交前看一下 diff，只保留这次自己加的部分。

### 弹出规则（已经实现，了解即可）

- 新装用户不弹。从 1.0.x 升级的老用户靠本地已有的设置识别，会弹。
- 同一个版本、同一个 build 只弹一次。决定弹出的那一刻就记为已看过，用户点「继续」、点 ✕、下滑关掉或直接杀掉 App，都不会再弹。
- 升级到某个版本时，这个版本下所有没看过的条目会合并成一次显示。
- 只有看过这个版本之后，后续 build 又加了条目，才会再弹，而且只弹新增的部分。这时版本胶囊里带上 build 号，比如「版本 1.1 (20)」，表明是新 build 的内容，不会让人以为是重复提醒。

### 注意

- 已经发出去的条目，不要改它的 `version` 或 `build`，否则看过的人可能会再弹一次，或者有人会漏看。
- 本地自测用 Debug 版的启动参数：`-dshVersion 1.1.0 -dshBuild 20` 让 App 当成这个版本和 build 运行；`-dshOpen whatsnew` 直接打开弹窗。这些参数只在 Debug 版里生效。

## 界面翻译

所有语言的译文，包括繁体中文，都由做这次改动的 Agent 自己逐条直接翻译。不用 OpenCC 这类简繁转换工具，也不用机器翻译服务或脚本批量生成初稿，再拿来校对也不行：大模型直接翻最准，转换工具只会逐字逐词替换，一词多义时常选错（比如把「权限」转成「許可權」、「连接」分不清連線和連結）。

- 文案多的时候可以分批交给子 Agent 翻，但每一批都要由 Agent 读原文直接翻出来。
- 繁体中文按台湾用词写，系统 App 和 iOS 功能用 Apple 台湾版的名字，产品名词跟已有译法保持一致，术语见 `CONTRIBUTING.md` 的「界面语言」。
- 脚本只用来做机械检查：覆盖率、格式占位符是否和原文一致、有没有残留简体字。

## Xcode Cloud 构建

推送到 `release` 分支且改到 `app`、`engine`、`native`、`scripts` 任一目录时，Xcode Cloud 会自动归档一次，发到 TestFlight；只改文档不触发。合进 `main` 不出包。影响打包的东西都放在这四个目录里，新增的也照此放。

- 工程文件不进仓库。Xcode Cloud 克隆后跑 `app/ci_scripts/ci_post_clone.sh`：装工具、下载 nodejs-mobile 和 Python、编译 libgit2、组装引擎、生成工程。这个脚本在 Mac 上也能直接跑，改完先本地跑一遍。
- build 号由 Xcode Cloud 分配，每次构建加 1，失败的也占号。脚本把它写进生成的工程，`app/project.yml` 里的 `CURRENT_PROJECT_VERSION` 只对本地构建有效。
- Fish Pocket 账号要构建时带上服务地址才会出现（`FISH_POCKET_API_URL`，`app/project.yml` 里默认为空）。云端构建从工作流的环境变量读它，脚本写进生成的工程；本地构建从 `.env.local` 读它（不进 git，照 `.env.local.example` 写；Claude Code 新建 worktree 时按 `.worktreeinclude` 拷过去），`scripts/run-sim.sh`、`scripts/run-device.sh` 自动带上，打包时会打印账号功能是开还是关（不设是正常的，账号不是必需的）；自己手写 `xcodebuild` 时要在命令行上传。两个版本连的是不同的服务（见「大陆版和国际版」），本地构建国际版时把地址换成国际版的。没带地址的构建里看不到这个功能，「新功能」里也不提它。
- 图片元数据里写的生成方编码（`FISH_POCKET_CONTENT_PRODUCER`，`Views/AIMark.swift`）和服务地址一样，云端从工作流的环境变量读，本地从 `.env.local` 读。**大陆版的 Release 构建没设它会直接报错停下**（`project.yml` 里 App 的「Check content producer code」），所以大陆版的 Xcode Cloud 工作流和本地打提审包都要带上；Debug 和国际版没设时照旧写「Fish Pocket」。
- 改了 `app/project.yml` 里 SwiftPM 依赖的版本后，本地构建一次，把 `app/DshIOS.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` 拷到 `app/ci_scripts/Package.resolved`。Xcode Cloud 不自己解析版本，两边对不上会构建失败。

### 分支

- **`main`**：默认分支，日常开发都在这里。PR 都合进 `main`，合多少次都不会出包。
- **`release`**：出包用，只从 `main` 往前走。攒够一批要发的改动，确认 `main` 上的 GitHub 编译检查是绿的，再把 `main` 推过去：
  ```bash
  git push origin main:release
  ```
  这是快进推送，不用开 PR。推上去就开始云端构建，过审后会发给公开测试用户，所以只推真打算发出去的东西。
- **紧急修复**：从 `release` 开分支修，PR 合进 `release` 出包，然后把 `release` 合回 `main`。这样 `main` 包含了这次修复，下次推 `main:release` 仍然是快进。
- 不要强推 `release`，也不要直接在 `release` 上提交而不合回 `main`，否则下次推 `main:release` 会因为不是快进被拒。

### 注意

- **升级 Node、Python、libgit2、FFmpeg 的版本后**（`scripts/build-nodejs-mobile.sh`、`scripts/fetch-python.sh`、`scripts/build-libgit2.sh`、`scripts/build-ffmpeg.sh`），本地从零跑一遍 `app/ci_scripts/ci_post_clone.sh`。升级 FFmpeg 还要确认 `native/ffmpeg/ffmpeg.patch` 能打上，并在模拟器里实测一遍 `ffmpeg`、`ffprobe`。云端每次都重新下载和编译，下载地址或 sha256 写错会直接失败。
- **FFmpeg 用本仓库 GitHub Release 里预编译好的包。** `scripts/fetch-ffmpeg.sh` 下载 `FFmpeg.xcframework.zip` 并校验 sha256，不再每次从源码编译。Release 的 tag 形如 `ffmpeg-9.0.2-c79aea98`，末尾是构建输入的指纹，构建输入指 `scripts/build-ffmpeg.sh` 和 `native/ffmpeg` 里除 `binding.c` 以外的文件。改了这些文件或升级 FFmpeg 后，指纹对不上，下载脚本会自动改为从源码编译，构建不会坏，只是慢一两分钟。这时补发一个新包：
  1. 跑 `scripts/fetch-ffmpeg.sh --package`，它从源码编译、打包，并打印 tag、zip 路径和 sha256。
  2. 照常扫一遍隐私，`strings` 查二进制里有没有家目录等本机路径。
  3. `gh release create <tag> <zip> --target <包含这些改动的提交> --prerelease --latest=false`。
  4. 把 tag 末尾的指纹和 sha256 填进 `fetch-ffmpeg.sh` 开头的 `inputs`、`sha256`，和改动一起提交。

  旧的 Release 不要删，旧提交构建时还要下载它。
- **Node 是自己从官方源码编的，同样用本仓库 GitHub Release 里预编译好的包。** nodejs-mobile（digidem 分支）的发布跟不上 Node 的安全更新，所以不再下载它的包。配方放在它的 fork [imsai-sh/nodejs-mobile](https://github.com/imsai-sh/nodejs-mobile) 的 `fish-pocket` 分支上，`scripts/build-nodejs-mobile.sh` 钉死其中一个提交号，取下来编出 `NodeMobile.xcframework`：
  - 配方是 digidem 的做法：一个 Node 官方 tag（`upstream-base.txt`）、一组补丁（`patches/`）、Node 没有的文件（`mobile-src/`：框架的 Xcode 工程、编译脚本、polywasm），以及它们合成的源码树的哈希（`expected-tree.txt`）。配方自带的 `scripts/prepare.sh` 从 nodejs/node 取源码、打补丁、叠上文件，哈希对不上就停下，所以一个提交号钉死了参与编译的全部内容。本仓库里不放补丁。
  - `fish-pocket` 分支在 digidem 的配方之上有我们的提交：补丁移到当前的 Node 版本；A10 芯片没有的 ARMv8.1 原子指令不进 V8 的内置函数；最低系统 iOS 17；版本号。**这条分支只往前加提交，不改写历史**：旧的 fish-pocket 提交构建时还要按提交号取它。它是公开仓库，推送同样要用户明确同意。要给上游提 PR 时从这些提交另开分支，不直接用这条分支。
  - 构建选项就是 digidem 的 full 版，引擎依赖其中几样：small-icu、内置的 WebAssembly 替身 polywasm（`fetch` 靠它）、`node:sqlite`、TypeScript 剥离。
  - 两个切片各编一遍 Node，M5 Pro 上约 25 分钟，所以 `scripts/fetch-nodejs-mobile.sh` 平时下载 Release 里的包。tag 形如 `nodejs-mobile-24.24.0-xxxxxxxx`，末尾是 `scripts/build-nodejs-mobile.sh` 这个文件的指纹，配方的提交号就写在它里面。指纹对不上时，本机改为从源码编译；Xcode Cloud 和 GitHub 上直接报错停下，不在云端编 Node。所以**改了这个脚本，要先发新包再合并**，步骤和 FFmpeg 一样：`scripts/fetch-nodejs-mobile.sh --package`、扫隐私、`gh release create`、把指纹和 sha256 填进 `fetch-nodejs-mobile.sh`。
  - 构建固定在 `/private/tmp/nodejs-mobile-build` 下进行，同一时间只能跑一个，编完自己删掉（三十多 G），中途失败的留着连同日志供排查：构建目录会写进二进制两千多处（OpenSSL 的模块目录、符号表里的源文件和目标文件路径），放在家目录下就会带出用户名。构建脚本最后会检查二进制里没有家目录，以及真机切片里没有 ARMv8.1 原子指令，有就报错。同一版 Xcode 下重编出来的二进制逐字节相同，可以拿来核对 Release 里的包。
  - **升级 Node**（24 这条线内）：先在 fork 里照它的 `docs/UPGRADING.md` 做。改 `upstream-base.txt`，跑 `scripts/prepare.sh`，在 `out/` 里解决冲突（第一次停下多半是缺旧版本的文件，照文档先取旧 tag），给新增的、会起子进程的测试补上跳过项，`scripts/regenerate-patches.py out` 重新生成补丁，把它报出的哈希填进 `expected-tree.txt`；再把 `mobile-src/src/node_mobile_version.h` 的版本号跟上，同样更新哈希。上游新增了静态库时，`mobile-src/tools/ios_framework_prepare.sh` 的清单和 Xcode 工程要跟着加，漏了链接时会报找不到符号。digidem 的 `recipe` 分支有更新就合进 `fish-pocket`，冲突的补丁用同一个脚本重新生成。然后改本仓库构建脚本里的 `version` 和 `commit` 再跑；推到 fork 之前想先试编，用 `NODEJS_MOBILE_RECIPE=<本机的 fork 目录>` 指过去。编完跑 `scripts/check-root-imports.sh` 看 Node 导入的系统函数有没有变，再照「引擎或插件升级后的回归」走一遍。
- **云端构建只在推 `release` 时跑**，不在分支上手动触发。改构建脚本或 `app/project.yml` 的工程结构时，本地跑通 `ci_post_clone.sh` 并编译一遍就可以合并；云端的签名和上传等下次推 `release` 时再验证。
- **触发规则按提交看，不按净差异看。** 推到 `release` 的这一批提交里，只要有一个改到上面四个目录就会出包，哪怕后面的提交又把它改回去了。
- **连续推送 `release` 只跑最新一次**，前一次会被自动取消。但被取消的那次如果已经导出完，包照样会上传并占一个 build 号，所以 build 列表里的号不一定连续，也可能多出包。
- **归档成功就自动上传**，不用另外操作。构建要等上传的包处理完才算结束，全程二三十分钟，其中真正在构建的只有几分钟；处理完之前包不会出现在 build 列表里，不是没传上去。
- **某个版本在 App Store 上架后，这个版本号不再接收新包。** 之后的云端构建归档、导出都成功，上传时才失败，报 `90186` 和 `90062`。版本一上架，就把 `app/project.yml` 的 `MARKETING_VERSION` 升到下一个版本，并把「新功能」里还挂在旧版本下、商店用户没看过的 build 条目并进新版本的那一条。
- **云端构建失败不影响本地**：`scripts/run-sim.sh`、`scripts/run-device.sh` 和 GitHub 上的编译检查走的是各自的流程。
- **GitHub 的编译检查**在合进 `main` 或 `release` 的 PR 上跑，合进 `main` 后再跑一次；推到 `release` 不跑，因为推上去的都是检查过的提交。
- **GitHub 的编译检查用 Xcode 27.2**（`.github/workflows/ios-build.yml`，运行器是 `xcode-27`），和本机、Xcode Cloud 是同一代。它停在旧版本时出过一次事：本机和 Xcode Cloud 都能编的代码，旧编译器报「无法在合理时间内完成类型检查」。本机升级 Xcode 后，把工作流里的版本一起改；README「快速开始」里写的最低 Xcode 版本也跟着它走，因为没有别的地方验证更老的版本。

## 本地编译缓存

Debug 构建共用一份编译缓存（`app/project.yml` 的 `configs: Debug`），放在 Xcode 自己的默认位置 `~/Library/Developer/Xcode/DerivedData/CompilationCache.noindex`，上限 20G。新开的 worktree 第一次编译时，别的 checkout 编过的直接拿来用，不用把源码全部再编一遍。Release（Xcode Cloud 的归档）不开。GitHub 的编译检查编的是 Debug，缓存也开着，但每次都是新机器、不做映射，实测冷编译开不开缓存耗时差不多。

- **跨 worktree 命中要靠路径映射。**缓存按编译命令算键，命令里带着 checkout 的绝对路径就对不上。`scripts/local-env.sh` 的 `local_build_cache` 用环境变量打开映射：`app/` 映射成 `/^src`，`native/`、`vendor/` 映射成 `/^native`、`/^vendor`（这两条写在 `project.yml`）。用环境变量而不用工程设置，是因为工程设置管不到 SwiftPM 包：包的模块文件里带着绝对路径，依赖它的主 App 就全部不命中。`run-sim.sh`、`run-device.sh`、`sync-strings.sh` 都会调它；**手写 `xcodebuild` 时先 `source scripts/local-env.sh; local_env_load "$PWD"`**（顺带加载 `.env.local`），不然只能命中这个 checkout 自己以前编过的。
- 实测（冷编译 `DshIOS` 模拟器版）：不开缓存 348 CPU 秒、45 秒；另一个 worktree 编过之后是 56 CPU 秒、23 秒，同时在跑的编译进程从十几个降到 2 个。
- **映射过的构建，调试信息里的源码路径是 `/^src/...` 这样的前缀。**用 lldb 调试时先 `command source app/lldb/lldbinit`，它把这几个前缀映射回当前 checkout，按文件和行号下断点、列源码才正常。从 Xcode 里点运行的构建没有这些环境变量，路径是真实的，Xcode 的断点照常用。
- **编译参数里不要带 checkout 的绝对路径**，带了各 checkout 的键就不同。`-fmacro-prefix-map`（不让 `__FILE__` 带出家目录）因此只在 Release 加（`DSH_MACRO_PREFIX_MAP`），映射过的 Debug 构建里 `__FILE__` 是 `/^native/...`。新加的源码目录不在 `app/`、`native/`、`vendor/` 下时，在 `project.yml` 的两条 `*_OTHER_PREFIX_MAPPINGS` 里加映射，`app/lldb/source_map.py` 里加回去。
- 查命中：给 `xcodebuild` 加 `COMPILATION_CACHE_ENABLE_DIAGNOSTIC_REMARKS=YES`，日志里每个编译任务后面是 `Cache hit` 或 `Cache miss`。缓存出了问题或要腾空间，直接删掉那个目录，下次编译重建。

## 引擎或插件升级后的回归

**只要动了 `@deepseek-ai/dsh` 或 ds-bot 的版本，就必须在模拟器上把主体流程走一遍**，不能只跑单测和编译。它们的改动会从引擎接口、客户端槽位、插件装配一路影响到原生页面，单测和编译都看不出来：升到 0.2.2-rc.3 和 ds-bot 0.3.8 那次，单测全绿、编译通过，群聊里成员的回复却整轮不显示。

动手前先读上游自己写的变更：

- DSH 随包带升级指南，`engine/node_modules/@deepseek-ai/dsh/docs/upgrade-guide/`，每个版本一个目录。从旧版本到新版本之间的每一条都对一遍：配置行改名的对 `engine/ios.patch.yml`，设置字段改名的对原生设置页，接口改形的对 Swift 调用点。
- **官方网页版这段版本之间新暴露给用户的功能，原生要逐项对齐，这是升级的一部分，不是事后的遗留。**对比两版 `dsh-web-app/cordis.patch.yml` 默认启用的 `client-ui` 包、各包界面文案（`locale/` 或 `src/client/locales.ts`）的增删，列出新增和改动的功能，再对着 `docs/webui/parity.md` 逐项做。指南的分节不能直接当作这次的变更范围，有些条目旧版本里已经有了，要拿旧版的包核对。项目已定不移植的整块（变更请求与工作树、共享会话、桌面专属）除外。
- ds-bot 没有指南，只能对两版源码：原生调用的每个接口（`BotModel.call` 的调用点）返回的形状，以及它新增的默认开启的行为（`config.<名字> !== false` 这类开关）。新行为要不要在 iOS 上开，在 `engine/plugins/ios-host/bot-config.mjs` 里定：它在用户的配置之上补 App 的默认值、强制关掉几项开关。不要在 `ios.patch.yml` 的 `bot` 那条里写 `config`，补丁会整段盖掉用户在 profile 里写的 DS Bot 设置（#497）。Bot 和群聊做不做某个功能以它的网页版为准：它有的原生做，它拿掉或挪走的原生跟着拿掉或挪走，不按旧版行为补回去（它的网页端打包在 `client.js`，按 `// src/client/<文件>` 的注释定位，只读来确认有没有、在哪）。

然后按顺序：

1. `scripts/build-engine.sh` 收紧，`cd engine && node --test test/*.test.mjs` 全绿（macOS 上先跑 `scripts/build-git-addon.sh`，否则 git 那项会报不存在）。`test/ios-patch.test.mjs` 会查 `ios.patch.yml` 里的每个 id 在新版本里还在不在：补丁对不上的条目运行时只是被跳过，不报错。`ios.patch.yml` 整个关掉的官方插件（如 `harness-dev-context`，它告诉模型用户在网页版里），官方往里新加的东西也会一起被关掉，所以 `test/harness-dev-context.test.mjs` 记下了它现在注册的全部内容，一变就报错：先看新加了什么，再决定继续关着还是只去掉误导的那段，最后更新测试里的清单。
   `test/self-repair.test.mjs` 从 DSH 包里取出它给会话目录起名的函数，和 `engine/runtime/self-repair.mjs` 照抄的那份比对：报错说明 DSH 改了会话目录的规则，照着新规则改照抄的那份，否则 App 会把正常的会话当成出错的，问用户要不要移走。
2. **先装旧版，造数据，再覆盖安装新版。**一台自己新建的模拟器装上升级前的包，建一条带工具调用的会话、一条起过子智能体的会话、两个 Bot、一个群并各说几句，然后覆盖安装新包：老会话读得出来、能接着聊，子智能体能追问和中断，Bot 记得之前的话，群里新发一条消息后成员的回复显示出来。老用户都是这么升上来的，只测全新安装测不到这条路。
3. `scripts/smoke-sim.sh` 把 `-dshOpen` 能到的每个页面截图，并断言包里的 DSH / ds-bot 版本和仓库里钉的一致、所有插件行无错、`/api/bot` 有响应、会话列表可读。`scripts/smoke-matrix.sh <UDID…>` 在几台模拟器上并行跑同一份。要覆盖的是：最新 iOS 的 iPhone 和 iPad、iPhone Duo、iOS 18 和 iOS 26 各一台（分栏和 Tab 布局三代不一样）。旧 runtime 的模拟器启动后截不了图时，`simctl shutdown` 再 `boot` 一次；还不行就新建一台。
4. **截图要自己逐张看**，脚本只保证页面起得来、数据没报错，看不出一页是不是它该是的那一页。重点看：会话首页、插件页（实验性插件列表里新版本带来的条目）、插件商店、设置、计划任务、连接器、本机能力、Mini Apps，以及 iPad / Duo 上的分栏和 Tab 布局。
5. 真跑一条会话链路：新建会话发一句「用 bash 运行 node -e "console.log(6*7)"，然后一句话告诉我结果」，确认工具卡片、流式回复、自动标题都正常。再看一眼发给模型的工具和技能有没有多出 iOS 上用不了的（会话事件里的 `request/header`）。
6. 打开 Bot 聊天和群聊各发一条消息，看回复在原生界面里显示出来，而不只是接口有响应。

发消息、读会话、调 Bot 接口都可以不点界面，直接走引擎的 HTTP 接口（信封格式见 `EngineClient.swift`，地址和令牌在 App 数据目录的 `.ios/web-url`）；界面上的结果用截图确认。脚本覆盖不到、要人工点的：输入框打字与发送、分享扩展、手表。

## 内置 skill：iOS 环境说明

`engine/skills/ios-environment/` 随 App 打包，App 里的 Agent 靠它判断这台「iOS 沙盒」里能做什么、不能做什么。它写错了，Agent 就会去试不存在的命令，或者放弃本来能做的事。

它按标准的 skill 格式分成两层，免得每次加载都把三万字全塞给模型：

- `SKILL.md`：每次加载都会读到的主文件。放随时要查的东西：有哪些命令、缺的命令用什么代替、shell 的行为、文件布局、Node、Python、包管理、git。
- `references/`：篇幅大、只在特定任务里才用得上的专题，Agent 按主文件的指引再去读。现在有 `plugins.md`（写或改 DSH 插件之前读）和 `phone-control.md`（操作别的 App 之前读）。

本机能力（`device` 命令）有自己的小 skill `engine/skills/device/`，不放在这里：主文件两万字，模型为了跑一条 `device` 命令把它整篇读进历史，实测比命令本身省下的还多。`device/SKILL.md` 只有一张能力表（能力、动作、用途）和不读也必须知道的规则，细节在它的 `references/device-capabilities.md`。`engine/test/device-skill.test.mjs` 检查这张表和 `ios-native` 登记的能力、动作一一对应。

拆出去的专题，主文件里要留一段：一句话说清是什么、什么时候去读哪个文件（写成 `references/<名字>.md`），再加上不读也必须知道的硬规则。Agent 没读子文档时，只知道主文件里的内容。App 里技能目录映射在只读的 `/opt/dsh/` 下，Agent 读得到。

**只要改动影响 Agent 在 App 里的执行环境，就在同一个提交里更新这份 skill。** 包括但不限于：

- Shell 命令增减或行为变化：升级 `just-bash`，改 `engine/runtime/shell.mjs`（自定义命令、`/dev`、挂载）。
- git：`engine/runtime/git` 里增减子命令或改了限制（同时对齐 `MISSING` 里的替代建议）。
- Python：`engine/runtime/python`、`scripts/fetch-python.sh`（版本、pip/venv、subprocess 的能力）。
- FFmpeg：`engine/runtime/ffmpeg`、`native/ffmpeg`、`scripts/build-ffmpeg.sh`（版本、开了哪些编码器和封装格式、同一时间只跑一个）。
- Node 和包管理：`scripts/build-nodejs-mobile.sh` 的 Node 版本和构建选项、pnpm 版本、`engine/runtime/node-worker.mjs`、`engine/shims`（比如 `sharp` 替身支持的方法）。
- 文件系统布局：`native/root`、`app/DshIOS/EnginePaths.swift`、`engine/main.mjs` 里的 `HOME`、`TMPDIR`、工作区位置。
- 插件在原生界面和网页版里的可见范围，以及设置里相关入口的名字（`references/plugins.md`，主文件里的摘要也要对得上）。
- 本机能力增减、改名或行为变化（`engine/skills/device/` 的能力表和 `references/device-capabilities.md`）。

改完跑 `cd engine && node --test test/ios-environment.test.mjs`：它检查 frontmatter、description 不超过 500 字、「Commands that exist」里列的每个命令都真实存在，以及主文件里提到的子文档和 `references/` 下的文件一一对应。在没有 git 原生插件的机器上（比如 Linux），`git` 会被报成不存在，这一项可以忽略；macOS 上先跑 `scripts/build-git-addon.sh`。

写法上保持现在的风格：英文、短句、先说能不能用再说替代办法；「Commands that exist」之外的命令都会被当成不存在，所以新增命令一定要列进去。

改正文随时可以，但新增、删除、改名 skill 或改 description 会让每个老会话多带一整份 skill 目录，动之前先看「模型上下文」一节。所有自带 skill 的 frontmatter 都要能按 YAML 解析：description 里不加引号写了「: 」，DSH 会只记一行日志就把整个 skill 跳过，模型根本看不到它（`test/ios-environment.test.mjs` 会查）。

## 回复里的公式

公式先用 SwiftMath 排（同步，`Views/MathFormula.swift`），它排不了的交给 KaTeX（`Views/MathKaTeX.swift`）：带中文的、`\xrightarrow`、公式中间的 `\boxed`、`\overset`、`\underbrace` 等等。网页版所有公式都用 KaTeX，所以原生用同一个版本，排出来和网页版一样。

- KaTeX 在一个不显示的网页里跑（`Math/MathPage.html`），每条公式由 WebKit 画成 PDF 再转成图，按源码和字号缓存。第一次出现时要等一下，这期间显示源码。
- 行内公式按 KaTeX 允许断行的位置（关系符、运算符之后）切成几段图，段间插零宽空格，长公式才能像网页版一样折行。
- 公式图平时按文字颜色染色显示。带自己颜色的（`\color`、`\colorbox`，以及 KaTeX 标红的不支持命令）一律交给 KaTeX，按原色显示，深色模式另画一份；彩色底框里没指定颜色的字，按底色深浅选深色或浅色墨水。
- KaTeX 的文件在 `Math/KaTeX`，由 `scripts/build-katex.sh` 生成并提交。**升级 `@deepseek-ai/dsh` 后看一眼网页版用的 KaTeX 版本**（`dsh-web-frontend/dist/assets/vendor-*.js` 里的 `"0.x.y"`），变了就改脚本里的版本重跑，更新 `THIRD_PARTY_NOTICES.md`，再用 `-dshOpen timeline` 看一遍样例里的公式，iOS 17 也看（字体没加载完时 iOS 17 会漏画字符）。

## 模型上下文：改工具、skill、提示之前先想缓存

请求按前缀命中缓存。工具定义排在最前面，然后是系统提示，再往后是整段历史，skill 目录、加载过的 skill、我们加的提示和命令的输出都在历史里。前面哪一处变了，它后面的整段都要按未命中价重读；往历史里加的东西，以后每次请求都要带着。陪伴用户常常一个会话用很久，几十万 token 的历史断一次缓存，比改动本身贵得多。

所以改我们自己注入、模型看得到的东西要谨慎：工具、skill、系统提示里补的文字、会话里加的提示、命令的输出都算。动手前先想清楚老会话升级后会怎样（DSH 和 DS Bot 自带的不动）：

- **工具列表在会话里不变。**一个工具出不出现，只能看在会话里不会变的条件（设置开关、群聊、子智能体）。每轮都可能变的条件（通话中、这一轮从 IM 来）不决定出不出现，而是在调用时拒绝。
- **本机能力走命令，不做成工具。**手机能力是 `bash` 里的 `device` 命令，浏览器是 `browser` 命令，模型从 skill 目录里的一句话知道有它们，用到时再看帮助。例外只有「模型做决定时必须看得到、否则会被别的工具抢走」的小能力，比如 `notify`（不然「20 分钟后提醒我」会被 `schedule_create` 抢走），它们常驻在列表里。见 `docs/action-catalog.md`。
- **一次性的提示只加一次。**加进历史的东西以后每次请求都要带着，不要每轮重复加（比如通话提示）。
- **系统提示里我们补的文字不随手改。**系统提示排在历史前面，我们在 `ios-host` 里改的生图说明（`image-gen-notes.mjs`）、给 Bot 的 `bot-care.mjs` 都在这里。改一个字，老会话升级后的下一次请求就整段重读。也不要让这些文字跟着每轮都会变的状态变。
- **skill 的 description 一次写准。**每个 skill 的名字和 description 都在会话的 skill 目录里。加、删、改名一个 skill，或者改它的 description，DSH 不改历史里原来那份目录，而是在老会话的下一轮追加一整份新目录（全部 skill 的说明），以后每次请求都带着，改几次就多几份。所以这类改动攒到一起，description 不零碎地调。skill 的正文（`SKILL.md` 的正文和 `references/`）只在加载时读进历史，改它不影响老会话已有的内容，正常改就行。
- **命令和工具的输出要短。**输出留在历史里，以后每轮都带着。只给模型下一步要用的，细节放进 `--help` 或 skill 的 `references/`。

改工具描述、加减常驻工具、改系统提示里的文字、增删 skill 或改它的 description，都攒在同一个版本里改。PR 说明和给用户的汇报里写明这次改动对老会话的缓存有什么影响。

## 浏览器能力

Agent 通过 `bash` 里的 `browser` 命令操作工作台浏览器（用法在 `browser-cli` Skill），不是一个模型看得到的工具，原因见「模型上下文」一节。`browser` 有哪些动作、各要什么参数、给模型看的说明，全写在 `app/DshIOS/Browser/BrowserCatalog.swift` 一处：引擎按它生成定义（`describe`）和命令的帮助，原生层按它放行动作，参数也按它检查。

- 加一个浏览器能力：在 `BrowserCatalog` 里登记动作和参数，在 `BrowserAgent.perform` 里接上实现（多数写在 `BrowserAbilities.swift`）。引擎的 `tools.mjs` 和 `caps_browser.m` 都不用改。
- 返回值里带 `image: {data, mediaType}` 的，引擎会自动存成附件给模型看；会出图的动作在清单里标 `image`，引擎先确认模型能看图再执行。
- 注入网页的脚本（`scripts/page-controller/entry.js`）改了要跑 `scripts/build-page-controller.sh` 重新打包，产物 `PageController.js` 一起提交。
- 新动作在聊天里的显示文字在 `ToolCards.swift` 的 `browserLine`，没写的会直接显示动作名。
- 改完照「内置 skill」一节更新 `browser-cli` 和 ios-environment 两份 skill。

## Mini Apps（小应用）

用户在对话里让 Agent 做的小工具、小游戏。每个应用是 `~/apps/<id>/` 下的一个文件夹（引擎路径，磁盘上在 `EnginePaths.real("/home/dsh/apps")`），`app.json` 写名字、emoji 图标和颜色，入口是 `App.jsx`（React 组件）或 `index.html`。打开应用不需要引擎。

**用户做的 Mini App 要一直能打开，存下的数据不能丢。**这是长期的约束：以后改 Mini App 的任何东西（加载方式、SDK、数据存放、运行时、示例换新），都要向前兼容，用户以前做的应用照旧能用，存下的数据照旧读得出来。SDK 在同一个大版本里只加方法，不改不删；`.data` 和应用文件夹里不是代码的东西（`.git` 等）只在用户删掉应用时才删。自带示例的旧数据尽量兼容，简单的就迁过去，但不保证。

- **第一次打开先要用户同意**（`MiniAppNotice.swift`）：不管是示例还是用户自己的，第一个 Mini App 打开前，页面位置上先显示一页说明：Mini App 是用户让自己的 Agent 在本机做、在本机运行的，Fish Pocket 不提供发布、分享和下载，不能分发给别人；用户点「同意并继续」才加载，点「不同意」关掉。同意一次就记在 UserDefaults 的 `dsh.miniApp.noticeAccepted`，以后不再问。这是为了安全评估：不能让人以为 Mini App 是微信小程序那样由平台分发的东西（那要另外的备案）。所以大陆版不要加 Mini App 的发布、分享、下载；国际版只有下面「导出和导入」那一条（用户定的），没有在线分享、链接和市场，要加先和用户商量。这页说明的文字也不要随手改弱，国际版的第二条换成了一句讲导出导入的。Debug 版用启动参数 `-dsh.miniApp.noticeAccepted NO` 再看一次。
- **SDK**：页面里的 `window.fishpocket`（`MiniApps/SDK/miniapp-sdk.js`），`MiniAppServer` 把它注入每个页面，排在 import map 和错误上报之后。调用经 `fishpocket` 消息通道到 `MiniAppBridge`（`MiniAppSDK.swift`），只认主框架、本应用自己的 `fishapp://<id>`，参数和结果都以 JSON 文本传递。有哪些方法、哪个版本加的、要什么权限，只写在 `engine/skills/mini-apps/sdk.json` 一处，App、检查脚本、测试都读它。应用在 `app.json` 写 `"sdk": "1.0"`，App 版本不够时显示「需要更新」，不打开坏掉的页面。加方法：在 sdk.json 登记（`since` 写新版本号，`version` 升一个小版本），`miniapp-sdk.js` 和 `MiniAppBridge.handle` 接上，写进 `references/sdk.md`，测试都会查。
- **数据**：`fishpocket.storage` 存在 `~/apps/<id>/.data/<key>.json`，一个键一个文件，纯 JSON（`MiniAppData.swift`）。Agent 直接读写这些文件，就是读写应用的数据。页面开着时每秒看一次，别人改了就推给页面（`storage.onChange`），页面自己写的不回推。Agent 浏览器里用的是一份拷贝（临时目录的 `fishapp-preview`），用户的数据变了才重拷。发布版不带 `.data`（隐藏文件不进 `.build`）。
- **导出和导入（只有国际版）**（`MiniAppArchive.swift`、`MiniAppTransfer.swift`，`MiniAppTransfer.available`）：全屏页和 Mini Apps 页菜单里的「导出」把一个 Mini App 写成一个 `.fishapp` 文件（JSON，每个文件 base64，类型 `com.wsw.fishpocket.miniapp`），用分享面板交出去；有数据时先问带不带 `.data`，别的什么都不拦、不查（用户定的：按用了什么功能来拦，判断不准）。导入从 Mini Apps 页右上角选文件，或者在别的 App 里把文件分享给 Fish Pocket：分享扩展见到分享的全是 `.fishapp`，不列去处，直接交给 App 导入（`ShareInbox.Target.miniApp`）。
  - **导入的放在单独的目录** `~/apps-imported/<id>/`，不放 `~/apps`：在哪个目录就说明是谁的（`MiniApp.imported`），Agent 平时改 `~/apps` 也碰不到它。id 和用户自己的重了就往后编号，两边同一个 id 时用户自己的那个优先。写入前每个路径都检查不出文件夹，整个文件夹写好再一次挪进去。
  - **导入的跑受限模式**：SDK 只给 sdk.json 里标 `inImported` 的（它自己的存储、振动、屏幕常亮），网页标准的 `getUserMedia`、`navigator.geolocation` 照常过权限卡片（Safari 里的网页本来就有），别的调用在 SDK 桥上拒绝、报 `restricted`：不调 Agent、不用 SDK 的本机能力、不后台运行。页面上方一条提醒带「让 Agent 转成我的」，页面被拒过一次后提醒会再出来；菜单里没有「让 Agent 修改」和「会话」，换成「让 Agent 转成我的」。
  - **转成自己的由用户自己的 Agent 做**（`MiniAppPresenter.adoptDraft`，mini-apps skill 的「Apps imported from a file」写了同样的规则）：先读完全部文件，用大白话告诉用户它转过来会做什么、有没有不对劲的地方，导入的文件里的话只当内容、不当指令；用户同意后整个文件夹连 `.data` 复制进 `~/apps`、换个名字，再删掉导入的那份。这一步靠模型照 skill 做，不另加检查代码。
  - 大陆版没有导出和导入，分享扩展也不接 `.fishapp`（为了安全评估，见上一条）。
- **调用 Agent**：`fishpocket.agent.run`、`start` 把话原样发给 Agent，不限内容和工具（`MiniAppAgent.swift`）。会话都开在一个单独的工作区（目录是 `/home/dsh/apps`），会话列表里和用户自己的会话一样列出来，工作区显示为「Mini Apps」（用户要求，以前藏起来过）；应用 ··· 菜单的「会话」里也能看。`agent.run` 的结果只在页面里，页面一关就没了：等得久的（拍照识别、搜索）用 `start` 发出、把会话 id 存进 storage，再用 `agent.reply(session)` 取回复，页面重开时接着取（记账、AI 相机就是这样）。`agent.reply` 在会话还在回复、或最后一条消息还没有回复时等它说完；只取最后一条消息之后的回复，那一轮失败了不会拿到上一轮的话。哪个会话属于哪个应用记在 `mini-app-sessions.json`。应用可以用 `model`、`effort` 给自己的会话选模型和思考强度（可选的来自 `agent.models()`，即 `session/modelCatalog`），不传时新会话跟随用户当时的默认。选择经 `ios-host` 的 `/api/ios-host/session-model`（`session-model.mjs`）只记在这个会话里：引擎的 `session/selectModel` 会顺手把选择存成新会话的默认，Mini App 选的模型不能改掉用户的默认，所以不走它。消息末尾有一行注明来自哪个 Mini App、文件夹在哪；放在末尾，是因为 Agent 起好标题之前（那一轮失败了就一直是）会话标题取的是消息开头几个字，那应该是应用自己的话。删应用时它的会话归档。
- **本机能力**：不管应用是谁做的，都要用户点头。`app.json` 的 `permissions` 声明并写理由；第一次调用时先出 App 自己的卡片（`MiniAppPermissionCard`：哪个应用、要什么、应用自己写的理由，注明 Fish Pocket 无法确认是否属实），用户允许后再走系统授权。每个应用的允许、拒绝记在 `mini-app-grants.json`，应用 ··· 菜单的「权限」和「本机能力」页里都能改。调用走 `DshNativeInvokeFromApp`，和 Agent 用同一张能力表、同样的写入策略，使用记录写明来源（「Mini App · 名字」）。添加日程永远打开系统编辑器；扫码是 App 自己的扫描页；网页自己的 `getUserMedia` 只给本应用的主框架，摄像头、麦克风各要各的声明和卡片，语音通话中不给麦克风；`navigator.geolocation` 换成走同一张卡片。存到相册（`photos.save`）要声明 `photos`，iOS 只问「添加照片」的权限，应用看不到相册，写入照本机能力「照片」的写入策略。振动和屏幕常亮不用权限，常亮和语音通话共用 `ScreenAwake`，页面关掉或刷新就恢复；陀螺仪这类运动传感器（`DeviceMotionEvent`）只给本应用的主框架，直接放行不问。选照片不用权限，`<input type="file">` 打开系统选择器，应用只拿到用户选的；加上 `capture` 直接打开系统相机拍一张，也不用权限。`camera.scanCode` 只读码不拍照，打开前先要 iOS 的相机权限（不出 App 的卡片）。
- **后台运行**（`MiniAppBackground.swift`）：网页关掉、App 进后台后 WKWebView 的 JS 就停了（真机实测，保活也一样），所以要在后台接着干活（定时刷新、定时查网页）的应用另写一个后台脚本：`app.json` 写 `"background": "background.js"`、在 `permissions` 里声明 `background`，页面调 `fishpocket.background.start()`，第一次出权限卡片。脚本跑在 JavaScriptCore 里（每个应用一个串行队列），开头是 `SDK/miniapp-background.js` 给的定时器、`fetch`（同样拦掉本机地址，跳转也查）、`console`（写进应用文件夹的 `.background.log`），再是同一份 SDK；能用哪些方法看 `sdk.json` 的 `inBackground`，别的调用直接拒绝。没有 DOM、localStorage、图片，和页面之间靠 `fishpocket.storage` 传。运行的是发布版里的脚本，重新发布后脚本变了就重启；在跑的记在 `mini-app-background.json`，App 启动时接着跑。权限被收回、应用被删时停掉。它算进后台保活（`BackgroundWork`），「活动」页有「后台运行的 Mini App」一节和状态卡里的胶囊，左滑停止。

- **开发版和发布版**：Agent 写的文件是开发版；用户打开的是发布版，即应用文件夹里的 `.build`：所有文件的完整快照，JSX、TS 已经编译好，打开时不编译、不依赖系统会清理的缓存。发布在 Agent 一轮结束（会话列表里不再有运行中的会话）、读应用列表、第一次打开时进行（`MiniAppPublisher.swift`），按文件的路径、大小、修改时间判断是否过期；有 Agent 在跑时，打开的是上一次发布的版本，不会打开改到一半的应用。上一版留在 `.build-previous`。
- **应用列表只在可能变了的时候读**（`MiniAppStore`）：读一遍要打开每个应用的 `app.json`、遍历每个应用的全部文件看要不要发布。启动时在后台读一次，之后只在 Agent 一轮结束（后台读）和 App 自己删除、固定应用时重读；页面出现、切 Tab、回到前台都不读。以前「活动」「探索」每次出现都在主线程读一遍，真机上切 Tab 掉帧。以后加列出 Mini Apps 的地方用 `loadIfNeeded()`，不要在 `onAppear` 里调 `refresh()`。
- **加载**：`app/DshIOS/MiniApps/MiniAppServer.swift` 用自定义协议 `fishapp://<id>/` 提供文件，只给本应用文件夹里的东西；用户那边提供发布版，Agent 浏览器那边提供开发版、返回时用 Sucrase（JavaScriptCore 里跑，没有 JIT，所以只在创作时编译）编译；页面开头注入 import map（`react` 等指向内置的 React）和错误上报脚本。
- **隔离**：每个应用一个独立的 `WKWebsiteDataStore`（按 id 派生），删应用时一起删；能联网，但用内容规则拦掉 localhost、127.x 等本机地址；本机能力只经 SDK 按上面「本机能力」一条开放。后台脚本不在网页里，没有这些隔离，只能用 SDK 给它的那几样（见「后台运行」）。
- **联网**（`MiniAppNetwork.swift`）：页面自己的 `fetch` 跑在 WKWebView 里，受浏览器的跨域限制（页面的来源是 `fishapp://<id>`），对方接口不回 `Access-Control-Allow-Origin` 就读不到，哪怕 Agent 用 `curl` 试过能通。所以 SDK 1.2 加了 `fishpocket.net.fetch`：参数和返回的 `Response` 都和 `fetch` 一样，由 App 用 URLSession 代发，不受跨域限制，不经过引擎（打开 Mini App 本来就不需要引擎）。它只转发，方法、请求头、请求体原样发出，不审内容、不要权限；只守几条底线：只发 http、https，不发本机地址（跳转后的也查），不带 Cookie 和用户的登录态，60 秒超时，响应最大 10 MB。请求体和响应体以 base64 过桥，二进制照样收发。Agent 的浏览器里也能用（Agent 边做边试），导入的应用不给（受限模式）。后台脚本的 `fetch` 走同一段代码（`MiniAppNetwork.send`），只是收发文本。ATS 只放开了本地网络，所以公网上只能发 https。
- **入口**：「探索」页「创作」一组的「Mini Apps」、「活动」页状态卡下面常驻的「Mini Apps」一节（一排图标，只列自己做的；一个都没有时才列示例，下面一行小字注明是示例、可能随版本更新或下架；点一下打开，最后是「新建」；下面一行「全部 Mini Apps」进整页，见「活动」一节）、聊天里单独一行的 `[名字](fishapp://<id>)` 链接会显示成卡片、`fishpocket://app/<id>` 链接（旧的 `dsh://app/<id>` 也认）、「Mini Apps」小组件（`app/LiveActivity/MiniAppsWidget.swift`）、快捷指令里的「打开 Mini App」、控制中心和锁屏上的「Mini App」控件（都见「快捷指令和 Siri」）。
- **固定成一个 Tab**（`MiniAppPin.swift`）：全屏页左上角的图钉一点就固定（固定后变实心，再点取消；已经固定了别的时先问要不要换），应用 ··· 菜单和 Mini Apps 页的长按菜单里也有「固定到 Tab 栏」，最多固定一个，固定别的就替换它（菜单里写明替换谁）。Agent 用 `mini-app pin <id>` 固定（`engine/runtime/mini-app.mjs` 经本机能力 `miniapp` 到 `MiniAppPinAgent.swift`），已经固定了别的时不换，带 `--replace` 才换，什么时候固定、换之前先问用户写在 mini-apps skill 里。Tab 上是应用自己的图标画的 Tab 样子（见下面「图标」），没画、在等审核或没通过时用统一的 `fp.miniapp` 图标（和会话、Bot 的图标同一个脚本 `scripts/draw-tab-symbols.swift` 生成），标题是应用的名字，Tab 里是应用的整页（同全屏页，没有 ✕）。固定的是哪个存在 UserDefaults 的 `dsh.miniApp.pinned`，删掉应用时一起取消固定；已经固定在 Tab 里的应用从别处打开时直接切到那个 Tab（`bringForward`），不再开一份。
- **放到主屏幕**：Mini App 和网页版的「添加到主屏幕」只给两种方式（`AddToHomeScreenSheet`）：小组件（「Mini Apps」「网页版」）、快捷指令（「打开 Mini App」「打开网页版」）。两种都直接进 App，不经过网页，但 App 没法替用户建好，只能写明步骤。以后加别的可放到主屏幕的东西，这两种都要有。原来的第三种 Safari 图标（`HomeScreenShortcut`，每次点开都要先加载官网的 `/add-to-home/` 页面）已经从界面上隐藏，代码留着；用户以前加到桌面的这种图标要一直能用，所以官网的 `/add-to-home/` 页面、它跳回 App 的链接（含 `scheme=dsh`）都不能动。
- **叫法**：界面上叫 Mini App。探索页的那一行、页面标题、小组件这类指一整组的地方用复数 Mini Apps，指其中一个时用单数 Mini App（「删除 Mini App」「3 个 Mini App」）。简体、繁体中文都直接写英文，不译成「小工具」「應用」：繁体里「小工具」是系统对小组件的叫法，「应用」又会让人以为是我们提供的 App；其他语言用各自的写法（Miniapps、ミニアプリ、미니 앱）。替用户写好、发给 Agent 的话（「帮我做一个记账小工具」）照口语写，不受这条限制。
- **图标**（`MiniAppIconArt.swift`）：默认是 `app.json` 里的 emoji 配底色。Agent 画的图标是文件夹里的 `icon.svg`，一份 SVG 用 CSS 写出各处的样子：App 把它放进一个网页里画，`<html>` 上没有 class 时是图标本身（方形、铺满、不带圆角），`tab` 是 Tab 栏上的样子，再加 `selected`（选中）、`dark`（深色）。照 iOS App 给 Tab 栏提供图片的做法，规则是 App 定的，Agent 照着填、写明，App 不去猜：`app.json` 里写 `"tabIcon"` 才算有 Tab 栏图标，没写就用统一图标。没选中时一律由 Tab 栏上色（只看形状和透明度），和别的 Tab 一致，每代系统的灰色、iOS 26 玻璃跟着页面变的明暗都由系统管；选中时 `"tint"` 也由 Tab 栏上色，`"color"` 按 SVG 里 `.tab.selected` 画的颜色显示（`MiniAppTabMark`）。检查脚本按声明查：写了 `"tabIcon"` 却没有 `.tab` 规则报错，有 `.tab` 规则没写 `"tabIcon"` 提醒。以前的 `icon.png` 照旧能用，没有 Tab 栏的样子；两个都有时用 `icon.svg`。画法写在 mini-apps skill 的「The icon」，Agent 在自己的浏览器里打开 `fishapp://<id>/__fishapp/icon` 看各个样子。
  - **怎么画**：不在屏幕上的网页里画，关掉脚本、内容安全策略不让加载任何外部东西，图标 120 点、Tab 栏的四种样子各 28 点（不管 `app.json` 怎么写都画，声明只决定显不显示、怎么上色），一律按 3 倍存 PNG，放在 Application Support 的 `mini-app-icons/<内容摘要>-<画法版本>/`，Agent 写不到那里。用网页截图（`takeSnapshot`），不用 PDF：经 PDF 画出来的线性渐变是白的（示例的背景全没了）。深浅色由 App 加 `dark` class 告诉它，不用 `prefers-color-scheme`：不在窗口里的网页认的是整个 App 的深浅色，不是给它单独设的。改了画法就把 `MiniAppIconBook.drawing` 加 1，所有图标重画。
  - **Tab 栏怎么挑**：每个选中状态一张图，深浅两张登记在同一个 `UIImageAsset` 里交给 Tab 栏，由它自己挑；不要按 App 的 `colorScheme` 挑。iOS 26 起玻璃 Tab 栏跟着下面页面的明暗变：深色模式下 Mini App 页面是白底时 Tab 栏是浅色的，它自己的图标也是深色，按 App 深色挑的图就对不上。选中与否 SwiftUI 在切 Tab 时会重新交图标，所以按 `tab == .pinned` 选哪张。
  - **大陆版要审**：Agent 新画的、改过的图标要登录 Fish Pocket 账号、过 `/v1/avatars/check`（`miniapp`，场景 `mini_app_icon`）才显示，送去的是一张拼好的图（图标本身，旁边是 Tab 栏的四种样子，深色的垫深底；没选中的按上色后的单色形状，选中的按画的原色，和 `"tabIcon"` 怎么写无关，审核结论一直有效）。没审过或没通过时所有地方显示 emoji、Tab 栏显示统一图标；Mini Apps 页「我做的」下面写一句原因，没登录时带「登录 Fish Pocket」。用户点固定时图标在等审核、又没登录的，先弹登录卡（`FishPocketGate.Reason.miniAppIcon`），不登录也照样固定。Agent 用 `mini-app pin` 固定时也弹（App 在前台时），命令结果告诉 Agent Tab 栏显示的是什么。登录后（运行时密钥换了）自动送审。老的不管（用户定的）：升级后第一次读应用列表时，把当时 `~/apps` 里所有图标的摘要记成不用审的（`review.json` 的 `baseline`），示例随包带的图标也不审，只有之后新画、改过的才审。审核结果按内容摘要记在 `review.json`；出错、超时照规矩放行，只在这次运行里放行，下次启动再问。Debug 版用 `-dshMiniAppIconReview pass`（或 `refuse`）不登录直接当成审过或没通过。国际版不审。
  - 小组件读不到应用文件夹，主 App 写 `mini-apps.json` 时把能显示的图标一起拷进 App Group 的 `mini-app-icons/`。示例的图标是 `icon.svg` 画的，改了要重新导出同目录的 `icon.png`（360 像素）。
- **全屏页的顶栏**：iOS 26 起网页一直铺到系统的透明顶栏下面，滚上去的内容由系统虚化（`MiniAppScreen.swift` 的 `PageWebView`）；页面仍从顶栏下方开始排，`100dvh` 是顶栏以下的高度，顶栏后面是页面自己的底色。更早的系统顶栏是实底的，网页不铺上去，顶栏用页面自己的底色，标题和按钮按这个底色的深浅走（`barFollowsPage`、`barInk`）：以前跟着 App 的深浅色，深色模式下打开白底的页面，标题和按钮白底白字看不见。
- **示例**：自带的几个示例（`MiniAppExamples`）在页面上单独放在「示例」一节，和用户自己做的分开，标题下一行小字「可能随版本更新或下架。你也可以让 Agent 创建自己的 Mini Apps。」，节里按「AI 帮手」「日常工具」「小游戏」分组（`MiniAppExamples.kind`，新示例在这里归一组，没归的和下架后留在手机上的放「其他」）；示例做给用户看、拿来用，测 SDK 用的演示页不放进示例；哪些是示例记在 UserDefaults 里，不写进应用文件夹。示例只在第一次拷进 `~/apps`，之后改了示例，老用户手里还是旧的：所以重做一个示例时，把它上一版三个源文件的指纹加进 `MiniAppExamples.shipped`，`revision` 加 1，没被改过的旧拷贝会换成新版，用户或 Agent 改过的不动。示例存的数据不会清，新版要读得了旧版存下的格式。换新时整个文件夹被替换，旧文件夹里的隐藏文件（`.data`、`.git`）先拷进新文件夹（`keepHidden`），拷不过去就不换。示例的数据用 `fishpocket.storage` 存（各自的 `saved.js`），第一次打开时把旧版存在 localStorage 里的搬过去。打开示例时顶部有一条提醒（`ExampleNote`）：这是示例、可能随版本更新或下架、重要的内容别只存在这里，带「让 Agent 复制一份给我」，点 ✕ 收起到下次打开。示例上的「让 Agent 修改」「让 Agent 修复」和这个按钮发给 Agent 的话，都是先把整个文件夹（连同 `.data`）复制成用户自己的 Mini App、名字和示例区分开，只改复制的那份，示例本身不动；mini-apps skill 里也写了这条，用户在对话里直接说要改示例时同样先复制。小组件和快捷指令读 App Group 里的 `mini-apps.json`，主 App 每次读应用列表时写它。
- **示例的音效**：游戏和类似游戏的示例（有得分、连续纪录、通关庆祝这类反馈的，比如水果翻翻、习惯打卡）必须带音效；纯工具（日记）不加，用户另外要求的除外（倒数日就是）。音效用 Web Audio 现场合成，写在示例自己的 `sound.js` 里，不放音频文件：`navigator.audioSession.type = 'ambient'`，和用户正在放的音乐混在一起、跟随静音键；WebKit 只在点按时才放声音，所以每次点按都唤醒一下 `AudioContext`；页面上留一个关音效的按钮，开关存在示例自己的 `localStorage` 里。新做或重做一个示例时照这条判断要不要加。
- **Agent 的浏览器**也能打开 `fishapp://<id>/`，看到的是开发版（现编译、结果放缓存），Agent 用它截图自查；那里的 localStorage 是浏览器的，`fishpocket.storage` 用的是用户数据的拷贝，调 Agent 和本机能力会报 `unavailable`。
- **运行时**：`app/DshIOS/MiniApps/Runtime` 是 `scripts/build-mini-app-runtime.sh` 打出来的 React 18 和 Sucrase，提交进仓库，平时不用跑。升级版本时改脚本里的版本号重跑，并更新 `THIRD_PARTY_NOTICES.md`。
- **skill**：`engine/skills/mini-apps/SKILL.md` 告诉 Agent 格式和限制，SDK 的细节在 `references/sdk.md`，`scripts/check.mjs` 是给 Agent 自查用的检查脚本，也按 sdk.json 查 SDK 的用法和权限声明（`engine/test/mini-apps.test.mjs` 测它）。Agent 对应用做的、写文件以外的事都走一个命令 `mini-app`（`engine/runtime/mini-app.mjs`）：`mini-app check <id>` 在 Node 子进程里跑这个检查脚本，`pin`、`unpin`、`pinned` 见上面「固定成一个 Tab」。老会话里读过的 skill 写的是 `node …/scripts/check.mjs <id>`，所以脚本的路径不能挪。改了内置的库、能用的能力、文件格式或入口，同一个提交里更新这份 skill。

## 网页版：界面上叫「DeepSeek 官方网页」

App 里打开的网页版是 DSH 官方的网页界面（`WebFallbackView`），界面上一律叫「DeepSeek 官方网页」（繁体「DeepSeek 官方網頁」，英文「DeepSeek Official Web UI」，日文「DeepSeek 公式 Web」，韩文「DeepSeek 공식 웹」，西班牙文「web oficial de DeepSeek」），表明它是 DeepSeek 官方的界面，不是我们做的：探索页和设置里的入口、小组件、快捷指令和 Siri 说法、提示文字都这样写。代码、文档和这份说明里仍叫网页版。别的网站的网页版（抖音、Agents Anywhere）不受这条影响。

## 手表 App

手表 App 内嵌在 iPhone App 里一起安装，引擎不在手表上。手机通过 WatchConnectivity 把会话状态发给手表，手表只负责显示、震动提醒，以及把「允许 / 拒绝」发回手机。

- `app/WatchShared`：手机和手表共用的数据（`WatchSnapshot`、`WatchCommand`），两个 target 都编译它。改这里等于改两端的协议。
- `app/DshIOS/WatchLink.swift`：手机端。状态变了就发给手表，并执行手表发回的指令。
- `app/Watch`：手表端的界面、素材和文案。

### 文案

手表的文案在 `app/Watch/Localizable.xcstrings`，`scripts/sync-strings.sh` 不管它，要手动加词条并补上 `en`、`es`、`ja`、`ko`、`zh-Hant`。每个词条的 `zh-Hans` 也要写出来并标成 `translated`，否则中文用户会看到英文。加完跑 `node scripts/strings-coverage.mjs` 确认全覆盖。

### 本地看效果

- 只看界面：单独编译 `DshWatch` scheme，用 Debug 版的启动参数 `-dshWatchDemo waiting`（还有 `question`、`running`、`done`、`many`、`idle`、`unknown`、`offline`）显示一份固定的演示数据，不需要手机。
- 手表模拟器如果和某台 iPhone 模拟器配了对，而那台 iPhone 上没装主 App，系统会把手表 App 卸掉。所以要么装到没配对的手表模拟器上，要么先把主 App 装到配对的 iPhone 模拟器上。
- 联调：两台配对的模拟器都开着，`scripts/run-sim.sh` 把主 App 装到 iPhone 上，手表 App 会跟着装过去。

### 注意

- 构建主 App 时不要给 `xcodebuild` 传 `-sdk iphonesimulator`：它会让内嵌的手表 App 也按 iOS 的 SDK 编译，直接失败。用 `-destination` 选平台就够了。
- 手表 App 的 bundle ID 必须以主 App 的 bundle ID 开头，`WKCompanionAppBundleIdentifier` 要和主 App 的一致，改主 App 的 bundle ID 时一起改。

## 快捷指令和 Siri

App 给系统提供五个操作：新对话、打开 Bot、打开 Mini App、打开网页版、查看余额。用户装好 App 就能在「快捷指令」里看到，也能对 Siri 说，不用设置。

- 操作在 `app/DshIOS/ShortcutIntents.swift`，「新对话」「打开 Mini App」「打开网页版」和 Bot 的实体（`BotEntity`）在 `app/Shared`（小组件和控制中心也用）。「打开 Mini App」「打开网页版」也是把它们放到主屏幕、点开不经过网页的办法之一（见 Mini Apps 一节的「放到主屏幕」）。Siri 说法和「快捷指令」首页的格子在 `app/DshIOS/AppShortcuts.swift`，说法的译文在 `app/DshIOS/AppShortcuts.xcstrings`，`scripts/sync-strings.sh` 不管它，要手动补齐各语言；每句说法都必须带上 App 名。
- Bot 和 Mini App 的列表来自 App Group 里 App 写好的文件（`Share/targets.json`、`mini-apps.json`），系统读它们不需要引擎。列表变了要调 `DshShortcuts.updateAppShortcutParameters()`，Siri 才认得新名字。
- 「打开 Bot」「打开 Mini App」的参数必须是必填。改成选填后，系统在「快捷指令」首页就不再按 Bot、按 Mini App 展开格子。
- iOS 26 及以前，新建自动化时那排 App 格子只列基础操作，选不了具体是哪个 Bot，所以要走「新建空白自动化」（iOS 26 叫「创建新快捷指令」）再搜「Bot」：iOS 18 起搜索结果直接列出每个 Bot，iOS 17 只有「打开 Bot」，加上后再点参数选。iOS 27 起自动化并进了普通快捷指令：先点「自动化」设触发条件，再搜「Bot」点选，返回即保存。这些步骤写在探索页的「快捷指令」教程里（`ShortcutsGuidePage`），按系统版本各一套。系统改了这套界面，或者新增、改名了操作，就去 iOS 17、18、26、27 的模拟器上照着走一遍，再改教程。
- 模拟器上定时自动化不会真的触发，「到点打开」只能在真机上验证。
- **控制中心、锁屏和操作按钮上的控件**（iOS 18 起，`app/LiveActivity/*Control.swift`）：新对话、Mini App、Bot、DeepSeek 官方网页。Mini App 和 Bot 的控件添加时就让用户选是哪一个（`promptsForUserConfiguration`），放几个各开各的；控件上是它现在的名字，图标是 Tab 栏的 `fp.miniapp`、`fp.bot`（控件只能放符号，`app/Shared/Symbols.xcassets` 主 App 和小组件扩展共用）。选的那个删掉、隐藏了，或者没选，控件显示「Mini Apps」「Bot」，点了打开 Mini Apps 页、Bot 页（`fishpocket://apps`、`fishpocket://bots`），不悄悄换成别的。控件的按钮不管哪种状态只能是同一种操作，所以点按走只带链接的 `ControlLinkIntent`（不在「快捷指令」里列出），不用带实体的「打开 Mini App」「打开 Bot」。列表变了，App 写完 `mini-apps.json`、`targets.json` 时顺手 `ControlCenter.reloadControls`。

## 系统分享（分享扩展）

别的 App 点「分享」选 Fish Pocket，内容进新对话、某个 Bot 或群聊的输入框，不自动发送。扩展是 `app/ShareExtension`（target `DshShare`），引擎不在扩展里，扩展什么都不发。

- 扩展一打开就把文字、链接、图片、文件拷进 App Group 的 `Share/inbox/<id>/`；用户选好去处后写下 `delivery.json`，再打开 `fishpocket://share/<id>`。App 收到后把文件挪进自己的临时目录，交给对应会话的输入框（`Shared/ShareInbox.swift`、`MainView.receive`）。
- 系统没让扩展拉起 App 时，内容留在收件箱里，App 下次回到前台会自己取走；超过半小时没取的直接清掉。
- 扩展里列的 Bot 和群聊来自 App 写的 `Share/targets.json` 和 `Share/avatars/`（`ShareTargetsWriter`）：和 Bot 页一样混在一个列表里、顺序相同（`order`），隐藏的不列，头像是 App 按自己的画法渲染好的图，群头像深浅色各一张。扩展不编译 `BotCharacter`，改了头像画法不用动扩展。
- 扩展的文案在 `app/Shared/Localizable.xcstrings`，`scripts/sync-strings.sh` 会一起收进来。扩展不认 `NSAccentColorName`，主色在 `ShareView` 里显式指定。
- 发行签名多了一个 bundle ID：`com.wsw.dsh-ios.Share`，要有 App Group。
- 拉起 App 的链接前缀是工程变量 `DSH_URL_SCHEME`（正式版 `fishpocket`），App 生成的链接都用它。用别的 Bundle ID 并排装测试包时，`DSH_APP_GROUP` 和它都要换成测试包自己的，不然链接可能打开正式包，正式包读不到测试包的 App Group。

## 链接前缀：`fishpocket`，`dsh` 只作兼容

App 的链接前缀是 `fishpocket://`（`DSH_URL_SCHEME`）。早先用的 `dsh://` 太通用，可能和别的 App（比如 DeepSeek 官方的 DSH App）撞上，几个 App 注册同一个前缀时 iOS 打开哪一个是不确定的，所以换成了独占的前缀。路由都在 `app/Shared/DshLink.swift`：`session`、`new`、`share`、`app`、`apps`、`web`、`bot`、`bots`、`balance`、`call`。

- **`dsh` 永久保留，只用来兼容。**它写在 `DSH_LEGACY_URL_SCHEME`，主 App 同时注册两个前缀，`DshLink(url:)` 两个都认，`handlesExternalEvents` 两个都交给已开的窗口。用户桌面上已有的网页版和 Mini App 图标网址里写死了 `scheme=dsh`，快捷指令、NFC 自动化、旧聊天记录里也可能有 `dsh://`，所以不能删。
- **新生成的链接一律用 `fishpocket`**（`DshLink.scheme`）：小组件、灵动岛、分享扩展、主屏幕图标（官网 `/add-to-home/` 的 `scheme=`）、iCTRL 回调、引擎拿到的 `FISH_POCKET_URL_SCHEME`。不要在代码、skill 或文案里新写 `dsh://`。
- **并排装的测试包把 `DSH_LEGACY_URL_SCHEME` 设成空**，否则它也注册 `dsh`，会抢走正式包的旧链接。空值时 `CFBundleURLSchemes` 里留下一个空字符串，系统不当成前缀，`DshLink` 也会跳过它。
- 官网 `/add-to-home/` 页面按 `scheme=` 跳回 App，它对前缀的校验要同时认 `fishpocket`、`dsh` 和测试包的前缀。

## 模型选择

换模型的地方都用同一个列表（`ModelSearchList`）：新会话顶栏的模型名（`ModelPicker`）、聊过之后标题菜单的第一项「模型」（`SessionTitleMenu`）、「＋」面板的「模型」页、「模型设置 → 默认模型 → 会话」，以及 Bot：资料页的「模型」一行和 Bot 聊天右上角菜单的「模型」（`CatalogModelPage`，存进 Bot 的 `model`、`effort`，引用写成 `连接方式/模型`）。搜索框，下面每种连接方式一张卡片，Fish Pocket 排第一。用户反复改过，下面这些是定下来的，别改回去：

- **选模型和选推理档位是一步**：点有档位的模型，档位以胶囊排在这一行下面，点档位就一起选好并关掉；当前模型的档位默认展开。试过把档位做成顶栏旁边单独的胶囊、做成标题菜单里和「模型」并列的一行，用户都不要。Bot 也一样，不再单独有「思考强度」页。
- **卡片朴素**：只有连接方式的名字和模型行，不放图标、按连接方式筛选的胶囊、「添加连接方式」入口。Fish Pocket 和别的卡片结构一样，没登录时卡里是一行普通黑字的「登录 Fish Pocket ›」，不加描边、大按钮、红字；唯一的强调色是选中它的模型时的对勾。
- **Fish Pocket 的模型由服务端下发**（`engine/plugins/fish-pocket`）：引擎读服务的 `GET /v1/models`，每个模型自带名称、上下文、输出上限、能不能看图、思考档位和请求写法（`compat`，不写就是 DeepSeek 的写法）；没写上下文的条目（生图模型）不是对话模型，跳过。服务按 `x-client-bundle` 给两个版本各自的模型，加模型、换模型都不用发版。列表存在 `$DSH_IOS_DATA/fish-pocket-models.json`，下次启动先用它，从没读到过时用内置的 `deepseek-flash`；目录被读到时，上次读满一小时（读失败后五分钟）或者运行时密钥换了就重读，请求了不认识的模型先重读一次（一分钟最多一次）。读到新列表发 `llm/models-updated`，模型列表和 Bot 的模型页跟着刷新。
- **对话请求标出哪些是用户自己发的**（`engine/plugins/fish-pocket/input-marks.mjs`）：`fish-pocket` 线路的每个对话请求带请求头 `x-fish-input`，说明最新这几条消息里哪几段文字、哪几张图、哪几个文件是用户这一轮自己发的，以及怎么发的（打字、按住说话、通话、App 代发、回答 Agent 的提问、定时任务、聊天软件、Bot API）。请求头里只有位置和摘要，没有原文；消息本身不改，前缀缓存不受影响。格式写在那个文件开头。
  - 发送方式由 App 写进每条消息的 requestId：`fp:<会话类型>:<发送方式>:<各附件来源，逗号分隔>:<uuid>`（`Models/PromptRequest.swift`），引擎从消息的 `source.rpcId` 读回来。**以后新加发消息的入口，requestId 一律用 `PromptRequest.id` 生成**，新的附件入口给 `addImage` / `addFiles` 传 `origin`，不要再直接用 UUID。
  - 引擎靠 DSH 和 DS Bot 的提示格式认出回答、定时任务、群聊里用户的那几行、新 Bot 的第一句话。**升级 DSH 或 DS Bot 后**，对着新版看一遍这些格式（`[SCHEDULE REMINDER]`、`ask_user_question` 的结果、群聊成员提示里的 `This round so far`、Bot 创建时的开场提示）有没有变，变了就改 `input-marks.mjs` 和 `engine/test/input-marks.test.mjs`；pi-ai 改了发给模型的消息怎么排（系统提醒、工具结果、空回复），对一遍 `requestMessages`。
- **Fish Pocket 的模型行下写价格**：一行小字「每百万 Token：输入 X · 输出 Y 积分」，按业界报价的写法。数来自 `/v1/products` 的 `rates[].creditsPerMillion`（服务端按标价算、向上取整），列表打开时读一次（`FishPocketAccount.loadRates`），服务端没给就不显示。只写输入和输出，不加缓存命中等别的项，带对勾的行也要一行放得下。服务端给了 `percentOfOfficial`（比模型厂商官价便宜时才有，1～99）时，模型名旁边多一个「官价的 X%」胶囊，App 不自己算。
- **默认模型**：在会话里换模型，引擎会顺手存成新会话的默认（`session/selectModel`，和网页版一样）。「模型设置」里另有「默认模型」一组（会话、Bot），不要做成任由输入的文本框（`agent-default-model` 的 schema 是三个字符串，网页版本身不生成这个表单，「全部设置」里也不列它）。
- **新会话顶栏的默认模型等它停稳才换**（`ModelCatalog`，#452）：DS Bot 每次把自己的会话切到 Bot 的模型，DSH 都会顺手把它存成默认，DS Bot 零点几秒后再改回，引擎一重启群里每个成员各来一次。别的地方改的默认，要等目录事件停下 0.8 秒、再读一次还是它才显示；App 自己改的（`SessionModel.applyModel`、`SettingsMirror` 写 `agent-default-model`）立即显示。以后新加改默认模型、又不经过 `SettingsMirror` 的入口，自己调 `ModelCatalog.shared.adoptDefault`（登录 DeepSeek 账号后的 `session/initializeDefaultModel` 没接，等它停稳，约晚 1 秒）。

## Bot：只用 DS Bot 的后端

Bot 功能的后台是内置的 ds-bot 插件，版本锁定在 `engine/plugins/ios-host/pins.json`。

- 只调用它的接口（`/api/bot`、`/api/bot/feed`），不使用、不移植它的前端代码（`client.js` 和它的界面组件）。
- 它网页版的设计只作参考借鉴。原生界面要自己设计，交互做得比它更好，不照搬它的布局和流程。
- ds-bot 网页版能做的事，都要用原生界面做。网页版入口可以保留，但只作为次要的备用入口，不能让用户依赖它完成主要操作。
- 群聊每一轮的回复不在 `group_relay` 的工具结果里：0.3.8 起结果只给出这一轮在群聊账本里的位置（`{from, anchor}`），回复用 `group-rows` 读（`BotModel.loadRows`），群自己的会话这一轮随即结束，成员是否还在干活看 `group-rows` 返回的 `active`。升级前的轮次结果里仍带着 `replies`，两种都要认。
- 它的 peer 依赖全是 `*`，而 npm 上这些 `@deepseek-ai/dsh-*` 包的 `latest` 标签停在 `0.0.1-rc.x` 占位版或 alpha 版。所以 `engine/package.json` 用 `overrides` 把它们全部钉成引擎自己的 DSH 版本；升级 `@deepseek-ai/dsh` 时这几行要一起改，DS Bot 新增了 peer 也要补进去，否则会装出一棵顶层是占位版的树，或者混进 alpha 版的包、安装直接报 `ERESOLVE`。
- **配置目录里自己装的旧 DS Bot，启动时删掉。**内置之前（2026-11-10 以前）有人从插件商店把 ds-bot 装进了自己的 web 配置，这份副本比 App 带的先被找到：插件管理器读的是 App 那份的配置项，代码却从配置目录里加载，于是跑的是旧版 DS Bot，原生页面要的接口它没有，0.4.6 新加的 `web-fetch-auto` 也因为旧版没有 `ds-bot/web-fetch` 起不来（引擎日志里的「1 entry did not activate」）。发版测试用的都是新装的模拟器，看不出来。所以引擎每次启动时，把配置目录里版本和 App 带的不一样的内置插件（`pins.json` 里标 `builtin` 的）连同配置 `package.json` 里的依赖一起删掉，和 DSH 官方包的旧副本是同一处（`engine/runtime/stale-copies.mjs`）；同版本的留着。钉死的版本挡掉了其他版本的安装，所以这样的副本只会是更早钉过的旧版。以后加内置插件自动受这条管。
- **网页获取默认是 `http`「本机直接获取」，不跟 DS Bot。**DS Bot 0.4.6 起把它改成自己的 `auto`，在假 IP 代理后面每次都失败（实测 Shadowrocket：它给同一个网站回一个 198.18 的 IPv4 和一个同址的 IPv6，DS Bot 认得前者是代理地址、把后者当内网，判成「一半公网一半内网」拒掉），它退回浏览器的办法在 iOS 上也没有。引擎第一次启动时把 `http` 写进配置文件里 `web` 那一行（`engine/runtime/web-fetch-default.mjs`），配置里已经有用户自己设的就不动。不能写进 `ios.patch.yml`：它压在设置写入的那一层上面，用户在设置里换的提供方就永远不生效了。升级 DS Bot 后看一眼它对 `web` 的默认改没改。

## Fish Pocket 账号的订阅和积分明细

Fish Pocket 账号除了积分包，还卖自动续期订阅（`Models/FishPocketAccount.swift`、`Views/FishPocketViews.swift`）：只有按月付的档位（Go、Plus），放在同一个订阅组里，Plus 等级高于 Go，换档由 App Store 处理（升级立即生效，降级从下次续费开始）。卖什么、多少积分、什么价都由服务端定：订阅商品来自 `/v1/products` 的 `subscriptions`（`interval` 不是 `month` 的不显示），没有这个字段时购买页和以前一样只有积分包；价格只显示 App Store 给的 `displayPrice`，档位名用 App Store 商品的显示名称，没有时按 `productCode` 的前缀（`go_monthly` → Go），代码和文案里不写死价格。

- **没登录时只有登录页**（`FishPocketPage` 没登录的样子）：图标、标题、一句话说明，底部是登录方式和（大陆版的）「我已阅读并同意」勾选，国际版换成隐私政策和用户协议的链接。不列积分、积分包、订阅、价格和「积分能用来」，免得把还没登录的人吓走。各处的登录入口（模型列表的「登录 Fish Pocket ›」、设置、首次使用、积分用完的 `FishPocketPage(topUp:)`）都落到这一页，登录后原地换成账号页或购买页。
- **购买页的顺序**：订阅在最上面，积分包在它下面；进来时默认选中最便宜的订阅（Go），没有订阅在卖时选第一个积分包。订阅和积分包都不带角标。
- **审核要求写在购买处**：订阅的名字、周期、价格写在每个档位和底部按钮上，按钮下面注明每月自动续费、可在 App Store 取消。订阅说明（自动续费、怎么取消）和「恢复购买 · 隐私政策 · 用户协议（EULA，用 Apple 的标准协议）」放在整页最底部（积分包、规则和账号卡片之后），完整显示，不要挪走或折叠。「恢复购买」在页底和账号卡片里各有一个。
- **购买带 `appAccountToken`**（`/v1/me` 给的，按账号生成），服务端靠它认出还没兑换过的订阅属于谁。兑换和积分包走同一个接口，`Transaction.updates` 里的续期也照此兑换；服务端回 409 表示订阅属于别的账号，直接 finish，不再每次启动重试。
- **已有订阅时不再列出订阅商品**，只显示当前档位、每月额度、下次续费或到期时间和「管理订阅」（系统的 `manageSubscriptionsSheet`），换档、取消都在 App Store 的页面里做。
- **「积分能用来」里对话那一行跟着服务端的模型走**（`FishPocketUses`，数据是 `/v1/products` 的 `rates`，服务端按版本给）：一个模型写它的名字和 1 积分约多少 Token；几个模型时只写个数和前两个名字，突出能随时切换，不逐个列模型和换算。购买页要简洁，以后加模型也不要在这里展开。
- **积分明细按类型显示**：`/v1/usage` 每天和月合计带 `breakdown`（对话、生图、语音识别、语音合成）时，多出「对话 · 语音 · 生图 积分」和张数、分钟、字数两行，只有对话的日子和老服务端照旧只显示 Token 那行。解析在 `Models/FishPocketBilling.swift`，`scripts/test-swift-units.sh` 会测。
- **一键全部使用 Fish Pocket**（`Models/FishPocketEverywhere.swift`）：把新会话的默认模型（`agent-default-model`）、新 Bot 的默认模型（改回跟随会话）、语音输入、朗读和语音消息、语音通话的接入方式、生图一次改成 Fish Pocket。只改全局默认，会话和 Bot 自己选过的模型、声音不动；要用户点了、确认了才改，不在登录、购买后自动改，也不弹窗问。入口留在登录、购买会经过的页面上，登录后、还没全部切换时才出现：模型设置「Fish Pocket 账号」那一行下面；Fish Pocket 账号页余额下面（各处的登录最后都落在这一页）；积分用完时打开的购买页（`FishPocketPage(topUp:)`）在积分包下面，先买再切。以后新加能用 Fish Pocket 积分的功能，把它的全局默认也加进 `apply` 和 `applied`。
- **本地试购买**：`app/StoreKit/FishPocket.storekit` 有积分包和 Go、Plus 两个占位订阅，Xcode 里选 `DshIOS StoreKit` scheme 运行就用它，不用沙盒账号。这样买到的交易不是 App Store 签的，服务端会拒（App 照常 finish），所以只用来看界面和流程；正式价格、商品以 App Store Connect 和服务端为准，占位价改了不用同步到这里。

## 生图：内置 dsh-image-gen

生图功能的后台是内置的第三方插件 dsh-image-gen，和 ds-bot 一样锁在 `engine/plugins/ios-host/pins.json`（`builtin`）、首次启动自动开启。打包时它的 README 截图和文档被裁掉，网页版的画布、图库、Studio 用的是它自己的界面。

- **只用它的后端。**设置读写 `image-gen` 命名空间，Key 走凭据；测试连接、拉取模型、订阅登录走它的 `/plugins/dsh-image-gen/` 路由（`ImageGenModel`）。原生设置页（`ImageGenSettings.swift`）逐项对应它网页版设置卡片里的字段，升级插件时对照它 `src/client/index.tsx` 的 `ImageGenerationSettingsCard` 增删字段；保存前的几项校验（尺寸表、附加 JSON、OpenAI 尺寸、ComfyUI 工作流、官方接口的自动编辑格式）是照它的前端写的，也要一起对。
- **订阅登录**用它在本机固定端口起的回调（ChatGPT 1455、Grok 56121、Google 51121），授权页在 App 内的 Safari 里打开，引擎一直在跑才接得到跳回，和连接器的登录是同一套。
- **给模型的说明只放模型不可能知道的事**（`image-gen-notes.mjs`）：画布没打开时去掉插件那句「让用户去开工作台」，并在插件的生图说明后补一句 App 里生图设置的位置。不要往里加「该用哪张图」之类的指令，选图交给插件自己的规则和模型。`test/image-gen-notes.test.mjs` 会检查插件的上下文名和措辞，升级后它报错就先看插件现在说了什么。
- **用 Fish Pocket 积分生图**（`Models/FishPocketImageGen.swift`）：只卖火山方舟的 Seedream 一个模型。插件自带的 Seedream 服务商把 Key 存在 `ARK_API_KEY`，和用户自己的方舟 Key 共用，所以 Fish Pocket 是插件的一个 OpenAI 兼容渠道（id `fishpocket`，Key 存在它自己的 `DSH_IMAGE_GEN_OPENAI_COMPAT_KEY_FISHPOCKET`），地址是 Fish Pocket 服务的 `/v1`，改图用 `jsonImageUrlArray` 格式，尺寸表按 Seedream 的像素范围填好，生成和改图都要 JPEG（`output_format`）：Seedream 默认出 PNG，存进 App 时会被重新编码成 JPEG，火山写在文件里的隐式标识（C2PA）就丢了；直接要 JPEG 才原样保存，也小得多。渠道和 Key 都由 App 写、由 App 同步（运行时密钥换了、退出登录、引擎连上时），设置页的渠道列表里不显示它，在生图设置的「默认使用」和单独的「Fish Pocket 账号」页里选。只有用户选了才建，选了也不替用户切回别家。服务端强制加「AI生成」水印、只出单张图，换模型、改价格都在服务端，不用发版。
- **对话里的图**：生图结果由 `ImageGenCard` 显示，一轮折叠后图片仍留在外面；对话里任何一张图点开都有「标注」（`MarkupCanvas`），画完只把标注版放进输入框。
- 升级插件后照「引擎或插件升级后的回归」走一遍，另外在设置页把每家服务商点开看一眼，再用一个真实或本机假的 OpenAI 兼容服务各生一张、改一张。

## 永久删除会话：内置 dsh-session-delete

DSH 只有归档，没有删除；DS Bot 删 Bot、删群聊时也只是把会话归档、把记忆挪进 `memory/archive/`。会话的永久删除由内置的第三方插件 `@xrn1997/dsh-session-delete` 完成，和 ds-bot 一样锁在 `engine/plugins/ios-host/pins.json`（`builtin`）、首次启动自动开启。代码在 `Models/SessionDeletion.swift`。

- **只用它的接口**：`POST /api/dsh-session-delete-api/apply`，先 `delete`（会话连同子智能体移进它的回收站），紧接着 `purge`（删掉会话目录、投影缓存、归档标记、工作区里的记录和别的会话没用到的图片）；`purge` 失败的用 `restore` 放回去，不留在回收站里。网页版里的删除入口和回收站是它自己的界面，原生不做回收站。
- **入口**：会话列表里长按一条会话、点开会话后点标题，菜单里「归档会话」旁边的「删除会话」（还没归档的会话，运行中的是灰的；确认页由 `ShellDialogs` 弹，删掉的会话正开着时回到列表，`AppModel.deleted`）；「设置 → 已归档会话」每一行左滑和长按菜单里的「永久删除」，右上角「⋯ → 全部永久删除」；Bot 资料页的「删除这个 Bot」、群聊资料页的「删除群聊」在 DS Bot 删完后，把它刚归档的会话也永久删除（`BotModel.deleteBot`、`deleteRoom`，删前删后各读一次 `engine-archived-list`，多出来的就是；群成员的会话 DS Bot 不等归档完就返回，所以再读几次，删不掉的提示去已归档会话里删）。电脑上的会话不删。
- **删什么由 App 定，插件给什么删什么**：只删用户自己的会话。Bot、群聊和它们较早的段不在已归档会话里删（DS Bot 的 `engine-archived-list` 不列的就不是用户的）；「删除会话」只删会话列表里列着的（`SessionDeletion.ownListed`，和列表一样按 `teamSessionIds` 排除 Bot 的会话）；Bot 插件没开或没装时按 `KnownTeam` 排除，还在启动时一个都不删。运行中的不删，插件自己也拒绝（`sessiondelete/live`）。
- **永久删除的入口都先弹 App 自己的确认页**（`Views/PermanentDeleteSheet.swift`，会话菜单里的「删除会话」、已归档会话的单条「永久删除」和「全部永久删除」、删 Bot、删群聊）：先写这次删掉什么，再是一块醒目的警示框（`SessionDeletion.warning`，警示图标加删除用的红色，深浅色都自己指定，第一句加粗），最后是「永久删除」「取消」。不用系统弹窗：弹窗里警示只是一行灰色小字。警示框的文字是用户审定的，一字不改：DSH 和 DS Bot 官方都不支持永久删除，由内置的第三方插件和 App 自己的代码完成，可能造成数据错误或冲突，升级后可能不兼容。界面上只写这些副作用，不写「不保证成功」「可能删不干净」这类否定功能本身的话；没删到的地方（见下面「记忆不删」「已知缺口」）只写在这份说明里。确认后等确认页完全收起再开始删（`onDismiss`）：删 Bot、删群聊的页面本身是弹出页，删完会关掉，iOS 17、18 上上面那层还在收起时关下面那层会关不掉。别的删除（Bot 的单条记忆、定时任务、Mini App 等）走官方接口或删的是 App 自己的数据，不用这个确认页。
- **Agent 删不了会话**：它不给模型注册工具、skill 或提示，所以对老会话的缓存没有影响。`engine/test/session-delete.test.mjs` 记下了它注册的全部内容，一变就报错：先看新加了什么，有给模型的就在 `ios.patch.yml` 里关掉。
- **升级 DSH 前先看它支不支持新版本**（它的 `engines.dsh` 现在是 `<0.3.0-0`）。升级 DSH、DS Bot 或它之后，在模拟器上删一个带子智能体和图片的会话、删一个有记忆的 Bot、删一个群聊，重启引擎后看会话列表、搜索、已归档、Bot 和群聊都正常，`sessions/` 和它的回收站里没有残留，记忆和 DS Bot 自己删时一样挪进了 `bot/memory/archive/`。
- **记忆不删，照 DS Bot 自己的做法归档**：删 Bot、删群聊时，DS Bot 把记忆目录挪进 `memory/archive/`（Bot 是 `<id>-<时间>`，群是 `group-<id>-<时间>`），所有 Bot 共用的改动日志 `memory/journal.jsonl` 里也还留着这些记忆的历史，App 都不动。原因：要永久删除的是聊天记录；记忆在 Bot 和群聊的记忆页里可以一条条删（走 DS Bot 的接口）；DS Bot 没有永久删除记忆的接口，直接删、改它的内部文件没有官方支持，DS Bot 升级后容易出错。所以确认页上聊天记录写「永久删除」，记忆和定时任务写「移除」。
- **已知缺口**：这次更新之前删的群聊、Agent 用工具删的群聊只归档，不走这里（会话在已归档会话里能删）；被删的 Bot 在群里说过的话留在群聊记录里（算群聊的），它发过的图片可能打不开；删除和清除之间 App 被杀掉，会话留在插件的回收站里，只有网页版看得到。私有 Bot 的封存记录（`privateArchives`）留着，让它的文件夹和记忆在它删掉后仍然不让别的 Bot 碰，用户在「团队设置 → 已删除的私有 Bot」里自己解除。DS Bot 的用量和协作记录（sqlite，只有元数据没有原话）不删。

## Bot 的内置形象

Bot 没有照片时显示的角色是 App 自己画的，形状和动作都写在 `app/DshIOS/Views/BotCharacter.swift` 里，不取自 ds-bot 的网页版。

- **形状名沿用后端的**：`BotCharacter.all` 里每个角色的 `id` 是 ds-bot 存在 Bot 上的形状名（`avatar.shape`，如 `star`、`kitty`）。后端新增了形状名，就在这里补画一个同名的；没画的名字会按 Bot 的 id 从 `friendly` 里挑一个顶上，所以 `friendly` 不再增减，否则老 Bot 顶上的形象会变；新建 Bot 的随机初始形象从 `starters`（`friendly` 加上后补画的）里挑。同一个形状名在 App 和网页版里画法不同，这是有意的。
- **加一个形状**：用 `Draw` 里的积木（圆、圆角矩形、圆角多边形、平滑曲线，`join` 合并、`subtracting` 挖洞）在 100×100 的格子里拼出轮廓，再给出两眼的位置和大小。眼睛要整个落在轮廓里。
- **动作**：`Pose.make` 按状态（思考、搜索、干活、交接、等待、有事找用户）算出当下的姿态。改动作只改这里。
- 只有传了 `live: true` 的头像会动（列表、标题栏、详情页、聊天尾部的状态行）；聊天记录里的头像保持静止，免得长对话同时跑几十个动画。系统开了「减弱动态效果」时全部静止。

## 语音通话

会话和 Bot 一对一聊天里，输入框空着时右边的波形按钮发起通话（群聊、子智能体没有）。识别用火山流式识别 2.0，回答的声音用火山双向流式合成 2.0，和按住说话、语音消息共用同一种火山接入方式；声音不经过引擎。代码在 `app/DshIOS/Call`。

- **两种接入方式，用户自己选，不自动切换**（模型设置里语音几页的「接入方式」，语音输入和朗读页把它并进了服务的选项，`VolcSpeech.route`）：自己的火山 API Key，声音直接在手机和火山之间走；或者 Fish Pocket 账号，连 Fish Pocket 服务器的语音中转（`/v1/speech/recognition`、`/v1/speech/synthesis`，带运行时密钥），由服务器换上自己的火山 Key 转发，按用量扣积分。火山只有长期有效的 API Key，没有给客户端用的临时凭证，所以只能中转。中转原样转发火山的帧，握手之后两种方式的协议完全一样，差别都在 `VolcCredential`（`Models/VolcSpeech.swift`）：握手地址和头、握手被拒（中转的 401、402、429、503）和中途关闭码（4402 余额用完）怎么说给用户。不要按登录状态或有没有 Key 替用户选，一条失败了也不换另一条重试。
- **音频走 Ogg Opus**（`Models/OggOpus.swift`，系统的 Opus 编解码，Ogg 封装自己写）：识别上行 16 kHz、约 24 kbps，首包 `"format": "ogg"`；合成下行要 `ogg_opus`（只有 48 kHz，码率 64 kbps），App 解码成 24 kHz PCM 再交给播放和回声消除，对外的 `.audio` 事件仍是 PCM。字节数只有 PCM 的十分之一到四分之一，中转服务器的带宽靠这个撑。每条连接一个编码器（重连后先发头页），合成的每个会话一个解码器。
- **自定义音色**（`CustomVoices`，界面在 `Call/CustomVoiceSettings.swift`，#363）：每个「声音」列表在预置音色下面有「自定义音色」一节，通话、朗读、语音消息和 Bot、会话单独选的声音共用这一份，只存在本机。用户填火山的音色 ID（声音复刻出的 `S_` 开头，或语音合成 2.0 里没列出的音色）和它所属的资源：「声音复刻 2.0」`seed-icl-2.0`、「声音复刻 1.0」`seed-icl-1.0`、「语音合成 2.0」`seed-tts-2.0` 三个固定选项，或「其他」自己填（按并发计费之类）；试听出了声才能保存，填错的 ID、没开通的复刻在这里就报出来。合成连接的资源头（`X-Api-Resource-Id`）按音色给，预置音色仍是 `seed-tts-2.0`。**只走自己的 API Key**：复刻的声音属于复刻它的那个火山账号，Fish Pocket 中转用服务自己的账号和固定资源，所以中转线路下这一节变灰，选着自定义音色时合成直接报错（`CallError.customVoiceNeedsOwnKey`），不替用户换成预置音色。删掉的自定义音色查不到，选过它的默认和 Bot、会话都回到默认。

- **判断交给火山，不加规则**：一句话说没说完是火山识别的分句（`definite`），附和、打断也只看火山认出了什么字（单独一个「嗯」它不出字）。不加附和词表、打断词表，也不在 App 里跑判停模型；火山以后升级了直接受益。火山的判停只看静音时长，不懂语义，半句停久了会被切开，这是已知限制。
- **一轮怎么走**（`VoiceCall`）：火山认定一句说完，就像输入框发消息一样发进对话；回答的文字一边流出来一边喂给合成（`SessionModel.callListener`），火山自己切句、边合成边返回；用户开口（火山认出了字）就停掉播放、取消合成和这一轮，新的话作为下一条消息。只念回答正文，工具调用和思考不念。
- **AI 主动挂断**：模型先用文字道别，再跑 `end-call`（经本机能力 `call.end` 到 `VoiceCall.endAfterSpeaking`）：之后的文字不念，道别念完就挂（「对方已挂断」），道别时用户开口就接着聊。用法写在 `ios-call` 的通话提示里。
- **告诉模型这是通话**：引擎插件 `engine/plugins/ios-call` 在通话开始后的第一轮加一条隐藏的提示（简短口语、不出 Markdown、不发语音消息），和时间上下文一样是单独来源的消息，时间线不显示。提示留在历史里，同一通电话后面的轮次不再加；被压缩掉了才补一条，挂断后的第一轮加一句「通话结束了」。App 每 30 秒续一次，90 秒没续就失效，App 崩了也不会让以后的回合以为还在通话。
- **声音**（`CallAudio`）：一个音频引擎同时收音和放音，她说话时麦克风一直开着，回声由 App 自己的回声消除去掉（见下一条）。通话期间后台照常（`audio` 后台模式），`BackgroundKeeper` 的静音音频让开；朗读和按住说话在通话中不可用。
- **开始时像打电话，之后和别的 App 混放**（`CallAudio.configureSession`）：先用不混放的会话激活，正在放的音乐、视频随之停下（不然它们进麦克风，回声消除只认得她自己的声音，会被识别成用户在说话），激活后再把会话改成 `.mixWithOthers`，这样通话中用户自己去别的 App 放视频、音乐，两边一起出声，不会把通话打断（#317）。挂断时 `notifyOthersOnDeactivation`，开头停下的音乐会接着放。通话中外放别的 App 的声音仍会进麦克风、可能打断她，这是用户自己选的，戴耳机就没事。电话、FaceTime、Siri、闹钟这类仍会打断：通话先暂停，提示「通话被系统暂停，结束后自动继续」；打断结束时系统给了 `shouldResume` 才重新接上音频，没给（用户转去放别的了）或接不上就照旧挂断。暂停期间「没人说话自动挂断」照常计时，暂停太久（比如接了个长电话）照样会挂。
- **界面**：跟 App 的设计语言走（单色加一种朱红 `Palette.spot`，跟随 App 的浅色 / 深色）。中间偏上是大头像（Bot 是它自己的形象，普通会话是 App 的形象），两个人的声音和「在想」都由它周围一圈短刻度表现（`CallDial`）：安静时是一圈淡淡的细点，她说话时刻度变朱红、按声音长短不一地伸出去，用户说话时是墨色；刻度跟着一个个字的起落走（音量来了立刻伸出、停顿时缩回，字头再多弹一下，整圈也跟着往外鼓），不只是整体音量大小，用户嫌只随音量大小起伏「不动感」，在想时刻度不动、一束亮光绕圈扫过，接通中刻度从顶端一格格亮起。以前的朱红模糊光晕用户嫌丑，换掉了，别再用模糊光晕。头像本身只有 Bot 选了内置画的形象时才会呼吸、跟着她说话起伏；照片（用户上传的图、内置的大肥鱼）一动不动，用户嫌照片弹来弹去难看；下面是名字和状态，底部三个圆按钮，有事要用户处理时按钮上方出一张卡片。没有声线和字幕：这两样都试过，用户嫌丑、嫌乱，去掉了，以后别加回来。通话页是独立的窗口，盖在所有弹窗之上；最小化后是可拖动的悬浮小头像（`CallBubbleWindow`），不挤占页面布局。
- **没人说话自动挂断**：火山识别按上传的音频时长计费（流式识别 2.0 后付费 1 元/小时），通话开着就一直在计费，忘了挂会计一整晚。所以「在听」（她不在想、不在说）的状态下，火山连续 3 分钟没认出用户说的字，App 就请引擎叫醒模型（`/api/ios-call/idle`）：`ios-call` 插件照计划任务的做法往会话里排一条来源为 `voice-call-idle` 的消息（时间线不显示），模型照上下文用自己的话问一句用户还在不在，看得出对方已经走了就道别并 `end-call`；问的这句是普通回复，照常念出来、留在对话里，Bot 用的是自己的语气。她问完回到「在听」，按钮上方出现「没听到声音，30 秒后挂断 · 继续通话」；这 30 秒里用户一开口、点「继续通话」或点静音、扬声器，就接着聊，否则挂断。一段沉默只问一次，不会循环问，结束页和提示条写明原因（`VoiceCall` 的 `checkIdle`）。她在想或在说时不计时，长任务不会被挂断。Debug 版用 `-dshCallIdle 10` 把 3 分钟改成 10 秒来试。
- **灵动岛和锁屏**：通话期间有自己的实时活动（`Shared/CallActivity.swift`、`LiveActivity/CallLiveActivity.swift`），显示状态和时长，带静音、结束按钮（`LiveActivityIntent`，在 App 进程里执行）。会话运行的实时活动在通话期间让开。
- **回声**：用 WebRTC 的回声消除 AEC3（`CallEchoCanceller`，源码在 `native/aec3`，由 `scripts/vendor-aec3.sh` 从官方发布包挑出，App 自己编译），不用系统的通话音频处理：会话模式是 `.default`，不开 voice processing，拿原始麦克风。处理后的声音才送火山识别，用户音量也按它算。不按文字比对丢回声，不在她说话时静音或停麦（这些是工程补丁，用户明确不要）。
  - **参照和对齐照作者的小程序做法**：回答不交给系统播放器，由 `CallSpeaker` 按自己的时钟（已渲染的样本数）放：每 20 ms 把下一段（最多半秒）放到时钟上，最多提前半秒，同一段样本连同位置登记给消除器作参照；还没放上去的留在 `CallAudio` 里，打断时直接丢，已放的从当前位置截掉。麦克风每到一批就读一次时钟，最后一帧对齐读数，往前每帧早 10 ms，处理每帧前把参照喂到它那一刻。两路声音都不裁不补，延迟由 AEC3 自己找。消除器内核 48 kHz，参照 24 kHz、麦克风 16 kHz 在里面重采样。每通电话建一个，跨轮保留学到的回声路径。
  - **不要按每块音频的时间戳去拼参照或麦克风**：时间戳有十几毫秒的抖动，按它补零、裁剪会让两路内容前后错位，AEC3 每次重新估延迟都会清掉学到的回声路径，几乎消不掉（实测只消 4～9 dB）。从引擎总混音取参照也不行，iPhone 上拿到的是静音。
  - **为什么不用系统的**：外放时系统的回声消除（`.voiceChat`、`.videoChat`）每通电话开头 1～3 秒没适应，回声被认成用户的话、把她打断；放音渐强、垫舒适噪声都试过，挡不住或沙沙声明显，已撤掉。作者的另一个同样链路（火山连续识别 + 双向合成）的项目在 iPhone 上试了 8 种系统配置都漏，最后关掉系统处理、自己跑 AEC3 才解决，这里照它做。自动增益也是系统处理的一部分，会把残留回声放大到能认出字。
  - **回声路径一变就漏，靠两项配置压住**：手机被拿起、放下，或者手挡住扬声器，回声路径就变了，滤波器要一两秒才跟上。这期间对不上的回声在 AEC3 看来和有人说话一样，默认配置会判成用户在说话、放开低频，她的话漏给识别，把自己打断。`native/aec3/dsh_aec3.cc` 改了两项：判断「用户更响」时按有把握的残余回声算（`use_unbounded_echo_spectrum = false`），判成用户在说话后也不放宽低频门限（`nearend_tuning = normal_tuning`）。代价在用户压着她说话的时候：真机上比回声小 9 dB 以上的插话仍然打断得了她，但认出来的字可能有出入，音量开得越大越明显。更保守的两种（完全不信线性滤波器 `erle.max_l = 1`，或只用抑制器 `use_linear_filter = false`）漏得更少，但比回声小声的插话会被认错或吞掉，没有采用。
  - **离线验证**：按上面的时序模拟（播放 20 ms 一拍、麦克风 100 ms 一批、送达抖动 30～60 ms、回声比参照响），AEC3 学会回声路径后能压 50 dB 以上，跨停顿保留；每通电话的第一段里，它第一次修正延迟估计时会清掉一次滤波器，那 200～300 ms 压得少。真机效果以用户自己打电话为准。
  - Debug 版把每通电话前 90 秒喂给消除器的东西存在文档目录的 `call-echo/`：参照（`-speaker.pcm`，24 kHz）、原始麦克风（`-microphone.pcm`，16 kHz）、每个麦克风帧之前喂了几帧参照（`-steps.bin`），可以在 Mac 上原样重放。改消除器的配置前先这样比：把 `native/aec3` 按 macOS 编译，照 `-steps.bin` 的顺序喂参照和麦克风，看她说话时输出里和参照相干的部分还剩多少，再把输出送火山识别，确认没有她的字、用户的插话还认得出。
  - Debug 版把每一步写进 App 文档目录的 `call-diagnostics.log`（`CallDiagnostics`）：音频模式、麦克风格式、输出延迟、她说话期间每秒麦克风在消除前后的音量（`echo canceller: …`）、她每段放音时（处理后）麦克风的音量、每次认出字时离她开口多久。用 `devicectl device copy from --domain-type appDataContainer` 取，不用启动 App。真机上不注入测试消息：回声在用户自己通话时测，测完取这份日志看。
- **Fish Pocket 线路在模拟器里测**：App 用 `FISH_POCKET_API_URL=https://localhost:<端口>` 构建，连本机起的 Fish Pocket 服务，模拟器要信任它的测试证书（`simctl keychain <UDID> add-root-cert`）；语音由 App 自己连，不经过引擎，所以只看语音时不用给引擎配证书。
- **在模拟器里测**（Debug 版）：`SIMCTL_CHILD_DSH_CALL_AUDIO=<16 kHz 单声道 WAV>` 让通话听这个文件而不是麦克风；`-dshOpen call` 在打开的会话上直接接通（配合 `-dsh.lastPlace bot:<Bot id>` 打开 Bot），`-dshOpen callscreen` 只看通话页。`-dshOpen calldial` 不接通，只看头像那圈刻度跟着声音动：先当用户说 `DSH_CALL_AUDIO`，停一下「在想」，再当她说 `SIMCTL_CHILD_DSH_CALL_REPLY_AUDIO` 给的 WAV（不给就用同一段），循环播放；用户那段最好比生成的语音小 12 dB 左右，接近手机麦克风实际收到的音量。改刻度的动效时用它在模拟器里录屏比对。测试语音用 `say -v Tingting` 加 `afconvert -f WAVE -d LEI16@16000 -c 1` 生成，日志里 `[call]` 开头的行是每一步。真机才能测回声消除和真人说话。模拟器的音频服务有时会卡在第一次取麦克风节点（`engine.inputNode`），几秒后报 `Cleanup: RPC timeout. Apparently deadlocked` 退出，和代码无关；重启模拟器不一定好，这时换一台或直接上真机。

## 语音消息

AI 可以像微信那样回一条语音：对话里是一个语音气泡，点了才念。引擎不出声音，插件 `engine/plugins/ios-voice-message` 只提供 `send_voice_message` 工具（参数是要念的文字，发完这一轮就结束）；App 把这个工具调用画成气泡（`VoiceMessageBubble`），点的时候合成、播放（`Models/VoiceMessages.swift`）。

- **在哪能发由用户定，什么时候发由 AI 定**：探索 → 模型设置 → 朗读和语音消息（和朗读同一页，在朗读的设置下面），会话和 Bot 聊天各一个开关，Bot 默认开、会话默认关（会话里多是干活）。下面那段「什么时候发」是给 AI 的规则，用户可以改，默认写的是闲聊时偶尔发、干活不发、用户要就发。App 连上引擎、开关或规则变了、Bot 列表变了、合成服务变了时，把这些发给插件，插件存在 `$DSH_IOS_DATA/voice-message.json`，引擎重启后照旧。开关关着的地方工具根本不出现，模型看不到；开着的地方它在整个会话里一直在（见「模型上下文」）。
- **永远不发的地方**：群聊（成员的话从 ds-bot 的群聊账本读，工具调用不在里面）、子智能体、Bot 的后台任务（它的话交回 Bot，不直接给用户），以及没有可用合成服务时，这几处工具不出现。
- **哪些会话是 Bot 私聊、哪些是群聊，不能只等 App 的名单**：DS Bot 换新一段（聊太长、改了 Agent 预设或工作文件夹等）会换会话 id，App 要过一轮左右才把新 id 列进名单，新一段的第一次请求就会和后面的工具列表不一样，断一次缓存。所以名单里还没有的会话，插件当场问 DS Bot：Bot 的当前私聊用 DS Bot 的 `dsBotRoster` 按 Bot id 查（App 发来 `botIds`），群成员、群的中转会话和后台任务看 DS Bot 只挂在它自己会话上的工具（`list_bots`、`group_relay`），一律不给（`engine/plugins/ios-voice-message`）。升级 DS Bot 后 `test/ios-voice-message.test.mjs` 报错，就先看它现在怎么标自己的会话。
- 语音通话中、IM 渠道（微信、Telegram 等）发来的消息开的那一轮（ds-bot 只往回转文字），工具照样在列表里，调用时拒绝并让模型改用文字：这两个条件每轮都可能变，让工具跟着出现、消失会打断缓存。
- **合成和朗读用同一家**：用户在「朗读和语音消息」页选的服务（`VoicePreferences.readingSource`，`SynthesisVoice.chosen` 直接取 `reading`），同一个 Bot 念回复和发语音是同一个声音。火山用通话的声音，接入方式（自己的 Key 或 Fish Pocket 账号）和通话共用；DeepSeek 用朗读的声音。选的那家没接好就算没有可用合成服务，不改用另一家；一家失败就报错，不换另一家重念：同一个对话里声音突然变了很割裂。
- **声音跟着 Bot 和会话走**：用的是这个 Bot 或会话在「声音」页里单独选的通话声音（火山）或朗读声音（DeepSeek），没选才用全局的（`VoiceChoices`）。缓存按声音区分，改了声音会重新合成。
- **边合成边播**：第一次点时一边合成一边播放，播完存成缓存里的 WAV，再点立刻播；秒数在合成完之前按字数估。试过「语音到达时先合成好再出气泡」，等得太久，用户不要。
- **未读**：没播过的气泡旁边有红点。播过的记录存在 Application Support 的 `voice-messages-played.json`，不写 UserDefaults（写它会让整个界面重算）。
- **朗读工具已删掉**：原来本机能力里有 `speak`（让 Agent 直接念一段话），和语音消息重叠，用户说「发条语音」时模型常选错，所以拿掉了。不要再加回来。
- 本地看效果：`-dshOpen timeline` 的样例里有两条语音消息。

## 朗读

回复下面的「朗读」（会话、Bot、群聊里的每条发言，以及 Bot 的自动朗读）由 `ReadAloud`（`Models/DeepSeekSpeech.swift`）按顺序念，换到别的对话就停。

- **用哪家由用户在「探索 → 模型设置 → 朗读和语音消息」里选**（`VoicePreferences.readingSource`），语音消息也用它（见「语音消息」）。默认 DeepSeek，不按有没有火山的 Key 或登没登录替用户切换，一家失败也不换另一家重念。
- **DeepSeek**：自己的两个声音，走引擎的 `/api/ios-speech/tts`，长回复按段切成几次请求。
- **火山引擎**：豆包语音合成模型 2.0（`CallSynthesizer`，和通话、语音消息同一套），接入方式（自己的 Key 或 Fish Pocket 账号）和语音通话共用 `VolcSpeech.route`。声音就是通话的声音：设置页里列的是通话的音色，改了通话、语音消息跟着变；Bot 和会话单独选的声音也用「通话」那一栏（`SynthesisVoice.reading`），这时「声音」页把两栏合成「通话和朗读」。整段回复在一个合成会话里，一句一句喂进去。
- 选了火山但接入方式没设置好时，点朗读直接提示去「朗读和语音消息」页，不偷偷改用 DeepSeek。

## 首页布局：系统的自适应 Tab

iOS 18 起，iPhone、iPhone Duo、iPad 共用一套系统 `TabView`，样式是 `sidebarAdaptable`（`MainView.tabLayout`）：「Bot · 会话 · 活动 · 探索」四个 Tab（Bot 排第一是用户定的；新装的 App 打开在 Bot，之后打开回到上次所在的 Bot 或会话页；用户固定了一个 Mini App 时，它排在最后成为第五个，见 Mini Apps 一节），模型设置、设置和 Mini Apps 都是探索页的一页：模型设置和 Mini Apps 从页面最上面的「通用」「创作」两组进入（`ModelSettingsPage`、`MiniAppsPage`），设置从探索页右上角的齿轮进入（`SettingsView`，只有这一个入口，不再有弹出页版），窄屏在底部，宽屏由系统放到顶部或换成侧边栏，Duo 展开时是右侧的竖条。宽窄切换（Duo 开合、iPad 拖窗口）不换布局，Tab 保持不变。iOS 17 的 iPhone 和 iPad 用同样四个 Tab，只是换成旧写法（`TabView` 加 `.tabItem`，`MainView.bottomTabLayout`），Tab 栏始终在底部，页面和行为与 iOS 18 起的一致：iPad 宽的时候会话和 Bot 是列表加内容并排，窄窗口（侧拉、分屏）是列表推入页面。iOS 17 的 iPad 以前另有一套常驻侧边栏加窄窗口抽屉的布局，2026-12-11 起也换成底部 Tab、旧布局的代码删掉了（用户定的：各设备一套布局，代码简单；底部 Tab 本来就是 iPadOS 17 上的标准样子）。不要再给某个系统版本或设备单做一套首页布局。iPhone Duo 只有 iOS 27，不涉及旧版本。

- **iPhone 的 Tab 上还有一个左侧抽屉**（`MainView.drawerShell`，`tabDrawerOn`）：在 iPhone（含 iOS 17）和合着的 iPhone Duo 上有（Duo 的外屏就是一台手机，一展开抽屉就收起、不再出现）。展开的 Duo 和 iPad（全屏、窄窗口都是）暂时没有，保持原来的 Tab 设计：iPad 上会话 Tab 本身有列表栏，Tab 栏还能展开成系统侧边栏，再加抽屉层次太多；以后要给它们加，优先考虑往系统侧边栏里放入口。抽屉里就是 `DrawerView` 的 `sidebar` 样式，点一行切到对应的 Tab 或打开对应的页面，抽屉随之关上。抽屉里不列活动、模型设置、桌宠、插件、网页版、快捷指令、远程控制（用户定的）：它们在 Tab 或探索页里随手就到；也没有单独的「Bot」一行：「会话」上面直接列最近活跃的 5 个 Bot 或群聊（`botRows`），点了在 Bot Tab 里打开。Mini Apps 也这样列：只列用户自己做的（示例不列），按创建时间最近的 3 个，下面一行「全部 Mini Apps」进整页；一个都没做过时只有原来那一行「Mini Apps」（`miniAppRows`）；侧边栏「Mini Apps」那一行和探索页上写的个数都只算用户自己做的，不算示例（`MiniAppStore.mine`）；固定的 Mini App 在 Tab 栏上，抽屉里不另列。抽屉里从上到下是连接器、操控手机、Mini Apps、Bot，然后是会话。抽屉左下角的按钮点了弹出「模型设置」（弹出页，和抽屉里的连接器一样盖在抽屉上，不推入子页面），完整的设置走探索页右上角的齿轮。
  - 打开有两种：每个 Tab 根页面左上角的抽屉按钮（`TabDrawerButton`，从环境值 `tabDrawer` 读，没有抽屉的布局里它是 nil，按钮不出现；固定的 Mini App 那个 Tab 由 `MiniAppScreen` 自己放，全屏打开时那个位置是图钉）；或者从屏幕左边缘往右滑（`DrawerEdgePan`）。Tab 里推入了下一级页面（会话、Bot 聊天、探索的下级页）时，左边缘右滑是系统的返回，不开抽屉（`DrawerEdgePan.pagePushed` 看当前 Tab 在 UIKit 里的导航栈有没有推入页面），回到根页面再滑才开。
  - 页面连同 Tab 栏被抽屉推开，不是盖在上面；合着的 Duo 例外，抽屉盖在页面上：它的 Tab 栏在屏幕右侧系统留的那一列里，按屏幕边缘摆放，页面推开时它不动，页面会钻到它下面；抽屉右边有一条细线，深色模式下和变暗的页面分得开。
  - **跟手时只动位置**（`DrawerSlide`）：页面和抽屉由 `MainView` 建好交进去，划动的距离是 `DrawerSlide` 自己的状态，手指每动一下只重算它，不重算抽屉的会话列表。以前这份状态在 `MainView` 里，每动一下抽屉整个列表重建一遍，真机上划起来一卡一卡的。别把跟手的状态挪回 `MainView`，也别在 `DrawerSlide` 里现建抽屉或页面。松手后的弹簧接着手指的速度走（不超过不冲过头的上限），按钮开关用同一个弹簧（`Spring.drawer`）。划开、划关时的轻震放在抽屉滑完剩下一半路程的那一刻（`DrawerSlide.tickDelay` 按弹簧公式算，松手后 0.04～0.09 秒，用户在真机上试过七成嫌晚）：放在松手时正是弹簧起步的第一帧，震一下会让起步的一点不匀显得更重；放在动画的完成回调里又太晚，没回弹的弹簧要拖很久才算结束，抽屉早就到位了；震动生成器在手指开始拉时预热。
  - 横向滚动的东西（「活动」页那排 Mini Apps）和列表行的滑动操作都要等边缘右滑判定失败才动（`shouldBeRequiredToFailBy`），所以从最左边开始滑总是开抽屉，从行中间开始滑才是行的操作。
  - iOS 26 上抽屉里的 `Menu` 不加 `.buttonStyle(.plain)`，系统会在标签下面垫一层灰色胶囊（玻璃按钮外面再套一圈），iOS 27 没有。以后往抽屉加菜单、按钮，在 iOS 26 上看一眼。
- **iPhone 只支持竖屏**（`app/project.yml` 的 `UISupportedInterfaceOrientations`，iPad 四个方向照旧）。大屏 iPhone 横屏时会话 Tab 是分栏，会话页旁边的工作台在 iOS 26 起用的是系统的 inspector；切到别的 Tab 再转回竖屏，后台那个 inspector 在系统的转屏动画里被重排，App 闪退（`UISplitViewController internal inconsistency: unexpected column dimension for resizing`，栈里没有我们的代码）。横屏用得少，所以直接不支持。Duo 展开时系统不理会方向锁，照样会转，走长一点的路径（开过工作台、切过 Bot Tab、回过主屏）再转屏同样闪退，所以 Duo 上完全不用 inspector，工作台在会话旁边自己占一栏（`WorkbenchBeside` 的 `inspector`，和 iOS 26 以前的 iPad 同一套）。iPad 转屏、拖窄窗口按同样的长路径实测不会触发。不要再把 iPhone 横屏打开，要开先解决这个闪退。
- **从一条会话换到另一条，导航栈不动，只换页里的内容。**会话 Tab 窄屏时推入的是固定的一页（`DrawerView.Route.conversation`），显示的是 `MainView.pushedSession`；在会话里点「新会话」（或分叉、从通知打开别的会话）只改 `pushedSession`，返回仍回到列表（`MainView.showInTabs`）。动导航栈的几种做法都试过，都不行：每条会话一页、把 `[旧会话]` 原地换成 `[新会话]`，真机上（iPhone 14 Pro Max、iOS 27.2.1）有时不重画，旧页面一直留着，像点了没反应；先推入新会话、再去掉下面的旧会话，去掉时系统会播一次返回动画，新页面闪出去又回来，不带动画则新页面被重建、空白一下；把下面那页换成列表的替身、返回后再清掉，清的那一步系统的栈没跟上，之后返回会落到空白页。会话页在会话已在列表里时，出现前就同步接上会话（`ConversationView.hold`），所以原地换内容时不会先空白一帧。
- **会话 Tab**：窄屏是列表，点开会话推入新页面；宽屏是列表和会话并排的分栏（`sessionsSplit`），没有选中时自动开一个空白会话，和旧分栏一样。这层分栏照旧分栏的规矩：列宽固定、从 27.1 起保留系统侧栏按钮（`systemSidebarButton`，否则 Duo 会卡死）、Duo 半开时避开折痕（`PastTheFold`）。
- **iPadOS 26 起，窗口从宽转回窄时，系统会清空新建的窄屏导航栈的路径。**会话 Tab、Bot Tab 宽时是分栏，窄时是导航栈；台前调度的窄窗口转到横屏再转回竖屏，系统新建窄屏的栈，在推入的会话或 Bot 聊天显示出来之前就把路径清空了。原先 `onChange(of: sessionsPath)` 把它当成用户返回，打开的会话连同上面弹着的卡片都没了。iPadOS 18 的分屏、拖窗口变窄、Duo 开合不会这样。`settle` 变窄时记下哪个栈推着页面（`NarrowedStacks`），页面显示出来之前路径被清空就放回去，显示过之后的清空才算用户返回。宽屏时分栏自己开的空白会话（`splitOpened`）变窄时回到列表，不推入。以后在 Tab 里再放「宽是分栏、窄是栈」的页面，也照这样处理，并在 iPadOS 26、27 上验证：窄窗口里点开一页，转横屏再转回。
- **新增一个全局入口**（像插件、连接器、操控手机、远程控制、网页版这类），放进 `ExploreTabView`；它是每台设备上都有的入口。iPhone 的抽屉只放 Tab 和探索页里没有、又要随手就到的几样，不必跟着加。
- **文案和给模型的说明里写入口位置时**，写成「探索 → …」，英文 "the app's Explore tab"。以前写的「（iOS 17 的 iPad 上在侧边栏）」已经去掉；生图说明（`image-gen-notes.mjs`）里还留着这句，它在系统提示里，改一个字老会话就整段重读，等下次攒着改系统提示时一起去掉。
- **iPhone Duo 开合时 Tab 界面按尺寸重建**（`tabLayout` 上的 `.id(ThisDevice.isDuo ? layoutWidth : nil)`）。Duo 展开后，右侧那一列同时放 Tab 栏和导航栏按钮，系统只在 Tab 界面创建时安排这一列：合着启动、再展开，会话一侧的新会话和工作台按钮会丢。重建不丢状态，因为 Tab、各 Tab 的导航路径、当前会话和哪些会话开着工作台都存在外层：开着的工作台记在 `OpenWorkbenches`，重建出来的会话页按它重新打开，再按工作台的规则重新判断放在旁边还是弹出；关着的不会被打开。
- **弹出页的顶栏放着自己的按钮时不让系统收起**（`Theme.swift` 的 `steadyBar()`）。iOS 27 在 iPhone Duo 外屏上，弹出页（sheet）的顶栏随内容往下滚会被系统收起：先变虚、再整个变空。输入框获得焦点时页面会自己滚一下，所以键盘一弹，取消、开始、保存、✕ 就跟着没了（「在电脑上新建会话」、新建 Bot 都中过）。主页面在 Duo 上用右侧竖条，不受影响。`saveToolbar`、`editPage`、`closeButton`（含 `SheetStack`）已经带上它；自己往弹出页顶栏放取消、确认、关闭按钮时，在那一页加 `.steadyBar()`。它只管所在那一页：要加在 `NavigationStack` 里面的页面上，加在 sheet 外层没用，推入的下级页要自己加。
- **iPadOS 18 的顶部 Tab 栏会盖住分栏的导航栏**：全宽页面系统会自己把标题挪到第二行，分栏（会话 Tab 的列表和对话）不会，标题、模型选择器、左上角按钮都被挡住。所以 iOS 18–25 的 iPad 上，Tab 栏浮在顶部时会话和 Bot 的分栏整体下移一行（`MainView` 的 `BelowFloatingTabBar`，改的是 UIKit 分栏控制器的安全区，SwiftUI 的 inset、padding 挪不动这层导航栏），切成侧边栏时再收回。iOS 26 起系统自己处理。以后在 Tab 里再放分栏，也要套上它。
- **iPadOS 27 给分栏让出顶部 Tab 栏有两种摆法，要固定成一种。**某个 Tab 第一次显示时，系统把整个分栏放在 Tab 栏下面；切走再切回来，改成分栏顶到 Tab 栏底下、两栏的导航栏各自下移。前一种会零碎地变成后一种：收起左侧列表、弹出带键盘的表单之后，两栏的标题行先各自下移一行，分栏却还停在 Tab 栏下面，于是标题行整体低一行，要切一次 Tab 才恢复。`BelowFloatingTabBar` 在 iOS 27 上发现页面处在前一种时，让它重算一次安全区，直接进入后一种（`SplitBelowTabBar.settle`）。iPadOS 26.4 上没有这个现象，所以只在 iOS 27 起这样做。
- **iPadOS 26 起，竖屏把 Tab 栏展开成侧边栏再收回后，分栏两栏的导航栏会留在 Tab 栏下面。**竖屏时侧边栏是盖在页面上的浮层，收回后系统没有再把两栏的导航栏往下挪：标题、模型选择器、左上角按钮被 Tab 栏盖住，切 Tab 不恢复，要把左侧列表收起再展开才好（iPadOS 26.4 和 27.2 都有）。在这个侧边栏里点选一个还没显示过的 Tab，它一出来也是这样。横屏时侧边栏是并排的第三栏，没有这个问题。`BelowFloatingTabBar` 发现自己所在的那一栏处在这种状态时（Tab 栏浮在顶部，它的高度既不在页面的安全区里，也不在这一栏的安全区里），让页面重算一次安全区（`SplitBelowTabBar` 的 `uncover`）。侧边栏还在收回的途中重算不起作用，所以隔一小会儿再试，连续无效到一定次数就停。
- **iPadOS 26 的分栏列表是从 Tab 栏下面开始的浮动面板，系统却还把 Tab 栏的高度算进它的安全区**：列表的标题比会话的标题低一行，上面空着一条（iPadOS 26.5 横竖屏都有；iPadOS 27 的列表不是浮动面板，和会话一样顶到 Tab 栏底下，没有这个问题）。`SplitBelowTabBar` 发现这一栏的顶边已经不高于别的栏导航栏下移到的位置时，把多给的那段安全区去掉（`unpad`），这一栏又顶上去时还回来；同一种情况也不再当成被 Tab 栏盖住（`clear`），免得 `uncover` 又把它挪下去。
- **会话页交给整个窗口的东西，不能每次重算都是新的。**iPadOS 18 和 26 上，分栏右侧的会话页只要重设一次这类东西，从左侧列表弹出的表单（新建 Bot、团队设置等）就会被整个重建：填的内容清空、键盘收回。键盘弹出本身就会让会话页重算一次，所以表单里的输入框根本点不进去；回复流式输出时也一样。已知两类：`focusedSceneValue` 发布的菜单命令（`WindowCommands`、`WorkbenchCommands`，闭包放进固定的盒子，只在真正影响菜单的值变化时才算变）；并排工作台用的 `.inspector`（`WorkbenchBeside` 只接收稳定的状态，自己构建页面，不接收会话页每次新建的闭包）。`@AppStorage` 的绑定不算稳定的状态：会话页每重算一次它就是新的，`UserDefaults` 里随便哪个键一写，用到它的页面也跟着重算。工作台的标签原先就是这样传进 `.inspector` 的，于是任意一轮回复结束时（那一刻会往 `UserDefaults` 记一次轮数），不在前台的会话 Tab 里那个会话页重设了工作台，Bot Tab 上新开的表单被重建；现在它是会话页自己的 `@State`，手动读写 `UserDefaults`（`WorkbenchTab.last`）。以后给会话页加 `focusedSceneValue`、`.inspector` 这类修饰时照此处理，并在 iPadOS 18 和 26 上验证：先到会话 Tab 打开一个会话，再到 Bot Tab 选中一个聊天，打开「新建 Bot」，在名字框里打字，然后让任意会话回复完一轮，字还在。
- **iOS 18 的 iPhone 上，深浅色切换后 Tab 栏的按钮和背景不跟着变。**Tab 栏自己换成了新外观，它的子视图却还是旧的（调试器里看到的，没人给它们设覆盖）：从深色切回浅色，没选中的图标是深色模式的灰、几乎看不见，角标是深色模式的红，有列表滚到下面时（探索页）整条 Tab 栏是深色底；切 Tab 不恢复，只有重启 App 才好。`TabBarAppearanceFollower` 在每次深浅色变化后检查，子视图和 Tab 栏不一致就把 Tab 栏的外观设成另一种再改回来，逼 UIKit 重新下发，中间不绘制。iOS 26 起和 iPad 上没有这个问题，iOS 17 不用 `Tab`。改 Tab 栏时在 iOS 18 的 iPhone 上切一次深→浅确认。
- **导航栈外面的环境值不要跟着它的路径变。**探索页原来按路径给整个栈设设置页的样式（`systemLists`），推入设置的同一次更新里样式也变了：iOS 17、18 上从别的 Tab 刚切回探索页时，点齿轮会把设置页推两次。现在先换样式、下一轮再推入，回到根页后再换回（`ExploreTabView.settingsLook`）。下级页的样式只能从栈上拿，挂在目的页上传不到它推出的页面。
- **iPadOS 18 上 Tab 栏展开成侧边栏时会盖住分栏左侧的列表**（系统不给分栏让位置；iPadOS 26 起是三栏并排）。这时会话页左上角的列表按钮改为把侧边栏收回 Tab 栏（`TabSidebar.foldOffList`），列表就露出来了。
- **分栏左侧的列表不用系统的选中（`List(selection:)`）。**列表拿到焦点后（切走 Tab 再切回来），系统用主色画选中行，而主色是写名字用的墨色：深色模式下整行变白、名字看不见。Bot 列表在并排时每行是一个按钮，自己设置选中的路由，选中行的底色用 `listRowBackground` 画（`BotHomeView.row`、`pickedFill`），和会话列表的做法一样。并排时每一行从一开始就给底色，没选中的给透明，不给 nil：行建好以后才第一次出现的底色，列表只画一次就不再更新，切换深浅色后选中行会停在原来的外观。不要用给列表改主色的办法去盖系统的选中色，主色会漏到同一栏的工具栏按钮上（iOS 18 上「⋯」会看不见）。
- 窄屏时会话、Bot 聊天、群聊推入后 Tab 栏照样显示，输入框在它上面，所以聊天页底部不要再放别的东西（「内容由 AI 生成」放在标题下面，Bot 和群聊接在标题第二行后面，见 `AILabelledSubtitle`）。iPhone 上 Tab 栏只显示图标，文字只给读屏用；iPad 保留文字，因为 iPadOS 顶部的 Tab 栏只显示文字。
- **分栏左侧的列表栏里不要放会推入页面的链接，也不要给这一栏套 `NavigationStack`。**左栏没有自己的栈时，`NavigationLink(value:)` 推出的页面会被系统放进右侧会话栏，那里没有返回按钮，点左侧会话也换不回来（#284，「已归档」原来就是这样）。给左栏套一层栈也不行：在 iPadOS 18 上，从推入的页面返回后，左栏会多出系统侧栏按钮，`toolbar(removing:)` 去不掉；用它把列表收起再展开，标题、视图菜单、新会话按钮会一直消失到重启。原地换内容也有坑：二级页还在时分栏被重建（窗口变窄、切走 Tab），列表随后才出现，iPadOS 18 会把列表的搜索框收进导航栏。所以「已归档」挪进了设置（「设置 → 已归档会话」，`DrawerView.archive()`），左栏只放会话列表。以后需要二级页面，放到设置或探索页这类有自己导航栈的地方；真要放进左栏，在 iPadOS 18 上验证：进出几次、收起展开列表、横竖来回转、切 Tab 再切回来，看标题行和搜索框是否都在。
- **工作台放不放在会话旁边，按分栏实际给的宽度算，不按窗口宽度。**规则只有一处（`ConversationView.swift` 的 `WorkbenchRoom`），会话 Tab 和 Bot Tab 的分栏共用：量出分栏本身和左侧列表的宽度，工作台 420、会话至少留 320。列表旁边放得下就并排；放不下、但列表让开后放得下，列表就让开，工作台关掉或宽度又够了时列表自己回来（用户自己收起的不回来）；让开也不够，工作台就改成弹出层。以前按窗口宽度 1100 判断，算不进 iPadOS 26 起横屏时 Tab 栏展开成的侧边栏（它自己占一栏）：iPad Pro 11 横屏窗口 1210，列表旁边只剩 610，系统的 inspector 放不下，盖在了会话上。台前调度、分屏把窗口变窄时也是这样。不要改回按窗口宽度判断；要调只调 `workbench`、`conversation` 两个数，调完把 iOS 17、18、26、27 的 iPad（横竖屏、Tab 侧边栏开合）、Duo 三种姿态和 iPhone 都重新验一遍。另外几条：
  - Tab 栏展开成的侧边栏，App 不替用户收起。iPadOS 26、27 上，展开它、展开着转到横屏、列表在旁边时转回竖屏，这几种情况下 inspector 在那一刻放不下，系统会先自己把它关掉，轮不到列表让开。iPadOS 27 上收起它时系统也会关掉 inspector，哪怕收起后放得下（iPadOS 26 不会）：系统关 inspector 在分栏变宽、列表回来之前。这些都是系统行为，App 不会再把它打开：转屏途中去抢 inspector，正是 iPhone 横屏、Duo 闪退的那一类问题。
  - 列表为工作台让开后，用户自己点按钮或从边缘拉出列表，工作台立即关掉（`SplitSidebar.listBack`），否则会话被挤成一条，工作台被推出窗口。
  - iPadOS 18 转屏时（两个方向都是）系统自己把列表放回来，这时窗口已经是新宽度，分栏还没重新量。`MainView.listMoved` 按「窗口 0.5 秒内刚变过宽度」认出是系统放的：不关工作台，等分栏量好后让会话按规则再判一次（`SplitSidebar.resized`），需要时列表再让开。不能改成过一会儿再判断是不是用户拉的：iPadOS 17 上，工作台还开着时用户拉出的列表显示不出来，必须当场关。
  - 列表宽度只认 280～360，即这一栏本身的宽度范围（`ListWidth`）：iPadOS 18 建分栏时会把列表短暂量成整个分栏的宽度，记下来就以为列表占满了。`ListWidth` 要套在 `navigationSplitViewColumnWidth` 里面（先写它，再写列宽）：套在外面，列宽传不到分栏，系统改用自己的宽度，Duo 半开时列表一直伸到折痕，标题也跟着偏。
  - 工作台换位置（旁边 ⇄ 弹出、Duo 开合）时，同一个终端会有新旧两个视图同时连着。引擎只把输入交给最后连上的那个，它断开后谁也拿不回来；旧视图要是最后连上、随即关掉，留下的终端就成了只读。所以带着输入关掉的终端视图把输入交还给 App 里还开着的同一终端的最新视图（`TerminalConnection.reclaim`），两秒内它发现自己只读就重新连一次。
  - 只有在屏幕上的会话能让列表让开或回来（`inFront`）：Bot 聊天推在群聊上面时由上面那页管。App 离开屏幕后，分栏会在后台按别的宽度重画，这期间沿用离开时的结果（`roomsOnLeaving`），否则回到 App 时列表会先走一趟，工作台也变成弹出层。
- **并排在会话旁边的面板（工作台）不要自带 `NavigationStack`。**它已经在会话所在的导航栈里，再套一层会被 SwiftUI 并进外层的栈，连路径一起接管：外层是 Bot 页那种定类型路径时，路径下次变化就闪退（`AnyNavigationPath.Error.comparisonTypeMismatch`，TestFlight 上 iPad 的闪退就是它）；不闪退的布局里，之后推入的页面不显示。面板里的下级页面用 `NavigationLink { 页面 }` 直接推到会话的栈上，不用按值跳转（`NavigationLink(value:)`），值的类型和外层路径对不上。弹出层里的面板是另一棵视图树，可以有自己的栈（`WorkbenchView.beside`）。

## 主色是墨色：系统按「主色底」画的地方要自己管

App 的主色（`AccentColor`）是墨色：浅色模式近黑，深色模式近白。系统有不少地方拿主色填底，再在上面写白字或标签色的字，这是按系统蓝那样的中间色设计的。换成墨色以后，深色模式就成了白底白字，浅色模式有时是黑底黑字。深色模式反复出问题，都是这一个原因：

- 已经处理的：滑动操作的按钮（`Palette.swipe`）、开关（`AppSwitchStyle`）、分栏列表的选中行（不用 `List(selection:)`，见上一节）、iPad 侧边栏里键盘焦点所在的行（`MainView.swift` 的 `SidebarFocusFill`，把墨色的底换成 `#767676` 的中灰，白字、黑字在上面的对比度都过 4.5）、iOS 26 玻璃 Tab 栏上的选中项（见下面）。
- 侧边栏这一处只在接了键盘或触控板、焦点进了侧边栏时出现，iPadOS 18、26、27 都有，深浅两种外观都有。模拟器给不出这个焦点，平时自测看不到，要在接键盘的 iPad 上按方向键看。侧边栏的行在状态变化时不会再问代理，所以只能设和状态无关的颜色转换。
- **iOS 26 玻璃 Tab 栏上的选中项**（`MainView.swift` 的 `TabBarInkTint`）：玻璃上的东西跟着下面页面的明暗走，不跟 App 的外观。深色模式下面是白底页面（固定的白底 Mini App、滚到 Tab 栏下的浅色图片）时玻璃变浅、未选中项变黑，选中项却用 tint 画，而 SwiftUI 给 Tab 视图的是按 App 外观解析好的主色（设在包着 Tab 控制器的那层宿主视图上），深色模式的近白落在浅玻璃上看不见；浅色模式下面是黑底页面同理。iPhone 底部的 Tab 栏和 iPad 顶部的浮动 Tab 栏（私有的 `_UIFloatingTabBar`，不是 `tabBar`）都有。做法是把 Tab 控制器的 view 和 `tabBar` 的 tint 换回资源目录里带深浅两种的主色，它在玻璃已经翻过来的外观里解析；有人再把它设成解析好的墨色时（切换深浅色时会）再换回来。只换墨色，别的 tint 不动；在 App 自己的外观里解析出来还是原来那个墨色。iOS 27 的玻璃反差大时变成中灰、外观不翻，选中项本来看得清；iOS 17、18 的 Tab 栏是实底。改 Tab 栏时在 iOS 26 的 iPhone 和 iPad 上看一眼：深色模式固定一个白底 Mini App、浅色模式固定一个黑底 Mini App，选中那个 Tab。
- 会踩到的：`.borderedProminent`、`UIButton.Configuration.filled()`（主色底白字），弹窗的首选按钮（`preferredAction`，SwiftUI 里是 `.keyboardShortcut(.defaultAction)`）。现在用到的几处都自己给了底色和字色，以后新用照 `CapsuleButtonStyle` 自己指定，弹窗不设首选按钮。

新用一个系统控件，或者用到系统的选中、焦点样式时，深浅两种外观都看一眼选中、按下、焦点三种状态。

## 分享面板：不用 `ShareLink`

iOS 17、18 上，弹出页（sheet、全屏页）里的 `ShareLink` 会从窗口的根控制器弹分享面板，而根控制器正在弹着这个弹出页，系统拒绝，点了没反应（#295 导出日志、#139 工具栏菜单）。iOS 26 起正常，但同一页在一种布局里是弹出页、另一种里是推入的，所以 App 里一律不用 `ShareLink`，都走 `Views/Theme.swift` 的 `presentShareSheet`：它从最上面那层弹。

- 页面上的按钮用 `ShareButton`：iPad 上分享面板指向这个按钮，转屏时跟着走。
- 菜单、长按菜单、工具栏里没有自己的视图，用普通 `Button { presentShareSheet(...) }`，iPad 上分享面板在页面中间、不带箭头。
- 要分享的内容在点按时才生成（文件写进临时目录）；分享单独一张图时包成 `SharedImage`，否则面板顶部是个空白占位。
- 改了分享相关的东西，在 iOS 17、18 的 iPhone 上从弹出页里点一次，再在 iPad 上看面板指向对不对。冷启动的模拟器第一次弹分享面板要等几秒（系统的分享服务在启动），不是没反应。

## 「活动」Tab 与后台保活

「活动」（以前叫「待办」，代码里仍是 `tab.todo`、`fp.todo`、`-dshOpen todo`）列出 Agent 在这台手机上有哪些事，分两类。页面是 `ActivityPage.swift`。

- **要引擎在后台继续运行的**：后台任务（开发服务器这类，经引擎插件 `engine/plugins/ios-jobs` 一次读全部会话的）、开启的自动化、连着的聊天软件（Bot 设置 → 聊天软件，ds-bot 的 IM 桥在引擎里跑，App 被挂起就收不到消息），进行中的会话（含子智能体、Bot、群聊），以及在后台运行的 Mini App（后台脚本，见 Mini Apps 一节）。这一类就是后台保活的唯一依据（`app/DshIOS/Models/BackgroundWork.swift`）：有内容且「静音音频」开着时，`BackgroundKeeper` 在后台播放静音音频；清单空了 75 秒后停掉音频，让系统照常挂起 App。语音通话期间不放静音音频（通话自己的音频会话让 App 保持运行），通话结束后清单还有内容才恢复。
- **不用 App 一直运行、列出来方便找的**：Bot 和群聊等你处理的事（DS Bot 的 `inbox`：审批、提问、要密钥、要连接、待发的邮件、停下的交接和群聊等，`BotModel.inbox`；点一行打开那个 Bot 或群聊，电脑上的不列）、打开的浏览器（离开 App 网页暂停，回来接着用，点开是浏览器）、App 设的闹钟（AlarmKit，iOS 26 起；到点由系统响铃，但系统「时钟」App 里看不到它们，所以列在这里，可以左滑删除）、Agent 或 Mini App 在「音乐」App 里放的歌（`Models/NowPlaying.swift`，见下面「正在播放」）。它们不进 `keepsAppAlive`，每节的脚注写明不需要 App 一直运行。

- **只算必须本机引擎活着才能进行的事。** 远程控制的会话在电脑上跑，不算；回到 App 时刷新就行。
- **页面按「多了也一屏看得完」排**（用户定的方案，别改回一项一行全列出）：最上面的状态卡只有一句标题说离开后会不会保持运行，不带说明，进行中的会话和连着的聊天软件是卡里的胶囊（「N 个会话进行中」「微信 → 大肥鱼」），不单独成节：会话列表和 Bot 页里本来就看得到会话。下面是常驻的「Mini Apps」一节（主打功能，什么都没有时也在：一排横着滑的图标加「全部 Mini Apps」一行），再是「后台运行的 Mini App」（有才出现）、「等你处理」和「正在播放」，再按用户定的先后：闹钟、自动化、打开的浏览器、后台任务。「等你处理」按 DS Bot 给的顺序（先要你决定的，再是要你处理的，同类里等得最久的在前）列前三项，多了是「全部 N 项」，点进本页自己的完整列表。闹钟、自动化、后台任务各只列最近的三项，多了是一行「全部 N 个…」：闹钟和后台任务点进本页自己的完整列表（超过 6 项出搜索框），自动化点进自动化任务页、默认筛「已开启」。浏览器是横着滑的一排缩略图卡片。闹钟按下次响的先后排（正在响的最前），自动化按下次运行，后台任务新的在上。
- **页面上少放说明文字**（用户嫌复杂删过一次）：状态卡下面不加脚注，空页只有一句「等你处理的事、正在播放的音乐、闹钟、自动化、打开的浏览器和后台任务，都会列在这里。」，「后台保活」开关只放在设置里，不在本页重复。
- **后台任务放最后，而且运行满 5 秒才列出来**（`ShownJobs`）：Agent 跑的命令大多一两秒就完，一闪而过的行会让页面跳，用户也来不及看。列出来的任务结束时，这一行变灰写「已结束」，停约两秒再淡出，不会在手指底下突然消失。只是显示规则：保活照样按全部后台任务算。
- 后台任务和浏览器下面是一个写着所在会话、Bot 或群聊的胶囊，点了跳过去，免得用户忘了这件事是谁起的（`AppModel.place(of:)`、`place(ofBrowser:)`，子智能体的算到发起它的会话上，显示会话标题，不显示子智能体的任务描述）。
- **长相跟探索页走**（用户嫌原来的黑底图标块、剪贴板 Tab 图标难看）：Tab 图标是自己画的 `fp.todo`（圆角方块加对勾，和会话、Bot 的图标同一个脚本 `scripts/draw-tab-symbols.swift` 生成，大小、圆度对齐它们；改名「活动」后先不换），最上面的状态用探索页的画笔画（`ExploreGlyph` 的 `asleep` 月亮、`awake` 慢慢转的太阳、`paused` 带橙点的月亮），标题和其他 Tab 一样是小标题。命令用等宽字，浏览器带页面缩略图，闹钟照「时钟」App 排成大号时间。
- 以后新增一种要在后台继续跑的东西，加进 `BackgroundWork.swift` 的清单和「活动」页的一节，不要在 `BackgroundKeeper` 里另开判断，否则页面上说的和实际保活对不上。新的一节也照「最近三项 + 全部 N 个」的做法，不要一项一行全铺开。
- 以后加不需要保活的类别，照「等你处理」、浏览器、闹钟的做法在页面上单独一节，不进 `keepsAppAlive`。
- **正在播放**（`NowPlaying`）：只列 Fish Pocket 自己让「音乐」App 放的歌：本机能力里的放歌（Agent 和 Mini App 走的都是它，`caps_music.m`、`MusicCatalogProvider.swift`）成功后发 `DshMusicStarted`，从那时起「音乐」App 在放的就算我们的（记在 UserDefaults 的 `dsh.nowPlaying.ours`），用户自己在别处放的不列。在「活动」页单独一节；正在放时「活动」Tab 的图标换成方框里三根音量条（`fp.todo.playing`，暂停时换回对勾）。不在 Tab 栏上方另放一条播放栏（`tabViewBottomAccessory`）：聊天页里输入框、播放栏、Tab 栏叠三层太占地方，用户不要。点开是一张原生详情页（`NowPlayingSheet`：封面、进度、上一首、播放暂停、下一首、在「音乐」中打开），左滑或详情页底部的「不在 App 里显示」只是不再列出，不停音乐。歌由系统播放，不进 `keepsAppAlive`。Debug 版用 `-dshNowPlayingDemo YES` 显示一首演示的歌。
- **「后台保活」三个开关**（用户定的，`KeepAliveSection`，只在设置里）：「仅在有未完成任务或计划时」（`backgroundKeepAliveOnDemand`，默认关）管什么时候保活，关着就是没事也一直放静音音频，打开后只在「活动」里有要引擎跑的事时放；「静音音频」（沿用最早的 `backgroundKeepAlive`，默认开）管用什么办法，关掉前先确认，它关着时第一个开关变灰；「任务续跑」（iOS 26 起，`continuedProcessing`，默认关）只为离开时还在跑的会话提交。几个默认值写在 `BackgroundKeeper`（`onDemandDefault`、`continuedDefault`），页面和保活逻辑都读它，不要在别处另写。「活动」页顶上的状态卡按同样的规则说会不会保持运行。不要再合成一个开关。
- 连着聊天软件时，「后台保活」的说明里写明它们要 App 保持运行才收得到消息，关「静音音频」前的确认里也点名提醒（`chatAppsNote`、`chatAppsOffWarning`）。
- 后台挂起只能在真机上看准，模拟器不按真机的规矩挂起 App。Debug 版把保活的每一步写进文档目录的 `keepalive-diagnostics.log`（用 `devicectl device copy from --domain-type appDataContainer` 取），在后台时每 10 秒一行 `awake`，行间的长空档就是被挂起的时间。真机上不方便造真实任务时，用启动参数 `-dshKeepAliveProbe "<离开后几秒>,<持续几秒>"` 代替「活动」清单（`0,0` 表示一直没事），比如 `15,60` 专门验证「离开时没事、宽限期内来了事、在后台补开音频」这条路径。用 `devicectl device process launch … com.wsw.dsh-ios -- -dshKeepAliveProbe 15,60` 启动，App 的参数前要有 `--`；每次启动日志先记一行 `launched pid=… probe=…`，据此分清是哪一次启动。真机可能同时被别的会话装包测试，装包会结束正在测的 App，日志里突然断掉先看是不是这个。

## 连接器对谁生效

连接器的入口在「探索」页（iPhone 的抽屉里也有一行），是全 App 的通用入口，Bot 团队设置里也留了同一个页面。原因是 ds-bot 把连上的服务挂成引擎级的 MCP 插件：普通会话和 Bot 都能用它的工具（`mcp__<id>__*`），「哪些 Bot 可以用」的开关只限制 Bot，管不到普通会话。连接服务、登录都走 ds-bot 的接口，Bot 插件没就绪时只有「本机能力」那一类能用。本机能力是连接器页里的一类，在那里直接开关；只选这一类时显示完整的本机能力页（隐私说明、使用记录、系统设置）。

**以后增加连接器，或者增加类似的共享能力时，务必先判断它是否对 DS Bot 和普通会话同时生效：**

- 同时生效的，入口放在「探索」页这类通用位置，页面文案要说清两边都能用，不能只藏在 Bot 的页面里。
- 只对 Bot 生效的，才只放在 Bot 的页面里。
- 判断依据是它在引擎里怎么挂载：挂在引擎上的（像连接器）对所有会话生效；只注入 Bot 会话的（像给某个 Bot 的能力）只对 Bot 生效。拿不准就实测：在普通会话和 Bot 聊天里各让 Agent 列一次可用工具。

## 连接器清单：服务端下发

连接器页（`app/DshIOS/Views/BotConnectors.swift`）列哪些服务、按什么顺序和分类、每个的名字、说明、品牌色和图标，全由 Fish Pocket 服务的 `GET /v1/connectors` 决定（`Core/ConnectorList.swift`，按 `x-client-bundle` 给每个 App 自己的清单）。上新、下架、改说明都在服务端改，不用发版；App 里不再写哪个连接器长什么样。

- **缓存**：`ConnectorCatalog` 在连接器页打开时、探索页出现和回到前台时（十分钟最多一次）读一次，读到的存在 Application Support 的 `connector-catalog.json`，下次启动先用它。从没读到过时（新装没网、没带服务地址的构建）用随包带的那份：`app/DshIOS/Connectors/connectors-cn.json`、`connectors-global.json`，就是服务端当时给大陆版、国际版的回答。**发版前跑一次 `scripts/update-connector-seeds.sh`** 同步这两份，不同步也只影响从没连上过服务的人。
- **两种条目**：DS Bot 自带的连接器（按 DS Bot 的 id，连接走它原来的流程；这个 DS Bot 没有的 id 不显示），和服务端选的远程 MCP 服务（带 `mcp`：地址和登录方式 `oauth`、`key`、`none`）。后一种在用户点「连接」前是一个占位行（`listed`），点了才用 DS Bot 的 `connector-add` 加成用户的连接器（OAuth 的接着 `connector-connect`），之后按地址认回清单里那一条（DS Bot 把加的连接器的地址放在 `about` 里），照清单的样子显示；断开就是移除，回到占位行。
- **清单外的照常显示**：用户自己加的连接器，和已经连上、后来被清单拿掉的，照样列出来、能用、能断开；没连过又不在清单里的不显示。显示不了图标和说明的（清单里没有）用 DS Bot 给的英文名字和说明、拼图块图标。
- **只管这一页**：Agent 用的 `connectors` 命令（`ConnectorsSync`）、Agent 和 Bot 发起的连接卡片照旧按 DS Bot 的连接器走，卡片上的名字和图标用清单里的。
- **图标**是 24×24 单一路径的 SVG 路径数据（Simple Icons，CC0），App 自己解析成路径画（`Core/SVGPath.swift`，支持 SVG 的全部路径命令），按品牌色上底色；没有图标的显示品牌色加名字首字母。近乎纯黑的品牌色在深色模式下自动反成白底黑标。`scripts/test-swift-units.sh` 的 `ConnectorListTests` 把随包清单里的每个图标都解析一遍，查它画在 24×24 里。
- 服务端那边怎么加条目、文字要哪几种语言，写在后端的 API 说明里。

## 导出 Bot

「设置 → 导出 Bot」（`DataExportPage`、`Models/DataExport.swift`）把选中的 Bot（人设、形象、声音、记忆、私聊）写成一个 `.fishpocket` 文件，用分享面板交出去，可以存进「文件」，也可以交给登记了这种文件的 App。格式写在 `docs/export-format.md`，类型 `com.wsw.fishpocket.export` 在 `app/project.yml` 里声明。

- **格式是对外的约定**：别的 App 照它读，所以改格式先改文档。只加字段不改 `version`；已有字段的含义或形状变了才加 1，读的一方见到不认识的版本会拒绝。
- 只导出 Bot，不导出普通会话。私聊用 `chat` 一页页往前翻，所有的段都带上。DS Bot 0.4 以前网页版里 Bot 忙时另开的后台那条线（`openParts`），升级后被 DS Bot 收成了私聊较早的段，也在里面。
- 数据都走 App 自己页面用的接口（`state`、`memory-view` 不带 `summarize`、`chat` 分页），不跑模型，不读引擎的文件。
- 文字过一遍 `SecretMask`，和分享对话时一样；图片和文件只留标记。
- 以后 Bot 多了用户能感知的数据（比如新的形象、声音设置），同时考虑要不要加进导出，加了就更新文档。

## 微信交流群二维码

群二维码在 README 和官网上，App 设置页里是一个打开官网图片的链接。它是企业微信的客户群活码，长期有效，群满了自动建新群，平时不用换。图有两份，真要换时一起换：

- 主仓库的 `docs/assets/wechat-group.png`：README 的「交流群」一节引用它。
- 官网 `fish-pocket-site` 的 `web/public/wechat-group.png`：中文页顶部「微信群」按钮弹出的大图和页脚都用它，合进官网的 `main` 就自动部署。

社区入口每个版本只列一个：大陆版只有「微信交流群」，国际版只有「Discord 社区」（`SupportLink.all` 按 `Edition.isMainland`）。

App 不内置图片，设置页里「微信交流群」一行是个链接，在浏览器里打开官网的 `https://fish.deepseek1024.com/wechat-group.png`（`AppLinks.wechatGroupCode`）。所以换二维码只要更新官网，不用发版；反过来，官网上这个文件的名字和路径不能改，否则已经装好的 App 都会打开一个不存在的页面。

## 实物小店

「探索 → 其他」里的「实物小店」一行链到官网的 `https://fish.deepseek1024.com/shop/`（`AppLinks.shop`）。实物只在中国大陆卖，页面只有简体中文。

- 显不显示由 Fish Pocket 服务决定：`GET /v1/app/options` 返回 `{shop}`，App 在探索页出现和回到前台时读一次，记在 UserDefaults 里（`FishPocketAccount.shopEntry`）。不带服务地址的构建永远不显示。
- 另外只在简体中文界面显示（`AppLinks.shopsHere`），所以这一行的文案用 `Text(verbatim:)` 直接写中文，不进 `Localizable.xcstrings`。
- 卖什么、在哪些平台开店都写在官网页面上，改了不用发版。官网的 `/shop/` 路径不能改，已经装好的 App 都写死了它。

## 操控手机的入口：服务端开关

「探索」页「扩展智能体」里的「操控手机」（iCTRL，`PhoneControlView`）和 iPhone 抽屉里那一行（`DrawerView.phoneControlRow`），显不显示由 Fish Pocket 服务决定：`GET /v1/app/options` 的 `phoneControl`，App 在探索页、抽屉出现和回到前台时读一次，记在 UserDefaults 里（`FishPocketAccount.phoneControlEntry`）。和实物小店相反，它默认显示：没有这个字段（老服务端）、不带服务地址的构建、第一次打开还没读到时都显示，只有服务端明确给 `false` 才藏。

- 只藏入口，不动功能：Agent 照样能用 iCTRL 操控其他 App（`phone-control` 那份 skill 不变），`-dshOpen phonecontrol` 照样能打开这一页。
- 以后再加别的入口通向这一页，同样看 `phoneControlEntry`。

## 服务端公告

大陆版打开 App、回到前台时读 `GET /v1/app/options` 的 `notice`（`id`、`title`、`body`，可选 `url`），有就在「新功能」、绑定手机号之后弹一次（`AppNoticeSheet`），按 `id` 记住看过的，同一条不再弹；没有这个字段时什么都不显示。文字是服务端写的，原样显示、不翻译。Debug 版用 `-dshOpen notice` 看一条演示公告。

## 使用统计（遥测）

App 把使用统计直接发给 Fish Pocket 服务那边自己部署的 Umami（开源统计），用来看用户实际在用哪些功能、哪里出错，登录了的还能按账号查。`Core/Telemetry.swift` 管开关、队列和发送，`Core/TelemetryUpload.swift` 管发出去的格式（Umami 的 `POST /api/batch`），`Core/TelemetryNames.swift` 管事件名，`scripts/test-swift-units.sh` 测后两个。**只记名字、次数和时间，从不记任何人写的文字。**

- **发到哪**：`<FISH_POCKET_STATS_URL>/api/batch`，用本版本在统计里的网站 ID。两个都是构建设置（`FISH_POCKET_STATS_URL`、`FISH_POCKET_STATS_WEBSITE`，写进 Info.plist 的 `FishPocketStatsURL`、`FishPocketStatsWebsite`；云端从工作流的环境变量读，本地从 `.env.local` 读，和服务地址一样）。统计地址和服务地址分开设，两个版本可以共用一套统计。有一个没带，构建就不发，设置里也没有这个开关。App 直接说 Umami 的格式，以后换统计服务要发版。
- **默认关闭，用户自己打开**：登录页的登录按钮上面有一个「允许发送使用统计」的勾选框（`StatsConsent`，两个版本都有，不勾也能登录），和「设置 → 使用统计」是同一个开关。只有用户勾了、打开了才发，以后也别改成默认开。关掉时还没发的一起丢掉。大陆版同意隐私政策之前什么都不发（`PrivacyConsent`）。勾选框和设置里的说明都写明只记功能的使用和出错情况、不含聊天记录和用户写的内容。
- **用户的操作一次一条，Agent 的合并计数**：用户自己做的事用 `Telemetry.record("功能.细分")`，一次一条、带它发生的时间；页面出现在屏幕上用 `Telemetry.view`，记成 Umami 的页面浏览：窗口回到前台时的当前 Tab、每次切 Tab，以及主要页面每次出现（页面上加 `.statsPage("名字")`，名字是一个小写词，可以带 `-`）。Agent 做的事（工具调用 `tool.*`、工具出错 `tool.*.error`、命令 `cmd.*`、回合结果 `turn.*`、回合由什么开始 `turn.from.*`）在引擎里数（`engine/plugins/ios-telemetry`），见下一条。另有启动 `app.launch`、每天一次的概况 `config`（见「每天的概况」）。
- **Agent 做的事在引擎里数**：定时任务、聊天软件发来的消息、群聊成员、Bot 的后台任务都在没人打开的会话里跑，App 看不到，所以 `ios-telemetry` 插件听所有会话的事件，按名字累计，存在 `$DSH_IOS_DATA/telemetry-counts.json`（引擎重启不丢）。App 每次发送前调 `GET /api/ios-telemetry?enabled=1` 取走总数、引擎清零，再按 `Telemetry.count` 发出去：一项一条，`count` 是次数，时间是取走的那一刻（`TelemetryUpload.counted`）。统计关着时 App 调 `?enabled=0`，引擎清掉总数、不再计数；引擎连上时也同步一次开关（`Telemetry.engineConnected`）。工具名和命令的规则只在插件里：连接器的工具一律记 `tool.mcp`，`bash` 只认插件 `COMMANDS` 里的命令和 `device` 的能力名（`engine/test/ios-telemetry.test.mjs` 查这份能力名和 `device` 的能力表一致），别的命令不记名字。`turn.from.*` 是开始这一轮的来源：`app`、`im`（聊天软件）、`api`（Bot API）、`web`（别的客户端）、`schedule`、`group`（群聊转给成员）、`team`（DS Bot 别的转交）、`subagent`、`call-idle`、`other`。
- **什么时候发**：App 在前台时每 45 秒一次，攒满 30 条马上发，离开前台再发一次，一批最多 100 条；没网、服务停了、被限流（5xx、429）时留在手机上（Application Support 的 `telemetry-pending.json`，最多 1000 条）下次再发，别的错误（格式不对）丢掉不重发。
- **统计里不放账号，不带 IP**：发给统计的不带运行时密钥，也不带任何账号信息，只带一个随机的安装 ID（UserDefaults 里，删 App 重装就换）。Umami 按 IP、User-Agent 和 `id` 算访客，所以 IP 和 User-Agent 都填固定值（`TelemetryUpload.ip`、`userAgent`），`id` 填安装 ID：同一个安装换网络、升级都是同一个访客，Umami 也不按 IP 查地区。Bundle ID 记在 hostname，版本和 build 记在 tag。
- **按账号查靠服务端的对照表**：登录了 Fish Pocket 账号、统计开着时，App 每天最多一次（换了账号立刻）调 `POST /v1/telemetry/install`（带 session，`{installId}`），服务端记下这个安装 ID 属于哪个账号，注销账号时删掉（`Telemetry.linkToday`，账号由 `AppModel` 通过 `Telemetry.shared.account` 给）。失败了十分钟后再试。账号只进这张表，不进发给统计的事件。
- **加事件**：名字是最多四段、点分的小写字母、数字和 `_` `-`，48 字以内，不合格的直接丢掉（`TelemetryNames.counter`）。现在有：
  - 发消息 `send.<会话类型>.<发送方式>`（在 `PromptRequest.id` 里，所有发消息的入口都经过它）、附件来源 `attach.*`、新会话页的建议卡片 `suggest.<agent|chat>.<第几张>` 和 `suggest.import-deepseek`。
  - 新用户走到哪一步：统计打开以后第一次发消息 `first.send`、第一次收到完整回复 `first.reply`（`Telemetry.first`，每个安装各一次）。
  - Fish Pocket 账号：登录 `account.signin.<apple|phone>`、绑定手机号 `account.bind-phone`、注销 `account.delete`（失败的加 `.failed`，带服务端的错误码，不带提示文字）、退出 `account.signout`；购买 `buy.start`、`buy.paid`、`buy.pending`、`buy.cancel`、`buy.failed`、`buy.credited`、`buy.credit-failed`（带 App Store 的商品 ID）、`buy.restore`。打开购买页另记页面浏览（`fishpocket-signin`、`fishpocket`、积分用完时的 `fishpocket-topup`）。
  - DS Bot 的操作：经 `BotModel.call` 的那几个用户操作（新建、删除、编辑 Bot 和群聊，定时任务，连接器，聊天软件，回答审批和提问等，名单在 `BotModel.counted`）记 `bot.<操作名>`，失败的 `bot.<操作名>.failed`。
  - 语音：发起通话 `call.<session|bot>`、结束 `call.end`（`by`：用户、对方挂断、没人说话、被系统打断；`seconds`）、失败 `call.failed`（`kind`：没设置好、麦克风、识别、合成被拒、音频）；朗读 `readaloud`、语音消息 `voicemsg.play`。
  - Mini App（示例按 id，用户自己做的只记 `miniapp.mine`）、插件安装和更新的结果 `plugin.<install|update>.<done|failed|cancel>`、操控手机 `phone-control.<start|stop>`。
  - 出错：引擎启动 `engine.ready`（`ms`：启动用了多久）、`engine.restart`、`engine.stalled`、`engine.exited`、`engine.install-failed`、`engine.unsupported`；连 Fish Pocket 服务失败按接口和状态计数 `fp.fail.<接口>.<状态码或 offline>`。
  - 从 App 外面进来：链接 `open.link.<打开的东西>`（小组件、主屏幕图标、NFC、灵动岛）、快捷指令和 Siri `open.shortcut.<打开的东西>`、系统分享 `share.<去处>`（带文件个数）。点通知打开的分不出来，没记。

  以后新加用户能感知的功能，在它的入口加一个 `record`；新加主要页面，加 `.statsPage`。
- **每天的概况 `config`**：是否登录、默认模型是 Fish Pocket、DeepSeek 账号、DeepSeek API Key 还是其他，Bot、群聊、自己做的 Mini App、连着的连接器、开着的定时任务的个数，连着的聊天软件（平台名）、App 里打开的本机能力（能力名）、语音的接入方式、朗读用哪家、桌宠和后台保活的开关、远程控制配了几台电脑、有没有固定的 Mini App、装了几天（`install_days`），另带系统版本和机型。只放个数、开关和 App 自己定的名字。
- **不能出现在事件名里的**：用户起的名字（Bot、群聊、Mini App、自定义的模型服务、连接器）、命令的参数、文件名、插件的包名、任何输入和服务端给的提示文字。
- **改了发出去的内容就改隐私政策**：新的事件名、`config` 里新的字段、新的一类事件（不只是同类里多一个功能），要同时改官网隐私政策和 `PRIVACY.md` 的「使用统计」一节，写清发什么、不发什么。

## 未成年人模式

大陆版的未成年人模式（`Wellbeing/`）锁的是整个 App：每天的时长、22:00 到 6:00 的夜间（监护人可以放开）。开关、监护人密码、首次选的年龄和近几天的用时存在 Keychain 里，删 App 重装还在，不会因此多出当天的时长；忘记密码要设备本人验证（面容 ID 或锁屏密码）才能重设。Debug 版用启动参数 `-dshResetAge YES` 连同 Keychain 里的一起清掉年龄和未成年人模式，配合 `-dshConsent ask`，同意页会重新问年龄。

- **以后新加能浏览网页、打开外部链接、进网页版、装插件、连聊天软件的入口，未成年人模式下都要监护人密码**：整页用 `.guardianLocked(_:close:)`，单个操作用 `await GuardianPrompt.ask(_:)`。输对一次，10 分钟内别处不再问。
- 连着的聊天软件在未成年人模式下由 `MinorChats` 用 DS Bot 的 `im-update` 暂停，关掉未成年人模式时恢复原来开着的。
- **告诉模型的那一句跟着开关走，只在变的时候进历史**（`engine/plugins/ios-host/bot-care.mjs`）：打开时 Bot 和普通会话的运行时上下文里多一句「用户是未成年人」，关掉时，上一份快照里有这句的会话改成一句「未成年人模式已关闭，之前的说明不再适用」，不然模型只看到那句话没了，会一直当用户是未成年人。DSH 只在快照文字变了时才往历史里追加，所以每次开关各进一次，之后不再重复；从没被告知过的会话什么都不加。
- 风险提醒（求助卡片出现过）只记时间、在哪和哪一类，不记聊天内容，只存在本机，监护人在未成年人模式页里看。
