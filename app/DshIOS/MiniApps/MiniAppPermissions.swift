import AudioToolbox
import AVFoundation
import CoreLocation
import EventKit
import ImageIO
import MediaPlayer
import Photos
import SwiftUI
import UniformTypeIdentifiers
import VisionKit
import WebKit
import Combine

/// A capability of the phone a Mini App can ask for. An app declares each in `app.json`
/// (`permissions`, with its reason); the first time it uses one, the app's own card asks the user,
/// and the answer is kept for that app. Whoever wrote the app, the user's own agent included.
enum MiniAppPermission: String, CaseIterable, Identifiable {
    case location, calendar, camera, microphone, photos, music, background

    var id: String { rawValue }

    var title: String {
        switch self {
        case .location: String(localized: "位置")
        case .calendar: String(localized: "日历")
        case .camera: String(localized: "相机")
        case .microphone: String(localized: "麦克风")
        case .photos: String(localized: "存到相册")
        case .music: String(localized: "音乐")
        case .background: String(localized: "后台运行")
        }
    }

    var symbol: String {
        switch self {
        case .location: "location.fill"
        case .calendar: "calendar"
        case .camera: "camera.fill"
        case .microphone: "mic.fill"
        case .photos: "photo.badge.plus"
        case .music: "music.note"
        case .background: "clock.arrow.circlepath"
        }
    }

    /// The card's title.
    func question(_ app: MiniApp) -> String {
        switch self {
        case .location: String(localized: "「\(app.name)」想知道你的位置")
        case .calendar: String(localized: "「\(app.name)」想读取你的日程")
        case .camera: String(localized: "「\(app.name)」想使用相机")
        case .microphone: String(localized: "「\(app.name)」想使用麦克风")
        case .photos: String(localized: "「\(app.name)」想把图片存到你的相册")
        case .music: String(localized: "「\(app.name)」想使用你的音乐资料库和 Apple Music")
        case .background: String(localized: "「\(app.name)」想在后台运行")
        }
    }

    /// iOS says no for the whole app (Settings, or Screen Time): allowing it here is not enough.
    /// Not asked yet is not a no: the first call asks.
    var refusedByIOS: Bool {
        switch self {
        case .location: [.denied, .restricted].contains(CLLocationManager().authorizationStatus)
        case .calendar: [.denied, .restricted].contains(EKEventStore.authorizationStatus(for: .event))
        case .camera: [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .video))
        case .microphone: dshRecordPermission() == .denied
        case .photos: [.denied, .restricted].contains(PHPhotoLibrary.authorizationStatus(for: .addOnly))
        case .music: [.denied, .restricted].contains(MPMediaLibrary.authorizationStatus())
        case .background: false
        }
    }

    /// What allowing it lets the app do, said by the app, not by the app's author.
    var effect: String {
        switch self {
        case .location: String(localized: "允许后，它每次用到时可以取一次你现在的位置，不会持续跟踪。")
        case .calendar: String(localized: "允许后，它可以读取你日历里的日程，包括标题、时间、地点和备注。")
        case .camera: String(localized: "允许后，它可以在页面里打开相机，看到相机拍到的画面。")
        case .microphone: String(localized: "允许后，它可以在页面里打开麦克风，听到并录下你说的话。")
        case .photos: String(localized: "允许后，它可以把图片和视频存进你的相册，但看不到相册里原有的照片。")
        case .music: String(localized: "允许后，它可以查看你资料库里的歌和歌单、正在播放什么，在 Apple Music 里搜歌，并在「音乐」App 里播放和切歌。")
        case .background: String(localized: "允许后，关掉页面它也会接着运行，可以联网、读写自己的数据、用你允许过的能力，直到你在「活动」里停掉它。它运行时 Fish Pocket 会在后台保持运行，更耗电。")
        }
    }
}

/// What the user answered, per app and capability, in the app's own data folder.
@MainActor
final class MiniAppGrants: ObservableObject  {
    static let shared = MiniAppGrants()

