import Foundation

/// `deskpet.*` 的实现：Agent 用 `desk-pet` 命令（`engine/runtime/desk-pet.mjs`）看有哪些桌宠、
/// 加一只它写的 KuroCat 皮肤、换上某一只。怎么写皮肤由 `engine/skills/desk-pet` 告诉它，
/// App 只负责检查、保存和显示。`caps_deskpet.m` 只是转发壳。
@objc final class DeskPetAgent: NSObject, DshDeskPetProviding {
    @objc static let shared = DeskPetAgent()

    private override init() { super.init() }

    /// 启动时登记，和通话挨着，在引擎起来之前。
    @objc static func install() {
        DshDeskPetSetProvider(shared)
    }

    /// 「用 AI 创建」新开会话时放进输入框的话，用户接着写想要什么样的。
    static var draft: String { String(localized: "帮我做一只桌宠：") }

    /// KuroCat 的格式说明给皮肤文件定的上限。
    private static let maxSkinBytes = 2 << 20

    func performDeskPetOperation(_ op: String, arguments args: [String: Any],
                                 completion done: @escaping ([String: Any]?, String?) -> Void) {
        Task { @MainActor in
            do {
                done(try await Self.perform(op, args), nil)
            } catch let failure as DeskPetCheckFailure {
                done(nil, "the app cannot draw this skin: \(failure.reason). Nothing was added; fix the file and run add again.")
            } catch let error as Failure {
                done(nil, error.message)
            } catch {
                done(nil, error.localizedDescription)
            }
        }
    }

    private struct Failure: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    @MainActor
    private static func perform(_ op: String, _ args: [String: Any]) async throws -> [String: Any] {
        let library = DeskPetLibrary.shared
        let session = args["session"] as? String
        switch op {
        case "list":
            let selected = UserDefaults.standard.string(forKey: PetDefaults.style) ?? PetDefaults.initialStyle
            let current = DeskPetStyle(id: selected, library: library)?.id ?? PetDefaults.initialStyle
            var pets: [[String: Any]] = [[
                "id": builtInID, "name": "KuroCat", "kind": "builtin", "inUse": current == PetDefaults.initialStyle,
            ]]
            for pet in library.pets {
                var entry: [String: Any] = [
                    "id": shortID(pet), "name": pet.name, "kind": kind(of: pet), "inUse": current == pet.id.uuidString,
                ]
                if let origin = pet.creation, origin.sessionId == session { entry["thisConversation"] = true }
                pets.append(entry)
            }
            var keyboard: [String: Any] = ["kind": "default"]
            if let theme = library.keyboard {
                keyboard = ["name": theme.title, "kind": theme.creation != nil ? "agent" : "workshop"]
                if let origin = theme.creation, origin.sessionId == session { keyboard["thisConversation"] = true }
            }
            return ["enabled": PetDefaults.isEnabled, "pets": pets, "keyboard": keyboard]

        case "add":
            guard let skin = args["skin"] as? String, !skin.isEmpty else { throw Failure("add needs the skin file's text") }
            guard skin.utf8.count <= maxSkinBytes else { throw Failure("the skin is over 2 MB; make the decorations and textures smaller") }
            guard let session else { throw Failure("add needs a conversation") }
            var replacing: StoredDeskPet?
            if let target = args["replace"] as? String {
                guard case .custom(let pet) = try find(target) else { throw Failure("the built-in KuroCat cannot be replaced; add a new pet instead") }
                guard pet.creation != nil else {
                    throw Failure("\(shortID(pet)) (\(pet.name)) was not made in a conversation, so it is the user's; add a new pet instead of replacing it")
                }
                replacing = pet
            }
            let pet = try await library.addAgentSkin(skin, origin: .init(sessionId: session), replacing: replacing)
            announce(pet, replaced: replacing != nil)
            return ["id": shortID(pet), "name": pet.name, "replaced": replacing != nil]

        case "use":
            guard let target = args["id"] as? String else { throw Failure("use needs a pet id from list") }
            let style = try find(target)
            UserDefaults.standard.set(style.id, forKey: PetDefaults.style)
            UserDefaults.standard.set(true, forKey: PetDefaults.enabled)
            switch style {
            case .kuroCat: return ["id": builtInID, "name": "KuroCat"]
            case .custom(let pet): return ["id": shortID(pet), "name": pet.name]
            }

        case "keyboard":
            // The app keeps one keyboard theme, so this switches to it at once; the notice can undo.
            if args["default"] as? Bool == true {
                try switchKeyboard(to: nil)
                return ["default": true]
            }
            guard let text = args["keyboard"] as? String, !text.isEmpty else { throw Failure("keyboard needs the keyboard file's text") }
            guard text.utf8.count <= KuroWorkshop.Kind.keyboard.limit else { throw Failure("the keyboard file is over 64 KB; it only needs its colors") }
            guard let session else { throw Failure("keyboard needs a conversation") }
            if let problem = WorkshopKeyboard.problem(in: text) {
                throw Failure("the app cannot use this keyboard: \(problem). The keyboard was not changed; fix the file and run desk-pet keyboard again.")
            }
            let theme = WorkshopKeyboard(agentFile: text, creation: .init(sessionId: session))
            try switchKeyboard(to: theme)
            return ["name": theme.title]

        default:
            throw Failure("unknown operation \(op)")
        }
    }

