import Foundation

/// Direct-to-platform collection discovery for Kugou and Migu.
/// This service only normalizes catalog metadata; playback remains the
/// responsibility of the Resource Engine.
struct DomesticPlaylistDiscoveryService {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func searchPlaylists(keyword: String, count: Int) async throws -> [MusicPlaylist] {
        let query = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, count > 0 else { return [] }
        let limit = min(max(count, 1), 50)
        let cacheKey = "domestic-playlist-search|\(query.lowercased())|\(limit)"
        if let cached = await MusicCatalogStore.shared.snapshot(for: cacheKey, as: [MusicPlaylist].self) {
            if cached.needsRefresh {
                return (try? await refreshPlaylistSearch(keyword: query, count: limit, cacheKey: cacheKey)) ?? cached.value
            }
            return cached.value
        }
        return try await refreshPlaylistSearch(keyword: query, count: limit, cacheKey: cacheKey)
    }

    private func refreshPlaylistSearch(keyword: String, count: Int, cacheKey: String) async throws -> [MusicPlaylist] {
        async let kugou = try? searchKugouPlaylists(keyword: keyword, count: count)
        async let migu = try? searchMiguPlaylists(keyword: keyword, count: count)
        let groups = await [kugou, migu]
        try Task.checkCancellation()
        let sources: [MusicSource] = [.kugou, .migu]
        for (index, result) in groups.enumerated() where result == nil {
            MusicSourceDiagnostics.shared.record(
                event: "playlist-search",
                source: sources[index].rawValue,
                provider: "\(sources[index].rawValue)-playlist-search",
                duration: 0,
                result: "failed",
                detail: "关键词歌单搜索接口不可用"
            )
        }
        let results = groups.compactMap { $0 }.flatMap { $0 }
        guard !results.isEmpty else {
            throw MusicSourceError.invalidResponse("酷狗和咪咕均未返回匹配歌单")
        }
        await MusicCatalogStore.shared.save(results, for: cacheKey, refreshAfter: 24 * 60 * 60)
        return Array(results.prefix(count))
    }

    private func searchKugouPlaylists(keyword: String, count: Int) async throws -> [MusicPlaylist] {
        var components = URLComponents(string: "https://mobilecdn.kugou.com/api/v3/search/special")
        components?.queryItems = [
            URLQueryItem(name: "keyword", value: keyword),
            URLQueryItem(name: "platform", value: "WebFilter"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "pagesize", value: String(min(count, 30))),
            URLQueryItem(name: "filter", value: "0")
        ]
        guard let url = components?.url else { throw MusicSourceError.invalidResponse("酷狗歌单搜索地址无效") }
        let root = try await getJSON(url, referer: "https://www.kugou.com/")
        let data = root["data"] as? [String: Any]
        let rows = data?["info"] as? [[String: Any]] ?? []
        return rows.compactMap { row in
            guard let rawID = row["specialid"], let name = row["specialname"] as? String, !name.isEmpty else { return nil }
            let cover = (row["imgurl"] as? String)?.replacingOccurrences(of: "{size}", with: "480")
            return MusicPlaylist(
                source: .kugou,
                sourceID: String(describing: rawID),
                name: name,
                creator: (row["nickname"] as? String) ?? (row["username"] as? String),
                description: row["intro"] as? String,
                artworkURL: cover.flatMap(URL.init(string:)),
                trackCount: integer(row["songcount"]),
                provenance: .searchResult
            )
        }
    }

