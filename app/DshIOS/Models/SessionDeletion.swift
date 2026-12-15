import SwiftUI

/// Deleting conversations for good. DSH only archives; the deleting is done by a builtin
/// third-party plugin, @xrn1997/dsh-session-delete (pinned in `engine/plugins/ios-host/pins.json`),
/// through one of its routes: `delete` moves a conversation, its subagents with it, into the
/// plugin's trash, and `purge` removes what is there for good (the log folder, the projection
/// cache row, the archive mark, the workspace's record, and images no other conversation uses).
///
/// What goes in is decided here, not by the plugin, which deletes any session it is given:
/// only the person's own conversations, never a Bot's, a group's or an earlier part of one
/// (ds-bot keeps their ids in its state), and never one that is running (the plugin refuses
/// those too, with `sessiondelete/live`).
@MainActor
struct SessionDeletion {
    static let package = "@xrn1997/dsh-session-delete"
    private static let route = "api/dsh-session-delete-api/apply"

    /// What became of the conversations asked for.
    struct Outcome {
        var deleted: Set<String> = []
        /// Still working (a turn, a background job, a scheduled task): left as they were.
        var running: Set<String> = []
        /// Not deleted for another reason, with the plugin's words.
        var failed: [String: String] = [:]
    }

    struct Refusal: LocalizedError {
        let errorDescription: String?
    }

    let app: AppModel

    /// The warning in every confirmation to delete for good (`PermanentDeleteSheet`), its first
    /// sentence bold. Its words were settled with the person: change them only with them.
    /// The bold sentence goes in as a placeholder, so a language that puts a space between
    /// sentences has it in its translation.
    static var warning: Text {
        let notice = Text("注意：DSH 和 DS Bot 官方都不支持永久删除。").bold()
        return Text("\(notice)这个功能由 App 内置的第三方插件和 App 自己的代码完成，可能造成数据错误或数据冲突；DSH 或 DS Bot 升级后，还可能和它不兼容。")
    }

    /// The archived conversations of `ids` that are the person's own. ds-bot is asked which
    /// archived sessions are not the team's (`engine-archived-list`, its own archive page's list);
    /// with ds-bot off or not installed, those it last ran (`KnownTeam`) and its workspace's are
    /// left out; while it is starting there is no telling, and nothing is deleted.
    func ownArchived(_ ids: [String]) async throws -> [String] {
        let team = app.botTeam
        switch team.status {
        case .ready:
            let restorable = Set(try await team.archivedOutsideTeam())
            return ids.filter(restorable.contains)
        case .notInstalled, .disabled:
            let known = KnownTeam.load() ?? KnownTeam()
            let folder = known.workspaceId.flatMap { id in app.allWorkspaces.first { $0.id == id } }
            let teamIds = known.sessionIds.union(folder?.sessionIds ?? [])
            return ids.filter { !teamIds.contains($0) }
        case .unknown, .wrongVersion:
            throw Refusal(errorDescription: String(localized: "Bot 功能还没就绪，稍后再删"))
        }
    }

    /// The conversations of `ids` the 会话 list shows as the person's own, for 删除会话 in their
    /// menus: not archived (those go through `ownArchived`), not a subagent's, and not one of the Bot
    /// team's, which the list leaves out by the same measure (`BotModel.teamSessionIds`).
    func ownListed(_ ids: [String]) -> [String] {
        let team = app.botTeam.teamSessionIds
        return ids.filter { id in
            guard let session = app.sessions[id] else { return false }
            return !session.isSubagent && !app.isArchived(id) && !team.contains(id)
        }
    }

    /// 删除会话 from a conversation's menus, once the person confirmed (`ShellDialogs`): how it went
    /// is a toast. The page it was open on leaves it (`AppModel.deleted`).
    func deleteListed(_ id: String) async {
        Haptics.firm()
        guard !ownListed([id]).isEmpty else {
            app.showToast(String(localized: "这个会话不能在这里删除"), tone: .warning)
            return
        }
        do {
            let outcome = try await delete([id])
            if let failure = outcome.failed.values.first {
                app.showToast(failure, tone: .warning)
            } else if !outcome.running.isEmpty {
                app.showToast(String(localized: "会话还在运行，停下后再删除"), tone: .warning)
            } else if outcome.deleted.contains(id) {
                Haptics.success()
                app.showToast(String(localized: "已永久删除"), tone: .success)
            }
        } catch {
            app.showToast(error.localizedDescription, tone: .warning)
        }
    }

