import ActivityKit
import SwiftUI
import UIKit
import Combine

/// What a conversation tells its voice call (`SessionModel.callListener`).
enum CallSignal {
    case turnStarted
    /// A piece of the answer's text, as the model writes it.
    case text(String)
    case turnEnded(failed: Bool)
}

/// The voices a call can speak in: Volcengine's preset voices that suit a
/// conversation, then the ones the user added (`CustomVoices`). A preset's name is Volcengine's
/// own and stays as it is in every language; an added one is named by the user.
struct CallVoice: Identifiable, Hashable {
    /// Volcengine's speaker id.
    let id: String
    var name: String
    var female = false
    var english = false
    /// The synthesis resource the voice belongs to, which the connection names
    /// (`X-Api-Resource-Id`): a cloned voice is on 声音复刻's, not on synthesis 2.0's.
    var resource = VolcCredential.synthesisResource
    /// Added by the user: a voice cloned with Volcengine's 声音复刻, or any other their key can
    /// use. Only their own API Key reaches it: a cloned voice belongs to the account that made it,
    /// and the Fish Pocket relay speaks with the service's.
    var custom = false
    var synthesis3 = false
    /// Where Volcengine lists a 3.0 voice.
    var scene: Scene?

    /// Volcengine's categories of 3.0 voices, as the list shows them.
    enum Scene: CaseIterable {
        case general, service, teaching, reading, dubbing, companion, accents

        var title: String {
            switch self {
            case .general: String(localized: "通用")
            case .service: String(localized: "客服")
            case .teaching: String(localized: "教学")
            case .reading: String(localized: "有声阅读")
            case .dubbing: String(localized: "视频配音")
            case .companion: String(localized: "陪聊")
            case .accents: String(localized: "趣味口音")
            }
        }
    }

    var kind: String {
        if custom { return CustomVoiceResource.title(of: resource) }
        if english { return female ? String(localized: "英语女声") : String(localized: "英语男声") }
        return female ? String(localized: "女声") : String(localized: "男声")
    }

    /// Every voice to pick from: the presets, then the ones added.
    @MainActor
    static var all: [CallVoice] { presets + presets3 + CustomVoices.shared.voices }

    static let presets: [CallVoice] = [
        CallVoice(id: "zh_female_vv_uranus_bigtts", name: "Vivi", female: true, english: false),
        CallVoice(id: "zh_female_xiaohe_uranus_bigtts", name: "小何", female: true, english: false),
        CallVoice(id: "zh_male_m191_uranus_bigtts", name: "云舟", female: false, english: false),
        CallVoice(id: "zh_male_taocheng_uranus_bigtts", name: "小天", female: false, english: false),
        CallVoice(id: "zh_female_qingxinnvsheng_uranus_bigtts", name: "清新女声", female: true, english: false),
        CallVoice(id: "zh_female_zhixingnv_uranus_bigtts", name: "知性女声", female: true, english: false),
        CallVoice(id: "zh_female_shuangkuaisisi_uranus_bigtts", name: "爽快思思", female: true, english: false),
        CallVoice(id: "zh_female_linjianvhai_uranus_bigtts", name: "邻家女孩", female: true, english: false),
        CallVoice(id: "zh_male_liufei_uranus_bigtts", name: "刘飞", female: false, english: false),
        CallVoice(id: "zh_male_ruyaqingnian_uranus_bigtts", name: "儒雅青年", female: false, english: false),
        CallVoice(id: "zh_male_kailangxuezhang_uranus_bigtts", name: "开朗学长", female: false, english: false),
        CallVoice(id: "zh_male_shenyeboke_uranus_bigtts", name: "深夜播客", female: false, english: false),
        CallVoice(id: "en_female_dacey_uranus_bigtts", name: "Dacey", female: true, english: true),
        CallVoice(id: "en_male_tim_uranus_bigtts", name: "Tim", female: false, english: true),
    ]