    private func searchMiguPlaylists(keyword: String, count: Int) async throws -> [MusicPlaylist] {
        var components = URLComponents(string: "https://pd.musicapp.migu.cn/MIGUM2.0/v1.0/content/search_all.do")
        components?.queryItems = [
            URLQueryItem(name: "ua", value: "Android_migu"),
            URLQueryItem(name: "version", value: "5.0.1"),
            URLQueryItem(name: "text", value: keyword),
            URLQueryItem(name: "pageNo", value: "1"),
            URLQueryItem(name: "pageSize", value: String(min(count, 30))),
            URLQueryItem(name: "searchSwitch", value: #"{"song":0,"album":0,"singer":0,"tagSong":0,"mvSong":0,"songlist":1,"bestShow":1}"#)
        ]
        guard let url = components?.url else { throw MusicSourceError.invalidResponse("咪咕歌单搜索地址无效") }
        let root = try await getJSON(url, referer: "https://music.migu.cn/")
        let resultData = root["songListResultData"] as? [String: Any]
        let rows = resultData?["result"] as? [[String: Any]] ?? []
        return rows.compactMap { row in
            guard let rawID = row["id"] as? String, !rawID.isEmpty,
                  let name = row["name"] as? String, !name.isEmpty else { return nil }
            let artwork = (row["musicListPicUrl"] as? String)
                ?? ((row["imgItems"] as? [[String: Any]])?.compactMap { $0["img"] as? String }.first)
            return MusicPlaylist(
                source: .migu,
                sourceID: rawID,
                name: name,
                creator: (row["userName"] as? String) ?? (row["ownerName"] as? String),
                description: row["description"] as? String,
                artworkURL: artwork.flatMap(URL.init(string:)),
                trackCount: integer(row["musicNum"]),
                provenance: .searchResult
            )
        }
    }

    func featuredPlaylists(count: Int = 30) async throws -> [MusicPlaylist] {
        let limit = min(max(count, 1), 60)
        async let kugou = recommendedKugou(count: limit)
        async let migu = categoryFeaturedMigu(count: min(limit, 18))
        let groups = await [try? kugou, try? migu]
        try Task.checkCancellation()
        let sources: [MusicSource] = [.kugou, .migu]
        for (index, result) in groups.enumerated() where result == nil {
            MusicSourceDiagnostics.shared.record(
                event: "playlist-discovery",
                source: sources[index].rawValue,
                provider: "\(sources[index].rawValue)-playlist-feed",
                duration: 0,
                result: "failed",
                detail: "平台推荐/分类歌单接口未返回有效结果"
            )
        }
        let results = groups.compactMap { $0 }.flatMap { $0 }
        guard !results.isEmpty else {
            throw MusicSourceError.invalidResponse("酷狗和咪咕暂时均未返回可用歌单")
        }
        return results
    }

    func playlistTracks(playlistID: String, source: MusicSource, count: Int) async throws -> [MusicSong] {
        let id = playlistID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, count > 0 else {
            throw MusicSourceError.invalidResponse("歌单编号或曲目数量无效")
        }
        let cacheKey = "domestic-playlist-tracks|\(source.rawValue)|\(id)|\(count)"
        if let cached: [MusicSong] = await MusicCache.shared.value(for: cacheKey) {
            return cached
        }
        let tracks: [MusicSong]
        switch source {
        case .kugou:
            tracks = try await kugouPlaylistTracks(id: id, count: count)
        case .migu:
            tracks = try await miguPlaylistTracks(id: id, count: count)
        case .kuwo:
            tracks = try await kuwoPlaylistTracks(id: id, count: count)
        default:
            throw MusicSourceError.unsupportedSource(source)
        }
        await MusicCache.shared.insert(tracks, for: cacheKey, ttl: 10 * 60)
        return tracks
    }

    private func kugouPlaylistTracks(id: String, count: Int) async throws -> [MusicSong] {
        var components = URLComponents(string: "https://mobilecdn.kugou.com/api/v3/special/song")
        components?.queryItems = [
            URLQueryItem(name: "specialid", value: id),
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "pagesize", value: String(min(count, 300))),
            URLQueryItem(name: "version", value: "9108"),
            URLQueryItem(name: "area_code", value: "1")
        ]
        guard let url = components?.url else { throw MusicSourceError.invalidResponse("酷狗歌单详情地址无效") }
        // Keep strict TLS validation. The legacy CDN can fail certificate
        // validation on iOS; try an HTTPS mobile-site endpoint instead.
        let root: [String: Any]
        do {
            root = try await getJSON(url, referer: "https://www.kugou.com/")
        } catch {
            try Task.checkCancellation()
            guard let fallbackURL = URL(string: "https://m.kugou.com/plist/list/\(id)?json=true") else {
                throw MusicSourceError.invalidResponse("酷狗备用歌单地址无效")
            }
            root = try await getJSON(fallbackURL, referer: "https://m.kugou.com/")
        }
        let data = root["data"] as? [String: Any] ?? [:]
        let list = data["list"] as? [String: Any] ?? [:]
        let rows = (data["info"] as? [[String: Any]])
            ?? (data["songs"] as? [[String: Any]])
            ?? (list["info"] as? [[String: Any]])
            ?? (list["songs"] as? [[String: Any]])
            ?? []
        let songs: [MusicSong] = rows.compactMap { row in
            let hash = (row["hash"] as? String)
                ?? (row["SQFileHash"] as? String)
                ?? (row["HQFileHash"] as? String)
                ?? ""
            guard !hash.isEmpty else { return nil }
            let fileName = row["filename"] as? String ?? ""
            let parsed = fileName.components(separatedBy: " - ")
            let artist = (row["singername"] as? String)
                ?? (parsed.count > 1 ? parsed[0] : "未知歌手")
            let title = (row["songname"] as? String)
                ?? (parsed.count > 1 ? parsed.dropFirst().joined(separator: " - ") : fileName)
            let trans = row["trans_param"] as? [String: Any]
            let cover = trans?["union_cover"] as? String
            return MusicSong(
                source: .kugou,
                sourceID: hash,
                title: title.isEmpty ? "未知歌曲" : title,
                artist: artist.isEmpty ? "未知歌手" : artist,
                album: row["album_name"] as? String,
                artworkURL: cover.flatMap { URL(string: $0.replacingOccurrences(of: "{size}", with: "480")) },
                duration: (row["duration"] as? Double) ?? (row["duration"] as? Int).map(Double.init),
                hash: hash,
                albumID: row["AlbumID"] as? String,
                pictureID: nil,
                lyricID: hash
            )
        }
        guard !songs.isEmpty else { throw MusicSourceError.invalidResponse("酷狗歌单没有返回有效歌曲") }
        return Array(songs.prefix(count))
    }