    enum Answer: String, Codable { case allowed, denied }

    @Published private(set) var answers: [String: [String: Answer]]
    private static let file = EnginePaths.data.appending(path: "mini-app-grants.json")

    private init() {
        answers = (try? Data(contentsOf: Self.file)).flatMap { try? JSONDecoder().decode([String: [String: Answer]].self, from: $0) } ?? [:]
    }

    func answer(_ appId: String, _ permission: MiniAppPermission) -> Answer? { answers[appId]?[permission.rawValue] }

    func set(_ appId: String, _ permission: MiniAppPermission, _ answer: Answer?) {
        answers[appId, default: [:]][permission.rawValue] = answer
        if answers[appId]?.isEmpty == true { answers[appId] = nil }
        save()
        if permission == .background, answer != .allowed { MiniAppBackground.shared.stop(appId) }
    }

    func forget(_ appId: String) {
        guard answers[appId] != nil else { return }
        answers[appId] = nil
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(answers) else { return }
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.file, options: .atomic)
    }
}

/// One question the card puts to the user; answered once.
@MainActor
final class MiniAppPermissionAsk: Identifiable {
    let id = UUID()
    let app: MiniApp
    let permission: MiniAppPermission
    private var reply: ((Bool?) -> Void)?

    init(app: MiniApp, permission: MiniAppPermission, reply: @escaping (Bool?) -> Void) {
        self.app = app
        self.permission = permission
        self.reply = reply
    }

    /// true/false: the user chose; nil: the card went away unanswered (asked again next time).
    func answer(_ allowed: Bool?) {
        reply?(allowed)
        reply = nil
    }
}

/// The phone's capabilities, for a Mini App the user has open (`MiniAppBridge`). The capabilities
/// themselves are the ones the agent uses (native/ios-native), reached through the app's own entry,
/// which records the app as the source of each use.
@MainActor
enum MiniAppNative {
    static func source(_ app: MiniApp) -> String { "Mini App · \(app.name)" }