    // Volcengine's 精选 list for Seed TTS 3.0 (豆包语音合成模型 3.0), in its order and categories;
    // a voice in two categories is in its first.
    static let presets3: [CallVoice] = [
        CallVoice(id: "multi_female_tuanzi_v3_uranus_bigtts", name: "团子 3.0", female: true, synthesis3: true, scene: .general),
        CallVoice(id: "multi_male_taocheng_v3_uranus_bigtts", name: "小天 3.0", synthesis3: true, scene: .general),
        CallVoice(id: "multi_male_m191_v3_uranus_bigtts", name: "云舟 3.0", synthesis3: true, scene: .general),
        CallVoice(id: "multi_female_zhixingnv_v3_uranus_bigtts", name: "知性女声 3.0", female: true, synthesis3: true, scene: .general),
        CallVoice(id: "multi_female_xinlingjitang_v3_uranus_bigtts", name: "心灵鸡汤 3.0", female: true, synthesis3: true, scene: .general),
        CallVoice(id: "multi_male_jamie_v3_uranus_bigtts", name: "Jamie 3.0", english: true, synthesis3: true, scene: .general),
        CallVoice(id: "multi_female_wenrouxiaoya_v3_uranus_bigtts", name: "温柔小雅 3.0", female: true, synthesis3: true, scene: .general),
        CallVoice(id: "multi_male_youyoujunzi_v3_uranus_bigtts", name: "悠悠君子 3.0", synthesis3: true, scene: .general),
        CallVoice(id: "multi_female_wenroushunv_v3_uranus_bigtts", name: "温柔淑女 3.0", female: true, synthesis3: true, scene: .general),
        CallVoice(id: "multi_male_yangguangqingnian_v3_uranus_bigtts", name: "阳光青年 3.0", synthesis3: true, scene: .general),
        CallVoice(id: "multi_female_kefunvsheng_v3_uranus_bigtts", name: "暖阳女声 3.0", female: true, synthesis3: true, scene: .service),
        CallVoice(id: "multi_female_huoliyingxiao_nv_v3_uranus_bigtts", name: "活力小满 3.0", female: true, synthesis3: true, scene: .service),
        CallVoice(id: "multi_female_wenroucuishou_lingling_v3_uranus_bigtts", name: "外呼凌凌 3.0", female: true, synthesis3: true, scene: .service),
        CallVoice(id: "multi_female_jietingkefu_wanjun_v3_uranus_bigtts", name: "客服婉君 3.0", female: true, synthesis3: true, scene: .service),
        CallVoice(id: "multi_female_yingxiaokefu_xiaonan_v3_uranus_bigtts", name: "营销小楠 3.0", female: true, synthesis3: true, scene: .service),
        CallVoice(id: "multi_female_sarah_v3_uranus_bigtts", name: "Sarah 3.0", female: true, english: true, synthesis3: true, scene: .service),
        CallVoice(id: "multi_female_wenrouzhishijieshuonv_v3_uranus_bigtts", name: "Megan 3.0", female: true, english: true, synthesis3: true, scene: .service),
        CallVoice(id: "multi_female_scarlet_p1_v3_uranus_bigtts", name: "Scarlet 3.0", female: true, english: true, synthesis3: true, scene: .service),
        CallVoice(id: "multi_female_lana_del_rey_parky_s_p1_v3_uranus_bigtts", name: "Ivy 3.0", female: true, english: true, synthesis3: true, scene: .service),
        CallVoice(id: "multi_female_jenny_v3_uranus_bigtts", name: "Jenny 3.0", female: true, english: true, synthesis3: true, scene: .service),
        CallVoice(id: "multi_female_yingyujiaoxue_v3_uranus_bigtts", name: "Tina老师 3.0", female: true, synthesis3: true, scene: .teaching),
        CallVoice(id: "multi_female_zendaya_p1_v3_uranus_bigtts", name: "Zendaya 3.0", female: true, english: true, synthesis3: true, scene: .teaching),
        CallVoice(id: "multi_female_myra_cmb_v3_uranus_bigtts", name: "Sunny 3.0", female: true, english: true, synthesis3: true, scene: .teaching),
        CallVoice(id: "multi_female_myra_v3_uranus_bigtts", name: "Myra 3.0", female: true, english: true, synthesis3: true, scene: .teaching),
        CallVoice(id: "multi_male_michael_kevin_v3_uranus_bigtts", name: "Michael_Kevin 3.0", english: true, synthesis3: true, scene: .teaching),
        CallVoice(id: "multi_male_michael_v3_uranus_bigtts", name: "Hank 3.0", english: true, synthesis3: true, scene: .teaching),
        CallVoice(id: "multi_female_mel_v3_uranus_bigtts", name: "Mel 3.0", female: true, english: true, synthesis3: true, scene: .teaching),
        CallVoice(id: "multi_male_kevin_v3_uranus_bigtts", name: "Kevin 3.0", english: true, synthesis3: true, scene: .teaching),
        CallVoice(id: "multi_male_josh_coery_v3_uranus_bigtts", name: "Josiah 3.0", english: true, synthesis3: true, scene: .teaching),
        CallVoice(id: "multi_female_xiaoxue_v3_uranus_bigtts", name: "儿童绘本 3.0", female: true, synthesis3: true, scene: .reading),
        CallVoice(id: "multi_male_xuanyijieshuo_v3_uranus_bigtts", name: "悬疑解说 3.0", synthesis3: true, scene: .reading),
        CallVoice(id: "multi_female_shaoergushi_v3_uranus_bigtts", name: "少儿故事 3.0", female: true, synthesis3: true, scene: .reading),
        CallVoice(id: "multi_male_shenyeboke_v3_uranus_bigtts", name: "深夜播客 3.0", synthesis3: true, scene: .reading),
        CallVoice(id: "multi_male_qingcang_v3_uranus_bigtts", name: "擎苍 3.0", synthesis3: true, scene: .reading),
        CallVoice(id: "multi_male_m208_v3_uranus_bigtts", name: "Levi 3.0", english: true, synthesis3: true, scene: .reading),
        CallVoice(id: "multi_male_audiobooknick_v3_uranus_bigtts", name: "Peter 3.0", english: true, synthesis3: true, scene: .reading),
        CallVoice(id: "multi_male_mpho_v3_uranus_bigtts", name: "Owen 3.0", english: true, synthesis3: true, scene: .reading),
        CallVoice(id: "multi_male_benukaudiobook_v3_uranus_bigtts", name: "Tobias 3.0", english: true, synthesis3: true, scene: .reading),
        CallVoice(id: "multi_male_marcus_v3_uranus_bigtts", name: "Marcus 3.0", english: true, synthesis3: true, scene: .reading),
        CallVoice(id: "multi_female_tvbnv_v3_uranus_bigtts", name: "TVB女声 3.0", female: true, synthesis3: true, scene: .dubbing),
        CallVoice(id: "multi_male_yizhipiannan_v3_uranus_bigtts", name: "译制片男 3.0", synthesis3: true, scene: .dubbing),
        CallVoice(id: "multi_female_qiaopinv_v3_uranus_bigtts", name: "俏皮女声 3.0", female: true, synthesis3: true, scene: .dubbing),
        CallVoice(id: "multi_male_sunwukong_v3_uranus_bigtts", name: "猴哥 3.0", synthesis3: true, scene: .dubbing),
        CallVoice(id: "multi_female_peiqi_v3_uranus_bigtts", name: "佩奇猪 3.0", female: true, synthesis3: true, scene: .dubbing),
        CallVoice(id: "multi_male_ruyayichen_v3_uranus_bigtts", name: "儒雅逸辰 3.0", synthesis3: true, scene: .dubbing),
        CallVoice(id: "multi_female_mizai_v3_uranus_bigtts", name: "黑猫侦探社咪仔 3.0", female: true, synthesis3: true, scene: .dubbing),
        CallVoice(id: "multi_male_liangsangmengzai_v3_uranus_bigtts", name: "亮嗓萌仔 3.0", synthesis3: true, scene: .dubbing),
        CallVoice(id: "multi_female_liuchangnv_v3_uranus_bigtts", name: "流畅女声 3.0", female: true, synthesis3: true, scene: .dubbing),
        CallVoice(id: "multi_male_lanyinmianbao_v3_uranus_bigtts", name: "懒音绵宝 3.0", synthesis3: true, scene: .dubbing),
        CallVoice(id: "multi_female_chunribu_v3_uranus_bigtts", name: "春日部姐姐 3.0", female: true, synthesis3: true, scene: .companion),
        CallVoice(id: "multi_female_xiaohe_taiwan_v3_uranus_bigtts", name: "小何 3.0", female: true, synthesis3: true, scene: .companion),
        CallVoice(id: "multi_male_kailangdidi_v3_uranus_bigtts", name: "开朗弟弟 3.0", synthesis3: true, scene: .companion),
        CallVoice(id: "multi_male_tim_v3_uranus_bigtts", name: "Tim 3.0", english: true, synthesis3: true, scene: .companion),
        CallVoice(id: "multi_female_stokie_v3_uranus_bigtts", name: "Stokie 3.0", female: true, english: true, synthesis3: true, scene: .companion),
        CallVoice(id: "multi_female_lisa_v3_uranus_bigtts", name: "Lisa 3.0", female: true, english: true, synthesis3: true, scene: .companion),
        CallVoice(id: "multi_female_lisaamused_v3_uranus_bigtts", name: "Grace 3.0", female: true, english: true, synthesis3: true, scene: .companion),
        CallVoice(id: "multi_female_dacey_v3_uranus_bigtts", name: "Dacey 3.0", female: true, english: true, synthesis3: true, scene: .companion),
        CallVoice(id: "multi_male_emompho_v3_uranus_bigtts", name: "Mpho 3.0", english: true, synthesis3: true, scene: .companion),
        CallVoice(id: "multi_female_emosarah_v3_uranus_bigtts", name: "Naomi 3.0", female: true, english: true, synthesis3: true, scene: .companion),
        CallVoice(id: "multi_female_changshadialectfemalevoicedb_1_v3_uranus_bigtts", name: "长沙小湘 3.0", female: true, synthesis3: true, scene: .accents),
        CallVoice(id: "multi_male_cantonesemalevoicedb_3_v3_uranus_bigtts", name: "粤语小滨 3.0", synthesis3: true, scene: .accents),
        CallVoice(id: "multi_female_henandialectfemalevoicedb_1_v3_uranus_bigtts", name: "豫州小妮 3.0", female: true, synthesis3: true, scene: .accents),
        CallVoice(id: "multi_female_sichuandialectfemalevoicedb_3_v3_uranus_bigtts", name: "安逸川妹 3.0", female: true, synthesis3: true, scene: .accents),
        CallVoice(id: "multi_female_cantonesefemalevoicedb_4_v3_uranus_bigtts", name: "粤语小洁 3.0", female: true, synthesis3: true, scene: .accents),
        CallVoice(id: "multi_female_sharron_v3_uranus_bigtts", name: "Sharron 3.0", female: true, english: true, synthesis3: true, scene: .accents),
        CallVoice(id: "multi_male_motivational-coach_v3_uranus_bigtts", name: "Rory 3.0", english: true, synthesis3: true, scene: .accents),
        CallVoice(id: "multi_female_rachel_p1_v3_uranus_bigtts", name: "Rachel 3.0", female: true, english: true, synthesis3: true, scene: .accents),
        CallVoice(id: "multi_male_michael-mouse_v3_uranus_bigtts", name: "Chip 3.0", english: true, synthesis3: true, scene: .accents),
        CallVoice(id: "multi_male_joker_v3_uranus_bigtts", name: "Joker 3.0", english: true, synthesis3: true, scene: .accents),
    ]