    private func miguPlaylistTracks(id: String, count: Int) async throws -> [MusicSong] {
        var components = URLComponents(string: "https://app.c.nf.migu.cn/MIGUM3.0/resource/playlist/song/v2.0")
        components?.queryItems = [
            URLQueryItem(name: "pageNo", value: "1"),
            URLQueryItem(name: "pageSize", value: String(min(count, 100))),
            URLQueryItem(name: "playlistId", value: id)
        ]
        guard let url = components?.url else { throw MusicSourceError.invalidResponse("咪咕歌单详情地址无效") }
        let root = try await getJSON(url, referer: "https://music.migu.cn/")
        if let code = root["code"] as? String, !code.isEmpty, code != "000000" {
            throw MusicSourceError.invalidResponse("咪咕歌单详情业务状态异常：\(code)")
        }
        let data = root["data"] as? [String: Any]
        let rows = data?["songList"] as? [[String: Any]] ?? []
        let songs: [MusicSong] = rows.compactMap { row in
            let contentID = (row["contentId"] as? String)
                ?? (row["songId"] as? String)
                ?? (row["id"] as? String)
            guard let contentID, !contentID.isEmpty else { return nil }
            // Keep the platform's canonical content ID intact. The shared
            // GDStudio Migu resolver accepts the raw content ID; appending
            // quality/resource fields would turn it into an invalid song ID.
            let sourceID = contentID
            let title = (row["name"] as? String) ?? (row["songName"] as? String) ?? ""
            guard !title.isEmpty else { return nil }
            let artists = (row["singers"] as? [[String: Any]]
                ?? row["artists"] as? [[String: Any]]
                ?? row["singerList"] as? [[String: Any]]
                ?? [])
                .compactMap { $0["name"] as? String }
            let artist = artists.isEmpty ? ((row["singer"] as? String) ?? "未知歌手") : artists.joined(separator: " / ")
            let albums = row["albums"] as? [[String: Any]] ?? []
            let album = (albums.first?["name"] as? String) ?? (row["album"] as? String)
            let images = row["imgItems"] as? [[String: Any]] ?? []
            let artwork = images.compactMap { $0["img"] as? String }.first
            let duration = (row["duration"] as? Double) ?? (row["duration"] as? Int).map(Double.init)
            return MusicSong(
                source: .migu,
                sourceID: sourceID,
                title: title,
                artist: artist,
                album: album,
                artworkURL: artwork.flatMap(URL.init(string:)),
                duration: duration,
                hash: nil,
                albumID: row["albumId"] as? String,
                pictureID: nil,
                lyricID: contentID,
                copyrightID: (row["copyrightId"] as? String)
                    ?? (row["copyrightId"] as? NSNumber)?.stringValue
                    ?? (row["copyright_id"] as? String)
                    ?? (row["copyright_id"] as? NSNumber)?.stringValue
            )
        }
        guard !songs.isEmpty else { throw MusicSourceError.invalidResponse("咪咕歌单没有返回有效歌曲") }
        return Array(songs.prefix(count))
    }