    static func call(_ method: String, _ args: JSON, app: MiniApp, page: MiniAppPage?) async throws -> JSON {
        switch method {
        case "location.getCurrent":
            try await authorize(.location, app: app, page: page)
            let accuracy = args["accuracy"].string == "precise" ? "precise" : "approximate"
            let result = try await invoke("location", "current", ["accuracy": accuracy], app: app)
            return [
                "latitude": .number(result["latitude"] as? Double ?? 0),
                "longitude": .number(result["longitude"] as? Double ?? 0),
                "accuracy": .number(result["accuracyMeters"] as? Double ?? 0),
                "altitude": .number(result["altitudeMeters"] as? Double ?? 0),
                "timestamp": .number(((result["at"] as? Double ?? Date().timeIntervalSince1970) * 1000).rounded()),
            ]
        case "location.reverse":
            // No card: naming a point the page already has says nothing new about the user.
            guard let latitude = args["latitude"].double, let longitude = args["longitude"].double else {
                throw MiniAppSDKError("invalid-argument", "reverse needs 'latitude' and 'longitude' as numbers.")
            }
            let result = try await invoke("location", "reverse", ["latitude": latitude, "longitude": longitude], app: app)
            // The geocoder's best guess; a page shows one name.
            guard let place = (result["places"] as? [[String: Any]])?.first else { return .null }
            var named: [String: JSON] = [:]
            for key in ["name", "thoroughfare", "subLocality", "locality", "administrativeArea", "country", "postalCode"] {
                if let value = place[key] as? String, !value.isEmpty { named[key] = .string(value) }
            }
            return .object(named)
        case "calendar.getEvents":
            guard let from = args["from"].double, let to = args["to"].double, to > from else {
                throw MiniAppSDKError("invalid-argument", "getEvents needs 'from' before 'to'.")
            }
            try await authorize(.calendar, app: app, page: page)
            let result = try await invoke("calendar", "list", ["from": from, "to": to], app: app)
            let events = result["events"] as? [[String: Any]] ?? []
            let data = try JSONSerialization.data(withJSONObject: events)
            return try JSON.parse(data)
        case "calendar.addEvent":
            return try await addEvent(args, app: app)
        case "camera.scanCode":
            guard MiniAppSDK.scannerAvailable else { throw MiniAppSDKError("unavailable", "This device cannot scan codes.") }
            // No card: the user sees the scanner and decides there. iOS's own camera question
            // still comes first, or the scanner opens on a camera it may not use and shows nothing.
            try await systemPermission(.camera)
            guard DataScannerViewController.isAvailable else {
                throw MiniAppSDKError("unavailable", "The camera is restricted on this device.")
            }
            guard let found = try await MiniAppScanner.scan(from: page?.webView) else { return .null }
            return ["text": .string(found.text), "format": .string(found.format)]
        case "photos.save":
            return try await save(args, app: app, page: page)
        case "vibrate.short":
            let style: UIImpactFeedbackGenerator.FeedbackStyle
            switch args["style"].string ?? "medium" {
            case "light": style = .light
            case "medium": style = .medium
            case "heavy": style = .heavy
            default: throw MiniAppSDKError("invalid-argument", "The style is 'light', 'medium' or 'heavy'.")
            }
            UIImpactFeedbackGenerator(style: style).impactOccurred()
            return .null
        case "vibrate.long":
            AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
            return .null
        case "screen.keepOn":
            guard let page else { throw MiniAppSDKError("unavailable", "The app is not on screen.") }
            page.keepScreenOn(args["on"].bool ?? true)
            return .null
        case _ where method.hasPrefix("music."):
            return try await music(method, args, app: app, page: page)
        case _ where method.hasPrefix("weather."):
            return try await weather(method, args, app: app)
        default:
            throw MiniAppSDKError("unsupported", "fishpocket.\(method) is not in this version of Fish Pocket.")
        }
    }

    /// The user's say for this app, asked on the card the first time, then iOS's when it has
    /// not been asked yet. A Mini App is the one place the system's dialog follows a call: the
    /// user is looking at the app, and the card just named it.
    static func authorize(_ permission: MiniAppPermission, app: MiniApp, page: MiniAppPage?) async throws {
        switch MiniAppGrants.shared.answer(app.id, permission) {
        case .denied:
            throw MiniAppSDKError("denied", "The user did not allow this app to use \(permission.rawValue).")
        case .allowed:
            break
        case nil:
            guard let page else { throw MiniAppSDKError("unavailable", "Nothing to ask the user on.") }
            let allowed: Bool? = await withCheckedContinuation { continuation in
                page.ask = MiniAppPermissionAsk(app: app, permission: permission) { continuation.resume(returning: $0) }
            }
            guard let allowed else { throw MiniAppSDKError("denied", "The user closed the request.") }
            MiniAppGrants.shared.set(app.id, permission, allowed ? .allowed : .denied)
            guard allowed else { throw MiniAppSDKError("denied", "The user did not allow this app to use \(permission.rawValue).") }
        }
        try await systemPermission(permission)
    }