    private static let key = "callVoice"

    /// The default voice. One added and since removed is no longer found: then the first preset.
    @MainActor
    static var chosen: CallVoice {
        get { all.first { $0.id == UserDefaults.standard.string(forKey: key) } ?? presets[0] }
        set { UserDefaults.standard.set(newValue.id, forKey: key) }
    }
}

/// The call on screen or minimized, at most one at a time, and where it shows.
@MainActor
final class CallCenter: ObservableObject  {
    static let shared = CallCenter()

    @Published private(set) var call: VoiceCall?
    /// Full screen; otherwise the bubble over the app.
    @Published private(set) var expanded = false

    private lazy var window = CallWindow()
    private lazy var bubble = CallBubbleWindow()

    private init() {}

    var active: Bool { call.map { !$0.ended } ?? false }

    /// Call `sessionId`. Another call ends first; calling the same conversation again opens it.
    func start(sessionId: String, botId: String?, title: String, app: AppModel) {
        if let call, call.sessionId == sessionId, !call.ended {
            expand()
            return
        }
        // Minor mode: the day's time used up, or a Bot the guardian blocked.
        if let refusal = Wellbeing.shared.callRefusal(botId: botId) {
            Haptics.error()
            app.showToast(refusal)
            return
        }
        call?.hangUp()
        Telemetry.record(botId == nil ? "call.session" : "call.bot")
        let call = VoiceCall(sessionId: sessionId, botId: botId, title: title, app: app)
        self.call = call
        Haptics.firm()
        expand()
        Task { await call.start() }
        Wellbeing.shared.callChanged()
    }

