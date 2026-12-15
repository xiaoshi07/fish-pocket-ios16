import Foundation

/// Which edition this build is: `DSH_EDITION` in `app/project.yml`, read from Info.plist.
///
/// Of the model and image services the app lists on its own screens, the mainland China edition lists
/// only those in mainland China; a service the user sets up with an address of their own is not
/// limited. Only these screens leave the others out: what the web UI, a plugin or the agent sets up is
/// the user's, and so is what was set up before an update: it is kept and still works, only the
/// screens to set it up again are gone. A build that names no edition is the mainland one.
enum Edition: String {
    case mainland = "cn"
    case global

    static let current: Edition = {
        let raw = (Bundle.main.object(forInfoDictionaryKey: "DshEdition") as? String)?.trimmingCharacters(in: .whitespaces)
        return raw.flatMap(Edition.init(rawValue:)) ?? .mainland
    }()

    static var isMainland: Bool { current == .mainland }

    /// pi-ai catalog providers the mainland edition offers: a mainland China company's own service, its
    /// mainland endpoint or, for kimi-coding, xiaomi and ant-ling, the one endpoint the company serves
    /// everyone from. engine/test/edition.test.mjs checks each is still in the catalog at that address.
    static let mainlandModelProviders: Set<String> = [
        "ant-ling",
        "deepseek",
        "kimi-coding",
        "minimax-cn",
        "moonshotai-cn",
        "qwen-token-plan-cn",
        "qwen-token-plan-individual-cn",
        "xiaomi",
        "xiaomi-token-plan-cn",
        "zai-coding-cn",
    ]

    /// What the screens call a pi-ai catalog provider, by its id: the company and the service, so a
    /// mainland one reads as one (the catalog's own names are English, and some of its ids are all
    /// the screens had). Both editions use it; an id not here keeps the catalog's name.
    static func providerName(_ id: String) -> String? {
        switch id {
        case "ant-ling": String(localized: "蚂蚁百灵")
        case "deepseek": String(localized: "DeepSeek 深度求索")
        case "kimi-coding": String(localized: "Kimi 编程（月之暗面）")
        case "minimax-cn": String(localized: "MiniMax 稀宇科技")
        case "moonshotai-cn": String(localized: "Kimi（月之暗面）")
        case "qwen-token-plan-cn": String(localized: "通义千问 Token Plan（阿里云百炼）")
        case "qwen-token-plan-individual-cn": String(localized: "通义千问 Token Plan 个人版（阿里云百炼）")
        case "xiaomi": String(localized: "小米 MiMo")
        case "xiaomi-token-plan-cn": String(localized: "小米 MiMo Token Plan")
        case "zai-coding-cn": String(localized: "智谱 GLM 编程套餐")
        default: nil
        }
    }

    /// Whether the generic settings form of `ns` is shown (全部设置, a plugin's page). The mainland
    /// edition leaves out the two whose schemas list every model and image service the plugins know:
    /// those services have pages of their own that list this edition's.
    static func showsForm(_ ns: String) -> Bool {
        !(isMainland && ["llm-pi-ai", "image-gen"].contains(ns))
    }

    /// Whether this build offers an entry of the 模型 page's directory (`llm/listConfigurableProviders`).
    /// Only pi-ai's catalog routes are held; a route the user declared (`declared`) is theirs, and
    /// routes other plugins bring (their own namespaces) are theirs to answer for.
    static func offers(_ entry: JSON) -> Bool {
        guard isMainland, entry["settingsNs"].string == "llm-pi-ai", entry["declared"].bool != true else { return true }
        return mainlandModelProviders.contains(entry["provider"].string ?? "")
    }
}

extension Edition {
    /// The image plugin's own default service is Google, which the mainland edition does not list. Never
    /// set (nothing in the stored `user` section) and with no key saved for it, as on a new install, the
    /// default becomes Seedream, so the settings page and the agent use the same listed service. A
    /// default the user set, or the plugin's own with a key of theirs, is theirs and stays.
    @MainActor static func settleImageDefault(_ mirror: SettingsMirror) async {
        guard isMainland, mirror.writable, mirror.serves(ImageGenModel.namespace),
              let namespace = mirror.namespace(ImageGenModel.namespace),
              namespace["user"]["provider"].isNull,
              let current = ImageGenProvider(rawValue: namespace["value"]["provider"].string ?? ""), !current.inMainlandEdition,
              let ref = current.credentialRef,
              let keys = try? await mirror.describeCredentials([ref]),
              keys[ref]?["configured"].bool != true else { return }
        _ = try? await mirror.mutate(ImageGenModel.namespace, [.set(["provider"], .string(ImageGenProvider.seedream.rawValue))],
                                     expectedRevision: namespace["revision"].int)
    }

    /// Seedream on the user's own key draws its 「AI 生成」 mark unless told not to, and the mainland
    /// edition no longer offers not to. A choice made before is turned back once, here; what the web UI
    /// or the agent sets later is the user's, as above.
    @MainActor static func settleImageWatermark(_ mirror: SettingsMirror) async {
        let settled = "edition.seedreamWatermarkSettled"
        guard isMainland, !UserDefaults.standard.bool(forKey: settled), mirror.writable,
              mirror.serves(ImageGenModel.namespace), let namespace = mirror.namespace(ImageGenModel.namespace) else { return }
        if namespace["value"]["seedreamWatermark"].bool == false {
            guard (try? await mirror.mutate(ImageGenModel.namespace, [.set(["seedreamWatermark"], .bool(true))],
                                            expectedRevision: namespace["revision"].int)) != nil else { return }
        }
        UserDefaults.standard.set(true, forKey: settled)
    }
}
