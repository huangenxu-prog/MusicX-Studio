import SwiftUI

/// Standalone catalog. No Studio content feed, LX resolver, Studio server,
/// shared playback queue or MusicX data migration is instantiated.
struct YouTubeStandaloneView: View {
    @Environment(\.openURL) private var openURL
    @AppStorage("youtube.favorites.v1") private var favoritesJSON = "[]"
    @AppStorage("youtube.recentOpened.v1") private var recentJSON = "[]"
    @State private var tab = "首页"
    @State private var segment = "最近打开"
    @State private var query = ""
    @State private var results: [MusicSong] = []
    @State private var loading = false
    @State private var errorMessage: String?
    @State private var notice: String?
    private var favorites: [MusicSong] { decode(favoritesJSON) }
    private var recent: [MusicSong] { decode(recentJSON) }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                switch tab {
                case "搜索": searchPage
                case "音乐库": libraryPage
                case "发现": discoveryPage
                default: homePage
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 16)
        }
        .background(Color.white)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Reuse the original glass navigation without a misleading mini-player.
            MXStudioHomeChrome(selectedTab: tab, onTab: { tab = $0 },
                               now: nil, isPlaying: false, isResolving: false,
                               onPlayer: {}, onPlayPause: {}, onNext: {})
        }
        .task(id: query) { await search(query) }
        .alert("无法打开", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("确定") { notice = nil }
        } message: { Text(notice ?? "") }
    }

    private var homePage: some View {
        VStack(alignment: .leading, spacing: 18) {
            heading("YouTube Music")
            Button { openOfficial(URL(string: "https://music.youtube.com/")!) } label: {
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: "play.circle.fill").font(.system(size: 38))
                    Text("发现音乐").font(.system(size: 27, weight: .bold))
                    Text("打开 YouTube Music 官方服务").font(.system(size: 13))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(22)
                .foregroundStyle(.white)
                .background(LinearGradient(colors: [.black, .red.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 24))
            }.buttonStyle(.plain)
            MXLightSectionTitle(title: "最近打开", studioPalette: true)
            if recent.isEmpty { empty("搜索歌曲或打开官方音乐目录开始探索") }
            else { rows(Array(recent.prefix(12))) }
        }
    }

    private var discoveryPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            heading("发现")
            MXLightSectionTitle(title: "音乐类型", studioPalette: true)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(["华语流行", "欧美流行", "爵士", "古典音乐", "轻音乐", "现场演唱"], id: \.self) { term in
                    Button {
                        query = term
                        tab = "搜索"
                    } label: {
                        Text(term).font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, minHeight: 94)
                            .background(Color(uiColor: .systemGray6), in: RoundedRectangle(cornerRadius: 18))
                    }.buttonStyle(.plain)
                }
            }
            Button("浏览官方音乐目录", systemImage: "arrow.up.right") {
                openOfficial(URL(string: "https://music.youtube.com/")!)
            }.font(.system(size: 15))
        }
    }

    private var searchPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            heading("搜索")
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                TextField("搜索 YouTube Music 歌曲", text: $query)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .submitLabel(.search)
                if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.gray) } }
            }
            .padding(15)
            .background(Color(uiColor: .systemGray6), in: RoundedRectangle(cornerRadius: 16))
            if loading { ProgressView().frame(maxWidth: .infinity) }
            if let errorMessage { empty(errorMessage) }
            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("在 YouTube Music 官方搜索", systemImage: "arrow.up.right") {
                    var url = URLComponents(string: "https://music.youtube.com/search")!
                    url.queryItems = [URLQueryItem(name: "q", value: query)]
                    if let destination = url.url { openOfficial(destination) }
                }.font(.system(size: 13))
            }
            if !results.isEmpty {
                MXLightSectionTitle(title: "歌曲", studioPalette: true)
                rows(results)
            } else if !loading && errorMessage == nil {
                empty(query.isEmpty ? "输入歌曲名称或歌手" : "没有找到歌曲")
            }
        }
    }

    private var libraryPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            heading("音乐库")
            VStack(spacing: 0) {
                libraryShortcut("最近打开", icon: "clock", count: recent.count)
                Divider()
                libraryShortcut("收藏歌曲", icon: "heart", count: favorites.count)
            }
            .padding(.horizontal, 15)
            .background(Color(uiColor: .systemGray6), in: RoundedRectangle(cornerRadius: 18))
            MXLightSectionTitle(title: segment, studioPalette: true)
            let songs = segment == "收藏歌曲" ? favorites : recent
            if songs.isEmpty { empty("这里还没有音乐") }
            else { rows(songs) }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 30, weight: .bold))
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func empty(_ message: String) -> some View {
        Text(message).font(.system(size: 14)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
    }

    private func libraryShortcut(_ title: String, icon: String, count: Int) -> some View {
        Button { segment = title } label: {
            HStack(spacing: 16) {
                Image(systemName: icon).font(.system(size: 22)).foregroundStyle(title == "收藏歌曲" ? Color.blue : .gray)
                Text(title).font(.system(size: 16, weight: .semibold))
                Spacer()
                Text("\(count) 首").foregroundStyle(.secondary)
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }.foregroundStyle(.primary).padding(.vertical, 21).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func rows(_ songs: [MusicSong]) -> some View {
        ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
            MXLightTrackRow(track: MXLightTrack(id: index, title: song.title, artist: song.artist,
                                               album: song.album ?? "", artworkURL: song.artworkURL,
                                               duration: song.duration, source: song.source, song: song),
                            index: index, onPlay: { openSong(song) },
                            onFavorite: { toggleFavorite(song) },
                            favorite: favorites.contains(where: { $0.id == song.id }),
                            studioPalette: true)
        }
    }

    @MainActor private func search(_ input: String) async {
        let term = input.trimmingCharacters(in: .whitespacesAndNewlines)
        results = []
        errorMessage = nil
        loading = !term.isEmpty
        guard !term.isEmpty else { return }
        do {
            try await Task.sleep(for: .milliseconds(450))
            let songs = try await YouTubeMusicSearchService().search(keyword: term, limit: 50)
            guard !Task.isCancelled, query.trimmingCharacters(in: .whitespacesAndNewlines) == term else { return }
            results = songs.filter { $0.source == .youtubeMusic }
            loading = false
        } catch {
            guard !Task.isCancelled, query.trimmingCharacters(in: .whitespacesAndNewlines) == term else { return }
            loading = false
            errorMessage = "音乐目录暂不可用，请使用官方搜索。"
        }
    }

    private func openSong(_ song: MusicSong) {
        guard song.source == .youtubeMusic,
              song.sourceID.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil else { return }
        var url = URLComponents(string: "https://music.youtube.com/watch")!
        url.queryItems = [URLQueryItem(name: "v", value: song.sourceID)]
        guard let destination = url.url else { return }
        openURL(destination) { accepted in
            if accepted {
                recentJSON = encode(Array(([song] + recent.filter { $0.id != song.id }).prefix(100)))
            } else { notice = "请确认设备可以访问 YouTube Music。" }
        }
    }

    private func openOfficial(_ url: URL) {
        guard url.scheme == "https", url.host == "music.youtube.com" else { return }
        openURL(url) { accepted in
            if !accepted { notice = "请确认设备可以访问 YouTube Music。" }
        }
    }

    private func toggleFavorite(_ song: MusicSong) {
        guard song.source == .youtubeMusic else { return }
        var items = favorites
        if items.contains(where: { $0.id == song.id }) {
            items.removeAll { $0.id == song.id }
        } else { items.insert(song, at: 0) }
        favoritesJSON = encode(Array(items.prefix(500)))
    }

    private func decode(_ raw: String) -> [MusicSong] {
        ((try? JSONDecoder().decode([MusicSong].self, from: Data(raw.utf8))) ?? [])
            .filter { $0.source == .youtubeMusic }
    }
    private func encode(_ songs: [MusicSong]) -> String {
        guard let data = try? JSONEncoder().encode(songs),
              let value = String(data: data, encoding: .utf8) else { return "[]" }
        return value
    }
}