    func expand() {
        guard let call, !call.ended else { return }
        expanded = true
        bubble.hide()
        window.show(call)
        // A reminder up as an alert moves onto the call screen.
        Wellbeing.shared.yieldToCall()
    }

    func minimize() {
        guard let call else { return }
        expanded = false
        window.hide()
        bubble.show(call)
        // A reminder the call screen was showing comes up over the app.
        Wellbeing.shared.present()
    }

    /// A call that failed shows why, wherever it was.
    func reveal(_ call: VoiceCall) {
        guard self.call === call else { return }
        expanded = true
        bubble.hide()
        window.show(call)
    }

    /// The call is over: the screen says so for a moment (longer when it says why), then goes.
    func finished(_ call: VoiceCall) {
        guard self.call === call else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(expanded ? (call.endReason == nil ? 1_200 : 3_000) : 0))
            guard self.call === call else { return }
            self.call = nil
            expanded = false
            window.hide(release: true)
            bubble.hide(release: true)
            Wellbeing.shared.callChanged()
        }
    }
}

/// The levels the call's face moves with, kept apart from the call so twenty updates a second
/// redraw only the face.
@MainActor
final class CallLevels: ObservableObject  {
    /// The microphone (the user) and the reply being heard (her), 0…1.
    @Published var input: Float = 0
    @Published var output: Float = 0

    private var sampler: Task<Void, Never>?

