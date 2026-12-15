import Foundation

/// Where the chat mode's conversations live (`ChatModeSwitch`): a folder of their own, listed as
/// 「聊天」 apart from the user's workspaces, which the chat mode does not show. A conversation goes
/// there when its first message is sent, not when the mode is switched: the new-conversation page
/// may flip between Agent and 聊天 any number of times, and only the draft that is sent becomes a
/// conversation, made (or a blank one there reused) in that folder and sent from it.
///
/// Showing a conversation of this folder does not make it the current workspace (`MainView`), so
/// 新会话 keeps opening where the user works.
@MainActor
enum ChatWorkspace {
    nonisolated static let enginePath = "/home/dsh/chat"

    static func isIt(_ workspace: Workspace?) -> Bool { workspace?.path == enginePath }

    /// A send is under way: a second tap waits for it.
    private static var carrying = false

    /// Send the chat-mode draft of `model`'s blank conversation from the 「聊天」 folder. Its input
    /// keeps the draft until a conversation there is made: a failure leaves it to send again.
    /// `clearField` empties the text view as the draft leaves (`ComposerModel.submit`).
    static func send(from model: SessionModel, app: AppModel, clearField: @escaping @MainActor () -> Void) async {
        guard !carrying, !model.composer.isEmpty else { return }
        carrying = true
        defer { carrying = false }
        let workspace: Workspace
        do {
            workspace = try await find(in: app)
            // Made now, so a failure is said here with the draft still in place; the request below
            // is handed the same blank conversation back (`createSession`).
            _ = try await app.createSession(in: workspace, agentPreset: AgentPresetCatalog.chat)
        } catch {
            app.showToast(String(localized: "新建会话失败：\(error.localizedDescription)"), tone: .warning, duration: 6)
            return
        }
        guard let draft = model.composer.carryOut(model: model.modelSelection) else { return }
        clearField()
        // The page left stays blank on the chat mode: the next new conversation in the chat mode
        // there is handed it back (`createSession`).
        app.newSessionRequest = NewSessionRequest(workspaceId: workspace.id, agentPreset: AgentPresetCatalog.chat, carried: draft)
    }

    /// The workspace, made the first time a chat is sent.
    private static func find(in app: AppModel) async throws -> Workspace {
        if let known = app.allWorkspaces.first(where: { $0.path == enginePath }) { return known }
        try FileManager.default.createDirectory(at: EnginePaths.real(enginePath), withIntermediateDirectories: true)
        let value = try await app.client.call("workspace/create", ["request": ["path": .string(enginePath)]])
        let made = Workspace(value["workspace"])
        guard !made.id.isEmpty else {
            throw EngineError(code: "workspace/create", message: String(localized: "引擎正忙，没有及时回应"), detail: .null)
        }
        // The new conversation is asked for by id: it waits for the list to have the workspace.
        let deadline = ContinuousClock.now + .seconds(5)
        while !app.allWorkspaces.contains(where: { $0.id == made.id }), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        return app.allWorkspaces.first { $0.id == made.id } ?? made
    }

    /// The model and thinking level the draft was to go with, for the conversation it goes from: in
    /// that session alone (`ios-host`'s route), not as the default new conversations start on, which
    /// `session/selectModel` would change. Best effort: without it the chat mode's own level holds.
    static func choose(_ selection: (provider: String, model: String, effort: String?), for session: String, app: AppModel) async {
        var body: [String: Any] = ["sessionId": session, "model": "\(selection.provider)/\(selection.model)"]
        if let effort = selection.effort { body["effort"] = effort }
        let client = app.client
        var request = client.request(client.origin.appendingPathComponent("api/ios-host/session-model"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 30
        _ = try? await client.session.data(for: request)
    }
}