    private func recommendedKugou(count: Int) async throws -> [MusicPlaylist] {
        let cacheKey = "kugou-platform-recommended-playlists|\(count)"
        if let cached = await MusicCatalogStore.shared.snapshot(for: cacheKey, as: [MusicPlaylist].self) {
            if cached.needsRefresh {
                return (try? await refreshKugou(count: count, cacheKey: cacheKey)) ?? cached.value
            }
            return cached.value
        }
        return try await refreshKugou(count: count, cacheKey: cacheKey)
    }

    private func refreshKugou(count: Int, cacheKey: String) async throws -> [MusicPlaylist] {
        guard let url = URL(string: "https://m.kugou.com/plist/index?json=true&page=1") else {
            throw MusicSourceError.invalidResponse("酷狗推荐接口地址无效")
        }
        let root = try await getJSON(url, referer: "https://www.kugou.com/")
        let plist = root["plist"] as? [String: Any]
        let list = plist?["list"] as? [String: Any]
        let rows = list?["info"] as? [[String: Any]] ?? []
        let playlists: [MusicPlaylist] = rows.compactMap { row in
            guard let rawID = row["specialid"], let name = row["specialname"] as? String, !name.isEmpty else { return nil }
            let rawCover = row["imgurl"] as? String
            let cover = rawCover?.replacingOccurrences(of: "{size}", with: "480")
            return MusicPlaylist(
                source: .kugou,
                sourceID: String(describing: rawID),
                name: name,
                creator: (row["username"] as? String) ?? (row["nickname"] as? String),
                description: row["intro"] as? String,
                artworkURL: cover.flatMap(URL.init(string:)),
                trackCount: integer(row["songcount"]),
                provenance: .platformRecommended
            )
        }
        guard !playlists.isEmpty else {
            throw MusicSourceError.invalidResponse("酷狗推荐接口没有返回有效歌单")
        }
        await MusicCatalogStore.shared.save(playlists, for: cacheKey, refreshAfter: 6 * 60 * 60)
        return Array(playlists.prefix(count))
    }

    private func categoryFeaturedMigu(count: Int) async throws -> [MusicPlaylist] {
        let cacheKey = "migu-category-featured-playlists|\(count)"
        if let cached = await MusicCatalogStore.shared.snapshot(for: cacheKey, as: [MusicPlaylist].self) {
            if cached.needsRefresh {
                return (try? await refreshMigu(count: count, cacheKey: cacheKey)) ?? cached.value
            }
            return cached.value
        }
        return try await refreshMigu(count: count, cacheKey: cacheKey)
    }

    private func refreshMigu(count: Int, cacheKey: String) async throws -> [MusicPlaylist] {
        let perCategory = max(2, Int(ceil(Double(count) / 4.0)))
        async let chinese = try? miguCategoryPlaylists("华语", count: perCategory)
        async let western = try? miguCategoryPlaylists("欧美", count: perCategory)
        async let soundtrack = try? miguCategoryPlaylists("影视", count: perCategory)
        async let light = try? miguCategoryPlaylists("轻音乐", count: perCategory)
        let groups = await [chinese, western, soundtrack, light]
        try Task.checkCancellation()
        let collected = groups.compactMap { $0 }.flatMap { $0 }
        var seen = Set<String>()
        let unique = collected.filter { seen.insert($0.id).inserted }
        guard !unique.isEmpty else {
            throw MusicSourceError.invalidResponse("咪咕分类歌单接口没有返回有效内容")
        }
        await MusicCatalogStore.shared.save(unique, for: cacheKey, refreshAfter: 12 * 60 * 60)
        return Array(unique.prefix(count))
    }