    private static let builtInID = "kurocat"

    /// 前 8 位就够在一个人的几只桌宠里分清，也好让 Agent 照抄。
    private static func shortID(_ pet: StoredDeskPet) -> String {
        String(pet.id.uuidString.lowercased().prefix(8))
    }

    private static func kind(of pet: StoredDeskPet) -> String {
        if pet.creation != nil { return "agent" }
        if pet.workshop != nil { return "workshop" }
        return pet.generatedSkin == true ? "skin" : "image"
    }

    @MainActor
    private static func find(_ id: String) throws -> DeskPetStyle {
        let key = id.trimmingCharacters(in: .whitespaces).lowercased()
        if key == builtInID { return .kuroCat }
        let matches = key.count >= 4 ? DeskPetLibrary.shared.pets.filter { $0.id.uuidString.lowercased().hasPrefix(key) } : []
        guard matches.count == 1, let pet = matches.first else {
            throw Failure("no desk pet has the id \(id); run desk-pet list for the ids")
        }
        return .custom(pet)
    }

    /// 换键盘和从工坊装键盘一样：桌宠是图片时换回小黑猫（键盘只画在猫的场景里），并打开桌宠。
    /// 通知里的「撤销」把键盘、桌宠和开关都换回去。
    @MainActor
    private static func switchKeyboard(to theme: WorkshopKeyboard?) throws {
        let library = DeskPetLibrary.shared
        let defaults = UserDefaults.standard
        let before = (keyboard: library.keyboard, style: defaults.string(forKey: PetDefaults.style),
                      enabled: defaults.object(forKey: PetDefaults.enabled))
        try library.selectKeyboard(theme)
        if theme != nil {
            if !PetDefaults.kuroCatSelected { defaults.set(PetDefaults.initialStyle, forKey: PetDefaults.style) }
            defaults.set(true, forKey: PetDefaults.enabled)
        }
        guard let app = EngineConnection.shared.app else { return }
        let undo = Toast.Action(label: String(localized: "撤销")) {
            try? DeskPetLibrary.shared.selectKeyboard(before.keyboard)
            UserDefaults.standard.set(before.style, forKey: PetDefaults.style)
            UserDefaults.standard.set(before.enabled, forKey: PetDefaults.enabled)
        }
        let message = theme.map { String(localized: "键盘换成了「\($0.title)」") } ?? String(localized: "键盘换回了默认的")
        app.showToast(message, tone: .success, actions: [undo], duration: 10)
    }

    /// 加好了就在 App 里说一声，带上预览和换上的按钮：用户不一定在看这段对话。
    @MainActor
    private static func announce(_ pet: StoredDeskPet, replaced: Bool) {
        guard let app = EngineConnection.shared.app else { return }
        let wearing = UserDefaults.standard.string(forKey: PetDefaults.style) == pet.id.uuidString && PetDefaults.isEnabled
        var actions: [Toast.Action] = [
            .init(label: String(localized: "预览宠物")) {
                guard let current = DeskPetLibrary.shared.pets.first(where: { $0.id == pet.id }) else { return }
                DeskPetLibrary.shared.preview = current
            },
        ]
        if !wearing {
            actions.append(.init(label: String(localized: "立即使用")) {
                guard DeskPetLibrary.shared.pets.contains(where: { $0.id == pet.id }) else { return }
                UserDefaults.standard.set(pet.id.uuidString, forKey: PetDefaults.style)
                UserDefaults.standard.set(true, forKey: PetDefaults.enabled)
            })
        }
        let message = replaced
            ? String(localized: "桌宠「\(pet.name)」已更新")
            : String(localized: "新桌宠「\(pet.name)」已加入")
        app.showToast(message, tone: .success, actions: actions, duration: 10)
    }
}
