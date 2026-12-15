import Foundation
import MusicKit

/// music 能力里 Apple Music 曲库那一半的实现。
///
/// 和 `WeatherProvider` 同一个理由：MusicKit 没有 ObjC 接口，入口全是 `async throws`
/// 和 Swift 值类型。所以 `caps_music.m` 管参数、权限、写入策略和所有措辞，这里只问
/// 框架，把答案按它给的顺序摊成字典（§4.5），不排序、不过滤、不合并。
///
/// 权限和资料库是同一个开关（「媒体与 Apple Music」），`caps_music.m` 已经查过才会
/// 调到这里。搜曲库不需要订阅，播放需要。
@objc final class MusicCatalogProvider: NSObject {
    @objc static let shared = MusicCatalogProvider()

    private override init() { super.init() }

    /// 启动时登记，和 `WeatherProvider.install()` 挨着。
    @objc static func install() {
        DshMusicSetCatalogProvider(shared)
    }

    /// 认得出来的几种失败换成 `DshMusicCatalogErrorDomain` 里的码，措辞在 ObjC 那边；
    /// 其余原样交出去，只用它的文字。
    static func bridged(_ error: Error) -> NSError {
        if let token = error as? MusicTokenRequestError {
            switch token {
            case .developerTokenRequestFailed: return code(.notEnabled)
            case .userNotSignedIn: return code(.notSignedIn)
            case .privacyAcknowledgementRequired: return code(.privacyAcknowledgement)
            default: break
            }
        }
        // `MusicSubscription.current` 有自己的一套错误，隐私说明没确认过也是从这里来的。
        if let subscription = error as? MusicSubscription.Error,
           case .privacyAcknowledgementRequired = subscription {
            return code(.privacyAcknowledgement)
        }
        return error as NSError
    }

    static func code(_ code: DshMusicCatalogError, _ info: [String: Any] = [:]) -> NSError {
        NSError(domain: DshMusicCatalogErrorDomain, code: code.rawValue, userInfo: info)
    }

    // MARK: 摊成字典

    /// `side` 大于 0 时是给页面看的：带封面链接、30 秒试听和 Apple Music 的链接。
    /// 给 Agent 的不带，它看不到图，链接只是占上下文。
    static func describe(_ song: Song, side: Int) -> [String: Any] {
        var json: [String: Any] = [
            "id": song.id.rawValue,
            "title": song.title,
            "artist": song.artistName,
            "album": song.albumTitle ?? "",
            "duration": song.duration ?? NSNull(),
            "explicit": song.contentRating == .explicit,
        ]
        if side > 0 {
            json["artwork"] = song.artwork?.url(width: side, height: side)?.absoluteString ?? NSNull()
            json["preview"] = song.previewAssets?.first?.url?.absoluteString ?? NSNull()
            json["url"] = song.url?.absoluteString ?? NSNull()
        }
        return json
    }

    static func describe(_ album: Album, side: Int) -> [String: Any] {
        var json: [String: Any] = [
            "id": album.id.rawValue,
            "title": album.title,
            "artist": album.artistName,
            "count": album.trackCount,
        ]
        if let date = album.releaseDate { json["released"] = WeatherProvider.stamp(date) }
        if side > 0 {
            json["artwork"] = album.artwork?.url(width: side, height: side)?.absoluteString ?? NSNull()
            json["url"] = album.url?.absoluteString ?? NSNull()
        }
        return json
    }

    static func describe(_ artist: Artist, side: Int) -> [String: Any] {
        var json: [String: Any] = ["id": artist.id.rawValue, "name": artist.name]
        if side > 0 {
            json["artwork"] = artist.artwork?.url(width: side, height: side)?.absoluteString ?? NSNull()
            json["url"] = artist.url?.absoluteString ?? NSNull()
        }
        return json
    }

