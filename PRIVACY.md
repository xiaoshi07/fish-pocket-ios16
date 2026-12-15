# 隐私政策 / Privacy Policy

生效日期 / Effective: 2026-12-15

[中文](#中文) · [English](#english)

## 中文

Fish Pocket 是独立的开源社区项目，与深度求索（DeepSeek）不存在隶属、合作、授权或背书关系。

**不登录 Fish Pocket 账号、也没有自己打开「使用统计」时，我们不收集你的数据。** 这时开发者收不到你的对话、文件、账号或使用情况。只有你选择登录 Fish Pocket 账号使用额度，打开使用统计，或者在插件市场举报插件时，才会把数据发给开发者运营的服务器，见下方「Fish Pocket 账号与额度」「使用统计」和「插件举报」。App 里没有广告、分析或第三方追踪 SDK，官方客户端的会话日志上传、消息评价、反馈和使用分析在这个版本里都已关闭。

### 保存在你设备上的内容

会话、工作区文件、设置和模型服务商的凭证都只保存在你的设备上。删除 App 会删除这些内容。

开启远程控制后，Agents Anywhere 的登录凭证保存在这台设备的钥匙串里，退出登录时删除。电脑上的会话内容只在查看时读取，不在手机上另存。

小组件要显示的会话标题、状态和当前工作区名称，由 App 写进设备上 App 与小组件共用的存储空间，同样不会离开设备。设备锁定时标题会被打码，也可以在 设置 → 小组件 里关掉标题。

你授权过的本机数据（日历、提醒事项、通讯录、健康、位置、照片、音乐资料库等）不会被 App 另存一份，每次用到都是现读。例外是你明确交给智能体的文件：从照片里导出的那一张、你在文件选择器里选中的那几个，会拷一份进工作区，留到被删除为止。增、删、改默认直接执行，不会每次问你——想让它每次停下来问，或者干脆设成只读，都在「探索 → 连接器 → 本机能力」中按项设置。App 只在本机留一份使用记录：哪项能力、什么操作、什么时候、调用方自报的名字，最近若干条，可以在同一页里查看和清空。

### 会发送到第三方的内容

以下连接都是你使用相应功能时才发生，数据直接发给对方，不经过我们：

- **模型服务商：** 你发送的消息、附件，以及智能体为回答你而读取的文件内容、命令输出和本机数据（你授权之后的日历、提醒事项、通讯录、健康、位置、照片和音乐资料库，以及机型电量这类设备状态），都会发给你选择的模型服务商（默认是 DeepSeek，也可以配置其他服务商）。使用 DeepSeek 官方服务时，请求还带有 App 在本机生成的匿名 ID 和会话 ID。通讯录里是别人的姓名、电话和邮箱，智能体查到的那几位同样会发给模型服务商。这些数据如何处理，由服务商的隐私政策决定。
- **DeepSeek 账号：** 选择账号登录时，登录在 DeepSeek 的官方页面完成，App 读不到你的账号和密码，只保存授权令牌用于调用模型和查询余额。
- **插件：** 打开插件市场时，App 会访问你启用的索引源。默认不启用任何索引源；列为示例的两个第三方索引源（经 jsDelivr 访问的 dsh-market 和 `api.dshfind.com`）要你自己启用。插件图标从索引指定的地址加载。查看插件说明时会访问 npm 文件 CDN 或插件的代码仓库，安装插件时会访问 npm 仓库。这些请求不含你的对话或文件，但对方能看到你的 IP 地址。已安装的插件和智能体运行的命令可以按你的操作访问网络。
- **火山引擎（语音）：** 用你自己的火山引擎 API Key 使用按住说话、语音通话或语音消息时，录音和要念出来的文字直接发给火山引擎的豆包语音服务，由火山引擎按其隐私政策处理。
- **内置浏览器：** 你访问的网站会收到常规的网络请求。
- **Apple 的系统服务：** 让智能体查天气、查地点或路线时，要查的坐标或地名会发给 Apple 的天气和地图服务，由系统发出。语音转写默认在设备上完成，录音不上传；只有智能体明确改用联网识别时，录音才会发给 Apple。
- **远程控制（可选）：** 只有你在「探索 → 远程控制」里登录 [Agents Anywhere](https://github.com/anywhere-labs/Agents-Anywhere) 之后才会发生。App 会连接你登录的那台 Agents Anywhere 服务器（它的官方云服务，或你自己部署的服务器），读取并显示你电脑上的智能体会话；你在这些会话里发的消息、附件和对审批、提问的回应，经这台服务器转给你的电脑。本机的会话不会发到那里。这些数据如何处理，由 Agents Anywhere 的隐私政策或你自己的服务器决定。
- **更新检查：** App 会向 Apple 和 GitHub 查询最新版本，请求里不含你的个人信息。

### Fish Pocket 账号与额度（可选）

Fish Pocket 账号是可选功能，登录后可以用 App 内购买的额度调用 DeepSeek 模型。只有登录并使用这个功能时，以下数据才会发给开发者运营的 Fish Pocket 服务器：

- **账号信息：** 用 Apple 登录时，Apple 提供的用户标识，以及你同意分享的姓名和邮箱；用手机号登录时，你的手机号和验证码。
- **额度与购买：** 积分余额、App Store 的购买凭证，以及每次调用的模型名称、token 用量和扣除的积分；用语音时是录音时长、念出来的字数和扣除的积分；生图时是生成的张数、尺寸、参考图张数和扣除的积分。
- **对话内容：** 选择「Fish Pocket 账号」里的模型时，你发送的内容经 Fish Pocket 服务器转发给提供 DeepSeek 模型的服务商（DeepSeek 官方或其模型的托管服务商），由该服务商按其隐私政策处理。Fish Pocket 服务器会保存你每次新发出的那条消息的文字；一起发出的图片、音频和文件只记录数量，不保存内容。模型的回复、智能体为回答你而读取的文件和命令输出，服务器都不保存。
- **语音：** 在语音输入或语音通话的设置里选择用「Fish Pocket 账号」接入火山引擎时，按住说话和语音通话的录音、语音消息和通话里要念出来的文字，经 Fish Pocket 服务器转发给火山引擎的豆包语音服务，由火山引擎按其隐私政策处理。Fish Pocket 服务器只读取录音时长和字数用于计费，不保存录音和文字；语音识别出的文字作为消息发出时，按上面「对话内容」保存。
- **生图：** 在生图设置里把「Fish Pocket 账号（Seedream）」设为默认使用时，生图的提示词和参考图经 Fish Pocket 服务器转发给火山方舟的 Seedream 模型，由火山引擎按其隐私政策处理；生成的图片由 App 直接从火山引擎下载，不经过 Fish Pocket 服务器。Fish Pocket 服务器会保存提示词，并记录参考图的张数，不保存参考图和生成的图片。
- **内容安全审核：** 你发出的消息文字会送到腾讯云的文本内容安全服务审核，由腾讯云按其隐私政策处理；同一会话里以前发过、还没审核过的消息也一样。图片、音频和文件不送审。审核不通过的消息不会发给模型：这一次你会收到无法处理的答复，之后它在这个会话里换成一句「已被移除」的提示再发给模型。每次送审的记录（含送审的文字和审核结果）保存 6 个月，到期后删除。为了不重复审核同一条消息，服务器还会按账号记下每条消息文字的摘要值（从摘要值还原不出原文）和审核结果，保存 6 个月，注销账号时删除。判为违规的消息还会记下原文，用来在之后发给模型的内容里把它去掉，保存期限相同。
- **访问日志：** 登录、退出登录、注销账号、设备领取调用模型的凭证时，以及每次发消息、生图、使用语音时，Fish Pocket 服务器会记录账号、时间、操作类型、IP 地址和端口、设备型号和客户端标识。

在中国大陆提供这类服务，要通过《具有舆论属性或社会动员能力的互联网信息服务安全评估规定》要求的安全评估，其中一项就是留存用户发布的信息和访问日志；《中华人民共和国网络安全法》也要求网络日志保存不少于 6 个月。为了符合这些规定，消息文字、提示词和访问日志保存 6 个月，到期后删除；保存期间不能修改，注销账号也不会提前删除。它们用于安全合规、处理违法和不良信息、配合有关部门依法调取。这些记录不会出售，除法律另有规定外，也不会提供给第三方。

不想被保存或送审的话，可以不用 Fish Pocket 账号，改用你自己的 DeepSeek 账号、API Key 或其他模型服务商：那样消息直接发给服务商，不经过我们的服务器。

登录凭证保存在本机的钥匙串里。你可以随时在「设置 → Fish Pocket 账号」退出登录，或注销账号；注销后账号无法恢复，剩余积分作废。

### 使用统计

使用统计默认关闭。只有你在登录页勾选「允许发送使用统计」，或者在「设置 → 使用统计」里打开后，App 才会把使用统计发给开发者运营的服务器，用来了解哪些功能被用到、哪里容易出错，决定先改进什么，也用来排查问题。不勾选照样可以登录和使用 App。随时可以在「设置 → 使用统计」里关掉，关掉后不再发送，还没发出去的也一起丢掉。

- **发送的内容：**
  - 用了哪些功能、什么时候、用了几次：在会话、Bot 或群聊里发了几条消息，是打字、语音还是通话里说的，附件来自相机还是相册；打开过哪些页面（如设置、连接器、购买页），点了新会话页上的哪张建议；新建、修改、删除 Bot 和群聊，设置定时任务、连接器、聊天软件这类操作的次数；语音通话打了多久、怎么结束的；播放朗读和语音消息、打开 Mini App（自带的示例记名字，你自己做的只记次数）、安装和更新插件（不记插件名）、开关操控手机的次数；从小组件、快捷指令、链接或系统分享打开 App 的次数（不记链接和分享的内容）。
  - 新用户和购买走到哪一步：打开统计后第一次发消息、第一次收到回复；登录、绑定手机号、注销账号是否成功；购买时选了哪个商品、付款有没有完成、积分有没有到账（不含任何支付信息）。
  - 智能体做的事：所有会话里（包括定时任务、聊天软件发来的消息、群聊和后台任务）调用了哪些工具和本机能力（只记名字，如「日历」「浏览器」）、出错几次，每一轮对话由什么开始（App、聊天软件、定时任务等）、怎么结束。
  - 出错和快慢：引擎启动用了多久、有没有启动失败，对话、语音通话失败和连不上服务器时的错误类型或代码。
  - App 每次启动，和每天一次的几项概况：是否登录 Fish Pocket 账号，默认用 Fish Pocket、DeepSeek 还是其他模型服务，有几个 Bot、群聊、自己做的 Mini App、连着的连接器和开着的定时任务，连着哪些聊天软件（只记平台，如微信），允许智能体用哪些本机能力，语音和朗读用的是哪家，桌宠和后台保活开没开，远程控制连了几台电脑，App 装了几天。
  - 另附 App 的版本、系统版本、机型、语言，以及 App 第一次打开时随机生成的安装 ID（不是广告标识符，删除 App 后重装就是新的）。统计本身只带这个安装 ID，不附账号标识，也不记 IP 地址；登录 Fish Pocket 账号时，服务器另外记下这个安装 ID 属于哪个账号（每天最多一次），这样统计就能按账号查看，比如排查某个账号遇到的问题、了解付费用户怎么使用 App。
- **不发送的内容：** 你的对话和发的图片、文件，你写的任何文字（包括 Bot 和群聊的名字、设定），智能体读取的文件和命令输出，以及通讯录、日历这类本机数据。
- **保存和删除：** 统计保存在中国大陆的服务器上（Fish Pocket Global 的也是），180 天后删除；安装 ID 和账号的对应关系和账号保存在同一处。安装 ID 和账号的对应关系保存到最后一次登录使用后的 180 天；注销账号时立即删除，之后这些统计不再能对应到任何人，到期删除。统计只用于改进 App 和排查问题，不会出售，也不会提供给第三方。

### 插件举报（可选）

在插件市场举报插件时，你填写的内容（插件的名称、版本和来源，问题类型，描述和附上的日志）以及 App 的版本号会发给开发者运营的 Fish Pocket 服务器，用于人工审核；登录了 Fish Pocket 账号时还会附上账号标识。举报不会转给插件作者。举报编号和处理进度的记录只保存在你的设备上。

打开插件市场时，App 会从 Fish Pocket 服务器读取已下架插件的名单，用来隐藏这些插件。这个请求不带账号或设备信息。

### 儿童

本 App 不面向 13 岁以下的儿童。

### 政策变更与联系方式

政策变更会更新在这个页面。如有问题，请在 [GitHub](https://github.com/imsai-sh/fish-pocket/issues) 上提问。

## English

Fish Pocket is an independent open-source community project. It is not affiliated with, authorized by or endorsed by DeepSeek.

**Unless you sign in to a Fish Pocket account or turn on usage statistics yourself, we do not collect your data.** Without either, the developer receives none of your conversations, files, account details or usage information. Only if you choose to sign in to Fish Pocket and use its credits, turn on usage statistics, or report a plugin in the plugin market, does the app send data to servers the developer runs; see "Fish Pocket account and credits", "Usage statistics" and "Plugin reports" below. The app contains no advertising, analytics or third-party tracking SDKs, and the official client's session log upload, message ratings, feedback and usage analytics are turned off in this build.

### What stays on your device

Sessions, workspace files, settings and model provider credentials are stored only on your device. Deleting the app deletes this data.

With remote control turned on, your Agents Anywhere sign-in is kept in this device's keychain and removed when you sign out. Sessions on your computers are read when you look at them and are not stored on the phone.

For the widgets, the app writes session titles, their status and the current workspace name to storage on your device shared by the app and its widgets; this also never leaves the device. Titles are hidden while the device is locked, and you can turn them off in Settings → Widgets.

Device data you have allowed (Calendar, Reminders, Contacts, Health, Location, Photos, your music library and the like) is never copied into the app’s own storage; it is read fresh each time it is used. The exception is a file you hand to the agent yourself: a picture exported from Photos, or files you choose in the file picker, are copied into the workspace and stay there until deleted. Adding, changing and deleting go ahead without asking by default; you can set any capability to ask every time, or to read-only, under Explore › Connectors › Device capabilities. The app keeps one local record of that use — which capability, which operation, when, and the name the caller gave for itself — for the most recent entries only. You can read and clear it on the same screen.

### What is sent to third parties

These connections happen only when you use the related feature, and the data goes directly to that party, not through us:

- **Model providers:** Your messages and attachments, along with file contents, command output and device data the agent reads to answer you (your Calendar, Reminders, Contacts, Health, Location, Photos and music library once you have allowed them, and device state such as model and battery), are sent to the model provider you choose (DeepSeek by default, and other providers can be configured). Requests to DeepSeek's official service also carry an anonymous ID generated on your device and a session ID. Contacts hold other people's names, phone numbers and email addresses; the ones the agent looks up are sent to the model provider too. How this data is handled is governed by the provider's privacy policy.
- **DeepSeek account:** If you sign in with an account, sign-in happens on DeepSeek's own page. The app cannot read your credentials and stores only an authorization token used to call models and check your balance.
- **Plugins:** Opening the plugin market contacts the index sources you have turned on. None is on by default; the two third-party sources listed as examples (dsh-market, served through jsDelivr, and `api.dshfind.com`) are read only after you turn them on. Plugin icons load from the addresses the index gives. Viewing a plugin's documentation contacts npm file CDNs or the plugin's repository, and installing a plugin contacts the npm registry. These requests do not contain your conversations or files, but those services can see your IP address. Installed plugins and commands run by the agent can access the network as you direct them.
- **Volcengine (voice):** When you use hold-to-talk, voice calls or voice messages with your own Volcengine API key, the recording and the text to be spoken go directly to Volcengine's Doubao speech service and are handled under Volcengine's privacy policy.
- **Built-in browser:** Websites you visit receive ordinary network requests.
- **Apple system services:** When the agent looks up weather, a place or a route, the coordinates or place name being looked up are sent by iOS to Apple's weather and maps services. Transcription runs on the device by default and the recording is not uploaded; only when the agent explicitly asks for online recognition is the recording sent to Apple.
- **Remote control (optional):** This happens only after you sign in to [Agents Anywhere](https://github.com/anywhere-labs/Agents-Anywhere) under Explore › Remote control. The app connects to the Agents Anywhere server you signed in to (its cloud service, or a server you host yourself) to read and show the agent sessions on your computers; the messages and attachments you send in those sessions, and your answers to approvals and questions, go through that server to your computer. Sessions on this device are never sent there. How this data is handled is governed by Agents Anywhere's privacy policy, or by you for a server of your own.
- **Update check:** The app asks Apple and GitHub for the latest version. These requests contain no personal information.

### Fish Pocket account and credits (optional)

A Fish Pocket account is optional. Once signed in, you can use credits bought in the app to call DeepSeek models. Only when you sign in and use this feature is the following sent to the Fish Pocket servers the developer runs:

- **Account details:** with Sign in with Apple, the user identifier Apple provides and the name and email you choose to share; with a phone number, your number and the verification code.
- **Credits and purchases:** your credit balance, App Store purchase receipts, and for each request the model name, token usage and credits deducted; for voice, the length of the recording, the number of characters spoken and the credits deducted; for image generation, the number and size of the images made, the number of reference images and the credits deducted.
- **Conversations:** when you pick a model under "Fish Pocket credits", what you send is forwarded through the Fish Pocket servers to the provider serving the DeepSeek models (DeepSeek itself or a provider hosting its models) and handled under that provider's privacy policy. The Fish Pocket servers keep the text of each new message you send; of images, audio and files sent along, they record only how many there were, not their content. They do not keep the model's replies, or the files and command output the agent reads to answer you.
- **Voice:** when you choose to reach Volcengine with your Fish Pocket account in the voice input or voice call settings, the recordings of hold-to-talk and voice calls, and the text of voice messages and of call replies to be spoken, are forwarded through the Fish Pocket servers to Volcengine's Doubao speech service and handled under Volcengine's privacy policy. The Fish Pocket servers read the length of the recordings and the number of characters for billing only and do not keep recordings or text; text recognized from speech and sent as a message is kept as described under Conversations.
- **Image generation:** when you set "Fish Pocket Account (Seedream)" as the default in the image generation settings, your prompts and reference images are forwarded through the Fish Pocket servers to Volcengine Ark's Seedream model and handled under Volcengine's privacy policy; the images it makes are downloaded by the app directly from Volcengine, not through the Fish Pocket servers. The Fish Pocket servers keep your prompts and record how many reference images there were; they do not keep the reference images or the images made.
- **Content safety review:** the text of the messages you send is sent to Tencent Cloud's text content safety service for review, and handled under Tencent Cloud's privacy policy; so are earlier messages in the same conversation that have not been reviewed yet. Images, audio and files are not sent for review. A message that fails the review is not sent to the model: that time you get a reply saying it can't be processed, and from then on it is replaced in that conversation by a note saying it was removed. A record of each review (including the text reviewed and the result) is kept for six months and then deleted. So that the same message is not reviewed twice, the servers also keep, per account, a digest of each message's text (the text cannot be recovered from it) and its result, for six months; it is deleted when you delete your account. For a message judged violating the text itself is kept too, to remove it from what is later sent to the model, for the same period.
- **Access logs:** when you sign in, sign out, delete your account or a device receives its key for model calls, and each time you send a message, generate a picture or use voice, the Fish Pocket servers record the account, the time, the kind of operation, the IP address and port, the device model and the client identifier.

To offer this kind of service in mainland China, we have to pass the security assessment required by the Provisions on the Security Assessment of Internet Information Services with Public Opinion Attributes or Social Mobilization Capability, and one of its requirements is keeping the information users publish and access logs; the Cybersecurity Law of the People's Republic of China also requires network logs to be kept for at least six months. To comply, message text, prompts and access logs are kept for six months and deleted after that. They cannot be changed in the meantime, and deleting your account does not delete them early. They are used for security compliance, for handling illegal and harmful content, and for lawful requests from the authorities. They are not sold, and are not shared with third parties except where the law requires.

If you would rather they were not kept or reviewed, use your own DeepSeek account, an API key or another model provider instead of Fish Pocket credits: your messages then go straight to that provider, not through our servers.

Sign-in tokens are kept in this device's Keychain. You can sign out or delete your account at any time in Settings → Fish Pocket credits; a deleted account cannot be restored and its remaining credits are forfeited.

### Usage statistics

Usage statistics are off by default. Only if you tick "Allow sending usage statistics" on the sign-in page, or turn them on in Settings → Usage Statistics, does the app send them to servers the developer runs, so we can see which features are used and where things go wrong, decide what to improve first, and look into problems. You can sign in and use the app without ticking it. You can turn this off at any time in Settings → Usage Statistics; from then on nothing is sent, and what was not sent yet is discarded.

- **What is sent:**
  - Which features you used, when, and how many times: how many messages you sent in a session, to a Bot or in a group chat, whether they were typed, dictated or said on a call, and whether attachments came from the camera or your photo library; which pages you opened (such as Settings, Connectors or the purchase page) and which suggestion you tapped on a new conversation; how many times you created, edited or deleted Bots and group chats, or set up automations, connectors and chat apps; how long voice calls lasted and how they ended; how often read-aloud and voice messages were played, Mini Apps were opened (the bundled examples by name, the ones you made only as a count), plugins were installed or updated (not which ones), and phone control was started or stopped; how often the app was opened from a widget, a shortcut, a link or the share sheet (not the link or what was shared).
  - How far new users and purchases get: the first message sent and the first reply received after you turn on statistics; whether signing in, adding a phone number or deleting the account went through; which product you picked when buying, and whether the payment went through and the credits arrived (no payment details of any kind).
  - What the agent did: in every session (automations, messages from chat apps, group chats and background work included), which tools and device capabilities it used (by name only, such as "calendar" or "browser") and how many of them failed, what started each turn (the app, a chat app, an automation and so on) and how it ended.
  - Errors and speed: how long the engine took to start and whether it failed to, and the kind or code of the error when a reply or a voice call fails or the server cannot be reached.
  - Each time the app starts, and once a day a short overview: whether you are signed in to Fish Pocket; whether your default model service is Fish Pocket, DeepSeek or another one; how many Bots, group chats, Mini Apps of your own, connected connectors and active automations you have; which chat apps are connected (the platform only, such as WeChat); which device capabilities the agent may use; which services voice and read-aloud use; whether the desktop pet and keep-alive are on; how many computers remote control is set up with; and how many days the app has been installed.
  - Each upload also carries the app version, system version, device model and language, and an install ID the app generates at random when it first opens (not the advertising identifier; reinstalling the app gives a new one). The statistics themselves carry only that install ID: no account identifier is attached, and no IP address is recorded with them. While you are signed in to Fish Pocket, the server separately records which account the install ID belongs to (at most once a day), so the statistics can be looked up by account, for example to look into a problem an account ran into or to understand how paying users use the app.
- **What is never sent:** your conversations, the pictures and files you send, anything you write (including the names and descriptions of Bots and group chats), the files and command output the agent reads, and on-device data such as contacts or calendars.
- **Storage and deletion:** statistics are stored on servers in mainland China (those from Fish Pocket Global too) and deleted after 180 days; the record of which account an install ID belongs to is kept where the account is. The record of which account an install ID belongs to is kept until 180 days after the install was last used while signed in; it is deleted at once when you delete your account, after which those statistics can no longer be tied to anyone and are deleted on schedule. The statistics are used only to improve the app and to look into problems, never sold, and never shared with third parties.

### Plugin reports (optional)

When you report a plugin in the plugin market, what you fill in (the plugin's name, version and source, the type of problem, your description and any log you attach) and the app's version are sent to the Fish Pocket servers the developer runs, for review by a person; if you are signed in to Fish Pocket, your account identifier is included. Reports are not passed on to the plugin's author. Your report numbers and their progress are kept only on your device.

When you open the plugin market, the app reads the list of plugins taken down from the Fish Pocket servers, to hide them. This request carries no account or device information.

### Children

This app is not directed at children under 13.

### Changes and contact

Changes to this policy are posted on this page. For questions, open an issue on [GitHub](https://github.com/imsai-sh/fish-pocket/issues).