    private static func systemPermission(_ permission: MiniAppPermission) async throws {
        let refused = MiniAppSDKError("denied", "Fish Pocket is not allowed to use \(permission.rawValue) in the iOS Settings.")
        switch permission {
        case .location:
            switch CLLocationManager().authorizationStatus {
            case .authorizedAlways, .authorizedWhenInUse: return
            case .notDetermined: guard await LocationQuestion.ask() else { throw refused }
            default: throw refused
            }
        case .calendar:
            switch EKEventStore.authorizationStatus(for: .event) {
            case .fullAccess: return
            // Add-only, left by an earlier `addEvent`: iOS asks again, to let it read.
            case .notDetermined, .writeOnly: guard await request("calendar") else { throw refused }
            default: throw refused
            }
        case .camera:
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: return
            case .notDetermined: guard await AVCaptureDevice.requestAccess(for: .video) else { throw refused }
            default: throw refused
            }
        case .microphone:
            switch dshRecordPermission() {
            case .granted: return
            case .undetermined: guard await dshRequestRecordPermission() else { throw refused }
            default: throw refused
            }
        case .photos:
            // Add-only: saving needs no look at the photos already there.
            switch PHPhotoLibrary.authorizationStatus(for: .addOnly) {
            case .authorized, .limited: return
            case .notDetermined: guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else { throw refused }
            default: throw refused
            }
        case .background:
            return
        case .music:
            // One switch for the library and Apple Music (Media & Apple Music).
            switch MPMediaLibrary.authorizationStatus() {
            case .authorized: return
            case .notDetermined: guard await request("music") else { throw refused }
            default: throw refused
            }
        }
    }

    /// iOS's dialog for `permission`: whether the user allowed it. A no comes with iOS's reason,
    /// which is still a no.
    private static func request(_ permission: String) async -> Bool {
        await withCheckedContinuation { continuation in
            DshNativeRequestPermission(permission) { granted, _ in continuation.resume(returning: granted) }
        }
    }

    /// The system's event editor, filled in: the user adds it or cancels, so no card. Refused when
    /// the user set the calendar to read-only under 本机能力, as the agent is.
    private static func addEvent(_ args: JSON, app: MiniApp) async throws -> JSON {
        guard let title = args["title"].string, let start = args["start"].double else {
            throw MiniAppSDKError("invalid-argument", "An event needs a title and a start.")
        }
        guard DshNativeWritePolicyFor("calendar") != .blocked else {
            throw MiniAppSDKError("denied", "The user does not let anything add to the calendar.")
        }
        // The editor needs leave to add events, nothing more.
        if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
            guard await dshRequestEventWriteAccess() else {
                throw MiniAppSDKError("denied", "Fish Pocket is not allowed to add events in the iOS Settings.")
            }
        }
        var event: [String: Any] = ["title": title, "start": start, "editor": true]
        if let end = args["end"].double { event["end"] = end }
        if let allDay = args["allDay"].bool { event["allDay"] = allDay }
        if let location = args["location"].string { event["location"] = location }
        if let notes = args["notes"].string { event["notes"] = notes }
        let result = try await invoke("calendar", "create", event, app: app)
        guard result["saved"] as? Bool == true else { return .null }
        return ["id": .string(result["id"] as? String ?? "")]
    }

    static func invoke(_ capability: String, _ op: String, _ args: [String: Any], app: MiniApp) async throws -> [String: Any] {
        try await withCheckedThrowingContinuation { continuation in
            DshNativeInvokeFromApp(capability, op, args, source(app)) { result, error in
                if let error { continuation.resume(throwing: MiniAppSDKError("failed", error)) }
                else { continuation.resume(returning: (result as? [String: Any]) ?? [:]) }
            }
        }
    }

    /// The page's own camera or microphone (`getUserMedia`), after the card for each. Recorded as
    /// a use. Not the microphone during a voice call: the call is listening, and its echo canceller
    /// works on the microphone as it alone set it up.
    static func allowCapture(_ permissions: [MiniAppPermission], app: MiniApp, page: MiniAppPage?) async -> Bool {
        if permissions.contains(.microphone), CallCenter.shared.active { return false }
        do {
            for permission in permissions {
                try await authorize(permission, app: app, page: page)
            }
            for permission in permissions {
                DshNativeAuditRecordFromApp(permission.rawValue, "feed", source(app), "")
            }
            return true
        } catch {
            return false
        }
    }

    /// The most `photos.save` takes at once: it crosses from the page as text.
    private static let saveLimit = 50 * 1024 * 1024

    /// A picture or a video into the photo library, after the card and iOS's add-only question,
    /// and the user's write policy for photos under 本机能力, as the agent's saves are.
    private static func save(_ args: JSON, app: MiniApp, page: MiniAppPage?) async throws -> JSON {
        guard let encoded = args["data"].string, let data = Data(base64Encoded: encoded), !data.isEmpty else {
            throw MiniAppSDKError("invalid-argument", "There is nothing to save.")
        }
        guard data.count <= saveLimit else {
            throw MiniAppSDKError("too-large", "At most 50 MB can be saved at a time.")
        }
        let type = args["type"].string ?? ""
        let video = type.hasPrefix("video/")
        if !video {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
                throw MiniAppSDKError("invalid-argument", "Only pictures and videos can be saved; draw an SVG onto a canvas first.")
            }
        }
        try await authorize(.photos, app: app, page: page)
        let summary = "\(type.isEmpty ? "image" : type) · \(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))"
        let go: Bool = try await withCheckedThrowingContinuation { continuation in
            DshNativeConfirmWrite("photos", "save", summary, false) { ok, error in
                if let error { continuation.resume(throwing: MiniAppSDKError("denied", error)) }
                else { continuation.resume(returning: ok) }
            }
        }
        guard go else { return .null }
        var file: URL?
        if video {
            let ext = UTType(mimeType: type)?.preferredFilenameExtension ?? "mp4"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("miniapp-\(UUID().uuidString).\(ext)")
            try data.write(to: url)
            file = url
        }
        defer { if let file { try? FileManager.default.removeItem(at: file) } }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                if let file { request.addResource(with: .video, fileURL: file, options: nil) }
                else { request.addResource(with: .photo, data: data, options: nil) }
            }
        } catch {
            throw MiniAppSDKError("failed", "The photo library did not take it: \(error.localizedDescription)")
        }
        DshNativeAuditRecordFromApp("photos", "save", source(app), summary)
        return ["saved": true]
    }
}