    func startSampling() {
        sampler?.cancel()
        sampler = Task { [weak self] in
            while !Task.isCancelled {
                self?.sample()
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    func stopSampling() {
        sampler?.cancel()
        sampler = nil
        input = 0
        output = 0
    }

    /// When her sound last started, and when the last of it was heard.
    var soundStarted: Date?
    var lastSound: Date?
    /// Her sound and the microphone while it plays, for the diagnostics: with the echo canceller
    /// working the microphone stays near the room's own quiet.
    private var stretch: (count: Int, output: Float, input: Float, peak: Float) = (0, 0, 0, 0)
    /// The microphone through her sound, a reading every 50 ms, for the diagnostics.
    private var stretchTrace: [Float] = []

    private func sample() {
        let now = Date()
        // While her reply is heard the microphone hears mostly her echo.
        if output > 0.04 {
            if stretch.count == 0 { soundStarted = now }
            stretch = (stretch.count + 1, stretch.output + output, stretch.input + input, max(stretch.peak, input))
            stretchTrace.append(input)
        } else if stretch.count > 0 {
            let n = Float(stretch.count)
            let readings = stretchTrace.map { String(Int(($0 * 100).rounded())) }.joined(separator: " ")
            CallDiagnostics.note(String(format: "her sound %d ms: level %.2f, microphone %.2f (peak %.2f); microphone every 50 ms: ",
                                        stretch.count * 50, stretch.output / n, stretch.input / n, stretch.peak) + readings)
            stretch = (0, 0, 0, 0)
            stretchTrace = []
        }
    }
}

/// One voice call with a conversation (DSH's own or a Bot's chat): the microphone goes to
/// Volcengine's streaming recognition; each sentence it hears to its end is sent as a message;
/// the answer is spoken by Volcengine's streaming synthesis as the model writes it. Talking over
/// the answer stops it and the turn behind it, and what was said is the next message. Every
/// judgement of when a sentence ends is Volcengine's.
@MainActor
final class VoiceCall: ObservableObject  {
    /// iOS 16 兼容：转发子模型的变化（@Observable 的细粒度追踪换成 ObservableObject 后的替代）。
    private var childCancellables: [AnyCancellable] = []

    func forwardChildChanges<Child: ObservableObject>(_ child: Child) {
        dshForwardChildChanges(from: child, to: self, storage: &childCancellables)
    }

    enum Phase: Equatable {
        case connecting, listening, thinking, speaking
    }

    /// Something the screen says besides the conversation.
    enum Notice: Equatable {
        case reconnecting
        /// The system took the audio (a phone call, Siri, an alarm); the call goes on after.
        case paused
        case problem(String)
    }

    let sessionId: String
    let botId: String?
    let title: String
    let levels = CallLevels()

    @Published private(set) var phase = Phase.connecting {
        didSet {
            guard phase != oldValue else { return }
            updateActivity()
        }
    }
    @Published private(set) var muted = false {
        didSet { if muted != oldValue { updateActivity() } }
    }
    @Published private(set) var speaker = true
    /// Headphones or a Bluetooth headset carry the sound: the speaker switch has no say.
    @Published private(set) var externalRoute = false
    @Published private(set) var startedAt: Date?
    @Published private(set) var endedAt: Date?
    @Published private(set) var notice: Notice?
    /// Why the call could not start or had to stop; the screen offers the settings.
    @Published private(set) var failure: String?
    @Published private(set) var ended = false
    /// Why the call ended by itself, for the screen that says it ended.
    @Published private(set) var endReason: String?
    /// Nobody has talked for a while: the call ends at this moment unless the user speaks or
    /// says to go on.
    @Published private(set) var idleDeadline: Date?
    /// She has asked whether anyone is there; once she is done asking, the wait for an answer starts.
    private var askedIfThere = false

    let app: AppModel
    private var session: SessionModel?
    private var audio: CallAudio?
    private var recognizer: CallRecognizer?
    private var synthesizer: (any CallSpeechSynthesizer)?
    private var renewal: Task<Void, Never>?
    private var reconnectNotice: Task<Void, Never>?
    private var noticeExpiry: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var idleWatch: Task<Void, Never>?
    /// The last time the user was heard, or did something, or she was busy.
    private var lastActivity = Date()
    /// The system has the audio (a phone call, Siri, an alarm): nothing is heard or played.
    private var pausedBySystem = false
    /// What the user is saying, or said last (for the diagnostics).
    private var heard = ""

    /// A message went out; its turn has not started yet.
    private var armed = false
    /// The turn answering the last message is running: its text is spoken.
    private var inTurn = false
    /// The reply being spoken (`CallSynthesizer`), and whether all of it has been made.
    private var reply: Int?
    private var replyMade = false
    /// Sentences of the reply in the order they are made, with their sound still to be heard.
    private var sentence = 0
    private var unheard: [Int: Int] = [:]
    /// The conversation so far, for recognition's context.
    private var lastUserText = ""
    private var replyText = ""
    private var speakable = SpeakableStream()
    /// The model asked to hang up (`end-call`).
    private var farewell = CallFarewell()

    init(sessionId: String, botId: String?, title: String, app: AppModel) {
        self.sessionId = sessionId
        self.botId = botId
        self.title = title
        self.app = app
        forwardChildChanges(levels)
    }

    var bot: BotInfo? { botId.flatMap { app.botTeam.bot($0) } }

    /// Something waits on the user in the conversation: a tool to approve, a question.
    var waitingOnUser: Bool { app.isWaiting(sessionId) }

    // MARK: Start and end

    func start() async {
        guard let credential = VolcSpeech.shared.credential else {
            fail(CallError.noKey.localizedDescription, kind: "no-key")
            return
        }
        ReadAloud.shared.stop()
        BackgroundKeeper.shared.setCallActive(true)
        ScreenAwake.hold("call")

        let session = app.localSessions.acquire(sessionId) { [app, sessionId] in
            let model = SessionModel(sessionId: sessionId, app: app)
            model.subagentAddress = app.subagentAddress(for: sessionId)
            return model
        }
        self.session = session
        session.callListener = { [weak self] signal in self?.conversation(signal) }
        lastUserText = session.items.lastUserText ?? ""
        replyText = session.items.lastAssistantText ?? ""
        renew()

        let recognizer = CallRecognizer(credential: credential)
        recognizer.setContext(context())
        recognizer.onEvent = { [weak self] event in Task { @MainActor in self?.recognized(event) } }
        self.recognizer = recognizer

        let synthesizer = CallSynthesizer.make(credential: credential, voice: VoiceChoices.shared.callVoice(sessionId: sessionId, botId: botId))
        synthesizer.onEvent = { [weak self] event in Task { @MainActor in self?.synthesized(event) } }
        synthesizer.warmUp()
        self.synthesizer = synthesizer

        let audio = CallAudio()
        audio.onChunk = { [weak recognizer] chunk in recognizer?.send(chunk) }
        audio.onInputLevel = { [weak self] value in Task { @MainActor in self?.levels.input = value } }
        audio.onOutputLevel = { [weak self] value in Task { @MainActor in self?.levels.output = value } }
        audio.onPlayed = { [weak self] tag in Task { @MainActor in self?.played(tag) } }
        audio.onRoute = { [weak self] speaker, external in
            Task { @MainActor in
                self?.speaker = speaker
                self?.externalRoute = external
            }
        }
        audio.onHalt = { [weak self] halt in
            Task { @MainActor in
                switch halt {
                case .interrupted:
                    self?.app.showToast(String(localized: "通话被系统打断，已挂断"))
                    self?.endedBy = "interrupted"
                    self?.hangUp()
                case .failed(let message):
                    self?.fail(message, kind: "audio")
                }
            }
        }
        audio.onPause = { [weak self] paused in Task { @MainActor in self?.setPaused(paused) } }
        self.audio = audio
        do {
            try await audio.start()
        } catch {
            fail(CallError.microphone(error.localizedDescription).localizedDescription, kind: "microphone")
            return
        }
        guard !ended else { return }
        recognizer.start()
        levels.startSampling()
        startedAt = Date()
        phase = .listening
        startActivity()
        watchIdle()
    }

    func hangUp() {
        guard !ended else { return }
        ended = true
        endedAt = Date()
        Telemetry.record("call.end", ["by": .string(endedBy), "seconds": .number(talked)])
        Haptics.tap()
        teardown()
        CallCenter.shared.finished(self)
    }

    /// The model said goodbye and ran `end-call` (`CallHangUpProvider`): the call ends once what
    /// she is saying has been heard, and nothing it writes after is spoken.
    func endAfterSpeaking() {
        guard !ended else { return }
        log("asked to hang up after speaking")
        guard farewell.ask(speaking: reply != nil) else {
            // Nothing more of the answer is said: its speech ends with the goodbye.
            if let reply, inTurn { synthesizer?.end(reply: reply) }
            return
        }
        hangUpAfterGoodbye()
    }

    /// Her goodbye has been heard: the call ends as if she put the phone down, and so does the
    /// rest of the turn.
    private func hangUpAfterGoodbye() {
        log("goodbye heard: hanging up")
        if let session, session.running { Task { await session.cancel() } }
        let reason = String(localized: "对方已挂断")
        endReason = reason
        endedBy = "agent"
        app.showToast(reason)
        hangUp()
    }

    /// Who ended the call, for usage statistics: the user unless something else did.
    @Published private var endedBy = "user"
    /// Whole seconds since the call connected (0 if it never did).
    private var talked: Double { startedAt.map { Date().timeIntervalSince($0).rounded() } ?? 0 }

    /// The call cannot go on: `message` is shown, `kind` (`microphone`, `recognition`…) goes in usage statistics.
    private func fail(_ message: String, kind: String) {
        guard !ended else { return }
        log("failed: \(message)")
        Telemetry.record("call.failed", ["kind": .string(kind), "seconds": .number(talked)])
        failure = message
        Haptics.error()
        teardown()
        ended = true
        endedAt = Date()
        // The screen comes up (from the bar, too) with the reason, until it is closed.
        CallCenter.shared.reveal(self)
    }

    /// Close a call that failed.
    func dismiss() {
        CallCenter.shared.finished(self)
    }

    private func teardown() {
        levels.stopSampling()
        recognizer?.stop()
        recognizer = nil
        synthesizer?.close()
        synthesizer = nil
        audio?.stop()
        audio = nil
        renewal?.cancel()
        reconnectNotice?.cancel()
        noticeExpiry?.cancel()
        watchdog?.cancel()
        idleWatch?.cancel()
        idleDeadline = nil
        if let session {
            session.callListener = nil
            app.localSessions.release(session.sessionId)
            self.session = nil
            report(active: false)
        }
        levels.input = 0
        levels.output = 0
        ScreenAwake.release("call")
        BackgroundKeeper.shared.setCallActive(false)
        endActivity()
    }

    // MARK: Live Activity

    private var activity: Activity<CallActivityAttributes>?
    private var shownState: CallActivityAttributes.ContentState?

    /// The call on the lock screen and in the Dynamic Island, with 静音 and 结束 that reach it here.
    private func startActivity() {
        CallActivityBridge.onToggleMute = { [weak self] in self?.toggleMute() }
        CallActivityBridge.onHangUp = { [weak self] in self?.hangUp() }
        observeWaiting()
        guard ActivityAuthorizationInfo().areActivitiesEnabled, let state = activityState else { return }
        // One left from a call the app did not get to end (it was closed mid-call).
        for stale in Activity<CallActivityAttributes>.activities {
            Task { await dshActivityEndDismiss(stale, dismissalPolicy: .immediate) }
        }
        do {
            let attributes = CallActivityAttributes(title: title, avatar: drawAvatar())
            activity = try dshActivityRequest(attributes: attributes, state: state)
            shownState = state
        } catch {
            log("live activity not started: \(error.localizedDescription)")
        }
    }

    /// The face for the Live Activity, drawn the way the app draws it, into the App Group; earlier
    /// calls' faces go. A new name each call, so the system never shows a cached old one.
    private func drawAvatar() -> String? {
        guard let folder = CallAvatarFile.folder else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for old in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
            try? FileManager.default.removeItem(at: folder.appending(path: old))
        }
        let size: CGFloat = 44
        let face: AnyView
        if let bot {
            face = AnyView(BotAvatar(bot: bot, size: size).dshAppEnvironment(app))
        } else {
            face = AnyView(Image("LaunchMark").resizable().scaledToFill().frame(width: size, height: size).clipShape(Circle()))
        }
        let renderer = ImageRenderer(content: face.frame(width: size, height: size))
        renderer.scale = 3
        let name = "face-\(UUID().uuidString.prefix(8)).png"
        guard let data = renderer.uiImage?.pngData(), let url = CallAvatarFile.url(name),
              (try? data.write(to: url, options: .atomic)) != nil else { return nil }
        return name
    }

    private var activityState: CallActivityAttributes.ContentState? {
        guard let startedAt else { return nil }
        let shown: CallActivityAttributes.ContentState.Phase = if waitingOnUser { .waiting } else {
            switch phase {
            case .connecting: .connecting
            case .listening: .listening
            case .thinking: .thinking
            case .speaking: .speaking
            }
        }
        return CallActivityAttributes.ContentState(phase: shown, muted: muted, startedAt: startedAt)
    }

    private func updateActivity() {
        guard let activity, let state = activityState, state != shownState else { return }
        shownState = state
        Task { await dshActivityUpdate(activity, state: state) }
    }

    private func endActivity() {
        CallActivityBridge.onToggleMute = nil
        CallActivityBridge.onHangUp = nil
        guard let activity else { return }
        self.activity = nil
        Task { await dshActivityEndDismiss(activity, dismissalPolicy: .immediate) }
    }

    /// Something to approve or answer comes and goes in the conversation, not in the call.
    /// iOS 16：替代 withObservationTracking，订阅 AppModel 的变化（AppModel 汇聚了子模型变化）。
    private var waitingObservation: AnyCancellable?

    private func observeWaiting() {
        guard !ended else { return }
        waitingObservation = app.dshWillChange { [weak self] in
            Task { @MainActor in
                self?.updateActivity()
                self?.observeWaiting()
            }
        }
    }

    // MARK: Controls

    func toggleMute() {
        muted.toggle()
        audio?.setMuted(muted)
        Haptics.select()
        stillHere()
    }

    func toggleSpeaker() {
        guard !externalRoute else { return }
        speaker.toggle()
        audio?.setSpeaker(speaker)
        Haptics.select()
        stillHere()
    }

    /// 继续通话: the user is there after all.
    func keepTalking() {
        Haptics.select()
        stillHere()
    }

    // MARK: Nobody talking

    /// Volcengine bills recognition by the sound sent to it, so a call left open bills all night
    /// whether anyone talks or not. After this long with nothing heard from the user while she is
    /// neither working on an answer nor speaking, she asks whether anyone is there, in her own words
    /// (a turn the engine starts for it), and the call ends if nobody answers.
    private static var idleLimit: TimeInterval {
        #if DEBUG
        // `-dshCallIdle 10`: ask after ten seconds, to try it.
        let seconds = UserDefaults.standard.double(forKey: "dshCallIdle")
        if seconds > 0 { return seconds }
        #endif
        return 180
    }
    /// And after this much more of nothing, the call ends.
    static let idleGrace: TimeInterval = 30

    private func watchIdle() {
        lastActivity = Date()
        idleWatch?.cancel()
        idleWatch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.checkIdle()
            }
        }
    }