    static func describe(_ playlist: Playlist, side: Int) -> [String: Any] {
        var json: [String: Any] = [
            "id": playlist.id.rawValue,
            "name": playlist.name,
            "curator": playlist.curatorName ?? "",
        ]
        if side > 0 {
            json["description"] = playlist.shortDescription ?? playlist.standardDescription ?? ""
            json["artwork"] = playlist.artwork?.url(width: side, height: side)?.absoluteString ?? NSNull()
            json["url"] = playlist.url?.absoluteString ?? NSNull()
        }
        return json
    }

    static func charts<Item>(_ charts: [MusicCatalogChart<Item>], _ describe: (Item) -> [String: Any]) -> [[String: Any]] {
        charts.map { ["title": $0.title, "items": $0.items.map(describe)] }
    }
}

// MARK: - DshMusicCatalogProviding

extension MusicCatalogProvider: DshMusicCatalogProviding {
    @objc(searchCatalog:types:limit:artwork:completion:)
    func searchCatalog(_ term: String, types: [String], limit: Int, artwork side: Int,
                       completion done: @escaping ([String: Any]?, Error?) -> Void) {
        Task {
            do {
                var searchable: [any MusicCatalogSearchable.Type] = []
                if types.contains("songs") { searchable.append(Song.self) }
                if types.contains("albums") { searchable.append(Album.self) }
                if types.contains("artists") { searchable.append(Artist.self) }
                if types.contains("playlists") { searchable.append(Playlist.self) }
                var request = MusicCatalogSearchRequest(term: term, types: searchable)
                request.limit = limit
                let response = try await request.response()
                var answer: [String: Any] = [:]
                if types.contains("songs") { answer["songs"] = response.songs.map { Self.describe($0, side: side) } }
                if types.contains("albums") { answer["albums"] = response.albums.map { Self.describe($0, side: side) } }
                if types.contains("artists") { answer["artists"] = response.artists.map { Self.describe($0, side: side) } }
                if types.contains("playlists") { answer["playlists"] = response.playlists.map { Self.describe($0, side: side) } }
                done(answer, nil)
            } catch {
                done(nil, Self.bridged(error))
            }
        }
    }

    @objc(chartsOfTypes:limit:artwork:completion:)
    func charts(ofTypes types: [String], limit: Int, artwork side: Int,
                completion done: @escaping ([String: Any]?, Error?) -> Void) {
        Task {
            do {
                var chartable: [any MusicCatalogChartRequestable.Type] = []
                if types.contains("songs") { chartable.append(Song.self) }
                if types.contains("albums") { chartable.append(Album.self) }
                if types.contains("playlists") { chartable.append(Playlist.self) }
                var request = MusicCatalogChartsRequest(kinds: [.mostPlayed], types: chartable)
                request.limit = limit
                let response = try await request.response()
                var answer: [String: Any] = [:]
                if types.contains("songs") { answer["songs"] = Self.charts(response.songCharts) { Self.describe($0, side: side) } }
                if types.contains("albums") { answer["albums"] = Self.charts(response.albumCharts) { Self.describe($0, side: side) } }
                if types.contains("playlists") { answer["playlists"] = Self.charts(response.playlistCharts) { Self.describe($0, side: side) } }
                done(answer, nil)
            } catch {
                done(nil, Self.bridged(error))
            }
        }
    }

    @objc(subscriptionWithCompletion:)
    func subscription(completion done: @escaping ([String: Any]?, Error?) -> Void) {
        Task {
            do {
                let subscription = try await MusicSubscription.current
                done([
                    "canPlay": subscription.canPlayCatalogContent,
                    "canSubscribe": subscription.canBecomeSubscriber,
                    "cloudLibrary": subscription.hasCloudLibraryEnabled,
                ], nil)
            } catch {
                done(nil, Self.bridged(error))
            }
        }
    }

    @objc(playCatalogKind:ids:start:shuffle:confirm:completion:)
    func playCatalogKind(_ kind: String, ids: [String], start: String?, shuffle: NSNumber?,
                     confirm: @escaping DshMusicCatalogConfirm,
                     completion done: @escaping ([String: Any]?, Error?) -> Void) {
        Task { await Self.play(kind: kind, ids: ids, start: start, shuffle: shuffle, confirm: confirm, done: done) }
    }