/// The card: which app, what it wants, what that lets it do, and the app's own reason, marked as
/// the app's. Allowing it, or not, is kept for that app until changed under ··· → 权限.
struct MiniAppPermissionCard: View {
    let ask: MiniAppPermissionAsk
    let done: () -> Void

    var body: some View {
        PinnedActionsSheet(behindUsable: false) {
            VStack(spacing: 16) {
                ZStack(alignment: .bottomTrailing) {
                    MiniAppIcon(ask.app, size: 64)
                    Image(systemName: ask.permission.symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.onInk)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Palette.ink))
                        .overlay(Circle().stroke(Palette.background, lineWidth: 2))
                        .offset(x: 6, y: 6)
                }
                Text(ask.permission.question(ask.app))
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text(ask.permission.effect)
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
                if let reason = ask.app.permissions[ask.permission.rawValue], !reason.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("应用的说明").font(.footnote.weight(.semibold)).foregroundStyle(Palette.secondary)
                        Text(verbatim: reason).font(.subheadline)
                        Text("这段话是应用自己写的，Fish Pocket 无法确认是否属实。")
                            .font(.caption)
                            .foregroundStyle(Palette.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Palette.field, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(EdgeInsets(top: 32, leading: 22, bottom: 8, trailing: 22))
        } actions: {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Button("miniapp.deny") { Haptics.tap(); answer(false) }.buttonStyle(.capsule(.secondary))
                    Button("允许") { Haptics.success(); answer(true) }.buttonStyle(.capsule())
                }
                Text("以后可以在应用的「···」→「权限」里更改。")
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
            }
            .padding(EdgeInsets(top: 10, leading: 22, bottom: 22, trailing: 22))
        }
        .onDisappear { ask.answer(nil) }
    }

    private func answer(_ allowed: Bool) {
        ask.answer(allowed)
        done()
    }
}