    /// Delete `ids` for good. Pass only what `ownArchived` or `ownListed` let through, or the sessions of a
    /// Bot or group chat ds-bot has just let go of (`BotModel.deleteBot`, `deleteRoom`).
    func delete(_ ids: [String]) async throws -> Outcome {
        var outcome = Outcome()
        var seen = Set<String>()
        let ids = ids.filter { seen.insert($0).inserted }
        guard !ids.isEmpty else { return outcome }
        await releaseFromAgents(ids)

        // Into the trash first: one entry per conversation, its subagents riding along.
        var sessionOf: [String: String] = [:]
        var moved = Set<String>()
        for receipt in try await apply("delete", ids) {
            guard let id = receipt["id"].string else { continue }
            if receipt["ok"].bool == true {
                moved.insert(id)
                // No entry: it went along with another one of this batch.
                if let entry = receipt["value"]["id"].string { sessionOf[entry] = id }
            } else if receipt["error"]["code"].string == "sessiondelete/live" {
                outcome.running.insert(id)
            } else {
                outcome.failed[id] = Self.message(receipt["error"])
            }
        }
        // Their rows go now: emptying the trash takes them out of the archive, and a row still
        // listed would show for a moment among the conversations.
        app.forgetDeleted(moved)
        guard !sessionOf.isEmpty else { return outcome }

        // Then for good. What could not be removed goes back to the archive, where it can be
        // deleted again, rather than stay in a trash the app does not show.
        let entries = Array(sessionOf.keys)
        var leftover: [String] = []
        do {
            for receipt in try await apply("purge", entries) {
                guard let entry = receipt["id"].string, let id = sessionOf[entry] else { continue }
                if receipt["ok"].bool == true { continue }
                leftover.append(entry)
                outcome.failed[id] = Self.message(receipt["error"])
            }
        } catch {
            _ = try? await apply("restore", entries)
            throw error
        }
        if !leftover.isEmpty { _ = try? await apply("restore", leftover) }
        let kept = Set(leftover.compactMap { sessionOf[$0] })
        outcome.deleted = moved.subtracting(kept)
        return outcome
    }

    /// A session one of ds-bot's own Agents keeps (its classic mode, on the web) is let go of
    /// there first, through ds-bot's own action: the Agent would otherwise go on listing it.
    private func releaseFromAgents(_ ids: [String]) async {
        let team = app.botTeam
        guard team.status == .ready else { return }
        let wanted = Set(ids)
        for agent in team.team["agents"].array {
            guard let agentId = agent["id"].string else { continue }
            for sessionId in agent["sessions"].array.compactMap(\.string) where wanted.contains(sessionId) {
                _ = try? await team.call("agent-archive", ["agentId": .string(agentId), "sessionId": .string(sessionId)])
            }
        }
    }

    /// One `apply` with the plugin; its receipts, one per id, in order.
    private func apply(_ action: String, _ ids: [String]) async throws -> [JSON] {
        let client = app.client
        var request = client.request(client.origin.appendingPathComponent(Self.route))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONEncoder().encode(["action": .string(action), "ids": .array(ids.map(JSON.string))] as JSON)
        let (data, response) = try await client.session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        // The route is the plugin's: without it (switched off) the engine has none.
        if status == 404 {
            throw Refusal(errorDescription: String(localized: "永久删除用的插件没有开启，可以在「探索 → 插件」里打开"))
        }
        guard let reply = try? JSON.parse(data), let ok = reply["ok"].bool else {
            throw EngineError(code: "HTTP_\(status)", message: String(localized: "永久删除失败（HTTP \(status)）"), detail: .null)
        }
        guard ok else { throw EngineError(code: reply["error"]["code"].string, message: Self.message(reply["error"]), detail: reply["error"]) }
        return reply["value"].array
    }

    private static func message(_ error: JSON) -> String {
        error["message"].string ?? String(localized: "永久删除失败")
    }
}