    private func miguCategoryPlaylists(_ category: String, count: Int) async throws -> [MusicPlaylist] {
        var components = URLComponents(string: "https://pd.musicapp.migu.cn/MIGUM2.0/v1.0/content/search_all.do")
        components?.queryItems = [
            URLQueryItem(name: "ua", value: "Android_migu"),
            URLQueryItem(name: "version", value: "5.0.1"),
            URLQueryItem(name: "text", value: category),
            URLQueryItem(name: "pageNo", value: "1"),
            URLQueryItem(name: "pageSize", value: String(count)),
            URLQueryItem(name: "searchSwitch", value: #"{"song":0,"album":0,"singer":0,"tagSong":0,"mvSong":0,"songlist":1,"bestShow":1}"#)
        ]
        guard let url = components?.url else {
            throw MusicSourceError.invalidResponse("咪咕分类歌单接口地址无效")
        }
        let root = try await getJSON(url, referer: "https://music.migu.cn/")
        let resultData = root["songListResultData"] as? [String: Any]
        let rows = resultData?["result"] as? [[String: Any]] ?? []
        let playlists: [MusicPlaylist] = rows.compactMap { row in
            guard let rawID = row["id"] as? String, !rawID.isEmpty,
                  let name = row["name"] as? String, !name.isEmpty else { return nil }
            let artwork = (row["musicListPicUrl"] as? String)
                ?? ((row["imgItems"] as? [[String: Any]])?.compactMap { $0["img"] as? String }.first)
            return MusicPlaylist(
                source: .migu,
                sourceID: rawID,
                name: name,
                creator: (row["userName"] as? String) ?? (row["ownerName"] as? String),
                description: category,
                artworkURL: artwork.flatMap(URL.init(string:)),
                trackCount: integer(row["musicNum"]),
                provenance: .categoryFeatured
            )
        }
        return playlists
    }

    // Independent Studio catalog calls. The legacy Kugou/Migu combined APIs
    // remain untouched so other callers retain their original source policy.
    func studioKugouPlaylists(keyword: String?, count: Int, forceRefresh: Bool) async throws -> [MusicPlaylist] {
        if let keyword {
            return try await searchKugouPlaylists(keyword: keyword, count: count)
        }
        if forceRefresh {
            return try await refreshKugou(count: count, cacheKey: "kugou-platform-recommended-playlists|\(count)")
        }
        return try await recommendedKugou(count: count)
    }

    func studioKuwoPlaylists(tags: [String], count: Int) async throws -> [MusicPlaylist] {
        let limit = min(max(count, 1), 30)
        if tags.isEmpty {
            return try await kuwoList(tagID: nil, count: limit)
        }
        // Discover actual tag IDs from the same catalog route as server/providers.py.
        // A missing tag is not replaced with unrelated recommendations.
        let root = try await kuwoCatalog("getTagList", [
            "cmd": "rcm_keyword_playlist", "prod": "kwplayer_pc_9.0.5.0",
            "user": "0", "vipver": "9.0.5.0", "source": "kwplayer_pc_9.0.5.0"
        ])
        let groups = root["data"] as? [[String: Any]] ?? []
        var ranked: [(id: String, score: Int)] = []
        for group in groups {
            for row in group["data"] as? [[String: Any]] ?? [] {
                guard let id = stringID(row["id"]), let title = row["name"] as? String,
                      stringID(row["digest"]) == "10000", !title.isEmpty else { continue }
                let score = tags.reduce(0) { result, tag in
                    result + (title == tag ? 4 : (title.contains(tag) || tag.contains(title) ? 1 : 0))
                }
                if score > 0 { ranked.append((id, score)) }
            }
        }
        var ids = Set<String>()
        let chosen = Array(ranked.sorted { $0.score > $1.score }.filter { ids.insert($0.id).inserted }.prefix(2))
        var results: [[MusicPlaylist]] = []
        for tag in chosen {
            try Task.checkCancellation()
            if let lists = try? await kuwoList(tagID: tag.id, count: limit) { results.append(lists) }
        }
        var seen = Set<String>()
        var merged: [MusicPlaylist] = []
        for index in 0..<(results.map(\.count).max() ?? 0) {
            for group in results where index < group.count {
                let item = group[index]
                if seen.insert(item.id).inserted { merged.append(item) }
            }
        }
        return Array(merged.prefix(limit))
    }

    private func kuwoCatalog(_ operation: String, _ params: [String: String]) async throws -> [String: Any] {
        var components = URLComponents(string: "https://wapi.kuwo.cn/api/pc/classify/playlist/" + operation)
        components?.queryItems = params.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components?.url else { throw MusicSourceError.invalidResponse("酷我歌单地址无效") }
        return try await getJSON(url, referer: "https://www.kuwo.cn/")
    }

    private func kuwoList(tagID: String?, count: Int) async throws -> [MusicPlaylist] {
        let root: [String: Any]
        if let tagID {
            root = try await kuwoCatalog("getTagPlayList", ["pn": "1", "id": tagID, "rn": String(count)])
        } else {
            root = try await kuwoCatalog("getRcmPlayList", [
                "loginUid": "0", "loginSid": "0", "appUid": "76039576",
                "pn": "1", "rn": String(count), "order": "hot"
            ])
        }
        let rows = (root["data"] as? [String: Any])?["data"] as? [[String: Any]] ?? []
        return rows.compactMap { row in
            guard let id = stringID(row["id"]), let name = row["name"] as? String,
                  !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return MusicPlaylist(source: .kuwo, sourceID: id, name: name,
                creator: row["uname"] as? String, description: row["intro"] as? String,
                artworkURL: (row["img"] as? String).flatMap(URL.init(string:)),
                trackCount: integer(row["total"]) ?? integer(row["musicnum"]),
                provenance: tagID == nil ? .platformRecommended : .categoryFeatured)
        }
    }

    private func kuwoPlaylistTracks(id: String, count: Int) async throws -> [MusicSong] {
        var components = URLComponents(string: "https://nplserver.kuwo.cn/pl.svc")
        let params = ["op": "getlistinfo", "pid": id, "pn": "0", "rn": String(min(count, 100)),
                      "encode": "utf8", "keyset": "pl2012", "identity": "kuwo", "pcmp4": "1",
                      "vipver": "MUSIC_9.0.5.0_W1", "newver": "1"]
        components?.queryItems = params.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components?.url else { throw MusicSourceError.invalidResponse("酷我歌单详情地址无效") }
        let root = try await getJSON(url, referer: "https://www.kuwo.cn/")
        let rows = root["musiclist"] as? [[String: Any]] ?? []
        var seen = Set<String>()
        let tracks: [MusicSong] = rows.compactMap { row in
            guard let raw = stringID(row["id"] ?? row["rid"] ?? row["musicrid"]),
                  let title = row["name"] as? String, !title.isEmpty,
                  let artist = row["artist"] as? String, !artist.isEmpty else { return nil }
            let rid = raw.hasPrefix("MUSIC_") ? String(raw.dropFirst(6)) : raw
            guard !rid.isEmpty, rid.allSatisfy({ $0.isASCII && $0.isNumber }),
                  seen.insert(rid).inserted else { return nil }
            return MusicSong(source: .kuwo, sourceID: rid, title: title, artist: artist,
                album: row["album"] as? String,
                artworkURL: (row["albumpic"] as? String).flatMap(URL.init(string:)),
                duration: integer(row["duration"] ?? row["song_duration"]).map(Double.init),
                hash: nil, albumID: stringID(row["albumid"]), pictureID: nil, lyricID: rid)
        }
        guard !tracks.isEmpty else { throw MusicSourceError.invalidResponse("酷我歌单没有返回有效歌曲") }
        return Array(tracks.prefix(count))
    }

    private func stringID(_ value: Any?) -> String? {
        let result = (value as? String) ?? (value as? NSNumber)?.stringValue
        guard let result, !result.isEmpty, result != "0" else { return nil }
        return result
    }

    private func getJSON(_ url: URL, referer: String) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 14
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148",
            forHTTPHeaderField: "User-Agent"
        )
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw MusicSourceError.invalidResponse("歌单接口 HTTP \((response as? HTTPURLResponse)?.statusCode ?? -1)")
        }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MusicSourceError.invalidResponse("歌单接口返回非 JSON 对象")
        }
        return root
    }

    private func integer(_ value: Any?) -> Int? {
        if let value = value as? Int { return value }
        if let value = value as? String { return Int(value) }
        if let value = value as? Double { return Int(value) }
        return nil
    }
}