/// An app's capabilities: each it declared, with its reason and what the user said. Under the
/// app's ··· menu, and from 本机能力.
struct MiniAppPermissionsView: View {
    let app: MiniApp
    private var grants: MiniAppGrants { .shared }
    @Environment(\.scenePhase) private var scenePhase
    /// Read again on coming back from Settings: iOS says nothing when its answer changes there.
    @State private var refused: Set<MiniAppPermission> = []

    private var declared: [MiniAppPermission] { MiniAppPermission.allCases.filter { app.permissions[$0.rawValue] != nil } }

    var body: some View {
        List {
            if declared.isEmpty {
                Section {
                    Text("这个 Mini App 没有声明需要你允许的能力。")
                        .foregroundStyle(Palette.secondary)
                }
                .groupedRow()
            } else {
                Section {
                    ForEach(declared) { permission in
                        let answer = grants.answer(app.id, permission)
                        // Laid out as 本机能力's rows: the allowed ones on a solid tile.
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: permission.symbol)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(answer == .allowed ? Palette.onInk : Palette.secondary)
                                .frame(width: 30, height: 30)
                                .background(answer == .allowed ? Palette.ink : Palette.control, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(permission.title).foregroundStyle(Palette.ink)
                                if let reason = app.permissions[permission.rawValue], !reason.isEmpty {
                                    Text(verbatim: reason)
                                        .font(.footnote)
                                        .foregroundStyle(Palette.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                if answer == nil {
                                    Text("还没问过").font(.footnote).foregroundStyle(Palette.secondary)
                                } else if answer == .allowed, refused.contains(permission) {
                                    // Allowed here, but iOS has the last word: the app still gets a no.
                                    Button {
                                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                                    } label: {
                                        Text("iOS「设置」里没有打开，应用还用不了。去设置 ›")
                                            .font(.footnote)
                                            .foregroundStyle(Palette.spot)
                                            .multilineTextAlignment(.leading)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            Spacer(minLength: 8)
                            Toggle(permission.title, isOn: Binding(
                                get: { answer == .allowed },
                                set: { grants.set(app.id, permission, $0 ? .allowed : .denied) }
                            ))
                            .labelsHidden()
                        }
                        .padding(.vertical, 4)
                        .accessibilityElement(children: .combine)
                    }
                } footer: {
                    Text("说明是应用自己写的。关掉以后，应用再用到时直接失败，不会再问你。iOS 自己的授权在系统「设置」里。")
                }
                .groupedRow()
            }
            Section {
                Text("扫码、添加日程和拍照选图不需要在这里允许：它们会打开系统或 Fish Pocket 自己的界面，由你当场操作。")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
            }
            .groupedRow()
        }
        .navigationTitle("miniapp.permissions")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: readIOS)
        .dshOnChangeValue(of: scenePhase) { phase in if phase == .active { readIOS() } }
    }

    private func readIOS() {
        refused = Set(declared.filter(\.refusedByIOS))
    }
}

/// 本机能力's list of Mini Apps the user answered for.
struct MiniAppGrantsSection: View {
    private var grants: MiniAppGrants { .shared }

    var body: some View {
        let apps = grants.answers.keys.sorted().compactMap { id in MiniAppStore.shared.app(id) }
        if !apps.isEmpty {
            Section {
                ForEach(apps) { app in
                    NavigationLink { MiniAppPermissionsView(app: app) } label: {
                        HStack(spacing: 12) {
                            MiniAppIcon(app, size: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: app.name)
                                Text(summary(app)).font(.footnote).foregroundStyle(Palette.secondary)
                            }
                        }
                    }
                }
            } header: {
                Text("Mini Apps")
            } footer: {
                Text("Mini App 要用这些能力，先要你在它自己的卡片上允许，和智能体分开算。")
            }
            .groupedRow()
        }
    }

    private func summary(_ app: MiniApp) -> String {
        let allowed = MiniAppPermission.allCases.filter { grants.answer(app.id, $0) == .allowed }.map(\.title)
        return allowed.isEmpty ? String(localized: "都没有允许") : String(localized: "已允许：\(allowed.formatted(.list(type: .and)))")
    }
}

/// `camera.scanCode`: the app's scanner over the page; the user points it at a code or closes it.
@MainActor
enum MiniAppScanner {
    struct Found {
        let text: String
        let format: String
    }

