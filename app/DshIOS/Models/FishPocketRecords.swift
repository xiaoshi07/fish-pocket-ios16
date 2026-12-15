import Foundation
import Combine

/// The records page's data: usage month by month (kept once read), and the credit history a
/// page at a time. Lives as long as the page.
@MainActor
final class FishPocketRecords: ObservableObject  {
    enum Load<Value> {
        case loading
        case failed
        case loaded(Value)
    }

    private let account: FishPocketAccount

    @Published private(set) var months: [FishPocketMonth: Load<FishPocketUsageMonth>] = [:]
    /// The earliest month with anything, once a month has said.
    @Published private(set) var since: FishPocketMonth?

    @Published private(set) var history: Load<[FishPocketCreditEntry]> = .loading
    /// Net credits of the whole history (purchases and grants less refunds).
    @Published private(set) var historyTotal: Int?
    @Published private(set) var loadingMore = false
    private var historyCursor: String?
    var hasMoreHistory: Bool { historyCursor != nil }

    init(account: FishPocketAccount) {
        self.account = account
    }

    /// Read a month unless it is already read; `force` reads it again.
    func load(_ month: FishPocketMonth, force: Bool = false) async {
        switch months[month] {
        case .loaded: if !force { return }
        case .loading: break
        case .failed, nil: months[month] = .loading
        }
        do {
            let reply = try await account.read("v1/usage", query: [URLQueryItem(name: "month", value: month.text)])
            let result = FishPocketUsageMonth(reply, asked: month)
            months[month] = .loaded(result)
            since = result.since
        } catch {
            // Cancelled (the page went away, or its task restarted): the next run reads it again.
            // A month already on screen stays there when a refresh fails.
            guard !Task.isCancelled else { return }
            if case .loaded = months[month] {} else { months[month] = .failed }
        }
    }

    func loadHistory() async {
        if case .loaded = history {} else { history = .loading }
        do {
            let reply = try await account.read("v1/credit-history")
            history = .loaded(reply["entries"].array.compactMap(FishPocketCreditEntry.init))
            historyTotal = reply["total"].int
            historyCursor = reply["next"].string
        } catch {
            guard !Task.isCancelled else { return }
            if case .loaded = history {} else { history = .failed }
        }
    }

    func loadMoreHistory() async {
        guard let cursor = historyCursor, !loadingMore, case .loaded(let entries) = history else { return }
        loadingMore = true
        defer { loadingMore = false }
        guard let reply = try? await account.read("v1/credit-history", query: [URLQueryItem(name: "before", value: cursor)]) else { return }
        let more = reply["entries"].array.compactMap(FishPocketCreditEntry.init)
        let known = Set(entries.map(\.id))
        history = .loaded(entries + more.filter { !known.contains($0.id) })
        historyCursor = reply["next"].string
    }
}