    private func checkIdle() {
        guard !ended else { return }
        let now = Date()
        if let idleDeadline {
            guard now >= idleDeadline else { return }
            log("nobody talked: hanging up")
            let reason = String(localized: "很久没听到你说话，已自动挂断")
            endReason = reason
            endedBy = "idle"
            app.showToast(reason)
            hangUp()
            return
        }
        // Only her silence counts: working on an answer or saying it is the call going on. Not
        // while the system has paused the call, though: then she is not heard either.
        guard phase == .listening || pausedBySystem else {
            lastActivity = now
            return
        }
        // She has asked and is done asking: the answer has this long to come.
        if askedIfThere {
            log("asked: waiting for an answer")
            idleDeadline = now.addingTimeInterval(Self.idleGrace)
            Haptics.warning()
            return
        }
        guard now.timeIntervalSince(lastActivity) >= Self.idleLimit else { return }
        log("nobody talked for \(Int(Self.idleLimit)) s: asking")
        askedIfThere = true
        // The engine wakes the model with a message the timeline does not show; its answer is
        // spoken like any other.
        post("idle", ["sessionId": sessionId])
        expectAnswer()
    }

    /// The user spoke or touched the call: the quiet starts again from now.
    private func stillHere() {
        lastActivity = Date()
        askedIfThere = false
        guard idleDeadline != nil else { return }
        log("someone is there: the call goes on")
        idleDeadline = nil
    }