    /// The code read, `nil` when the user closes the scanner; it throws when the camera does not
    /// start or stops on its own, rather than leaving the user an empty page.
    static func scan(from view: UIView?) async throws -> Found? {
        guard let presenter = topController(from: view) else { return nil }
        return try await withCheckedThrowingContinuation { continuation in
            let controller = ScannerController { continuation.resume(with: $0) }
            let navigation = UINavigationController(rootViewController: controller)
            navigation.modalPresentationStyle = .fullScreen
            presenter.present(navigation, animated: true)
        }
    }

    private static func topController(from view: UIView?) -> UIViewController? {
        var controller = view?.window?.rootViewController
        while let presented = controller?.presentedViewController, !presented.isBeingDismissed { controller = presented }
        return controller
    }

    private final class ScannerController: UIViewController, DataScannerViewControllerDelegate {
        private var finish: ((Result<Found?, Error>) -> Void)?
        private let scanner = DataScannerViewController(recognizedDataTypes: [.barcode()], qualityLevel: .balanced,
                                                        isHighlightingEnabled: true)

        init(finish: @escaping (Result<Found?, Error>) -> Void) {
            self.finish = finish
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func viewDidLoad() {
            super.viewDidLoad()
            title = String(localized: "扫码")
            navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.end(.success(nil)) })
            addChild(scanner)
            scanner.view.frame = view.bounds
            scanner.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(scanner.view)
            scanner.didMove(toParent: self)
            scanner.delegate = self
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            do {
                try scanner.startScanning()
            } catch {
                end(.failure(MiniAppSDKError("unavailable", "The camera did not start: \(error.localizedDescription)")))
            }
        }

        /// The camera went away mid-scan (another app took it, or access was turned off).
        func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            end(.failure(MiniAppSDKError("unavailable", "The camera stopped: \(error.localizedDescription)")))
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let code) = item, let text = code.payloadStringValue {
                    Haptics.success()
                    let symbology = code.observation.symbology.rawValue
                    let format = symbology.hasPrefix("VNBarcodeSymbology") ? String(symbology.dropFirst("VNBarcodeSymbology".count)) : symbology
                    end(.success(Found(text: text, format: format.lowercased())))
                    return
                }
            }
        }

        private func end(_ result: Result<Found?, Error>) {
            guard let finish else { return }
            self.finish = nil
            scanner.stopScanning()
            dismiss(animated: true) { finish(result) }
        }
    }
}

/// iOS's location dialog, waiting for the user's answer. The native grant path returns as soon as
/// the dialog is up, for the 本机能力 page that reads the status again when the app comes back;
/// a Mini App's call has to wait for the answer.
@MainActor
private final class LocationQuestion: NSObject, CLLocationManagerDelegate {
    /// The questions on screen, kept until answered: the manager holds its delegate weakly.
    private static var open: Set<LocationQuestion> = []
    private let manager = CLLocationManager()
    private var answer: CheckedContinuation<Bool, Never>?

    static func ask() async -> Bool {
        let question = LocationQuestion()
        open.insert(question)
        return await withCheckedContinuation { continuation in
            question.answer = continuation
            question.manager.delegate = question
            question.manager.requestWhenInUseAuthorization()
        }
    }

    // Also called once the delegate is set, with the status as it is: not answered yet.
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        guard status != .notDetermined else { return }
        Task { @MainActor in
            answer?.resume(returning: status == .authorizedWhenInUse || status == .authorizedAlways)
            answer = nil
            Self.open.remove(self)
        }
    }
}