    @MainActor private static func play(kind: String, ids: [String], start: String?, shuffle: NSNumber?,
                                        confirm: @escaping DshMusicCatalogConfirm,
                                        done: @escaping ([String: Any]?, Error?) -> Void) async {
            do {
                // 先看能不能放：没订阅就别去问用户「播放这些？」，问了也放不了。
                let subscription = try await MusicSubscription.current
                guard subscription.canPlayCatalogContent else {
                    done(nil, Self.code(.noSubscription, ["canSubscribe": subscription.canBecomeSubscriber]))
                    return
                }
                let player = SystemMusicPlayer.shared
                var answer: [String: Any] = ["kind": kind]
                let summary: String
                switch kind {
                case "album":
                    let found = try await MusicCatalogResourceRequest<Album>(matching: \.id, equalTo: MusicItemID(ids[0])).response().items
                    guard let album = found.first else { done(nil, Self.code(.notFound, ["missing": ids])); return }
                    summary = "\(album.title) · \(album.artistName) · \(album.trackCount)"
                    answer["name"] = album.title
                    answer["count"] = album.trackCount
                    guard try await Self.confirmed(summary, confirm, done) else { return }
                    player.queue = [album]
                case "playlist":
                    let found = try await MusicCatalogResourceRequest<Playlist>(matching: \.id, equalTo: MusicItemID(ids[0])).response().items
                    guard let playlist = found.first else { done(nil, Self.code(.notFound, ["missing": ids])); return }
                    summary = playlist.name
                    answer["name"] = playlist.name
                    guard try await Self.confirmed(summary, confirm, done) else { return }
                    player.queue = [playlist]
                default:
                    let wanted: [MusicItemID] = ids.map { MusicItemID($0) }
                    let found = try await MusicCatalogResourceRequest<Song>(matching: \.id, memberOf: wanted).response().items
                    // 按调用方给的顺序排回去；有一个找不到就整次不放，和资料库的 `play` 一样。
                    let byId: [MusicItemID: Song] = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    let missing: [String] = wanted.filter { byId[$0] == nil }.map { $0.rawValue }
                    guard missing.isEmpty else { done(nil, Self.code(.notFound, ["missing": missing])); return }
                    let songs = wanted.compactMap { byId[$0] }
                    // 从 `start` 那首开始，前后的歌都留在队列里，上一首、下一首才有歌可切。
                    let first = start.flatMap { byId[MusicItemID($0)] } ?? songs[0]
                    summary = songs.count == 1 ? "\(first.title) · \(first.artistName)" : "\(first.title) · \(songs.count)"
                    answer["count"] = songs.count
                    guard try await Self.confirmed(summary, confirm, done) else { return }
                    player.queue = SystemMusicPlayer.Queue(for: songs, startingAt: first)
                }
                if let shuffle { player.state.shuffleMode = shuffle.boolValue ? .songs : .off }
                try await player.play()
                NotificationCenter.default.post(name: NowPlaying.started, object: nil)
                let shuffled = player.state.shuffleMode == .songs
                answer["shuffle"] = shuffled
                if !shuffled, case .song(let first)? = player.queue.currentEntry?.item { answer["first"] = first.title }
                answer["played"] = true
                done(answer, nil)
            } catch {
                done(nil, Self.bridged(error))
            }
    }

    /// 写入策略那一关：放行时 true；用户点了取消或策略不让时已经答复过了，返回 false。
    @MainActor private static func confirmed(_ summary: String, _ confirm: @escaping DshMusicCatalogConfirm,
                                             _ done: @escaping ([String: Any]?, Error?) -> Void) async throws -> Bool {
        let (go, refusal): (Bool, String?) = await withCheckedContinuation { continuation in
            confirm(summary) { go, refusal in continuation.resume(returning: (go, refusal)) }
        }
        if go { return true }
        var answer: [String: Any] = ["played": false]
        if let refusal { answer["refusal"] = refusal }
        done(answer, nil)
        return false
    }
}