    // MARK: The engine

    /// Tell the engine this conversation is on a call, now and every 30 s: its plugin
    /// (`engine/plugins/ios-call`) gives each turn a note to answer briefly, aloud.
    private func renew() {
        renewal = Task { [weak self] in
            while !Task.isCancelled {
                self?.report(active: true)
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private func report(active: Bool) {
        post("state", ["sessionId": sessionId, "active": active])
    }

    /// `POST /api/ios-call/<path>` (`engine/plugins/ios-call`), without waiting for it.
    private func post(_ path: String, _ body: [String: Any]) {
        let client = app.client
        let data = try? JSONSerialization.data(withJSONObject: body)
        Task.detached {
            var request = client.request(client.origin.appendingPathComponent("api/ios-call/\(path)"))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "content-type")
            request.httpBody = data
            request.timeoutInterval = 10
            _ = try? await client.session.data(for: request)
        }
    }

    // MARK: Hearing the user

    private func recognized(_ event: CallRecognizer.Event) {
        guard !ended else { return }
        switch event {
        case .partial(let text):
            guard !text.isEmpty else { return }
            // Where in the call speech was first heard: during her sound it may be her echo.
            if heard.isEmpty || !text.hasPrefix(String(heard.prefix(1))) { log("heard start \(soundContext): \(text)") }
            heard = text
            stillHere()
            interrupt()
        case .sentence(let text):
            log("heard sentence \(soundContext): \(text)")
            heard = text
            stillHere()
            interrupt()
            deliver(text)
        case .unstable:
            reconnectNotice?.cancel()
            // Nothing is sent while the call is paused, and Volcengine may close the idle
            // connection: that is not the network.
            guard !pausedBySystem else { return }
            // A blip is not worth a word; a connection still down after two seconds is.
            reconnectNotice = Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                self?.notice = .reconnecting
            }
        case .steady:
            reconnectNotice?.cancel()
            if notice == .reconnecting { notice = nil }
        case .failed(let error):
            fail(error.localizedDescription, kind: "recognition")
        }
    }

    /// The user talks over the answer, or while it is being worked on: it stops, and so does the
    /// turn. What they said comes next.
    private func interrupt() {
        guard phase == .speaking || phase == .thinking else { return }
        log("interrupted while \(phase)")
        farewell.cancel()
        stopSpeaking()
        if inTurn || armed, let session, session.running {
            Task { await session.cancel() }
        }
        inTurn = false
        armed = false
        watchdog?.cancel()
        phase = .listening
    }

    /// The system took the audio for a while, or gave it back. Nobody can talk in between,
    /// so the quiet before she asks whether anyone is there keeps counting: a call left
    /// paused (a long phone call) still ends, as a quiet one would.
    private func setPaused(_ value: Bool) {
        guard !ended else { return }
        log(value ? "paused by the system" : "resumed after the system")
        pausedBySystem = value
        noticeExpiry?.cancel()
        reconnectNotice?.cancel()
        if value {
            notice = .paused
        } else {
            // The quiet counts again from the moment the call can hear.
            lastActivity = Date()
            if notice == .paused { notice = nil }
        }
    }

    private func stopSpeaking() {
        if let reply { synthesizer?.cancel(reply: reply) }
        reply = nil
        audio?.flush()
        unheard = [:]
        levels.output = 0
    }

    private func deliver(_ text: String) {
        guard let session else { return }
        lastUserText = text
        // Sent like a message typed into the conversation (its bubble shows at once); while the
        // stopped turn winds down it waits in the queue.
        session.composer.send(prompt: text, form: .call)
        expectAnswer()
    }

    /// A turn is on its way: she thinks until it starts, then speaks it.
    private func expectAnswer() {
        replyText = ""
        armed = true
        phase = .thinking
        recognizer?.setContext(context())
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled, let self, self.armed else { return }
            self.armed = false
            self.phase = .listening
            self.show(.problem(String(localized: "没有收到回答，请再说一次")))
        }
    }

    // MARK: The conversation answering

    private func conversation(_ signal: CallSignal) {
        guard !ended else { return }
        switch signal {
        case .turnStarted:
            guard armed else { return }
            log("turn started")
            armed = false
            inTurn = true
            speakable = SpeakableStream()
            watchdog?.cancel()
        case .text(let text):
            guard inTurn, !farewell.asked, let synthesizer else { return }
            // Code is for reading, not for hearing: a fenced block stays in the conversation only.
            let spoken = speakable.take(text)
            guard !spoken.isEmpty else { return }
            if reply == nil {
                reply = synthesizer.begin()
                replyMade = false
                sentence = 0
                unheard = [:]
            }
            replyText += spoken
            synthesizer.say(spoken, reply: reply!)
        case .turnEnded(let failed):
            guard inTurn else { return }
            log("turn ended, failed: \(failed), spoken: \(reply != nil)")
            inTurn = false
            if let reply {
                // Asked to hang up, it was ended then.
                if !farewell.asked { synthesizer?.end(reply: reply) }
            } else {
                phase = .listening
                if failed { show(.problem(String(localized: "这一轮出错了，详情在对话里"))) }
            }
            recognizer?.setContext(context())
        }
    }

    // MARK: Speaking

    private func synthesized(_ event: CallSynthesizer.Event) {
        guard !ended else { return }
        switch event {
        case .sentenceStart(let id):
            guard id == reply else { return }
            sentence += 1
        case .audio(let id, let pcm):
            guard id == reply, let audio else { return }
            let tag = sentence
            unheard[tag, default: 0] += 1
            audio.play(pcm, tag: tag)
            if phase != .speaking {
                log("speaking")
                phase = .speaking
            }
        case .sentenceEnd:
            break
        case .finished(let id):
            guard id == reply else { return }
            replyMade = true
            if unheard.values.allSatisfy({ $0 == 0 }) { doneSpeaking() }
        case .failed(let id, let error):
            log("synthesis failed (\(String(describing: id))): \(error.localizedDescription)")
            // Refusals: every reply of the call would fail the same way.
            if let refusal = error as? CallError, [.synthesisRefused, .synthesis3Refused, .customVoiceRefused, .customVoiceMismatch, .customVoiceNeedsOwnKey].contains(refusal) {
                fail(error.localizedDescription, kind: "synthesis-refused")
                return
            }
            show(.problem(String(localized: "语音合成出错：\(error.localizedDescription)")))
            if id == nil || id == reply {
                reply = nil
                // Nothing more of the goodbye will be heard.
                if farewell.asked {
                    hangUpAfterGoodbye()
                    return
                }
                if unheard.values.allSatisfy({ $0 == 0 }) && !inTurn { phase = .listening }
            }
        }
    }

    private func played(_ tag: Int) {
        levels.lastSound = Date()
        guard reply != nil, let count = unheard[tag] else { return }
        unheard[tag] = max(count - 1, 0)
        if replyMade, unheard.values.allSatisfy({ $0 == 0 }) { doneSpeaking() }
    }

    private func doneSpeaking() {
        log("done speaking")
        reply = nil
        levels.output = 0
        if farewell.asked {
            hangUpAfterGoodbye()
            return
        }
        if !inTurn && !armed { phase = .listening }
    }

    // MARK: Helpers

    /// For the diagnostics: whether her sound was playing when the user was heard, and how long since
    /// it started or stopped. Speech heard while she plays, soon after her sound starts, is her echo
    /// leaking past the echo canceller.
    private var soundContext: String {
        let now = Date()
        if phase == .speaking, let since = levels.soundStarted {
            return "while she speaks, \(Int(now.timeIntervalSince(since) * 1000)) ms in"
        }
        if let last = levels.lastSound { return "\(Int(now.timeIntervalSince(last) * 1000)) ms after her sound" }
        return "before she spoke"
    }

    private func log(_ message: @autoclosure () -> String) {
        CallDiagnostics.note(message())
    }

    private func show(_ value: Notice) {
        notice = value
        noticeExpiry?.cancel()
        noticeExpiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, self?.notice == value else { return }
            self?.notice = nil
        }
    }

    /// The last exchange, short: what recognition is told of the conversation.
    private func context() -> [(user: Bool, text: String)] {
        var turns: [(user: Bool, text: String)] = []
        if !lastUserText.isEmpty { turns.append((true, String(lastUserText.suffix(60)))) }
        if !replyText.isEmpty { turns.append((false, String(replyText.suffix(120)))) }
        return turns
    }
}

/// The answer's text as it streams, without its fenced code blocks: what is said aloud. A fence's
/// backticks can arrive split across pieces, so a run of them waits for the next piece.
struct SpeakableStream {
    private var inFence = false
    /// Rest of the line that opened a fence (its language tag).
    private var skippingLine = false
    private var ticks = 0

    mutating func take(_ piece: String) -> String {
        var out = ""
        for character in piece {
            if character == "`" {
                ticks += 1
                continue
            }
            if ticks >= 3 {
                inFence.toggle()
                skippingLine = inFence
            } else if ticks > 0, !inFence {
                out += String(repeating: "`", count: ticks)
            }
            ticks = 0
            if skippingLine {
                if character == "\n" { skippingLine = false }
                continue
            }
            if !inFence { out.append(character) }
        }
        return out
    }
}

extension CallError: Equatable {
    static func == (lhs: CallError, rhs: CallError) -> Bool {
        switch (lhs, rhs) {
        case (.synthesisRefused, .synthesisRefused), (.synthesis3Refused, .synthesis3Refused), (.noKey, .noKey), (.noAnswer, .noAnswer),
             (.customVoiceRefused, .customVoiceRefused), (.customVoiceMismatch, .customVoiceMismatch),
             (.customVoiceNeedsOwnKey, .customVoiceNeedsOwnKey): true
        case let (.synthesis(a, b), .synthesis(c, d)): a == c && b == d
        case let (.microphone(a), .microphone(b)): a == b
        default: false
        }
    }
}

extension Array where Element == TimelineItem {
    /// The text of the last answer, for a call's first context.
    var lastAssistantText: String? {
        for item in reversed() {
            if case .assistant(_, let blocks, _, _) = item {
                let text = blocks.compactMap { block -> String? in if case .text(_, let text) = block { text } else { nil } }.joined()
                if !text.isEmpty { return text }
            }
        }
        return nil
    }
}
